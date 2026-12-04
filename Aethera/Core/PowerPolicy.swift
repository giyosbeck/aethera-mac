import Foundation

/// F5 power modes (plan 2026-11-12) → what Aethera keeps running. Pure, so the rules are tested without a battery.
struct PowerPolicy: Equatable, Sendable {
    /// The mode in effect (Auto resolved to Aethera or Battery).
    var mode: AppSettings.PowerMode
    /// The models leave RAM after this long unused.
    var releaseModelsAfter: Duration
    /// Once a minute a silent run keeps the speech model in RAM, so the next reply doesn't wait on the disk.
    var keepWarm: Bool
    /// Always-listening for "Aethera" may run (the Talk button works in every mode).
    var listening: Bool

    static func resolve(_ chosen: AppSettings.PowerMode, onBattery: Bool, lowPower: Bool) -> PowerPolicy {
        let mode: AppSettings.PowerMode = chosen == .auto ? (onBattery || lowPower ? .battery : .fast) : chosen
        switch mode {
        // 60 min (was 15): a reply after a release waited ~10 s for the models (2026-11-15). macOS memory pressure
        // still frees them at once (AssistantController.memoryPressure).
        case .auto, .fast: return .init(mode: .fast, releaseModelsAfter: .seconds(3600), keepWarm: true, listening: true)
        case .economy: return .init(mode: .economy, releaseModelsAfter: .seconds(120), keepWarm: false, listening: true)
        case .battery: return .init(mode: .battery, releaseModelsAfter: .seconds(60), keepWarm: false, listening: false)
        }
    }
}

extension AssistantController {
    /// Applied at launch and whenever the power source, Low Power Mode or the chosen mode changes. Battery pauses
    /// always-listening (never a conversation in progress) and resumes it on power.
    func applyPower(_ policy: PowerPolicy) async {
        power = policy
        await brain.setIdleRelease(policy.releaseModelsAfter)
        if !policy.listening, phase == .idle, !talkOnly, settings.listeningEnabled {
            pausedForPower = true
            disable()
            Log.assistant.notice("listening paused for the power mode")
        } else if policy.listening, pausedForPower {
            pausedForPower = false
            if settings.listeningEnabled, phase == .off { await enable() }
        }
    }

    /// macOS is short of memory: idle models go now — a conversation in progress keeps them.
    func memoryPressure(critical: Bool) {
        Log.assistant.notice("memory pressure: \(critical ? "critical" : "warning", privacy: .public)")
        guard phase != .session else { return }
        let brain = self.brain, transcriber = self.transcriber, uzbek = self.uzbekEngine
        speaker.releaseVoices()
        Task {
            await brain.unload()
            await Embedder.shared.unload()
            await uzbek?.keepUzbekLoaded(false)
            await transcriber.setKeepLoaded(false)
        }
    }
}
