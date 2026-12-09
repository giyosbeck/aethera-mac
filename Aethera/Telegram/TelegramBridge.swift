import Foundation
import Network
import Security

/// Claude Code's door to the owner's Telegram (owner 2026-12-09: "aethera macnikini ishlata olmaysanmi? mcp qilib
/// so'rab ishlatsang — mendagi tg ulangan allaqachon"). TDLib allows one process per session, so the app that already
/// holds it answers: a tiny HTTP server on 127.0.0.1 only, which scripts/mcp/aethera-telegram.mjs (a stdio MCP server
/// registered in Claude Code) calls.
///
/// Off unless `telegram.bridge.enabled` is set (the repo and releases are public). A fresh random token every launch,
/// written with the port to `telegram-bridge.json` (mode 0600) in Application Support and removed at Quit — nothing
/// secret is built into the app. Message texts pass through to Claude on purpose (the owner asked for it); nothing is
/// logged but the route and the status code. Sends never ask here: Claude asks the owner before every send.
enum TelegramBridge {
    nonisolated static let enabledKey = "telegram.bridge.enabled"
    /// A request body bigger than this is refused (every request is a small JSON object).
    nonisolated static let maxBody = 1 << 20
    nonisolated static let maxHeader = 16 * 1024

    nonisolated static var infoFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/telegram-bridge.json")
    }

    struct Request: Equatable, Sendable {
        let method: String
        let path: String
        /// Header names lowercased.
        let headers: [String: String]
        let body: Data
    }

    enum Parsed: Equatable, Sendable {
        /// More bytes are needed (headers or body not complete yet).
        case incomplete
        case bad
        case done(Request)
    }

    /// An HTTP/1.1 request from the bytes read so far. Bodies are read to Content-Length (no chunked encoding: the
    /// MCP script never sends it).
    nonisolated static func parse(_ data: Data) -> Parsed {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: separator) else { return data.count > maxHeader ? .bad : .incomplete }
        guard end.lowerBound <= maxHeader else { return .bad }
        let head = String(decoding: data[data.startIndex..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .bad }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .bad }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if headers["transfer-encoding"] != nil { return .bad }
        let length = headers["content-length"].map { Int($0) } ?? 0
        guard let length, length >= 0, length <= maxBody else { return .bad }
        let bodyStart = end.upperBound
        guard data.distance(from: bodyStart, to: data.endIndex) >= length else { return .incomplete }
        let body = data[bodyStart..<data.index(bodyStart, offsetBy: length)]
        return .done(Request(method: String(start[0]), path: String(start[1]), headers: headers, body: Data(body)))
    }

    /// `Authorization: Bearer <token>`, compared in constant time.
    nonisolated static func authorized(_ request: Request, token: String) -> Bool {
        guard !token.isEmpty, let value = request.headers["authorization"], value.hasPrefix("Bearer ") else { return false }
        let given = Array(value.dropFirst("Bearer ".count).utf8)
        let expected = Array(token.utf8)
        guard given.count == expected.count else { return false }
        return zip(given, expected).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    nonisolated static func response(status: Int, body: Data) -> Data {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed",
                      413: "Payload Too Large", 500: "Internal Server Error", 503: "Service Unavailable"][status] ?? "Error"
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\n"
            + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }

    nonisolated static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return "" }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Written owner-only from the first byte (open with 0600, then rename over the old file).
    nonisolated static func writeInfo(port: UInt16, token: String, to url: URL) throws {
        let info: [String: Any] = ["port": Int(port), "token": token, "pid": Int(ProcessInfo.processInfo.processIdentifier)]
        let data = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.path + ".tmp"
        unlink(temp)
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        close(fd)
        guard written == data.count, rename(temp, url.path) == 0 else {
            unlink(temp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    // MARK: - Running

    @MainActor private static var server: Server?

    /// At launch: starts only when the owner turned the bridge on (`defaults write uz.aethera.mac
    /// telegram.bridge.enabled -bool YES`, then restart Aethera).
    @MainActor static func startIfEnabled() {
        guard UserDefaults.standard.bool(forKey: enabledKey), server == nil else { return }
        let token = newToken()
        guard !token.isEmpty else { Log.app.error("telegram bridge: no random token"); return }
        let s = Server(token: token)
        server = s
        s.start { port in
            do {
                try writeInfo(port: port, token: token, to: infoFile)
                Log.app.notice("telegram bridge listening on 127.0.0.1:\(port)")
            } catch {
                Log.app.error("telegram bridge: couldn't write its info file")
            }
        }
    }

    /// At Quit: the port and token stop being valid, so the file goes too.
    @MainActor static func stop() {
        server?.cancel()
        server = nil
        try? FileManager.default.removeItem(at: infoFile)
    }

    /// One request per connection; the answer comes from `TelegramBridge.handle` on the main actor.
    final class Server: @unchecked Sendable {
        private let token: String
        private var listener: NWListener?
        private let queue = DispatchQueue(label: "uz.aethera.telegram-bridge")

        init(token: String) { self.token = token }

        func start(ready: @escaping @Sendable (UInt16) -> Void) {
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
            guard let l = try? NWListener(using: params) else { Log.app.error("telegram bridge: no listener"); return }
            listener = l
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: if let p = l.port?.rawValue { ready(p) }
                case .failed: Log.app.error("telegram bridge listener failed")
                default: break
                }
            }
            l.start(queue: queue)
        }

        func cancel() { listener?.cancel() }

        /// Set on the server's queue once a whole request is in: from then on the answer may take minutes (a long
        /// history, a big download, a transcription) and must not be cut by the read timeout.
        private final class Received: @unchecked Sendable { var done = false }

        private func accept(_ c: NWConnection) {
            c.start(queue: queue)
            let received = Received()
            // A client that never finishes sending its request is dropped.
            queue.asyncAfter(deadline: .now() + 30) { if !received.done { c.cancel() } }
            read(c, Data(), received)
        }

        private func read(_ c: NWConnection, _ sofar: Data, _ received: Received) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
                guard let self else { c.cancel(); return }
                let all = sofar + (data ?? Data())
                switch TelegramBridge.parse(all) {
                case .incomplete:
                    if complete || error != nil { c.cancel() } else { self.read(c, all, received) }
                case .bad:
                    self.reply(c, 400, ["error": "bad request"])
                case .done(let request):
                    received.done = true
                    guard TelegramBridge.authorized(request, token: self.token) else {
                        self.reply(c, 401, ["error": "unauthorized"])
                        return
                    }
                    guard request.method == "POST" else { self.reply(c, 405, ["error": "POST only"]); return }
                    Task { @MainActor in
                        let (status, body) = await TelegramBridge.handle(path: request.path, body: request.body)
                        Log.app.notice("telegram bridge \(request.path, privacy: .public) → \(status)")
                        c.send(content: TelegramBridge.response(status: status, body: body),
                               completion: .contentProcessed { _ in c.cancel() })
                    }
                }
            }
        }

        private func reply(_ c: NWConnection, _ status: Int, _ json: [String: String]) {
            let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
            c.send(content: TelegramBridge.response(status: status, body: body), completion: .contentProcessed { _ in c.cancel() })
        }
    }
}
