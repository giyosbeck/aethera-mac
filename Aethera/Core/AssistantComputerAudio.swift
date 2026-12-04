import Foundation

/// The Mac's own sound (videos, music, calls) vs the user: what came out of the speakers is not a command.
extension AssistantController {
    /// Starts in the background: the first start waits for the owner's answer to the macOS permission prompt, and
    /// Aethera must work meanwhile (until then the tap simply hears nothing).
    func startSystemAudio() {
        guard settings.ignoreComputerAudio, systemAudio == nil else { return }
        let tap = SystemAudioTap()
        systemAudio = tap
        tap.start { ok in
            Task { @MainActor [weak self] in
                if ok {
                    Log.assistant.notice("system audio tap on (videos saying 'Aethera' are ignored)")
                } else {
                    Log.assistant.error("system audio tap unavailable — videos may wake Aethera")
                    if self?.systemAudio === tap { self?.systemAudio = nil }
                }
            }
        }
    }

    /// The system audio of the last `seconds`, taken at the moment the mic heard something (nil = the Mac was quiet,
    /// the usual case — then nothing extra runs).
    func computerAudio(seconds: Double) -> [Float]? {
        systemAudio?.recentIfPlaying(seconds: seconds)
    }

    /// Whether what the mic heard came out of the Mac's speakers: the system audio of that moment has the wake word
    /// (`heard` nil) or the same words. One extra transcription (~0.1 s), only while something was playing.
    func cameFromComputer(_ audio: [Float]?, heard: String?) async -> Bool {
        guard let audio, audio.count >= 8_000 else { return false }
        guard let said = try? await transcriber.transcribe(audio).text, !said.isEmpty else { return false }
        if let heard { return Conversation.isEcho(heard: heard, spoken: said) }
        return WakePhrase.containsWake(said)
    }
}
