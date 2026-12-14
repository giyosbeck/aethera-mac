import Foundation
import Security

/// Small secrets the owner gives the app (the one `SecretStore` item) — in the login Keychain, never in files, logs or
/// UserDefaults.
enum Keychain {
    static let service = "uz.aethera.mac"

    static func get(_ account: String) -> String? {
        if case .found(let value) = lookup(account) { return value }
        return nil
    }

    enum Lookup: Equatable { case found(String), absent, failed }

    /// Tells "there is no such item" apart from "it couldn't be read" (a refused prompt, a locked Keychain).
    static func lookup(_ account: String) -> Lookup {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &out) {
        case errSecSuccess:
            guard let data = out as? Data, let text = String(data: data, encoding: .utf8) else { return .failed }
            return .found(text)
        case errSecItemNotFound: return .absent
        default: return .failed
        }
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        delete(account)
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                   kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// True when the item is gone (or was never there).
    @discardableResult
    static func delete(_ account: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
