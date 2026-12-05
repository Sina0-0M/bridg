import Foundation
import Network
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class AppModel: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var data = Storage.load()
    @Published var status: GatewayStatus?
    @Published var connected = false
    @Published var connectionText = "متصل نیست"
    @Published var bleText = "خاموش"
    @Published var found: [NWBrowser.Result] = []
    @Published var logLines: [String] = []
    @Published var commandText = ""
    @Published var paired = !Storage.pairingCode.isEmpty
    @AppStorage("host") var host = ""
    @AppStorage("bleEnabled") var bleEnabled = true
    @AppStorage("previews") var previews = true
    @AppStorage("lastAlert") private var lastAlert = 0

    private var link: GatewayLink?
    private var browser: NWBrowser?
    private let ble = BleAlerts()
    private var timer: Timer?
    private var synced = false
    private var background = UIBackgroundTaskIdentifier.invalid

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        ble.onState = { [weak self] text in MainActor.assumeIsolated { self?.bleText = text } }
        ble.onPacket = { [weak self] packet in MainActor.assumeIsolated { self?.handleAlert(packet) } }
        // Started here, not in a view, so that a background relaunch by iOS restores BLE.
        if paired && bleEnabled { ble.start() }
    }

    func log(_ line: String) {
        logLines.insert("\(Date().formatted(date: .omitted, time: .standard))  \(line)", at: 0)
        if logLines.count > 200 { logLines.removeLast() }
    }

    // MARK: - Lifecycle

    func activate() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        startBrowsing()
        connect()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.connected { self.link?.send(["type": "status.get"]) } else { self.connect() }
            }
        }
    }

    func enterBackground() {
        timer?.invalidate()
        browser?.cancel()
        browser = nil
        link?.close("برنامه در پس‌زمینه است")
    }

    // MARK: - Pairing and connection

    func pair(code: String) -> Bool {
        let clean = DPBCrypto.normalize(code)
        guard clean.count == 20 else { return false }
        Storage.pairingCode = clean
        paired = true
        data = AppData()
        Storage.save(data)
        if bleEnabled { ble.start() }
        reconnect()
        return true
    }

    func unpair() {
        Storage.pairingCode = ""
        paired = false
        link?.close("جفت‌سازی حذف شد")
        ble.stop()
        data = AppData()
        status = nil
        Storage.save(data)
    }

    func setBle(_ on: Bool) {
        bleEnabled = on
        if on && paired { ble.start() } else { ble.stop() }
    }

    func startBrowsing() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_dpb._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                self?.found = Array(results)
                if self?.connected == false { self?.connect() }
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                if case .failed(let error) = state { self?.log("جستجو: \(error.localizedDescription)"); self?.browser = nil }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private var endpoint: NWEndpoint? {
        let manual = host.trimmingCharacters(in: .whitespaces)
        if !manual.isEmpty { return .hostPort(host: NWEndpoint.Host(manual), port: 47800) }
        return found.first?.endpoint
    }

    func reconnect() {
        link?.close("اتصال دوباره")
        connect()
    }

    func connect() {
        guard paired, link == nil else { return }
        guard let endpoint else { connectionText = "درگاه پیدا نشد"; return }
        let link = GatewayLink(endpoint: endpoint, code: Storage.pairingCode)
        connectionText = "در حال اتصال"
        synced = false
        link.onReady = { [weak self, weak link] in
            MainActor.assumeIsolated {
                guard let self, let link else { return }
                self.connected = true
                self.connectionText = "متصل"
                self.log("اتصال برقرار شد")
                link.send(["type": "sync", "since": self.data.gatewaySeq])
            }
        }
        link.onMessage = { [weak self] message in MainActor.assumeIsolated { self?.handle(message) } }
        link.onClosed = { [weak self, weak link] reason in
            MainActor.assumeIsolated {
                guard let self, self.link === link else { return }
                self.link = nil
                self.connected = false
                self.connectionText = reason
                self.log(reason)
                // An unanswered command is never resent automatically.
                for i in self.data.messages.indices where self.data.messages[i].status == "pending" {
                    self.data.messages[i].status = "unknown"
                }
                Storage.save(self.data)
            }
        }
        self.link = link
        link.start()
    }

    // MARK: - Incoming protocol messages

    private func handle(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "welcome":
            // The gateway was reinstalled if its counter is behind ours.
            if let last = message["lastSeq"] as? Int, last < data.gatewaySeq {
                data.gatewaySeq = 0
                lastAlert = 0
            }
        case "event":
            guard let seq = message["seq"] as? Int, let kind = message["kind"] as? String,
                  let body = message["data"] as? [String: Any] else { return }
            // Backlog is read from the sequence number sent in "sync".
            if data.apply(seq: seq, kind: kind, data: body) {
                Storage.save(data)
                if synced || UIApplication.shared.applicationState != .active { notify(seq: seq, kind: kind, data: body) }
            }
        case "sync.done":
            synced = true
        case "status":
            if let raw = try? JSONSerialization.data(withJSONObject: message),
               let value = try? JSONDecoder().decode(GatewayStatus.self, from: raw) { status = value }
        case "result":
            handleResult(message)
        default:
            break
        }
    }

    private func handleResult(_ message: [String: Any]) {
        let ok = message["ok"] as? Bool ?? false
        let code = message["code"] as? String ?? ""
        let names = [
            "queued": "به سیم‌کارت سامسونگ تحویل شد؛ منتظر نتیجه ارسال",
            "dial_requested": "درخواست شماره‌گیری به اندروید داده شد؛ وضعیت واقعی تماس را ببینید",
            "answer_requested": "درخواست پاسخ ارسال شد؛ صدا روی سامسونگ است",
            "end_requested": "درخواست قطع ارسال شد",
            "no_permission": "مجوز لازم روی سامسونگ داده نشده",
            "bad_number": "شماره نامعتبر است",
            "bad_body": "متن خالی یا بیش از حد بلند است",
            "busy": "خط مشغول است",
            "not_ringing": "تماسی در حال زنگ نیست",
            "no_call": "تماسی برای قطع وجود ندارد",
            "expired": "فرمان منقضی شد (ساعت دو گوشی را بررسی کنید)",
            "unknown_outcome": "نتیجه نامشخص است"
        ]
        commandText = names[code] ?? "خطا: \(code)"
        if message["cmd"] as? String == "sms.send", let ref = message["ref"] as? String,
           let i = data.messages.firstIndex(where: { $0.id == ref }),
           ["pending", "unknown"].contains(data.messages[i].status) {
            data.messages[i].status = ok ? "queued" : (code == "unknown_outcome" ? "unknown" : "failed")
            Storage.save(data)
        }
    }

    // MARK: - Commands

    @discardableResult
    private func command(_ type: String, id: String = UUID().uuidString, _ extra: [String: Any] = [:]) -> Bool {
        guard connected, let link else { commandText = "اتصال Wi-Fi برقرار نیست؛ فرمان ارسال نشد"; return false }
        var message = extra
        message["type"] = type
        message["id"] = id
        message["ts"] = Int(Date().timeIntervalSince1970 * 1000)
        link.send(message)
        commandText = "فرمان ارسال شد…"
        return true
    }

    func sendSms(to: String, body: String) -> Bool {
        let id = UUID().uuidString
        guard command("sms.send", id: id, ["to": to, "body": body]) else { return false }
        data.messages.append(SmsMessage(id: id, peer: to.filter { !" -()".contains($0) }, body: body,
                                        time: Date(), incoming: false, status: "pending"))
        Storage.save(data)
        return true
    }

    func dial(_ number: String) { command("call.dial", ["number": number]) }
    func answer() { command("call.answer") }
    func endCall() { command("call.end") }

    // MARK: - Alerts and notifications

    private func handleAlert(_ packet: Data) {
        guard let plain = try? DPBCrypto.openPacket(packet, code: Storage.pairingCode),
              let alert = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any],
              let kind = alert["k"] as? String, let seq = alert["q"] as? Int,
              let sent = (alert["t"] as? NSNumber)?.doubleValue,
              abs(Date().timeIntervalSince1970 - sent / 1000) < 120, seq > lastAlert else { return }
        lastAlert = seq
        let number = alert["n"] as? String ?? ""
        let shown = previews ? number : ""
        switch kind {
        case "sms": post(id: "sms-\(seq)", title: "پیامک جدید", body: shown)
        case "ringing": post(id: "call", title: "تماس ورودی روی سامسونگ", body: shown)
        default: break
        }
        // iOS allows a few seconds of work after a BLE wake-up: try to fetch the details over Wi-Fi.
        guard UIApplication.shared.applicationState == .background else { return }
        if background == .invalid {
            background = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.finishBackground() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                MainActor.assumeIsolated { self?.finishBackground() }
            }
        }
        startBrowsing()
        connect()
    }

    private func finishBackground() {
        guard background != .invalid else { return }
        if UIApplication.shared.applicationState == .background { enterBackground() }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    /// Same identifiers as BLE alerts, so a Wi-Fi event replaces the short alert instead of duplicating it.
    private func notify(seq: Int, kind: String, data body: [String: Any]) {
        let direction = body["dir"] as? String
        if kind == "sms", direction == "in" {
            let peer = body["peer"] as? String ?? ""
            post(id: "sms-\(seq)", title: previews ? peer : "پیامک جدید",
                 body: previews ? (body["body"] as? String ?? "") : "")
        } else if kind == "call", direction == "incoming", body["state"] as? String == "ringing",
                  Date().timeIntervalSince1970 - ((body["time"] as? NSNumber)?.doubleValue ?? 0) / 1000 < 60 {
            post(id: "call", title: "تماس ورودی روی سامسونگ", body: previews ? (body["number"] as? String ?? "") : "")
        }
    }

    private func post(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
