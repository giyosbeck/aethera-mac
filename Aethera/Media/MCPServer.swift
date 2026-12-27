import Foundation

/// A JSON value that can cross tasks (MCP messages).
enum JSONValue: Sendable, Equatable, Codable {
    case null, bool(Bool), int(Int), double(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    nonisolated static func parse(_ line: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
    }

    nonisolated var line: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }
}

/// Claude's way to Aethera's speech recognition (owner 2026-12-20): `Aethera --mcp` is a local MCP server on
/// stdin/stdout (JSON-RPC 2.0, one message per line) with one tool, `transcribe_media` — the same `MediaTranscriber`
/// the notch shelf uses. It starts no app: no notch, no updater, no Keychain, no settings written (`AetheraMain`).
enum MCPServer {
    nonisolated static let toolName = "transcribe_media"
    /// Newest first; a client asking for one of these gets it back, any other gets the newest.
    nonisolated static let protocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    /// What one incoming message asks for.
    enum Action: Equatable, Sendable {
        /// Answer at once (initialize, tools/list, ping, errors).
        case reply(JSONValue)
        /// Run the tool, then answer request `id`.
        case call(id: JSONValue, arguments: JSONValue, progressToken: JSONValue?)
        /// The client gave up on request `id`.
        case cancel(id: JSONValue)
        /// A notification that needs nothing.
        case none
    }

