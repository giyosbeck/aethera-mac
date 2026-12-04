import Foundation
import Testing
@testable import Aethera

/// Voice match for the name (owner 2026-11-14: "call it once, without 'hey', however I say it") — Parakeet spelled
/// his bare "Aethera" as "ethereum", "Айср", "sure", so the wake also listens for the SOUND of his own lesson takes.
@Suite("Voice match for the name")
struct NameMatcherTests {
    /// A tone sweep: a stand-in for a spoken word with its own shape.
    private func sweep(from f0: Float, to f1: Float, seconds: Double, silenceBefore: Double = 0) -> [Float] {
        let sr = Float(NameMatcher.sampleRate)
        let n = Int(seconds * Double(sr))
        var phase: Float = 0
        let tone: [Float] = (0..<n).map { i in
            let f = f0 + (f1 - f0) * Float(i) / Float(n)
            phase += 2 * .pi * f / sr
            return 0.3 * sin(phase) + 0.1 * sin(2.3 * phase)
        }
        return [Float](repeating: 0, count: Int(silenceBefore * Double(sr))) + tone
    }

    @Test("The same sound matches closely; a different one doesn't")
    func sameVsDifferent() {
        let name = sweep(from: 300, to: 1200, seconds: 0.7)
        let m = NameMatcher(templates: [MFCC.frames(name)], threshold: 1)
        let again = sweep(from: 300, to: 1200, seconds: 0.75, silenceBefore: 0.3) + sweep(from: 500, to: 500, seconds: 0.5)
        let other = sweep(from: 1500, to: 400, seconds: 0.7, silenceBefore: 0.3)
        #expect(m.distance(again) < m.distance(other))
    }

    @Test("The name must start near the beginning: said 2 s into a sentence, it doesn't count")
    func onlyAtTheStart() {
        let name = sweep(from: 300, to: 1200, seconds: 0.7)
        let t = [MFCC.frames(name)]
        let early = NameMatcher.subsequenceDTW(t[0], MFCC.frames([Float](repeating: 0, count: 4_000) + name), maxStart: 120)
        let late = NameMatcher.subsequenceDTW(t[0], MFCC.frames(sweep(from: 800, to: 800, seconds: 2.0) + name), maxStart: 120)
        #expect(early.average < late.average)
    }

    @Test("Silence around a take is trimmed; a take with no voice gives no name")
    func trimming() throws {
        let take = [Float](repeating: 0, count: 8_000) + sweep(from: 300, to: 900, seconds: 0.6) + [Float](repeating: 0, count: 8_000)
        let name = try #require(NameMatcher.nameAudio(take, nameSeconds: nil))
        #expect(name.count < take.count / 2 + 4_000)
        #expect(NameMatcher.nameAudio([Float](repeating: 0, count: 16_000), nameSeconds: nil) == nil)
    }

    @Test("Threshold: just under his closest other speech, on only if it still catches half his takes")
    func threshold() {
        let t = NameMatcher.threshold(positives: [1.0, 1.2, 1.4, 1.9], negatives: [3.0, 3.5])
        #expect(abs((t ?? 0) - 2.76) < 0.001)
        // His takes sound like his normal speech: off rather than waking on everything he says.
        #expect(NameMatcher.threshold(positives: [3.0, 3.1, 3.2, 3.3], negatives: [2.9, 4.0]) == nil)
        #expect(NameMatcher.threshold(positives: [1, 1], negatives: [3]) == nil)  // too few takes
    }

    @Test("Lesson takes are told apart by phrase: name alone, name first, greeting first")
    func kinds() {
        #expect(WakeSamples.kind(of: "Aethera") == .bare)
        #expect(WakeSamples.kind(of: "Aethera, open Safari") == .nameFirst)
        #expect(WakeSamples.kind(of: "Salom, Aethera") == .greeting)
        #expect(WakeSamples.kind(of: "Open Safari") == .none)
    }

    @Test("Takes are saved on this Mac and read back; only the two newest lessons are kept")
    func storage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wake-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let take = WakeCalibrationScript.takes[0]
        for k in 0..<3 {
            try WakeSamples.save([(take, [Float](repeating: Float(k), count: 100))], at: Date(timeIntervalSince1970: Double(1000 + k)), in: root)
        }
        #expect(WakeSamples.lessons(in: root).count == 2)
        let loaded = WakeSamples.load(from: root)
        #expect(loaded.count == 2 && loaded[0].phrase == "Aethera" && loaded[0].samples.first == 2)  // newest first
        WakeSamples.forget(in: root)
        #expect(WakeSamples.load(from: root).isEmpty)
    }
}
