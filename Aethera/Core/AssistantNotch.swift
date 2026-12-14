import Foundation

/// Aethera on the notch: the Talk button.
extension AssistantController {
    /// "Talk to Aethera" in the notch: the mic opens for this one conversation and closes after it (owner 2026-11-14:
    /// "the app shouldn't always listen — the Talk button is enough"; the wake word went on 2026-12-14).
    func talkFromNotch() {
        model.home = false
        prewarm()
        if phase == .off {
            Task { [weak self] in
                guard let self else { return }
                await self.enable()
                guard self.phase == .idle else { return }
                self.startSession()
            }
            return
        }
        guard phase == .idle, !suspended else { return }
        startSession()
    }

    /// Opens the AI's connection before the first words arrive (Talk pressed, the notch home opened), so the first
    /// reply doesn't pay the TLS handshake (~0.3 s from Tashkent).
    func prewarm() {
        let brain = self.brain
        Task.detached(priority: .userInitiated) { try? await brain.prepare() }
    }
}
