import Foundation
import Testing
@testable import Aethera

// Owner 2026-11-19: a recorded call with a client came to the CRM as one block; the audit and the team need to see who
// said what. These rules decide how diarizer turns become "Spiker 1: … / Spiker 2: …" lines.
@Suite("CRMDialogue")
struct CRMDialogueTests {
    private func turn(_ speaker: String, _ start: Double, _ end: Double) -> SpeakerTurn {
        SpeakerTurn(speaker: speaker, start: start, end: end)
    }

    @Test("Turns come in time order, back-to-back turns of one voice become one, breaths are dropped")
    func blocks() {
        let out = CRMDialogue.blocks([turn("B", 6, 9), turn("A", 0, 3), turn("A", 3.2, 5.5), turn("B", 5.6, 5.9)])
        #expect(out.map(\.speaker) == ["A", "B"])
        #expect(out[0].start == 0 && out[0].end == 5.5)  // A's two turns, one block
        #expect(out[1].start == 6)                       // B's 0.3 s breath is gone, its real turn stays
    }

    @Test("A turn's audio keeps a little margin so edge words are not cut, and never runs past the voice")
    func slice() {
        let samples = [Float](repeating: 0, count: 16_000 * 4)  // 4 s
        #expect(abs(CRMDialogue.slice(samples, turn("A", 1, 2)).count - 20_800) <= 1)  // 1 s + 0.15 s on each side
        #expect(CRMDialogue.slice(samples, turn("A", 0, 0.5)).startIndex == 0)
        #expect(CRMDialogue.slice(samples, turn("A", 3.9, 5)).endIndex == samples.count)
    }

    @Test("Speakers are numbered by who speaks first, one line per turn")
    func labels() {
        let text = CRMDialogue.labelled([("x", "Alyo, assalomu alaykum"), ("y", "Va alaykum assalom"), ("x", "Vaqtingiz bormi?")])
        #expect(text == "Spiker 1: Alyo, assalomu alaykum\nSpiker 2: Va alaykum assalom\nSpiker 1: Vaqtingiz bormi?")
    }

    @Test("A turn with no words disappears and the same speaker's lines around it join")
    func emptyTurnJoins() {
        let text = CRMDialogue.labelled([("x", "Narxi qancha?"), ("y", "  "), ("x", "Ertaga aytaman"), ("y", "Xo'p")])
        #expect(text == "Spiker 1: Narxi qancha? Ertaga aytaman\nSpiker 2: Xo'p")
    }

    @Test("One person after all (the other turns were silent): no labels, the voice is written as one text")
    func oneSpeakerIsNil() {
        #expect(CRMDialogue.labelled([("x", "Bugun mijozga bordim"), ("y", "")]) == nil)
        #expect(CRMDialogue.labelled([]) == nil)
    }

    // Team voice prints (owner 2026-11-19: Jasur, Botir and he agreed): a name only when sure, never a wrong one.
    private let prints = VoicePrints(people: ["Botir": [1, 0, 0], "Jasur": [0, 1, 0]])

    @Test("A voice close to one person's print, and clearly closer than to anyone else, gets that name")
    func namesKnownVoice() {
        #expect(prints.name(for: [0.95, 0.1, 0.05]) == "Botir")
    }

    @Test("A stranger (the client on a call) or a voice between two people stays unnamed")
    func noGuessing() {
        #expect(prints.name(for: [0, 0, 1]) == nil)        // far from everyone
        #expect(prints.name(for: [0.7, 0.68, 0]) == nil)   // nearly as close to two people
    }

    @Test("Two diarizer voices that are the same person become one, so a monologue is not split in two")
    func samePersonJoins() {
        let turns = [SpeakerTurn(speaker: "s1", start: 0, end: 4, embedding: [1, 0, 0]),
                     SpeakerTurn(speaker: "s2", start: 4, end: 8, embedding: [0.97, 0.05, 0])]
        let split = CRMDialogue.blocks(CRMDialogue.named(turns, prints))
        #expect(split.count == 1)
        #expect(split.first?.speaker == "@Botir")
    }

    @Test("Named team members by name, anyone else numbered among the unnamed")
    func labelsNames() {
        let text = CRMDialogue.labelled([("@Botir", "Assalomu alaykum, aka"), ("c", "Va alaykum"), ("@Botir", "Vaqtingiz bormi?")])
        #expect(text == "Botir: Assalomu alaykum, aka\nSpiker 1: Va alaykum\nBotir: Vaqtingiz bormi?")
    }
}
