// Compiled in CI together with Crypto.swift and Models.swift. Vectors were produced by the Kotlin gateway.
import Foundation
import CryptoKit

var failures = 0
func check(_ name: String, _ ok: Bool) { print((ok ? "PASS " : "FAIL ") + name); if !ok { failures += 1 } }
func hex(_ s: String) -> Data {
    var d = Data(); var i = s.startIndex
    while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
    return d
}

let code = "ABCDEFGHJKMNPQRSTVWX"
let key = DPBCrypto.key(code: code, salt: Data(repeating: 1, count: 16) + Data(repeating: 2, count: 16), info: "DPB1 c2s")
check("frame encryption matches Kotlin", (try? DPBCrypto.seal(Data("hello".utf8), key: key, counter: 5)) == hex("0cfe8aaf58953f1ec0c883b70eb41459879c46c869"))
check("frame decryption", (try? DPBCrypto.open(hex("0cfe8aaf58953f1ec0c883b70eb41459879c46c869"), key: key, counter: 5)) == Data("hello".utf8))
check("BLE packet from Kotlin opens", (try? DPBCrypto.openPacket(hex("826c6714b9f3483b5cbe954a84771fb42447b2a2c48e15fc117284cd30fad178d5"), code: code)) == Data("alert".utf8))
check("code normalisation", DPBCrypto.normalize("abcd-o il1") == "ABCD0111")

var data = AppData()
let sms: [String: Any] = ["dir": "in", "peer": "+1", "body": "x", "time": 1000]
check("event applied", data.apply(seq: 1, kind: "sms", data: sms))
check("duplicate sequence ignored", !data.apply(seq: 1, kind: "sms", data: sms) && data.messages.count == 1)
data.apply(seq: 2, kind: "sms", data: ["dir": "out", "peer": "+1", "body": "y", "time": 2000, "cmdId": "c"])
data.apply(seq: 3, kind: "sms.status", data: ["cmdId": "c", "status": "sent"])
check("send status updates message", data.messages.last?.status == "sent")
exit(failures == 0 ? 0 : 1)
