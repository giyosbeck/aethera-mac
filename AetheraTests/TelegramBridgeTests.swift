import Foundation
import Testing
@preconcurrency import TDLibKit
@testable import Aethera

/// The Claude bridge (owner 2026-12-09): Claude Code reads and, after the owner's yes, writes in his Telegram through
/// the running app. It holds his whole account, so these checks guard who gets in, that a history dump is complete
/// and bounded, and that a dump's file names can't escape their folder.
@Suite("Telegram bridge for Claude Code")
struct TelegramBridgeTests {
    private func request(_ text: String) -> Data { Data(text.utf8) }

    @Test("A request is answered only once its headers and its whole body are in")
    func parsing() {
        let body = #"{"chatId":-1}"#
        let full = "POST /topics HTTP/1.1\r\nHost: x\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body
        // TCP may hand the request over in pieces: half a body must wait, not run with a cut-off JSON.
        #expect(TelegramBridge.parse(request(String(full.prefix(20)))) == .incomplete)
        #expect(TelegramBridge.parse(request(String(full.dropLast(3)))) == .incomplete)
        guard case .done(let r) = TelegramBridge.parse(request(full)) else {
            Issue.record("complete request not parsed")
            return
        }
        #expect(r.method == "POST" && r.path == "/topics" && r.headers["host"] == "x")
        #expect(String(decoding: r.body, as: UTF8.self) == body)
    }

    @Test("Oversized, chunked and malformed requests are refused instead of buffered forever")
    func refusals() {
        let huge = TelegramBridge.maxBody + 1
        #expect(TelegramBridge.parse(request("POST / HTTP/1.1\r\nContent-Length: \(huge)\r\n\r\n")) == .bad)
        #expect(TelegramBridge.parse(request("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")) == .bad)
        #expect(TelegramBridge.parse(request("POST / HTTP/1.1\r\nno colon here\r\n\r\n")) == .bad)
        #expect(TelegramBridge.parse(request("GARBAGE\r\n\r\n")) == .bad)
        #expect(TelegramBridge.parse(Data(repeating: 65, count: TelegramBridge.maxHeader + 1)) == .bad)
    }

    @Test("Only the exact bearer token gets in — not a wrong one, a prefix of it, or none")
    func auth() {
        func with(_ header: String?) -> TelegramBridge.Request {
            .init(method: "POST", path: "/status", headers: header.map { ["authorization": $0] } ?? [:], body: Data())
        }
        let token = "a1b2c3d4"
        #expect(TelegramBridge.authorized(with("Bearer a1b2c3d4"), token: token))
        #expect(!TelegramBridge.authorized(with("Bearer a1b2c3d5"), token: token))
        #expect(!TelegramBridge.authorized(with("Bearer a1b2"), token: token))
        #expect(!TelegramBridge.authorized(with("a1b2c3d4"), token: token))
        #expect(!TelegramBridge.authorized(with(nil), token: token))
        // A bridge that failed to make a token must not accept an empty one.
        #expect(!TelegramBridge.authorized(with("Bearer "), token: ""))
    }

    @Test("Every launch gets a different long token")
    func tokens() {
        let a = TelegramBridge.newToken(), b = TelegramBridge.newToken()
        #expect(a.count == 64 && b.count == 64 && a != b)
    }

