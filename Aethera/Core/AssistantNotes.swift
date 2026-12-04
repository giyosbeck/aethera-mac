import Foundation

/// Notes by voice (plan C3): "take notes" / "record this call" starts a recording, "stop the notes" ends it and the
/// note is written in the background. Aethera speaks BEFORE the microphone opens (its own voice would land in the
/// owner's channel — the system tap excludes Aethera, so the echo filter couldn't remove it), and the conversation
/// ends after a start: a session left listening would take the call's words for commands.
extension AssistantController {
    func notesTurn(_ intent: Intent, command: String, language: SpokenLanguage, entry: inout EventLog.Entry,
                   from endpointAt: ContinuousClock.Instant) async {
        let notes = NotesController.shared
        if intent.arg(0) == "stop" {
            let facts = notes.stop()
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            model.card = NotchCard(kind: .result, symbol: "waveform.badge.mic", title: spoken)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return
        }
        if notes.phase.isBusy {
            let facts = notes.phase.isRecording ? "Already taking notes of this call." : "Still writing the last note — one moment."
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return
        }
        let facts = "Taking notes of this call now. Tell the others they are being recorded. Say: stop the notes, when done."
        let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
        rememberExchange(command, spoken)
        await say(spoken, language: language, entry: &entry, from: endpointAt)
        endSession()  // first: the shared microphone settles before the notes' own engine opens
        let started = await notes.start()
        guard notes.phase.isRecording else {
            let failed = await brain.phrase(started, userSaid: command, previous: spoken, language: language)
            model.card = NotchCard(kind: .problem, symbol: "waveform.badge.mic", title: failed)
            await announce(failed, language: language)
            return
        }
    }

    /// For the answer context: a recording or a note being written, so "are you recording?" gets the truth.
    func notesStatus() -> String? {
        switch NotesController.shared.phase {
        case .idle: return nil
        case .recording(let since):
            return "Notes of a call are being recorded (\(NoteBuilder.clock(Date.now.timeIntervalSince(since)))); \"stop the notes\" ends it."
        case .processing(let title, let step, let progress):
            return "A note (\(title)) is being written: \(step), \(Int(progress * 100))%."
        }
    }
}
