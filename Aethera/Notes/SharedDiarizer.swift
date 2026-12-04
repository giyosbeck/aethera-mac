import FluidAudio
import Foundation

/// One prepared speaker diarizer for CRM voice messages. Preparing it loads its Core ML models, and the CRM batch
/// did that once per voice (13 voices = 13 loads on the owner's Mac, 2026-11-23). Released after `idle` without use,
/// like the speech models. Callers are the CRM voice queue, which runs one voice at a time.
@available(macOS 14.0, *)
actor SharedDiarizer {
    static let shared = SharedDiarizer()

    /// FluidAudio's manager is not Sendable; it lives in this box and is only touched through the box's methods.
    private final class Box: @unchecked Sendable {
        let manager = OfflineDiarizerManager()
        func prepare() async throws { try await manager.prepareModels() }
        func process(_ samples: [Float]) async throws -> DiarizationResult { try await manager.process(audio: samples) }
    }

    private var box: Box?
    private var lastUse = ContinuousClock.now
    private let idle: Duration

    init(idle: Duration = .seconds(300)) { self.idle = idle }

    func process(_ samples: [Float]) async throws -> DiarizationResult {
        lastUse = .now
        let current: Box
        if let box {
            current = box
        } else {
            current = Box()
            try await current.prepare()
            box = current
            scheduleRelease()
        }
        defer { lastUse = .now }
        return try await current.process(samples)
    }

    private func scheduleRelease() {
        Task { [idle] in
            while true {
                try? await Task.sleep(for: idle)
                if await self.releaseIfIdle() { return }
            }
        }
    }

    private func releaseIfIdle() -> Bool {
        guard box != nil else { return true }
        guard lastUse.duration(to: .now) >= idle else { return false }
        box = nil
        Log.app.notice("crm voice: diarizer released")
        return true
    }
}
