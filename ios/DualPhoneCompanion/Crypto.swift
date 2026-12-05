import Foundation
import CryptoKit

/// Must stay byte-compatible with android/core/DpbCrypto.kt (see Tests).
enum DPBCrypto {
    static func normalize(_ code: String) -> String {
        let mapped = code.uppercased()
            .replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "L", with: "1")
        return String(mapped.filter { "0123456789ABCDEFGHJKMNPQRSTVWXYZ".contains($0) })
    }

    static func key(code: String, salt: Data, info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(normalize(code).utf8)),
                               salt: salt, info: Data(info.utf8), outputByteCount: 32)
    }

    static func nonce(_ counter: UInt64) throws -> AES.GCM.Nonce {
        var data = Data(count: 4)
        withUnsafeBytes(of: counter.bigEndian) { data.append(contentsOf: $0) }
        return try AES.GCM.Nonce(data: data)
    }

    static func seal(_ plain: Data, key: SymmetricKey, counter: UInt64) throws -> Data {
        let box = try AES.GCM.seal(plain, using: key, nonce: try nonce(counter))
        return box.ciphertext + box.tag
    }

    static func open(_ sealed: Data, key: SymmetricKey, counter: UInt64) throws -> Data {
        guard sealed.count >= 16 else { throw CryptoKitError.incorrectParameterSize }
        let box = try AES.GCM.SealedBox(nonce: try nonce(counter),
                                        ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
        return try AES.GCM.open(box, using: key)
    }

    /// BLE packet: 12 byte nonce, ciphertext, 16 byte tag.
    static func openPacket(_ packet: Data, code: String) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: packet)
        return try AES.GCM.open(box, using: key(code: code, salt: Data("DPB1".utf8), info: "DPB1 ble"))
    }
}
