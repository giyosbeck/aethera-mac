import Foundation

/// Talks to the AI the user connected (see `LLMConfig`). Every reply is streamed, so a caller can speak the first
/// sentence while the rest arrives, or stop the stream once it has what it needs (a full JSON object, two sentences).
actor LLMClient {
    static let shared = LLMClient()

    private let session: URLSession
    private let defaults: UserDefaults

    /// `protocols`: tests put a stub server in front of the network.
    init(defaults: UserDefaults = .standard, protocols: [AnyClass] = []) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.httpMaximumConnectionsPerHost = 4
        c.protocolClasses = protocols + (c.protocolClasses ?? [])
        session = URLSession(configuration: c, delegate: NoRedirects(), delegateQueue: nil)
        self.defaults = defaults
    }

    /// One reply. `stop` sees the text so far after every piece; true ends the stream there. `timeout` covers the
    /// whole reply. Throws `LLMError` (or CancellationError when the caller is cancelled — the user spoke again).
    func complete(system: String, user: String, maxTokens: Int, timeout: Duration = .seconds(30),
                  config: LLMConfig? = nil, stop: (@Sendable (String) -> Bool)? = nil,
                  keepPartial: Bool = false) async throws -> String {
        guard let config = config ?? LLMConfig.current(defaults: defaults) else { throw LLMError.notConnected }
        let remembered = shapeKey(config)
        let shapes = LLMWire.shapes(config.provider.wire)
        let first = min(max(0, defaults.object(forKey: remembered) as? Int ?? 0), shapes - 1)
        var last = LLMError.empty
        for shape in first..<shapes {
            let body = LLMWire.body(wire: config.provider.wire, model: config.model, system: system, user: user,
                                    maxTokens: maxTokens, shape: shape)
            do {
                let text = try await retryingOnce { try await self.stream(config, body: body, timeout: timeout, stop: stop,
                                                                                  keepPartial: keepPartial) }
                if shape != first { defaults.set(shape, forKey: remembered) }
                return text
            } catch let e as LLMError {
                // A 400 naming a field may mean this model doesn't take this shape: try the next one. Anything else
                // is final.
                guard LLMWire.shapeProblem(e) else { throw e }
                last = e
            }
        }
        throw last
    }

    /// The provider's chat models for this key (Settings' model picker; also proves the key works).
    func models(_ config: LLMConfig) async throws -> [String] {
        var req = LLMWire.request(config, path: "models")
        if config.provider.wire == .anthropic {
            req.url = req.url.flatMap { URL(string: $0.absoluteString + "?limit=100") }
        }
        let (data, response) = try await mapped { try await self.session.data(for: req) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw LLMWire.error(status: status, body: data) }
        return LLMWire.modelIDs(from: data)
    }

    /// Settings' Check button: a real one-word reply from the chosen model, and how long it took.
    func check(_ config: LLMConfig) async throws -> Duration {
        let t0 = ContinuousClock.now
        let text = try await complete(system: "Reply with the single word OK.", user: "ping", maxTokens: 16,
                                      timeout: .seconds(30), config: config)
        guard !text.isEmpty else { throw LLMError.empty }
        return t0.duration(to: .now)
    }

    /// Opens the TLS connection ahead of a turn (notch hover, Talk), so the reply doesn't pay the handshake (~0.3 s).
    func warm() async {
        guard let config = LLMConfig.current(defaults: defaults) else { return }
        var req = LLMWire.request(config, path: "models")
        req.timeoutInterval = 5
        _ = try? await session.data(for: req)
    }

    private func stream(_ config: LLMConfig, body: [String: Any], timeout: Duration,
                        stop: (@Sendable (String) -> Bool)?, keepPartial: Bool) async throws -> String {
        var req = LLMWire.request(config, path: LLMWire.chatPath(config.provider.wire))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let wire = config.provider.wire
        let session = self.session
        let timedOut = Flag()
        let partial = Partial()
        let work = Task { () throws -> String in
            let (bytes, response) = try await session.bytes(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                var raw = Data()
                for try await b in bytes { raw.append(b); if raw.count > 16_384 { break } }
                throw LLMWire.error(status: status, body: raw)
            }
            var text = "", refused = false, counted = false
            defer { LLMUsage.shared.ended(text: text, counted: counted) }
            for try await line in bytes.lines {
                if LLMUsage.shared.note(line) { counted = true }
                switch LLMWire.event(fromSSELine: line, wire: wire) {
                case .text(let piece):
                    text += piece
                    partial.set(text)
                    if let stop, !piece.isEmpty, stop(text) { bytes.task.cancel(); return text }
                case .refused: refused = true
                case .failed(let e): throw e
                case .ignore: continue
                }
            }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw refused ? LLMError.refused : .empty }
            return text
        }
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            timedOut.set()
            work.cancel()
        }
        defer { watchdog.cancel() }
        do {
            return try await withTaskCancellationHandler { try await mapped { try await work.value } }
                onCancel: { work.cancel() }
        } catch {
            // `keepPartial`: the caller may already have spoken the first sentence — a retry would start a different
            // reply and an error line would be cut against it, so what arrived is the reply (never when the user cut
            // in). Everyone else (a half JSON route, a half digest) gets the error.
            if keepPartial, !Task.isCancelled, !(error is CancellationError) || timedOut.isSet,
               !partial.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                LLMUsage.shared.failed()
                return partial.value
            }
            if timedOut.isSet || (error as? LLMError)?.transient == true { LLMUsage.shared.failed() }
            if timedOut.isSet { throw LLMError.timeout }
            throw error
        }
    }

    /// One more try after a short pause when the provider is overloaded or hiccuped.
    private func retryingOnce(_ run: () async throws -> String) async throws -> String {
        do { return try await run() } catch let e as LLMError where e.transient {
            try await Task.sleep(for: .milliseconds(600))
            return try await run()
        }
    }

    /// Network failures in the user's words; cancellation passes through untouched.
    private func mapped<T>(_ run: () async throws -> T) async throws -> T {
        do { return try await run() } catch let e as URLError {
            switch e.code {
            case .timedOut: throw LLMError.timeout
            case .cancelled: throw CancellationError()
            default: throw LLMError.offline
            }
        }
    }

    private func shapeKey(_ c: LLMConfig) -> String { "llm.shape.\(c.provider.rawValue).\(c.model)" }

    /// The AI APIs never redirect; following one could carry the key (x-api-key / Authorization) to another host.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    private final class Partial: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        func set(_ t: String) { lock.withLock { text = t } }
        var value: String { lock.withLock { text } }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }
}
