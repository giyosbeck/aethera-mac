import Foundation
import Testing
@testable import Aethera

/// The wake-word network runs only while there is sound (idle CPU ~20 % → near zero in a quiet room), without
/// cutting the start of "Aethera".
struct WakeGateTests {
    private func chunk(_ level: Float, _ n: Int = 1600) -> [Float] { (0..<n).map { i in i % 2 == 0 ? level : -level } }

    @Test("A quiet room passes nothing to the wake-word network")
    func silenceIsFree() {
        let gate = WakeGate()
        for _ in 0..<50 { #expect(gate.gate(chunk(0.0005), rms: 0.0005).audio.isEmpty) }
        #expect(gate.passed == 0 && !gate.isOpen)
    }

    @Test("Speech opens the gate with the pre-roll first, so the start of the word is there")
    func preRoll() {
        let gate = WakeGate()
        for _ in 0..<20 { _ = gate.gate(chunk(0.0005), rms: 0.0005) }
        let r = gate.gate(chunk(0.05), rms: 0.05)
        #expect(r.opened)
        #expect(r.audio.count == Int(WakeGate.preRoll * 16_000) + 1600)  // 0.6 s before + this chunk
    }

    @Test("It stays open through short pauses and closes after the hangover")
    func hangover() {
        let gate = WakeGate()
        for _ in 0..<20 { _ = gate.gate(chunk(0.0005), rms: 0.0005) }
        _ = gate.gate(chunk(0.05), rms: 0.05)
        let pause = gate.gate(chunk(0.0005), rms: 0.0005)
        #expect(!pause.audio.isEmpty && !pause.opened)  // a pause inside a word still reaches the detector
        for _ in 0..<13 { _ = gate.gate(chunk(0.0005), rms: 0.0005) }  // > 1.2 s
        #expect(!gate.isOpen && gate.gate(chunk(0.0005), rms: 0.0005).audio.isEmpty)
    }

    @Test("Steady background noise becomes the floor and stops opening the gate")
    func adaptsToNoise() {
        let gate = WakeGate()
        for _ in 0..<300 { _ = gate.gate(chunk(0.004), rms: 0.004) }  // a fan: 30 s
        #expect(!gate.isOpen)
        #expect(gate.gate(chunk(0.004), rms: 0.004).audio.isEmpty)
        #expect(gate.gate(chunk(0.05), rms: 0.05).opened)  // a voice over the fan still opens it
    }
}

/// Idle wake check: "Aethera" counts only at the start, so only the opening is transcribed.
struct WakeWindowTests {
    @Test("Only the first 2.5 s of an idle utterance is read for the wake word")
    func opening() {
        let six = [Float](repeating: 0.1, count: 16_000 * 6)
        #expect(AssistantController.wakeHead(six).count == 40_000)
        let one = [Float](repeating: 0.1, count: 16_000)
        #expect(AssistantController.wakeHead(one).count == 16_000)  // short commands are read whole
    }
}
