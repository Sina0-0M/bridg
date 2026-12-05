import Foundation
import Network
import CryptoKit

/// One authenticated TCP connection to the gateway. All callbacks arrive on the main queue.
final class GatewayLink {
    var onReady: (() -> Void)?
    var onMessage: (([String: Any]) -> Void)?
    var onClosed: ((String) -> Void)?

    private let connection: NWConnection
    private let code: String
    private var sendKey: SymmetricKey?
    private var receiveKey: SymmetricKey?
    private var sendCounter: UInt64 = 0
    private var receiveCounter: UInt64 = 0
    private var closed = false

    init(endpoint: NWEndpoint, code: String) {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 6
        let parameters = NWParameters(tls: nil, tcp: tcp) // Encryption is done per frame (DPB1).
        parameters.prohibitedInterfaceTypes = [.cellular]
        connection = NWConnection(to: endpoint, using: parameters)
        self.code = code
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.handshake()
            case .failed(let error): self?.close("خطای اتصال: \(error.localizedDescription)")
            case .waiting(let error): self?.close("در دسترس نیست: \(error.localizedDescription)")
            default: break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            if let self, self.receiveCounter == 0 { self.close("پاسخی از درگاه نرسید. کد جفت‌سازی را بررسی کنید.") }
        }
    }

    func close(_ reason: String) {
        guard !closed else { return }
        closed = true
        connection.cancel()
        onClosed?(reason)
    }

    private func read(_ count: Int, _ done: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            guard let self, !self.closed else { return }
            guard let data, data.count == count, error == nil else {
                self.close(self.receiveCounter == 0 ? "درگاه اتصال را رد کرد. کد جفت‌سازی را بررسی کنید." : "ارتباط قطع شد")
                return
            }
            done(data)
        }
    }

    private func handshake() {
        read(20) { [weak self] hello in
            guard let self else { return }
            guard hello.prefix(4) == Data("DPB1".utf8) else { self.close("نسخه پروتکل ناسازگار است"); return }
            let mine = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
            let salt = Data(hello.suffix(16)) + mine
            self.sendKey = DPBCrypto.key(code: self.code, salt: salt, info: "DPB1 c2s")
            self.receiveKey = DPBCrypto.key(code: self.code, salt: salt, info: "DPB1 s2c")
            self.connection.send(content: mine, completion: .idempotent)
            self.send(["type": "hello", "name": "iPhone"])
            self.receiveFrame()
        }
    }

    func send(_ message: [String: Any]) {
        guard !closed, let key = sendKey,
              let plain = try? JSONSerialization.data(withJSONObject: message),
              let sealed = try? DPBCrypto.seal(plain, key: key, counter: sendCounter) else { return }
        sendCounter += 1
        var frame = Data()
        withUnsafeBytes(of: UInt32(sealed.count).bigEndian) { frame.append(contentsOf: $0) }
        frame.append(sealed)
        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            if error != nil { self?.close("ارسال ناموفق بود") }
        })
    }

    private func receiveFrame() {
        read(4) { [weak self] header in
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            guard length >= 16, length <= 262_144 else { self?.close("داده نامعتبر"); return }
            self?.read(length) { sealed in
                guard let self, let key = self.receiveKey,
                      let plain = try? DPBCrypto.open(sealed, key: key, counter: self.receiveCounter),
                      let message = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] else {
                    self?.close("رمزگشایی ناموفق بود")
                    return
                }
                self.receiveCounter += 1
                if self.receiveCounter == 1 { self.onReady?() }
                self.onMessage?(message)
                self.receiveFrame()
            }
        }
    }
}