    @Test("The port and token file is readable by the owner only, and a restart replaces it")
    func infoFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("telegram-bridge.json")
        try TelegramBridge.writeInfo(port: 4242, token: "first", to: url)
        try TelegramBridge.writeInfo(port: 5353, token: "second", to: url)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let info = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(info?["port"] as? Int == 5353 && info?["token"] as? String == "second")
    }

    @Test("A history walk stops at `since` and leaves older messages out")
    func sinceCut() {
        var walk = TelegramBridge.HistoryWalk(since: 1000, limit: 100)
        // Newest first, as TDLib pages come.
        let kept = walk.take([(id: 30, date: 1300), (id: 20, date: 1200), (id: 10, date: 900)])
        #expect(kept == [30, 20])
        #expect(walk.finished)  // no need to page further back once a page reached before `since`
    }

    @Test("A long history is paged to the end, without repeating the boundary message")
    func paging() {
        var walk = TelegramBridge.HistoryWalk(since: 0, limit: 1000)
        // TDLib's first answer is often one cached message; the next page starts at it and repeats it.
        #expect(walk.take([(id: 50, date: 5)]) == [50])
        #expect(!walk.finished && walk.from == 50)
        #expect(walk.take([(id: 50, date: 5), (id: 40, date: 4), (id: 30, date: 3)]) == [40, 30])
        #expect(walk.from == 30)
        // Only already-seen messages: the start of the chat was reached.
        #expect(walk.take([(id: 30, date: 3)]).isEmpty)
        #expect(walk.finished && walk.kept == 3)
    }

    @Test("The limit keeps the newest messages and ends the walk")
    func limit() {
        var walk = TelegramBridge.HistoryWalk(since: 0, limit: 2)
        #expect(walk.take([(id: 9, date: 9), (id: 8, date: 8), (id: 7, date: 7)]) == [9, 8])
        #expect(walk.finished)
    }

    @Test("Media file extensions come from the name, then the MIME type, and can never carry a path")
    func extensions() {
        #expect(TelegramBridge.ext(name: "Hisobot.PDF", mime: "application/pdf", fallback: ".bin") == ".pdf")
        #expect(TelegramBridge.ext(name: "", mime: "video/quicktime", fallback: ".mp4") == ".mov")
        #expect(TelegramBridge.ext(name: nil, mime: "audio/mpeg", fallback: ".mp3") == ".mp3")
        // A sender controls the file name: "../" or odd characters must not reach the dump's file name.
        #expect(TelegramBridge.ext(name: "x.sh/../../evil", mime: nil, fallback: ".bin") == ".bin")
        #expect(TelegramBridge.ext(name: "a.tar gz", mime: "weird/x y", fallback: ".bin") == ".bin")
        #expect(TelegramBridge.ext(name: "noext", mime: nil, fallback: ".ogg") == ".ogg")
    }

    @Test("Message kinds are reported by TDLib's own names, like the HQ's tg.mjs dumps")
    func typeNames() {
        #expect(TelegramBridge.typeName(.messageUnsupported) == "messageUnsupported")
        #expect(TelegramBridge.typeName(.messageChatDeleteMember(.init(userId: 1))) == "messageChatDeleteMember")
    }

    @Test("Only an existing file by absolute path can be sent — never a folder or a relative path")
    func sendableFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: file)
        #expect(try TelegramBridge.sendableFile(file.path) == file)
        #expect(throws: TelegramBridge.Failure.self) { try TelegramBridge.sendableFile(dir.path) }
        #expect(throws: TelegramBridge.Failure.self) { try TelegramBridge.sendableFile("a.txt") }
        #expect(throws: TelegramBridge.Failure.self) { try TelegramBridge.sendableFile(dir.appendingPathComponent("no").path) }
    }

    @Test("A picture goes as a photo with its caption unless a document is asked for")
    func fileContent() {
        let photo = TelegramService.fileContent(URL(fileURLWithPath: "/tmp/a.jpg"), caption: "Salom", asDocument: false)
        guard case .inputMessagePhoto(let p) = photo else { Issue.record("not a photo"); return }
        #expect(p.caption?.text == "Salom")
        let doc = TelegramService.fileContent(URL(fileURLWithPath: "/tmp/a.jpg"), caption: "", asDocument: true)
        guard case .inputMessageDocument(let d) = doc else { Issue.record("not a document"); return }
        #expect(d.caption == nil)  // an empty caption is no caption
    }

    @Test("The answer's Content-Length matches its body, so the MCP script reads it whole")
    func responses() {
        let body = Data(#"{"ok":"✓"}"#.utf8)
        let text = String(decoding: TelegramBridge.response(status: 200, body: body), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Length: \(body.count)\r\n"))
        #expect(text.hasSuffix(#"{"ok":"✓"}"#))
    }

    @Test("The real listener answers on 127.0.0.1 and turns away a caller without the token")
    func listener() async throws {
        // Only requests that never reach Telegram: a wrong token (401) and a non-POST with the right one (405).
        let server = TelegramBridge.Server(token: "right")
        defer { server.cancel() }
        let port = await withCheckedContinuation { (c: CheckedContinuation<UInt16, Never>) in
            let once = OnceFlag()
            server.start { p in if once.first() { c.resume(returning: p) } }
        }
        func status(_ method: String, _ token: String) async throws -> Int {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/status")!)
            r.httpMethod = method
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            if method == "POST" { r.httpBody = Data("{}".utf8) }
            let (_, response) = try await URLSession.shared.data(for: r)
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        #expect(try await status("POST", "wrong") == 401)
        #expect(try await status("GET", "right") == 405)
    }

    @Test("A send waits for Telegram's confirmation, even one that arrived before the wait began")
    @MainActor
    func sendWatch() async {
        let watch = SendWatch()
        watch.finish(old: 1, .sent(1001))  // confirmed before anyone waited
        #expect(await watch.wait(old: 1, timeout: .seconds(1)) == .sent(1001))
        Task { @MainActor in watch.finish(old: 2, .failed("CHAT_WRITE_FORBIDDEN")) }
        #expect(await watch.wait(old: 2, timeout: .seconds(5)) == .failed("CHAT_WRITE_FORBIDDEN"))
        // Never confirmed: the bridge says so instead of hanging.
        #expect(await watch.wait(old: 3, timeout: .milliseconds(50)) == nil)
    }
}
