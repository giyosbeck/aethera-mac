import Foundation
import Testing
@testable import Aethera

// Owner 2026-12-20: Claude gets Aethera's speech recognition through a local MCP server (`Aethera --mcp`), added to
// Claude for Mac with one click. These pin the protocol a client depends on and that the click never loses the user's
// other servers or settings.
@Suite("Claude MCP")
struct ClaudeMCPTests {
    private func reply(_ line: String) -> JSONValue? {
        if case .reply(let message) = MCPServer.action(for: line, version: "0.1.0") { return message }
        return nil
    }

    @Test("initialize: the client's protocol version when supported (else the newest), tools capability, id kept as sent")
    func initialize() throws {
        let r = try #require(reply(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#))
        #expect(r["id"] == .int(1))
        #expect(r["result"]?["protocolVersion"] == .string("2025-03-26"))
        #expect(r["result"]?["capabilities"]?["tools"] != nil)
        #expect(r["result"]?["serverInfo"]?["name"] == .string("aethera"))
        #expect(r.line.contains(#""id":1,"#))  // an integer id goes back as 1, not 1.0
        let newer = try #require(reply(#"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#))
        #expect(newer["id"] == .string("a"))
        #expect(newer["result"]?["protocolVersion"] == .string(MCPServer.protocolVersions[0]))
    }

    @Test("tools/list: one tool, transcribe_media, that needs a path and offers srt, vtt and text")
    func toolsList() throws {
        let r = try #require(reply(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        guard case .array(let tools)? = r["result"]?["tools"] else { Issue.record("no tools"); return }
        #expect(tools.count == 1)
        #expect(tools[0]["name"] == .string("transcribe_media"))
        #expect(tools[0]["inputSchema"]?["required"] == .array([.string("path")]))
        #expect(tools[0]["inputSchema"]?["properties"]?["format"]?["enum"] == .array(["srt", "vtt", "text"].map(JSONValue.string)))
    }

