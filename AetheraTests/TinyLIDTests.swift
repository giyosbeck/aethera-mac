import Foundation
import Testing
@testable import Aethera

// Owner 2026-12-04: "use Telegram's language detection ourselves" — tinylid hears whether a press is Uzbek, Russian or
// English before the words are written (Mixed mode), as Telegram does with voice messages.
@Suite("tinylid")
struct TinyLIDTests {
    private func tone(_ seconds: Double, _ level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { level * sin(Float($0) * 0.2) }
    }

    @Test("The pick is the likeliest asked language; a tie goes to the first (Uzbek), nothing asked to Russian")
    func likeliest() {
        #expect(TinyLID.Guess(shares: [.uzbek: 0.2, .russian: 0.5, .english: 0.3], seconds: 0).language == .russian)
        #expect(TinyLID.Guess(shares: [.uzbek: 0.4, .english: 0.4], seconds: 0).language == .uzbek)
        #expect(TinyLID.Guess(shares: [.english: 0.1], seconds: 0).language == .english)
        #expect(TinyLID.Guess(shares: [:], seconds: 0).language == .russian)
    }

    @Test("Sureness is the winner's part among the asked languages — restrict's 'other' share doesn't count")
    func sureness() {
        let clear = TinyLID.Guess(shares: [.uzbek: 0.6, .russian: 0.15, .english: 0.05], seconds: 0)  // 0.2 went to other
        #expect(abs(clear.sureness - 0.75) < 0.0001)
        #expect(TinyLID.Guess(shares: [.uzbek: 0.3, .russian: 0.3], seconds: 0).sureness == 0.5)
        #expect(abs(TinyLID.Guess(shares: [.uzbek: 0, .russian: 0, .english: 0], seconds: 0).sureness - 1.0 / 3) < 0.0001)
        #expect(clear.sureness >= TinyLID.close)  // a clear pick needs no second listen
    }

    @Test("A long recording is heard by its loud frames: a silent start or a quiet hum doesn't decide the language")
    func loudFramesOnly() {
        let recording = [Float](repeating: 0, count: 10 * 16_000) + tone(20, 0.1) + tone(40, 0.001)
        let heard = TinyLID.speech(recording)
        #expect(heard.count == 20 * 16_000)  // the 20 s of speech, not the silence or the hum below 0.004
        #expect(heard.allSatisfy { abs($0) <= 0.1 })
        #expect(heard.contains { abs($0) > 0.05 })
    }

    @Test("At most 30 s are taken, and only from the 90 s window that starts at `from`")
    func window() {
        let loud = tone(100, 0.1)
        #expect(TinyLID.speech(loud).count == TinyLID.whole)
        let late = [Float](repeating: 0, count: 95 * 16_000) + tone(10, 0.1)
        #expect(TinyLID.speech(late, from: TinyLID.window).count == 10 * 16_000)
        #expect(TinyLID.speech([], from: 0).isEmpty)
        #expect(TinyLID.speech(loud, from: loud.count + 5).isEmpty)  // past the end: nothing, not a crash
    }

    @Test("Under a second of loud frames (a one-word command): the audio as it is, not a few frames of it")
    func shortSpeechStaysWhole() {
        let word = [Float](repeating: 0, count: 2 * 16_000) + tone(0.5, 0.1) + [Float](repeating: 0, count: 40 * 16_000)
        let heard = TinyLID.speech(word)
        #expect(heard.count == TinyLID.whole)
        #expect(Array(heard.prefix(100)) == Array(word.prefix(100)))
    }

    @Test("Installed only with tinylid.bin; a missing model is an error (Mixed then decides by the words), not a guess")
    func missingModel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinylid-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!TinyLID.isInstalled(at: dir))
        await #expect(throws: TinyLID.Failure.modelMissing) { _ = try await TinyLID(folder: dir).guess([0, 0, 0]) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0, 1, 2]).write(to: dir.appendingPathComponent("tinylid.bin"))
        #expect(TinyLID.isInstalled(at: dir))
        await #expect(throws: TinyLID.Failure.loadFailed) { _ = try await TinyLID(folder: dir).guess([0, 0, 0]) }
    }

    @Test("Real model, when on this Mac: every asked language gets a share, and nothing outside them",
          .enabled(if: TinyLID.isInstalled()))
    func realModelShares() async throws {
        let guess = try await TinyLID().guess(tone(1, 0.1), among: [.russian, .english])
        #expect(Set(guess.shares.keys) == [.russian, .english])
        #expect(guess.shares.values.allSatisfy { $0 >= 0 && $0 <= 1 })
        #expect(guess.language != .uzbek)
    }
}
