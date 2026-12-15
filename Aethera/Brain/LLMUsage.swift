import Foundation

/// Tokens the connected AI has charged for since launch, read from its own stream (Anthropic's format). Self-tests print
/// them, so a test run's cost is known. Most streams are closed as soon as the needed words are there, before the final
/// count arrives: then the output is an estimate from the text received (2.5 letters a token, Uzbek's measure).
final class LLMUsage: @unchecked Sendable {
    static let shared = LLMUsage()
    private let lock = NSLock()
    private var counts = ["requests": 0, "failed": 0, "input": 0, "cache_write": 0, "cache_read": 0, "output": 0]
    private var caching = false

    /// Self-tests only: the same instructions sent hundreds of times in a row are cached and cost a twentieth. In
    /// everyday use it saves ~$0.001 a turn in a longer talk, costs a quarter more in a short one, and is no faster.
    var caches: Bool {
        get { lock.withLock { caching } }
        set { lock.withLock { caching = newValue } }
    }

    /// A request the network or the provider lost: a test asks that case again instead of judging it.
    func failed() { lock.withLock { counts["failed", default: 0] += 1 } }

    /// A stream ended; `counted` = its own output count arrived.
    func ended(text: String, counted: Bool) {
        guard !counted else { return }
        lock.withLock { counts["output", default: 0] += text.count * 2 / 5 }
    }

    /// True when the line carried the final output count.
    @discardableResult
    func note(_ line: String) -> Bool {
        guard line.contains("\"usage\""), line.hasPrefix("data:"),
              let json = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { return false }
        let start = (json["message"] as? [String: Any])?["usage"] as? [String: Any]
        let end = json["type"] as? String == "message_delta" ? json["usage"] as? [String: Any] : nil
        lock.withLock {
            if let start {
                counts["requests", default: 0] += 1
                counts["input", default: 0] += start["input_tokens"] as? Int ?? 0
                counts["cache_write", default: 0] += start["cache_creation_input_tokens"] as? Int ?? 0
                counts["cache_read", default: 0] += start["cache_read_input_tokens"] as? Int ?? 0
            }
            counts["output", default: 0] += end?["output_tokens"] as? Int ?? 0
        }
        return end != nil
    }

    var totals: [String: Int] { lock.withLock { counts } }
}
