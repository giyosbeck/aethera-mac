/// An answer written while the router still decides whether a question was asked at all: two AI requests side by side
/// instead of one after the other (owner 2026-12-15: replies come late). Until the route says "answer" its first
/// sentence waits here; for a command it is never heard, shown or remembered.
@MainActor
final class AnswerDraft {
    private var waiting: String?
    private var speak: ((String) -> Void)?
    private var closed = false

    /// The first sentence is written.
    func offer(_ sentence: String) {
        guard !closed else { return }
        guard let speak else { return waiting = sentence }
        close()
        speak(sentence)
    }

    /// The route says "answer": the first sentence goes to `speak`, now or as soon as it is written — at most once.
    func release(to speak: @escaping (String) -> Void) {
        guard !closed else { return }
        guard let waiting else { return self.speak = speak }
        close()
        speak(waiting)
    }

    /// Nothing more comes out: a command was meant, or the whole answer is written and is said in one piece.
    func close() {
        closed = true
        waiting = nil
        speak = nil
    }
}
