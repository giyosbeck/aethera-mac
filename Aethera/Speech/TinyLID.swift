import Foundation

extension ModelPaths {
    /// tinylid's model, tinylid.bin: inside the app since 2026-12-14 (GPL-3.0), else where scripts/build-tinylid.sh
    /// installs it (tests, older builds).
    static var tinylid: URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("tinylid", isDirectory: true),
           TinyLID.isInstalled(at: bundled) {
            return bundled
        }
        return root.appendingPathComponent("tinylid", isDirectory: true)
    }
}

/// Telegram's spoken language identification (github.com/dkaraush/tinylid @ 5fea3f0; GPL-3.0, published by the
/// author on 2026-12-07 — THIRD_PARTY_NOTICES.md). Owner 2026-12-04: "use Telegram's language detection
/// ourselves, so we don't use Parakeet or anything" — it hears whether speech is Uzbek, Russian or English, and that
/// language's tinyasr model writes it, as Telegram does with voice messages.
///
/// Fast mode only (the real audio, not padded to 30 s like training): on the owner's M1 Pro one core takes ~12 ms for
/// 0.5 s, ~40 ms for 2 s, ~90 ms for 6.5 s, where the 30 s exact pass costs 0.5–1.2 s at any length; the picks
/// came out the same on the test clips (2026-12-04). The model (4.4 MB) loads on first use and stays; it is immutable,
/// calls run one at a time on its own queue, never on an actor's executor.
final class TinyLID: @unchecked Sendable {
    /// The languages Aethera hears, by tinylid's codes.
    enum Language: String, CaseIterable, Sendable {
        case uzbek = "uz"
        case russian = "ru"
        case english = "en"
    }

    struct Guess: Sendable, Equatable {
        /// Each language's probability after `tinylid_restrict` to the asked languages. Restrict keeps an "other" share
        /// too, so they need not sum to 1.
        let shares: [Language: Float]
        let seconds: TimeInterval

        /// The likeliest of the asked languages (a tie goes to the first in `Language`'s order; none asked: Russian).
        var language: Language {
            Language.allCases.filter { shares[$0] != nil }.max { (shares[$0] ?? 0) < (shares[$1] ?? 0) } ?? .russian
        }

        /// How sure the pick is between the asked languages: the winner's part of their sum, 1/n…1 (0.5 for two
        /// that tie; 1/n when all are 0).
        var sureness: Float {
            let sum = shares.values.reduce(0, +)
            guard sum > 0 else { return 1 / Float(max(1, shares.count)) }
            return (shares[language] ?? 0) / sum
        }
    }

    enum Failure: Error, Equatable {
        case modelMissing
        case loadFailed
    }

    static let shared = TinyLID()

