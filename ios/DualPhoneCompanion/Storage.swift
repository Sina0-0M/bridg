import Foundation
import Security

enum Storage {
    private static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("dpb.json")
    }

    static func load() -> AppData {
        guard let data = try? Data(contentsOf: file) else { return AppData() }
        return (try? JSONDecoder().decode(AppData.self, from: data)) ?? AppData()
    }

    static func save(_ value: AppData) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        // Readable after first unlock so that background BLE wake-ups can sync.
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static var contactsFile: URL { file.deletingLastPathComponent().appendingPathComponent("contacts.json") }

    static func loadContacts() -> ContactBook {
        guard let data = try? Data(contentsOf: contactsFile) else { return ContactBook() }
        return (try? JSONDecoder().decode(ContactBook.self, from: data)) ?? ContactBook()
    }

    static func saveContacts(_ book: ContactBook) {
        guard let data = try? JSONEncoder().encode(book) else { return }
        try? data.write(to: contactsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ir.dpb.companion",
        kSecAttrAccount as String: "pairing"
    ]

    static var pairingCode: String {
        get {
            var q = query
            q[kSecReturnData as String] = true
            var result: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard !newValue.isEmpty else { return }
            var q = query
            q[kSecValueData as String] = Data(newValue.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
    }
}
