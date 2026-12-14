import Foundation

/// Every secret Aethera keeps (the AI keys from Settings → AI) in ONE Keychain item, read once per launch and kept
/// in memory. Each item meant its own macOS password prompt for every new test build — the owner got three in a row
/// (2026-11-13: "keychain asked 3 times — not a good user experience"). A signed release reads it silently. Never read on the main thread: the first read can wait on that prompt.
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

    /// Removes `keys` in one write. Nothing is written when none of them is there — also when the item could not be
    /// read, so a refused Keychain prompt never wipes the AI keys.
    nonisolated static func remove(_ keys: [String]) {
        lock.lock()
        defer { lock.unlock() }
        guard let kept = without(keys, in: loaded()) else { return }
        cache = kept
        if let data = try? JSONEncoder().encode(kept), let text = String(data: data, encoding: .utf8) {
            Keychain.set(text, for: account)
        }
    }

    /// `all` minus `keys`, or nil when there is nothing to remove.
    nonisolated static func without(_ keys: [String], in all: [String: String]) -> [String: String]? {
        guard keys.contains(where: { all[$0] != nil }) else { return nil }
        return all.filter { !keys.contains($0.key) }
    }

    /// Caller holds the lock.
    private nonisolated static func loaded() -> [String: String] {
        if let cache { return cache }
        let all = Keychain.get(account).flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
            ?? [:]
        cache = all
        return all
    }
}
