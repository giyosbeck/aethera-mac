import Foundation

/// Aethera on the notch: questions as cards with Yes/No buttons, a Talk button, answered the same way as by voice.
extension AssistantController {
    /// When an action is waiting for yes/no (pendingConfirmation), put the question on the notch with buttons, until
    /// it expires. Returns whether a question card was shown.
    @discardableResult
    func showQuestion(_ spoken: String, symbol: String, detail: String? = nil, items: [String] = []) -> Bool {
        guard let pending = pendingConfirmation, Date.now < pending.expires else { return false }
        let card = NotchCard.confirm(symbol, spoken, detail: detail, items: items)
        model.card = card
        let wait = pending.expires.timeIntervalSinceNow
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, wait)))
            guard let self, self.model.card?.serial == card.serial else { return }
            self.model.card = nil
        }
        return true
    }

    /// The card's Yes/No button: exactly what saying it does — the waiting action runs (or not), decided in code.
    func answerFromNotch(_ yes: Bool) async {
        guard let pending = pendingConfirmation, Date.now < pending.expires else {
            model.card = nil
            return
        }
        pendingConfirmation = nil
        let facts = yes ? await pending.run() : "Cancelled — nothing was done."
        let language = context.language ?? .english
        let spoken = await brain.phrase(facts, userSaid: yes ? "Yes" : "No", previous: lastSpoken, language: language)
        model.card = .settled(yes: yes, facts: facts, spoken: spoken)
        var entry = EventLog.Entry(kind: "jarvis", app: nil, transcript: yes ? "[notch] yes" : "[notch] no", output: "",
                                   audioMs: 0, sttMs: 0, insertMs: 0, totalMs: 0, confidence: 1)
        await say(spoken, language: language, entry: &entry, from: .now)
        if phase == .session {
            if !vadSpeaking { model.state = .listening }
        } else {
            model.state = .idle
            model.card = nil
        }
    }

    /// "Talk to Aethera" in the notch home view: a conversation without the wake word.
    /// "Talk to Aethera" in the notch. With "Listen for Aethera" off (owner 2026-11-14: "the app shouldn't always
    /// listen — the Talk button is enough") the mic opens for this one conversation and closes after it.
    func talkFromNotch() {
        model.home = false
        prewarm()
        if phase == .off {
            Task { [weak self] in
                guard let self else { return }
                await self.enable()
                guard self.phase == .idle else { return }
                self.talkOnly = true
                self.startSession(continuing: false)
            }
            return
        }
        guard phase == .idle, !suspended else { return }
        startSession(continuing: false)
    }

    /// Starts loading the LLMs before the first words arrive (Talk pressed, the notch home opened, listening turned
    /// on): the router first, then the speaking model. Loaded models return at once and only restart the release clock.
    /// A cold load took ~10 s inside the first reply (2026-11-15).
    func prewarm() {
        let brain = self.brain
        Task.detached(priority: .userInitiated) { try? await brain.prepare() }
        // The cloud's TLS connection too (~0.3 s handshake from Tashkent), when the cloud is on.
        if settings.cloudEnabled { Task.detached(priority: .userInitiated) { await CloudModel.shared.warm() } }
    }
}

extension NotchCard {
    /// After yes/no: what happened.
    static func settled(yes: Bool, facts: String, spoken: String) -> NotchCard {
        NotchCard(kind: !yes || isProblem(facts) ? .problem : .result,
                  symbol: yes ? "checkmark.circle.fill" : "xmark.circle.fill", title: spoken)
    }
}