    nonisolated static func isInstalled(at folder: URL = ModelPaths.tinylid) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("tinylid.bin").path)
    }

    private let folder: URL
    private let queue = DispatchQueue(label: "uz.aethera.tinylid", qos: .userInitiated)
    /// Touched only on `queue`.
    private var model: OpaquePointer?

    init(folder: URL = ModelPaths.tinylid) {
        self.folder = folder
    }

    /// Loads the model now, so the first command doesn't (~10 ms).
    func warmUp() async throws {
        try await onQueue { _ = try self.load() }
    }

    /// Which of `among` the speech in `samples` (16 kHz) is in. Up to 30 s is heard as it is; a longer recording by up to
    /// 30 s of its loud parts in the first 90 s (`speech` — on short clips that choice did worse: Uzbek pieces 105/111
    /// against 110/111 as they are). A close call (sureness under `close`) on a recording longer than two minutes gets
    /// a second listen to the next 90 s, and the two are averaged (the CRM's Android recordings: Uzbek calls borrow
    /// Russian words).
    func guess(_ samples: [Float], among: [Language] = Language.allCases) async throws -> Guess {
        try await onQueue {
            let start = ContinuousClock.now
            let m = try self.load()
            let heard = samples.count > Self.whole ? Self.speech(samples) : samples
            var shares = Self.predict(m, heard, among)
            let second = Self.window
            let first = Guess(shares: shares, seconds: 0)
            if first.sureness < Self.close, samples.count > second + 30 * 16_000 {
                let more = Self.predict(m, Self.speech(samples, from: second), among)
                shares = shares.merging(more) { ($0 + $1) / 2 }
            }
            let d = start.duration(to: .now)
            return Guess(shares: shares,
                         seconds: Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18)
        }
    }

    // MARK: - On the queue

    private func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private func load() throws -> OpaquePointer {
        if let model { return model }
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("tinylid.bin")) else {
            throw Failure.modelMissing
        }
        let pointer = data.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard let pointer else { throw Failure.loadFailed }
        model = pointer
        Log.app.notice("tinylid loaded")
        return pointer
    }

    /// p(language) for each of `among`, after restricting tinylid's 58 languages to them (a close language outside the
    /// list, e.g. Ukrainian or Kazakh, gives its share to its nearest listed one; the rest goes to "other").
    private static func predict(_ m: OpaquePointer, _ audio: [Float], _ among: [Language]) -> [Language: Float] {
        let count = Int(tinylid_num_languages(m))
        guard count > 0, !audio.isEmpty else { return [:] }
        var probs = [Float](repeating: 0, count: count)
        let ok = audio.withUnsafeBufferPointer { a in
            probs.withUnsafeMutableBufferPointer { p in
                tinylid_predict(m, a.baseAddress, a.count, 16_000, 0, p.baseAddress) == 0
                    && tinylid_restrict(m, p.baseAddress, among.map(\.rawValue).joined(separator: ","), p.baseAddress) == 0
            }
        }
        guard ok else { return [:] }
        let codes = (0..<count).map { i in tinylid_language(m, UInt32(i)).map { String(cString: $0) } ?? "" }
        return Dictionary(uniqueKeysWithValues: among.map { l in (l, codes.firstIndex(of: l.rawValue).map { probs[$0] } ?? 0) })
    }

    // MARK: - Pure (tested)

    /// Below this sureness a long recording gets a second listen (as Aethera CRM's Android app decides).
    nonisolated static let close: Float = 0.7
    /// Telegram's voice-message rule listens to the first 90 s.
    nonisolated static let window = 90 * 16_000
    /// tinylid hears at most 30 s; up to that a clip goes in whole.
    nonisolated static let whole = 30 * 16_000

    /// Up to 30 s of speech from the 90 s that start at sample `from`: 20 ms frames louder than a quarter of the loud
    /// (90th percentile) level, so a silent start or a ringing tone doesn't decide the language. Under 1 s of such
    /// frames (a one-word command): the first 30 s from `from` as they are. Ported from Aethera CRM's call-stt
    /// (`Engine.speechForLanguage`).
    nonisolated static func speech(_ samples: [Float], from: Int = 0) -> [Float] {
        let frame = 320
        let start = min(max(0, from), samples.count)
        let end = min(samples.count, start + window)
        let frames = (end - start) / frame
        let rms: [Float] = (0..<frames).map { f in
            let s = start + f * frame
            let sum = samples[s..<(s + frame)].reduce(Float(0)) { $0 + $1 * $1 }
            return (sum / Float(frame)).squareRoot()
        }
        let sorted = rms.sorted()
        let loud = sorted.isEmpty ? 0 : sorted[(sorted.count * 9) / 10]
        let threshold = max(0.004, loud / 4)
        let want = whole
        var speech: [Float] = []
        speech.reserveCapacity(min(want, frames * frame))
        for f in 0..<frames where rms[f] >= threshold {
            guard speech.count + frame <= want else { break }
            let s = start + f * frame
            speech.append(contentsOf: samples[s..<(s + frame)])
        }
        if speech.count >= 16_000 { return speech }
        return Array(samples[start..<min(samples.count, start + want)])
    }
}
