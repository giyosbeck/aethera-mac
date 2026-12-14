import Foundation
import Testing
@testable import Aethera

/// Typing on pauses while fn is held: a piece is typed only after real speech and a real pause.
struct DictationPacerTests {
    private func tone(_ seconds: Double, _ level: Float) -> [Float] {
        (0..<Int(seconds * 16_000)).map { i in i % 2 == 0 ? level : -level }
    }

    @Test("Speech then 0.7 s of quiet ends a piece, cut inside the pause")
    func pieceAfterPause() {
        let audio = tone(1.5, 0.05) + tone(0.8, 0.001)
        let end = DictationPacer.segmentEnd(audio, from: 0)
        #expect(end != nil)
        #expect((end ?? 0) > 24_000 && (end ?? 0) < audio.count)
    }

    @Test("Still speaking, or a pause too short, types nothing yet")
    func noPieceYet() {
        #expect(DictationPacer.segmentEnd(tone(2, 0.05), from: 0) == nil)
        #expect(DictationPacer.segmentEnd(tone(1.5, 0.05) + tone(0.3, 0.001), from: 0) == nil)
    }

    @Test("Silence or a click is not speech")
    func noSpeech() {
        #expect(DictationPacer.segmentEnd(tone(3, 0.001), from: 0) == nil)
        #expect(DictationPacer.segmentEnd(tone(0.1, 0.05) + tone(1, 0.001), from: 0) == nil)
    }

    @Test("After a piece was typed, only the new audio counts")
    func fromLastPiece() {
        let first = tone(1.5, 0.05) + tone(0.8, 0.001)
        let end = DictationPacer.segmentEnd(first, from: 0) ?? 0
        #expect(DictationPacer.segmentEnd(first + tone(0.2, 0.001), from: end) == nil)  // nothing new said
        #expect(DictationPacer.segmentEnd(first + tone(1, 0.05) + tone(0.8, 0.001), from: end) != nil)
    }
}

/// The owner's 19:22–19:24 log ("rasvo bo'lib ketdi").
struct Log1922Tests {
    @Test("A cut-off sentence that was complete is not glued to the next one; joins never chain")
    func noSnowball() {
        let done = (question: "Не отправь через Телеграм.", at: Date.now)
        #expect(AssistantController.joined("The link?", cutOff: done) == nil)
        let open = (question: "So the safe journey is about", at: Date.now)
        #expect(AssistantController.joined("the bridge over the river", cutOff: open) != nil)
        #expect(AssistantController.joined("and why?", cutOff: done) != nil)  // clearly goes on
    }

    @Test("Background fragments don't run commands; real short commands do", arguments: [
        ("Tua energetica", Tool.systemInfo, false),
        ("quit Chrome", .appControl, true), ("Open Minecraft", .browserOpen, true), ("Закрой Хром", .appControl, true),
    ])
    func noise(_ said: String, _ tool: Tool, _ kept: Bool) {
        let out = AssistantController.unlessNoise(Intent(tool: tool, args: []), said: said, command: said)
        #expect((out.tool == tool) == kept)
    }
}
