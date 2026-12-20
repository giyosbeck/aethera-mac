import Foundation

/// Settings and onboarding → «Connect to Claude»: adds Aethera's MCP server (`Aethera --mcp`) to Claude for Mac's
/// claude_desktop_config.json, so Claude can make subtitles with Aethera's speech recognition (owner 2026-12-20).
/// The file is backed up first, read as JSON and merged — every other server and setting stays as it was; a file that
/// isn't valid JSON is left alone. Claude Code gets a one-line `claude mcp add` to paste instead.
enum ClaudeConnect {
    nonisolated static let serverName = "aethera"

    enum Outcome: Equatable, Sendable {
        case added, updated, alreadyThere
    }

    enum Failure: Error, Equatable {
        /// Only the copy in /Applications can be connected: a copy run from the DMG or Downloads moves (App Translocation).
        case notInApplications
        /// The file is there but isn't a JSON object — nothing was changed.
        case invalidConfig
        case cannotWrite
    }

    nonisolated static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }

    /// This copy's own binary when it is the installed one.
    nonisolated static func binary(_ bundle: Bundle = .main) -> String? {
        guard bundle.bundleURL.path.hasPrefix("/Applications/"), let exe = bundle.executableURL?.path else { return nil }
        return exe
    }

    nonisolated static func claudeCodeCommand(_ binary: String) -> String {
        "claude mcp add \(serverName) -s user -- \"\(binary)\" --mcp"
    }

    nonisolated static func entry(_ binary: String) -> [String: Any] {
        ["command": binary, "args": ["--mcp"]]
    }

    /// The config with Aethera's server in it. `existing` nil or empty = no file yet.
    nonisolated static func merged(_ existing: Data?, binary: String) throws -> (data: Data, outcome: Outcome) {
        var root: [String: Any] = [:]
        if let existing, !existing.allSatisfy({ [0x20, 0x0A, 0x0D, 0x09].contains($0) }) {
            guard let object = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] else {
                throw Failure.invalidConfig
            }
            root = object
        }
        if root["mcpServers"] != nil, !(root["mcpServers"] is [String: Any]) { throw Failure.invalidConfig }
        let servers = root["mcpServers"] as? [String: Any] ?? [:]
        let wanted = entry(binary)
        let outcome: Outcome
        if let old = servers[serverName] as? [String: Any] {
            if NSDictionary(dictionary: old).isEqual(to: wanted) { outcome = .alreadyThere } else { outcome = .updated }
        } else {
            outcome = .added
        }
        let updatedServers = servers.merging([serverName: outcome == .alreadyThere ? servers[serverName]! : wanted]) { $1 }
        let updated = root.merging(["mcpServers": updatedServers]) { $1 }
        let data = try JSONSerialization.data(withJSONObject: updated,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return (data, outcome)
    }

    /// Backs the file up next to itself (claude_desktop_config.json.aethera-backup-<time>), then writes the merge
    /// atomically. Nothing is written when Aethera is already there.
    nonisolated static func connect(config: URL = configURL, binary: String? = binary(), now: Date = .now) throws -> Outcome {
        guard let binary else { throw Failure.notInApplications }
        let existing = FileManager.default.contents(atPath: config.path)
        let (data, outcome) = try merged(existing, binary: binary)
        guard outcome != .alreadyThere else { return outcome }
        do {
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let existing {
                try existing.write(to: backupURL(config, now), options: [.withoutOverwriting])
            }
            try data.write(to: config, options: [.atomic])
        } catch {
            throw Failure.cannotWrite
        }
        return outcome
    }

    nonisolated static func backupURL(_ config: URL, _ now: Date) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return config.deletingLastPathComponent()
            .appendingPathComponent("\(config.lastPathComponent).aethera-backup-\(f.string(from: now))")
    }

    /// Whether Claude for Mac already lists Aethera (Settings shows "Connected").
    nonisolated static func isConnected(config: URL = configURL) -> Bool {
        guard let data = FileManager.default.contents(atPath: config.path),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let servers = root["mcpServers"] as? [String: Any] else { return false }
        return servers[serverName] != nil
    }
}
