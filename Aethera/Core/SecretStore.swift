import Foundation

/// Every secret Aethera keeps (the AI keys from Settings → AI) in ONE Keychain item, read once per launch and kept
/// in memory. Each item meant its own macOS password prompt for every new test build — the owner got three in a row
/// (2026-11-13: "keychain asked 3 times — not a good user experience"). A signed release reads it silently. Never read on the main thread: the first read can wait on that prompt.
enum SecretStore {
    nonisolated static let account = "aethera"
    private nonisolated(unsafe) static var cache: [String: String]?
    private static let lock = NSLock()
    /// The runs that only draw pictures never open the Keychain: a test build asking for it puts macOS's password prompt
    /// on the owner's screen, and the pictures show no key anyway.
    private nonisolated static let closed = !Set(CommandLine.arguments)
        .isDisjoint(with: ["--selftest-window", "--selftest-studio-shots"])

    nonisolated static func get(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loaded()[key]
    }

    /// nil removes the key.
    nonisolated static func set(_ key: String, _ value: String?) {
        guard !closed else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = loaded()
        all[key] = value
        cache = all
        if let data = try? JSONEncoder().encode(all), let text = String(data: data, encoding: .utf8) {
            Keychain.set(text, for: account)
        }
    }

    /// Removes `keys` in one write, read fresh from the Keychain. False when the item couldn't be read or written —
    /// then nothing is written, so a refused Keychain prompt never wipes the AI keys, and the caller can try again.
    @discardableResult
    nonisolated static func remove(_ keys: [String]) -> Bool {
        guard !closed else { return false }
        lock.lock()
        defer { lock.unlock() }
        let all: [String: String]
        switch Keychain.lookup(account) {
        case .absent: return true
        case .failed: return false
        case .found(let text):
            guard let decoded = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return false }
            all = decoded
        }
        guard let kept = without(keys, in: all) else { return true }
        guard let data = try? JSONEncoder().encode(kept), let text = String(data: data, encoding: .utf8),
              Keychain.set(text, for: account) else { return false }
        cache = kept
        return true
    }

    /// `all` minus `keys`, or nil when there is nothing to remove.
    nonisolated static func without(_ keys: [String], in all: [String: String]) -> [String: String]? {
        guard keys.contains(where: { all[$0] != nil }) else { return nil }
        return all.filter { !keys.contains($0.key) }
    }

    /// Caller holds the lock.
    private nonisolated static func loaded() -> [String: String] {
        if closed { return [:] }
        if let cache { return cache }
        let all = Keychain.get(account).flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) }
            ?? [:]
        cache = all
        return all
    }
}
