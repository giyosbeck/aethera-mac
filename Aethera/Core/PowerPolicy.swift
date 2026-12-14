import Foundation

/// F5 power modes (plan 2026-11-12) → what Aethera keeps running. Pure, so the rules are tested without a battery.
struct PowerPolicy: Equatable, Sendable {
    /// The mode in effect (Auto resolved to Aethera or Battery).
    var mode: AppSettings.PowerMode
    /// The speech models leave RAM after this long unused.
    var releaseModelsAfter: Duration
    /// Opening the notch home warms the AI connection ahead of a conversation (not on Economy or Battery).
    var keepWarm: Bool

    static func resolve(_ chosen: AppSettings.PowerMode, onBattery: Bool, lowPower: Bool) -> PowerPolicy {
        let mode: AppSettings.PowerMode = chosen == .auto ? (onBattery || lowPower ? .battery : .fast) : chosen
        switch mode {
        // 60 min (was 15): a reply after a release waited ~10 s for the local 2B + 4B (2026-11-15, gone 2026-12-14).
        // macOS memory pressure still frees the models at once (AssistantController.memoryPressure).
        case .auto, .fast: return .init(mode: .fast, releaseModelsAfter: .seconds(3600), keepWarm: true)
        case .economy: return .init(mode: .economy, releaseModelsAfter: .seconds(120), keepWarm: false)
        case .battery: return .init(mode: .battery, releaseModelsAfter: .seconds(60), keepWarm: false)
        }
    }
}

extension AssistantController {
    /// Applied at launch and whenever the power source, Low Power Mode or the chosen mode changes.
    func applyPower(_ policy: PowerPolicy) {
        power = policy
    }

    /// macOS is short of memory: idle models go now — a conversation in progress keeps them.
    func memoryPressure(critical: Bool) {
        Log.assistant.notice("memory pressure: \(critical ? "critical" : "warning", privacy: .public)")
        guard phase != .session else { return }
        let transcriber = self.transcriber, uzbek = self.uzbekEngine
        speaker.releaseVoices()
        Task {
            await Embedder.shared.unload()
            await uzbek?.keepUzbekLoaded(false)
            await transcriber.setKeepLoaded(false)
        }
    }
}
