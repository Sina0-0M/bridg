import Foundation
import Network
import SwiftUI
import UIKit
import UserNotifications

private struct OutboxItem {
    var id: String
    var to: String
    var body: String
    var created: Date
}

private struct ContactAssembly {
    var hash: String
    var total: Int
    var parts: [Int: [Contact]] = [:]
}

@MainActor
final class AppModel: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var data = Storage.load() { didSet { updateBadge() } }
    @Published var contacts = Storage.loadContacts()
    @Published var contactsText = "هنوز دریافت نشده"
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
    private var outbox: [OutboxItem] = []
    private var assembly: ContactAssembly?
    private var lastBadge = -1

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        registerCategories()
        if !contacts.items.isEmpty { contactsText = "\(contacts.items.count) مخاطب" }
        ble.onState = { [weak self] text in MainActor.assumeIsolated { self?.bleText = text } }
        ble.onPacket = { [weak self] packet in MainActor.assumeIsolated { self?.handleAlert(packet) } }
        // Started here, not in a view, so that a background relaunch by iOS restores BLE.
        if paired && bleEnabled { ble.start() }
    }

    func log(_ line: String) {
        logLines.insert("\(Date().formatted(date: .omitted, time: .standard))  \(line)", at: 0)
        if logLines.count > 200 { logLines.removeLast() }
    }

    // MARK: - Names, unread

    func name(for peer: String) -> String { contacts.name(for: peer) ?? peer }

    func unread(_ key: String) -> Int {
        let since = max(data.baseline, data.lastRead[key] ?? 0)
        return data.messages.filter { $0.incoming && $0.threadKey == key && $0.time.timeIntervalSince1970 > since }.count
    }

    var unreadTotal: Int {
        let since = data.baseline
        var counts: [String: Int] = [:]
        for message in data.messages where message.incoming {
            let mark = max(since, data.lastRead[message.threadKey] ?? 0)
            if message.time.timeIntervalSince1970 > mark { counts[message.threadKey, default: 0] += 1 }
        }
        return counts.values.reduce(0, +)
    }

    func markRead(_ key: String) {
        let newest = data.messages.filter { $0.incoming && $0.threadKey == key }.map { $0.time.timeIntervalSince1970 }.max() ?? 0
        let mark = max(Date().timeIntervalSince1970, newest)
        guard data.lastRead[key] != mark else { return }
        data.lastRead[key] = mark
        Storage.save(data)
    }

    func deleteThread(_ key: String) {
        data.messages.removeAll { $0.threadKey == key }
        data.lastRead[key] = nil
        Storage.save(data)
    }

    private func updateBadge() {
        let total = unreadTotal
        guard total != lastBadge else { return }
        lastBadge = total
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(total) }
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
        clearContacts()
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
        outbox = []
        Storage.save(data)
        clearContacts()
    }

    func clearContacts() {
        contacts = ContactBook()
        Storage.saveContacts(contacts)
        contactsText = "هنوز دریافت نشده"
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
                self.flushOutbox()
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
                // An unanswered command is never resent as a new command; a queued one keeps its id.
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
            link?.send(["type": "contacts.get", "hash": contacts.hash])
        case "status":
            if let raw = try? JSONSerialization.data(withJSONObject: message),
               let value = try? JSONDecoder().decode(GatewayStatus.self, from: raw) { status = value }
        case "result":
            handleResult(message)
        case "contacts.changed":
            link?.send(["type": "contacts.get", "hash": contacts.hash])
        case "contacts.same":
            contactsText = "\(contacts.items.count) مخاطب"
        case "contacts.denied":
            contactsText = "روی سامسونگ مجوز مخاطبین داده نشده"
        case "contacts":
            receiveContacts(message)
        default:
            break
        }
    }

    private func receiveContacts(_ message: [String: Any]) {
        guard let hash = message["hash"] as? String, let part = message["part"] as? Int,
              let total = message["parts"] as? Int, total > 0, total < 500,
              let items = message["items"] as? [[String: Any]] else { return }
        if assembly?.hash != hash { assembly = ContactAssembly(hash: hash, total: total) }
        assembly?.parts[part] = items.compactMap { item in
            guard let name = item["n"] as? String, let numbers = item["p"] as? [String] else { return nil }
            return Contact(name: name, numbers: numbers)
        }
        guard let current = assembly, current.parts.count == current.total else { return }
        let all = (0..<current.total).flatMap { current.parts[$0] ?? [] }
        contacts = ContactBook(hash: hash, items: all)
        Storage.saveContacts(contacts)
        contactsText = "\(all.count) مخاطب"
        assembly = nil
        log("مخاطبین به‌روز شد")
    }

    private func handleResult(_ message: [String: Any]) {
        let ok = message["ok"] as? Bool ?? false
        let code = message["code"] as? String ?? ""
        let names = [
            "queued": "به سیم‌کارت سامسونگ تحویل شد؛ منتظر نتیجه ارسال",
            "dial_requested": "درخواست شماره‌گیری به اندروید داده شد؛ وضعیت واقعی تماس را ببینید",
            "answer_requested": "درخواست پاسخ ارسال شد؛ صدا روی سامسونگ است",
            "end_requested": "درخواست قطع ارسال شد",
            "ussd_requested": "کد ارسال شد؛ پاسخ اپراتور چند ثانیه دیگر می‌رسد",
            "no_permission": "مجوز لازم روی سامسونگ داده نشده",
            "bad_number": "شماره یا کد نامعتبر است",
            "bad_body": "متن خالی یا بیش از حد بلند است",
            "busy": "خط مشغول است",
            "not_ringing": "تماسی در حال زنگ نیست",
            "no_call": "تماسی برای قطع وجود ندارد",
            "expired": "فرمان منقضی شد (ساعت دو گوشی را بررسی کنید)",
            "unknown_outcome": "نتیجه نامشخص است"
        ]
        commandText = names[code] ?? "خطا: \(code)"
        if let ref = message["ref"] as? String { outbox.removeAll { $0.id == ref } }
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
        guard connected else { commandText = "اتصال Wi-Fi برقرار نیست؛ فرمان ارسال نشد"; return false }
        queueSms(to: to, body: body)
        return true
    }

    /// The message is stored first; the outbox resends the same command id until the gateway answers.
    private func queueSms(to: String, body: String) {
        let id = UUID().uuidString
        let peer = to.filter { !" -()".contains($0) }
        data.messages.append(SmsMessage(id: id, peer: peer, body: body, time: Date(), incoming: false, status: "pending"))
        Storage.save(data)
        outbox.append(OutboxItem(id: id, to: peer, body: body, created: Date()))
        flushOutbox()
    }

    private func flushOutbox() {
        for item in outbox {
            if Date().timeIntervalSince(item.created) > 120 {
                if let i = data.messages.firstIndex(where: { $0.id == item.id }), data.messages[i].status != "queued" {
                    data.messages[i].status = "failed"
                }
                outbox.removeAll { $0.id == item.id }
            } else if connected {
                command("sms.send", id: item.id, ["to": item.to, "body": item.body])
            }
        }
        Storage.save(data)
    }

    func dial(_ number: String) { command("call.dial", ["number": number]) }
    func answer() { command("call.answer") }
    func endCall() { command("call.end") }
    func sendUssd(_ code: String) { command("ussd.send", ["code": code]) }

    // MARK: - Notifications

    private func registerCategories() {
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "پاسخ", options: [],
                                                  textInputButtonTitle: "ارسال", textInputPlaceholder: "متن پیامک")
        let later = UNNotificationAction(identifier: "later", title: "پیامک: بعداً تماس می‌گیرم", options: [])
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "SMS", actions: [reply], intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: "CALL", actions: [later], intentIdentifiers: [], options: [])
        ])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let peer = response.notification.request.content.userInfo["peer"] as? String ?? ""
        let text = (response as? UNTextInputNotificationResponse)?.userText
        let action = response.actionIdentifier
        await MainActor.run { self.handleResponse(action: action, peer: peer, text: text) }
        // Keep the app running until the gateway has answered, up to 20 seconds.
        for _ in 0..<40 {
            if await MainActor.run(body: { self.outbox.isEmpty }) { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
    }

    private func handleResponse(action: String, peer: String, text: String?) {
        guard !peer.isEmpty, paired else { return }
        let body: String
        if action == "reply", let text, !text.isEmpty { body = text }
        else if action == "later" { body = "الان نمی‌توانم صحبت کنم. بعداً تماس می‌گیرم." }
        else { return }
        holdBackground(seconds: 22)
        startBrowsing()
        queueSms(to: peer, body: body)
        connect()
    }

    private func handleAlert(_ packet: Data) {
        guard let plain = try? DPBCrypto.openPacket(packet, code: Storage.pairingCode),
              let alert = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any],
              let kind = alert["k"] as? String, let seq = alert["q"] as? Int,
              let sent = (alert["t"] as? NSNumber)?.doubleValue,
              abs(Date().timeIntervalSince1970 - sent / 1000) < 120, seq > lastAlert else { return }
        lastAlert = seq
        let number = alert["n"] as? String ?? ""
        let shown = previews ? name(for: number) : ""
        switch kind {
        case "sms": post(id: "sms-\(seq)", title: "پیامک جدید", body: shown, category: "SMS", peer: number)
        case "ringing": post(id: "call", title: "تماس ورودی روی سامسونگ", body: shown, category: "CALL", peer: number)
        default: break
        }
        // iOS allows a few seconds of work after a BLE wake-up: try to fetch the details over Wi-Fi.
        guard UIApplication.shared.applicationState == .background else { return }
        holdBackground(seconds: 8)
        startBrowsing()
        connect()
    }

    private func holdBackground(seconds: Double) {
        guard UIApplication.shared.applicationState != .active, background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.finishBackground() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { self?.finishBackground() }
        }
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
            post(id: "sms-\(seq)", title: previews ? name(for: peer) : "پیامک جدید",
                 body: previews ? (body["body"] as? String ?? "") : "", category: "SMS", peer: peer)
        } else if kind == "call", direction == "incoming", body["state"] as? String == "ringing",
                  Date().timeIntervalSince1970 - ((body["time"] as? NSNumber)?.doubleValue ?? 0) / 1000 < 60 {
            let number = body["number"] as? String ?? ""
            post(id: "call", title: "تماس ورودی روی سامسونگ", body: previews ? name(for: number) : "",
                 category: "CALL", peer: number)
        }
    }

    private func post(id: String, title: String, body: String, category: String, peer: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["peer": peer]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
