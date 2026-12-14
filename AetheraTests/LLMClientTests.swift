import Foundation
import Testing
@testable import Aethera

/// A stand-in for the provider: each request takes the next scripted reply (status, SSE pieces, then end or stall).
final class StubLLMServer: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var pieces: [String] = []
        var body = ""
        /// Never finishes after the pieces: the client's own timeout has to end it.
        var stall = false
        /// Answers with a redirect to this address.
        var location: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var script: [Reply] = []
    nonisolated(unsafe) private static var count = 0

    static func reset(_ replies: [Reply]) { lock.withLock { script = replies; count = 0 } }
    static var requests: Int { lock.withLock { count } }

    static func text(_ t: String) -> String {
        let escaped = t.replacingOccurrences(of: "\"", with: "\\\"")
        return "data: {\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"\(escaped)\"}}\n\n"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let reply = Self.lock.withLock { () -> Reply in
            Self.count += 1
            return Self.script.isEmpty ? Reply(status: 500) : Self.script.removeFirst()
        }
        if let location = reply.location {
            let moved = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                        headerFields: ["Location": location])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: location)!), redirectResponse: moved)
            client?.urlProtocol(self, didReceive: moved, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["content-type": reply.status == 200 ? "text/event-stream" : "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: Data(reply.body.utf8)) }
        for piece in reply.pieces { client?.urlProtocol(self, didLoad: Data(piece.utf8)) }
        if !reply.stall { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {}
}

/// The client's own decisions — which errors climb the request-shape ladder, what is retried, what a cut-off stream
/// returns — against a scripted server (owner 2026-12-14: every reply now comes from an API).
@Suite("AI client", .serialized)
struct LLMClientTests {
    let config = LLMConfig(provider: .anthropic, model: "stub-model", base: URL(string: "https://stub.invalid/v1")!, key: "k")

    /// A client with its own defaults suite (named, so the test can read what it remembered).
    private func client() -> (LLMClient, String) {
        let suite = "llm-client-\(UUID().uuidString)"
        return (LLMClient(defaults: UserDefaults(suiteName: suite)!, protocols: [StubLLMServer.self]), suite)
    }

    @Test("A 400 that names a field tries the next shape, and the shape that worked is remembered")
    func ladder() async throws {
        let (c, suite) = client()
        StubLLMServer.reset([
            .init(status: 400, body: #"{"type":"error","error":{"type":"invalid_request_error","message":"thinking.type: disabled is not supported for this model"}}"#),
            .init(pieces: [StubLLMServer.text("Hello.")]),
        ])
        let text = try await c.complete(system: "s", user: "u", maxTokens: 50, config: config)
        #expect(text == "Hello." && StubLLMServer.requests == 2)
        #expect(UserDefaults(suiteName: suite)!.integer(forKey: "llm.shape.anthropic.stub-model") == 1)
    }

    @Test("A 400 that isn't about the request's shape is final: one request, not four")
    func finalRejection() async {
        let (c, _) = client()
        StubLLMServer.reset([.init(status: 400, body: #"{"type":"error","error":{"type":"invalid_request_error","message":"prompt is too long: 1200000 tokens > 1000000 maximum"}}"#)])
        await #expect(throws: LLMError.self) { try await c.complete(system: "s", user: "u", maxTokens: 50, config: config) }
        #expect(StubLLMServer.requests == 1)
    }

    @Test("Overloaded once: one retry after a short pause, then the reply")
    func retry() async throws {
        let (c, _) = client()
        StubLLMServer.reset([.init(status: 529), .init(pieces: [StubLLMServer.text("Fine.")])])
        #expect(try await c.complete(system: "s", user: "u", maxTokens: 50, config: config) == "Fine.")
        #expect(StubLLMServer.requests == 2)
    }

    @Test("A stream cut off after its first sentence was spoken returns that text — no retry, no error line")
    func partialAfterSpeaking() async throws {
        let (c, _) = client()
        StubLLMServer.reset([.init(pieces: [StubLLMServer.text("Paris is the capital.")], stall: true)])
        let text = try await c.complete(system: "s", user: "u", maxTokens: 50, timeout: .milliseconds(600),
                                        config: config, stop: { _ in false }, keepPartial: true)
        #expect(text == "Paris is the capital." && StubLLMServer.requests == 1)
    }

    @Test("A route cut off mid-JSON is an error, not a silent 'answer' — only the speaking caller keeps partial text")
    func halfRouteThrows() async {
        let (c, _) = client()
        StubLLMServer.reset([.init(pieces: [StubLLMServer.text("{\"t\":\"timer_")], stall: true)])
        await #expect(throws: LLMError.timeout) {
            try await c.complete(system: "s", user: "u", maxTokens: 50, timeout: .milliseconds(600), config: config,
                                 stop: { LLMWire.jsonObject(in: $0) != nil })
        }
    }

    @Test("Without a streaming caller a stalled reply is a timeout, not half a digest")
    func timeoutWithoutStop() async {
        let (c, _) = client()
        StubLLMServer.reset([.init(pieces: [StubLLMServer.text("{\"facts\": [")], stall: true)])
        await #expect(throws: LLMError.timeout) {
            try await c.complete(system: "s", user: "u", maxTokens: 50, timeout: .milliseconds(600), config: config)
        }
    }

    @Test("A redirect is refused: the key must never follow it to another host")
    func noRedirect() async {
        let (c, _) = client()
        StubLLMServer.reset([.init(status: 307, location: "https://elsewhere.invalid/v1/messages"),
                             .init(pieces: [StubLLMServer.text("followed")])])
        await #expect(throws: (any Error).self) { try await c.complete(system: "s", user: "u", maxTokens: 50, config: config) }
        #expect(StubLLMServer.requests == 1)
    }

    @Test("stop ends the stream as soon as it has what it needs")
    func stopEarly() async throws {
        let (c, _) = client()
        StubLLMServer.reset([.init(pieces: [StubLLMServer.text("{\"t\":\"timer_set\",\"a\":[\"5 min\"]}"),
                                            StubLLMServer.text(" and more words")], stall: true)])
        let text = try await c.complete(system: "s", user: "u", maxTokens: 50, timeout: .seconds(5), config: config,
                                        stop: { LLMWire.jsonObject(in: $0) != nil })
        #expect(text == "{\"t\":\"timer_set\",\"a\":[\"5 min\"]}")
    }
}
