import Foundation

/// Agent mode in a conversation: the job runs in the background (the owner can keep talking), every step shows on
/// the notch, "stop" ends it, a question from the agent takes the next utterance as the answer, and a risky click
/// waits for yes — decided here in code, like every other confirmation.
extension AssistantController {
    static let doItYourselfRE = #"^(do it yourself|you do it|go ahead and do it|сделай (это )?сам|сам сделай|делай сам)[.!]*$"#

    func startAgent(_ task: String, language: SpokenLanguage) {
        currentAgent?.cancel()
        let run = AgentRun(task: task)
        currentAgent = run
        run.onStep = { [weak self] n, what in
            guard let self else { return }
            let done = run.steps.suffix(2).map { String($0.split(separator: "→").first ?? "") }
            self.model.card = NotchCard(kind: .result, symbol: "globe", title: String(localized: "Step \(n): \(what)"), items: done)
            if self.model.state == .idle { self.model.state = .listening }
        }
        Log.assistant.notice("agent started")
        drive(run, language: language)
    }

    /// Runs (or resumes) the job and handles how it ended.
    func drive(_ run: AgentRun, language: SpokenLanguage) {
        let brain = self.brain
        Task { [weak self] in
            let outcome = await run.run(brain: brain)
            await self?.agentEnded(run, outcome, language: language)
        }
    }

    private func agentEnded(_ run: AgentRun, _ outcome: AgentRun.Outcome, language: SpokenLanguage) async {
        guard currentAgent === run else { return }  // a newer job replaced it
        Log.assistant.notice("agent ended after \(run.steps.count) steps")
        switch outcome {
        case .done(let text):
            currentAgent = nil
            model.card = NotchCard(kind: .answer, symbol: "globe", title: text)
            await announce(text, language: language)
        case .failed(let why):
            currentAgent = nil
            let spoken = await brain.phrase(why, userSaid: run.task, previous: lastSpoken, language: language)
            model.card = NotchCard(kind: .problem, symbol: "globe", title: spoken)
            await announce(spoken, language: language)
        case .ask(let question):
            waitingAgent = (run, Date.now.addingTimeInterval(120))
            model.card = NotchCard(kind: .confirm, symbol: "questionmark.bubble", title: question)
            await announce(question, language: language)
            if phase == .idle { startSession(continuing: false) }  // answer without saying "Aethera" again
        case .confirm(let what):
            pendingConfirmation = ({ [weak self] in
                _ = await run.confirmPending()
                self?.drive(run, language: language)
                return "Done: \(what); carrying on."
            }, Date.now.addingTimeInterval(30))
            let spoken = await brain.phrase("The web job wants to \(what). Ask the user to confirm, yes or no?",
                                            userSaid: run.task, previous: lastSpoken, language: language)
            showQuestion(spoken, symbol: "globe")
            await announce(spoken, language: language)
            if phase == .idle { startSession(continuing: false) }
        }
    }

    /// The owner's next words after the agent asked something: they go to the job, which carries on.
    func answerAgent(_ text: String, language: SpokenLanguage) -> Bool {
        guard let waiting = waitingAgent, Date.now < waiting.expires else { return false }
        waitingAgent = nil
        waiting.run.answer(text)
        model.card = NotchCard(kind: .result, symbol: "globe", title: String(localized: "Carrying on with your answer"))
        drive(waiting.run, language: language)
        return true
    }

    func stopAgent() {
        currentAgent?.cancel()
        currentAgent = nil
        waitingAgent = nil
    }
}
