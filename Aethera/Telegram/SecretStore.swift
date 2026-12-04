import Foundation

/// Every secret Aethera keeps (Telegram keys and database key, the Gmail app password) in ONE Keychain item, read
/// once per launch and kept in memory. Each item meant its own macOS password prompt for every new test build — the
/// owner got three in a row (2026-11-13: "keychain asked 3 times — not a good user experience"). A signed release
/// reads it silently. Never read on the main thread: the first read can wait on that prompt.
enum SecretStore {
    nonisolated static let account = "aethera"
    private nonisolated(unsafe) static var cache: [String: String]?
    private static let lock = NSLock()

    nonisolated static func get(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loaded()[key]
    }

    /// nil removes the key.
    nonisolated static func set(_ key: String, _ value: String?) {
        lock.lock()
        defer { lock.unlock() }
        var all = loaded()
        all[key] = value
        cache = all
        if let data = try? JSONEncoder().encode(all), let text = String(data: data, encoding: .utf8) {
            Keychain.set(text, for: account)
        }
    }

    /// Caller holds the lock.
    private nonisolated static func loaded() -> [String: String] {
        if let cache { return cache }
        let all = Keychain.get(account).flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
            ?? migrated()
        cache = all
        return all
    }

    /// Once: the older separate items (Telegram's three, then its one) move into this one.
    private nonisolated static func migrated() -> [String: String] {
        var all: [String: String] = [:]
        if let json = Keychain.get("telegram"), let old = try? JSONDecoder().decode(LegacyTelegram.self, from: Data(json.utf8)) {
            all["telegram.api_id"] = old.id.map(String.init)
            all["telegram.api_hash"] = old.hash
            all["telegram.db_key"] = old.db
        } else {
            all["telegram.api_id"] = Keychain.get("telegram.api_id")
            all["telegram.api_hash"] = Keychain.get("telegram.api_hash")
            all["telegram.db_key"] = Keychain.get("telegram.db_key")
        }
        all = all.compactMapValues { $0 }
        if !all.isEmpty, let data = try? JSONEncoder().encode(all), let text = String(data: data, encoding: .utf8) {
            Keychain.set(text, for: account)
        }
        return all
    }

    private struct LegacyTelegram: Decodable {
        var id: Int?
        var hash: String?
        var db: String
    }
}
