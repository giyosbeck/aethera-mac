import Testing
@testable import Aethera

/// An answer is written beside the route (two AI requests at once). Until the route says "answer", and for ever when it
/// says something else, the user must not hear a word of it: "Close Safari" answered aloud would be a bug he notices.
@MainActor
@Suite("An answer started before the route is known")
struct AnswerDraftTests {
    private final class Voice { var said: [String] = [] }

    @Test("Nothing is said while the route is open; the sentence that waited is said the moment it is an answer")
    func waitsForTheRoute() {
        let draft = AnswerDraft(), voice = Voice()
        draft.offer("Lev Tolstoy yozgan.")
        #expect(voice.said.isEmpty)
        draft.release { voice.said.append($0) }
        #expect(voice.said == ["Lev Tolstoy yozgan."])
    }

    @Test("When the route is faster than the writing, the sentence is said as soon as it is written")
    func routeFirst() {
        let draft = AnswerDraft(), voice = Voice()
        draft.release { voice.said.append($0) }
        #expect(voice.said.isEmpty)
        draft.offer("Lev Tolstoy yozgan.")
        #expect(voice.said == ["Lev Tolstoy yozgan."])
    }

    @Test("A command: the draft stays silent whatever arrives later, and even if it were released by mistake")
    func command() {
        let draft = AnswerDraft(), voice = Voice()
        draft.offer("I can't close Safari.")
        draft.close()
        draft.offer("I can't close Safari.")
        draft.release { voice.said.append($0) }
        #expect(voice.said.isEmpty)
    }

    @Test("Said once: a second offer or release never repeats the sentence")
    func once() {
        let draft = AnswerDraft(), voice = Voice()
        draft.release { voice.said.append($0) }
        draft.offer("One.")
        draft.offer("One.")
        draft.release { voice.said.append("again: " + $0) }
        draft.offer("One.")
        #expect(voice.said == ["One."])
    }

    @Test("The whole answer is already written when the route returns: it is said in one piece, not cut after its first sentence")
    func wholeAnswer() {
        let draft = AnswerDraft(), voice = Voice()
        draft.offer("One.")
        draft.close()
        draft.release { voice.said.append($0) }
        #expect(voice.said.isEmpty)
    }
}