    @Test("tools/call runs the tool with its arguments and progress token; anything else gets the right JSON-RPC error")
    func callsAndErrors() throws {
        let call = MCPServer.action(for: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"transcribe_media","arguments":{"path":"/a.mp4"},"_meta":{"progressToken":"p1"}}}"#, version: "x")
        #expect(call == .call(id: .int(3), arguments: .object(["path": .string("/a.mp4")]), progressToken: .string("p1")))
        let unknownTool = try #require(reply(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm"}}"#))
        #expect(unknownTool["error"]?["code"] == .int(-32602))
        let unknownMethod = try #require(reply(#"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#))
        #expect(unknownMethod["error"]?["code"] == .int(-32601))
        let broken = try #require(reply("{not json"))
        #expect(broken["error"]?["code"] == .int(-32700) && broken["id"] == .null)
        #expect(MCPServer.action(for: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, version: "x") == .none)
        #expect(MCPServer.action(for: #"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}"#, version: "x")
            == .cancel(id: .int(3)))
    }

    @Test("Arguments: ~ expands, format defaults to srt, language defaults to Aethera's setting; a bad value is refused")
    func arguments() throws {
        let suite = "aethera.tests.\(UUID())"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.set("uzbek", forKey: "assistant.language")
        let r = try #require(MCPServer.request(.object(["path": .string("~/Movies/a.mp4")]), defaults: d))
        #expect(r.url.path == NSHomeDirectory() + "/Movies/a.mp4")
        #expect(r.format == .srt && r.language == .uzbek)
        let ru = try #require(MCPServer.request(.object(["path": .string("/a.mov"), "language": .string("ru"),
                                                         "format": .string("vtt")]), defaults: d))
        #expect(ru.language == .russian && ru.format == .vtt)
        #expect(MCPServer.request(.object(["path": .string("/a.mov"), "format": .string("docx")]), defaults: d) == nil)
        #expect(MCPServer.request(.object(["path": .string("/a.mov"), "language": .string("fr")]), defaults: d) == nil)
        #expect(MCPServer.request(.object([:]), defaults: d) == nil)
    }

    @Test("The tool's answer names the saved file; a failure is isError and says why (never \"convert it first\")")
    func callResult() {
        let ok = MCPServer.callResult(.success(.init(file: URL(fileURLWithPath: "/m/Talk.srt"), preview: "1\n00:00:00,000 --> 00:00:01,000\nSalom",
                                                     language: "uz-Latn", audioSeconds: 19.7, seconds: 1.2, cues: 4, words: 30)))
        #expect(ok["isError"] == .bool(false))
        guard case .array(let content)? = ok["content"], let text = content.first?["text"]?.string else {
            Issue.record("no text"); return
        }
        #expect(text.hasPrefix("Saved: /m/Talk.srt") && text.contains("Salom"))
        let bad = MCPServer.callResult(.failure(MediaTranscriber.Failure.unreadable))
        #expect(bad["isError"] == .bool(true))
        #expect(bad.line.contains("damaged") && !bad.line.contains("MP4"))
    }

    @Test("Claude's tool reads the user's media, not hidden files, ~/Library or system folders (a steered prompt can't)")
    func toolPathGuard() throws {
        for open in ["/Users/someone/Movies/a.mp4", "/Users/someone/Downloads/b.mkv", "/Volumes/Disk/c.mov",
                     "/Volumes/Video/Library/clip.mov", "/tmp/d.wav"] {
            #expect(MCPServer.openable(URL(fileURLWithPath: open)) != nil, "\(open)")
        }
        for closed in ["/Users/someone/.ssh/x.mp4", "/Users/someone/Movies/.hidden/a.mp4",
                       "/Users/someone/Library/Group Containers/memo.m4a", "/users/someone/LIBRARY/memo.m4a",
                       "/Volumes/Old Mac/Users/someone/Library/memo.m4a", "/Volumes/TM/Backups.backupdb/a.m4a",
                       "/System/Library/Sounds/Ping.aiff", "/SYSTEM/Library/Sounds/Ping.aiff", "/Library/Audio/a.wav",
                       "/private/var/db/a.mp3", "/Applications/X.app/Contents/a.mp4"] {
            #expect(MCPServer.openable(URL(fileURLWithPath: closed)) == nil, "\(closed)")
        }
        // A home outside /Users keeps its Library closed too; its media folders stay open.
        let elsewhere = "/Volumes/Home/someone"
        #expect(MCPServer.openable(URL(fileURLWithPath: elsewhere + "/library/Messages/a.m4a"), home: elsewhere) == nil)
        #expect(MCPServer.openable(URL(fileURLWithPath: elsewhere + "/Movies/a.mp4"), home: elsewhere) != nil)
        // A symlink in an open folder pointing into a closed one is judged by where it points.
        let dir = URL(fileURLWithPath: "/tmp").appendingPathComponent("aethera-link-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("clip.m4a")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/System/Library/Sounds/Ping.aiff")
        #expect(MCPServer.openable(link) == nil)
        // An open link is opened where it points, so swapping it after the check can't redirect the read.
        let movie = dir.appendingPathComponent("real.mp4")
        try Data("x".utf8).write(to: movie)
        let alias = dir.appendingPathComponent("alias.mp4")
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: movie.path)
        #expect(MCPServer.openable(alias)?.lastPathComponent == "real.mp4")
        #expect(MCPServer.message(MCPServer.NotAllowed()).contains("hidden"))
    }

    @Test("Claude is told any format works as it is (MKV, WebM, OGG…), so it never converts a file before calling")
    func toolTakesAnyFormat() throws {
        let description = try #require(MCPServer.tool["description"]?.string)
        for format in ["MKV", "WebM", "AVI", "OGG", "FLAC"] { #expect(description.contains(format), "\(format)") }
        #expect(!description.contains("export") && !description.contains("not MKV"))
    }

    // MARK: - Connect to Claude

    private func temp() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-claude-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("claude_desktop_config.json")
    }

    private let binary = "/Applications/Aethera.app/Contents/MacOS/Aethera"

    @Test("Connect keeps every other server and setting, adds Aethera, and backs up the old file byte for byte first")
    func connectMerges() throws {
        let config = try temp()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        let original = Data(#"{"globalShortcut":"Alt+Space","mcpServers":{"files":{"command":"npx","args":["-y","fs","/Users/x"],"env":{"K":"v"}}}}"#.utf8)
        try original.write(to: config)
        let now = Date(timeIntervalSince1970: 1_766_220_000)
        #expect(try ClaudeConnect.connect(config: config, binary: binary, now: now) == .added)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        #expect(root["globalShortcut"] as? String == "Alt+Space")
        let servers = try #require(root["mcpServers"] as? [String: Any])
        let files = try #require(servers["files"] as? [String: Any])
        #expect(files["args"] as? [String] == ["-y", "fs", "/Users/x"] && (files["env"] as? [String: String]) == ["K": "v"])
        let mine = try #require(servers["aethera"] as? [String: Any])
        #expect(mine["command"] as? String == binary && mine["args"] as? [String] == ["--mcp"])
        #expect(try Data(contentsOf: ClaudeConnect.backupURL(config, now)) == original)
    }

    @Test("Already connected: nothing is written and no backup made; a moved Aethera is updated in place")
    func connectAgain() throws {
        let config = try temp()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        #expect(try ClaudeConnect.connect(config: config, binary: binary) == .added)  // no file yet → created
        let first = try Data(contentsOf: config)
        #expect(try ClaudeConnect.connect(config: config, binary: binary) == .alreadyThere)
        #expect(try Data(contentsOf: config) == first)
        #expect(try FileManager.default.contentsOfDirectory(atPath: config.deletingLastPathComponent().path).count == 1)
        #expect(try ClaudeConnect.connect(config: config, binary: "/Applications/Other.app/Contents/MacOS/Aethera") == .updated)
        #expect(ClaudeConnect.isConnected(config: config))
    }

    @Test("A settings file that isn't valid JSON is left exactly as it is; a copy outside /Applications can't connect")
    func refuses() throws {
        let config = try temp()
        defer { try? FileManager.default.removeItem(at: config.deletingLastPathComponent()) }
        let broken = Data(#"{"mcpServers": {"files": }"#.utf8)
        try broken.write(to: config)
        #expect(throws: ClaudeConnect.Failure.invalidConfig) { try ClaudeConnect.connect(config: config, binary: binary) }
        #expect(try Data(contentsOf: config) == broken)
        #expect(try FileManager.default.contentsOfDirectory(atPath: config.deletingLastPathComponent().path).count == 1)
        #expect(throws: ClaudeConnect.Failure.notInApplications) { try ClaudeConnect.connect(config: config, binary: nil) }
        #expect(ClaudeConnect.claudeCodeCommand(binary) == #"claude mcp add aethera -s user -- "\#(binary)" --mcp"#)
    }
}
