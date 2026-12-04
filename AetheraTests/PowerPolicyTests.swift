import Foundation
import Testing
@testable import Aethera

/// F5 (plan 2026-11-12): after one Talk the 2B + 4B kept ~4 GB of his 16 GB Mac for the rest of the day. The modes
/// decide how soon they leave, and Battery also pauses always-listening.
@Suite("Power modes")
struct PowerPolicyTests {
    @Test("Auto is Aethera on power and Battery on battery or in Low Power Mode")
    func auto() {
        #expect(PowerPolicy.resolve(.auto, onBattery: false, lowPower: false).mode == .fast)
        #expect(PowerPolicy.resolve(.auto, onBattery: true, lowPower: false).mode == .battery)
        #expect(PowerPolicy.resolve(.auto, onBattery: false, lowPower: true).mode == .battery)
        #expect(PowerPolicy.resolve(.economy, onBattery: true, lowPower: true).mode == .economy)  // his choice wins
    }

    @Test("Models leave sooner the thriftier the mode; only Battery pauses listening; only Aethera keeps warm")
    func rules() {
        let assistant = PowerPolicy.resolve(.fast, onBattery: false, lowPower: false)
        let economy = PowerPolicy.resolve(.economy, onBattery: false, lowPower: false)
        let battery = PowerPolicy.resolve(.battery, onBattery: true, lowPower: false)
        #expect(assistant.releaseModelsAfter > economy.releaseModelsAfter)
        #expect(economy.releaseModelsAfter > battery.releaseModelsAfter)
        #expect(assistant.listening && economy.listening && !battery.listening)
        #expect(assistant.keepWarm && !economy.keepWarm && !battery.keepWarm)
    }

    /// A reply right after a release waited ~10 s for the 2B + 4B to load (measured 2026-11-15); he talks every
    /// 20–70 minutes, so on power the models stay an hour. Shorter brings the cold 10 s back into his normal use.
    @Test("Plugged in, the models stay at least an hour after the last use")
    func fastKeepsModelsAnHour() {
        let plugged = PowerPolicy.resolve(.auto, onBattery: false, lowPower: false)
        #expect(plugged.releaseModelsAfter >= .seconds(3600))
        #expect(PowerPolicy.resolve(.auto, onBattery: true, lowPower: false).releaseModelsAfter <= .seconds(60))
    }

    @Test("Auto by default, and the choice persists")
    @MainActor func setting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).powerMode == .auto)
        AppSettings(defaults: defaults).powerMode = .economy
        #expect(AppSettings(defaults: defaults).powerMode == .economy)
    }
}