    nonisolated static func action(for line: String, version: String) -> Action {
        guard let message = JSONValue.parse(line), case .object = message else {
            return .reply(error(id: .null, code: -32700, "Parse error"))
        }
        let id = message["id"]
        let params = message["params"] ?? .object([:])
        switch message["method"]?.string {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? ""
            return .reply(result(id: id, .object([
                "protocolVersion": .string(protocolVersions.contains(asked) ? asked : protocolVersions[0]),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("aethera"), "version": .string(version)]),
                "instructions": .string(instructions),
            ])))
        case "ping":
            return id == nil ? .none : .reply(result(id: id, .object([:])))
        case "tools/list":
            return .reply(result(id: id, .object(["tools": .array([tool])])))
        case "tools/call":
            guard let id else { return .none }
            guard params["name"]?.string == toolName else {
                return .reply(error(id: id, code: -32602, "Unknown tool: \(params["name"]?.string ?? "")"))
            }
            return .call(id: id, arguments: params["arguments"] ?? .object([:]), progressToken: params["_meta"]?["progressToken"])
        case "notifications/cancelled":
            return params["requestId"].map { .cancel(id: $0) } ?? .none
        default:
            // Other notifications (initialized, roots…) need nothing; an unknown request gets "method not found".
            guard let id else { return .none }
            return .reply(error(id: id, code: -32601, "Method not found"))
        }
    }

    nonisolated static func result(id: JSONValue?, _ result: JSONValue) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id ?? .null, "result": result])
    }

    nonisolated static func error(id: JSONValue, code: Int, _ message: String) -> JSONValue {
        .object(["jsonrpc": .string("2.0"), "id": id,
                 "error": .object(["code": .int(code), "message": .string(message)])])
    }

    nonisolated static let instructions = """
        Aethera turns video and audio files on this Mac into subtitles or text with on-device speech recognition \
        (Telegram's tinyasr: Uzbek, Russian, English). Nothing is uploaded.
        """

    nonisolated static let tool: JSONValue = .object([
        "name": .string(toolName),
        "title": .string("Transcribe a video or audio file"),
        "description": .string("""
            Make subtitles (.srt or .vtt) or a plain transcript (.txt) of a video or audio file on this Mac, with \
            Aethera's on-device speech recognition (Telegram's tinyasr — strong in Uzbek, also Russian and English; \
            nothing leaves the Mac). The file is written next to the media (an existing file is never replaced: a \
            numbered name is used) and its path and first lines are returned. Subtitles have at most two lines of 42 \
            characters, timed from the words themselves. Reads any video or audio format as it is — MP4, MOV, MKV, \
            WebM, AVI, WMV, FLV, MP3, M4A, WAV, OGG/Opus, FLAC, AMR, WMA… (macOS's decoder first, the ffmpeg inside \
            Aethera for the rest), so never convert a file first. Uzbek is written in Latin letters with oʻ and gʻ.
            """),
        "inputSchema": .object([
            "type": .string("object"),
            "properties": .object([
                "path": .object(["type": .string("string"),
                                 "description": .string("Absolute path of the video or audio file (~ allowed).")]),
                "language": .object(["type": .string("string"), "enum": .array(["uz", "ru", "en", "auto"].map(JSONValue.string)),
                                     "description": .string("Spoken language. Default: Aethera's language setting.")]),
                "format": .object(["type": .string("string"), "enum": .array(["srt", "vtt", "text"].map(JSONValue.string)),
                                   "description": .string("srt (default), vtt or text.")]),
            ]),
            "required": .array([.string("path")]),
        ]),
        "annotations": .object(["readOnlyHint": .bool(false), "destructiveHint": .bool(false),
                                "idempotentHint": .bool(false), "openWorldHint": .bool(false)]),
    ])

    /// The tool's arguments, checked. nil + a message when they can't be used.
    nonisolated static func request(_ arguments: JSONValue, defaults: UserDefaults = .standard)
        -> (url: URL, format: Subtitles.Format, language: MediaTranscriber.Language)? {
        guard let path = arguments["path"]?.string, !path.isEmpty else { return nil }
        let format = Subtitles.Format(rawValue: arguments["format"]?.string?.lowercased() ?? "srt")
        let named = arguments["language"]?.string
        guard let format else { return nil }
        let language = named.map { MediaTranscriber.Language.named($0) } ?? MediaTranscriber.Language.saved(defaults)
        guard let language else { return nil }
        return (URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL, format, language)
    }

    /// A path Claude's tool refuses (see `openable`).
    struct NotAllowed: Error {}

    /// Where Claude's tool may read and write beside: a prompt that steers Claude must not make Aethera hear, and leave a
    /// transcript next to, private files. Symlinks resolved, case ignored (macOS disks don't tell "Library" from
    /// "LIBRARY"); then no hidden folder or file (~/.ssh, .Trash, .timemachine…), no account's Library on any disk
    /// (…/Users/<name>/Library: Messages, Mail, Voice Memos…), no Time Machine backup and no system folder. Everything
    /// else — home folders, external drives, /tmp — is the user's media: an allowlist of home folders would shut out
    /// the external drives video editors work from. Returns the resolved file, which is what gets opened, so a symlink
    /// swapped after the check can't redirect it.
    nonisolated static func openable(_ url: URL, home: String = NSHomeDirectory()) -> URL? {
        let real = url.resolvingSymlinksInPath()
        let parts = real.pathComponents.map { $0.lowercased() }
        if parts.contains(where: { $0.hasPrefix(".") || $0 == "backups.backupdb" }) { return nil }
        if parts.indices.contains(where: { $0 >= 2 && parts[$0] == "library" && parts[$0 - 2] == "users" }) { return nil }
        let path = real.path.lowercased()
        // This account's own Library wherever its home is (a home outside /Users isn't caught by the rule above).
        let library = URL(fileURLWithPath: home).resolvingSymlinksInPath().appendingPathComponent("Library").path
        let closed = [library.lowercased(), "/system", "/library", "/applications", "/usr", "/bin", "/sbin", "/opt",
                      "/cores", "/private/etc", "/private/var", "/etc", "/var"]
        return closed.contains { path == $0 || path.hasPrefix($0 + "/") } ? nil : real
    }

    /// The tool's answer: the saved file and its first lines, or what went wrong (isError).
    nonisolated static func callResult(_ outcome: Result<MediaTranscriber.Output, Error>) -> JSONValue {
        switch outcome {
        case .success(let out):
            let summary = """
                Saved: \(out.file.path)
                Language: \(out.language) · \(Int(out.audioSeconds.rounded())) s of audio · \
                \(out.cues > 0 ? "\(out.cues) subtitles · " : "")\(out.words) words · done in \
                \(String(format: "%.1f", out.seconds)) s

                \(out.preview)
                """
            return .object(["content": .array([.object(["type": .string("text"), "text": .string(summary)])]),
                            "isError": .bool(false)])
        case .failure(let error):
            return .object(["content": .array([.object(["type": .string("text"), "text": .string(message(error))])]),
                            "isError": .bool(true)])
        }
    }

    nonisolated static func message(_ error: Error) -> String {
        switch error {
        case MediaTranscriber.Failure.notFound: "No file at that path."
        case MediaTranscriber.Failure.notMedia: "That is not a video or audio file."
        case MediaTranscriber.Failure.unreadable:
            "Couldn't read the sound of this file: it may be damaged or incomplete."
        case MediaTranscriber.Failure.noAudio: "The file has no sound track."
        case MediaTranscriber.Failure.tooLong:
            "The file's sound is longer than 4 hours: cut it into parts and transcribe them one by one."
        case MediaTranscriber.Failure.noSpeech: "No speech was heard in the file."
        case MediaTranscriber.Failure.modelMissing: "Aethera's speech models are missing — reinstall Aethera."
        case MediaTranscriber.Failure.cannotWrite:
            "Couldn't write the file next to the media or in ~/Documents/Aethera/Subtitles."
        case is NotAllowed:
            "Aethera only reads media in your own folders and drives — not hidden folders, ~/Library or system folders."
        case is CancellationError: "Cancelled."
        default: "Transcription failed: \(error.localizedDescription)"
        }
    }

    // MARK: - stdin/stdout

    /// Never returns: answers until the client closes stdin.
    static func runStdio() -> Never {
        // Only JSON-RPC may reach the real stdout: keep it for the replies and send anything else printed (an engine's
        // log line) to stderr.
        let out = dup(STDOUT_FILENO)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        let writer = LineWriter(fd: out)
        let jobs = Jobs()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        Task.detached {
            do {
                for try await line in FileHandle.standardInput.bytes.lines where !line.isEmpty {
                    switch action(for: line, version: version) {
                    case .reply(let message): writer.send(message)
                    case .none: break
                    case .cancel(let id): await jobs.cancel(id)
                    case .call(let id, let arguments, let token):
                        let task = Task.detached { await call(id: id, arguments: arguments, token: token, writer: writer) }
                        await jobs.add(id, task)
                    }
                }
            } catch {
                FileHandle.standardError.write(Data("aethera mcp: stdin \(error)\n".utf8))
            }
            exit(0)
        }
        dispatchMain()
    }

    private static func call(id: JSONValue, arguments: JSONValue, token: JSONValue?, writer: LineWriter) async {
        guard let (url, format, language) = request(arguments) else {
            writer.send(error(id: id, code: -32602, "Give path (string); format srt, vtt or text; language uz, ru, en or auto."))
            return
        }
        guard let url = openable(url) else {
            writer.send(result(id: id, callResult(.failure(NotAllowed()))))
            return
        }
        let step = Step(), flag = StopFlag()
        let outcome: Result<MediaTranscriber.Output, Error>
        do {
            // The engine checks `stop` on its own queue, outside this task: a cancelled task sets the flag it reads.
            let out = try await withTaskCancellationHandler {
                try await MediaTranscriber.run(url, format: format, language: language, progress: { _, done in
                    guard let token, step.passes(done) else { return }
                    writer.send(.object(["jsonrpc": .string("2.0"), "method": .string("notifications/progress"),
                                         "params": .object(["progressToken": token, "progress": .int(Int(done * 100)),
                                                            "total": .int(100)])]))
                }, stop: { flag.isSet })
            } onCancel: { flag.set() }
            WorksLog.add(out.file)  // the Studio's library shows what Claude had made too
            outcome = .success(out)
        } catch {
            outcome = .failure(error)
        }
        writer.send(result(id: id, callResult(outcome)))
    }

    /// Progress at most every 5 %.
    private final class Step: @unchecked Sendable {
        private let lock = NSLock()
        private var last = -1.0
        func passes(_ done: Double) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard done - last >= 0.05 || (done >= 1 && last < 1) else { return false }
            last = done
            return true
        }
    }

    private actor Jobs {
        private var running: [String: Task<Void, Never>] = [:]
        func add(_ id: JSONValue, _ task: Task<Void, Never>) { running[id.line] = task }
        func cancel(_ id: JSONValue) { running[id.line]?.cancel() }
    }

    /// One message per line, whole lines only, whatever task sends.
    private final class LineWriter: @unchecked Sendable {
        private let handle: FileHandle
        private let lock = NSLock()
        init(fd: Int32) { handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false) }
        func send(_ message: JSONValue) {
            lock.lock(); defer { lock.unlock() }
            handle.write(Data((message.line + "\n").utf8))
        }
    }
}
