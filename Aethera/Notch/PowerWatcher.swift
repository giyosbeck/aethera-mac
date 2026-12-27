import Foundation
import IOKit.ps

/// Plugging the charger in or out shows a short peek on the notch ("Charging · 84%"), like the system does on iPhone.
/// IOKit's power-source notification: no polling.
@MainActor
final class PowerWatcher {
    private let model: NotchModel
    private var source: CFRunLoopSource?
    private var plugged: Bool?

    init(model: NotchModel) { self.model = model }

    func start() {
        guard source == nil else { return }
        plugged = ComputerActions.batteryStatus()?.plugged
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let s = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<PowerWatcher>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.changed() }
        }, context)?.takeRetainedValue() else { return }
        source = s
        CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode)
    }

    /// The app re-reads its power mode (F5) when the power source changes.
    static let changedNotification = Notification.Name("AetheraPowerSourceChanged")

    private func changed() {
        NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        guard let b = ComputerActions.batteryStatus() else { return }
        defer { plugged = b.plugged }
        guard let was = plugged, was != b.plugged, model.state == .idle, !model.home else { return }
        model.showPeek(b.plugged
            ? .init(symbol: "battery.100.bolt", text: String(localized: "Charging · \(b.level)%"), good: true, urgency: 1, fleeting: true)
            : .init(symbol: Self.symbol(b.level), text: String(localized: "On battery · \(b.level)%"), urgency: 1,
                    fleeting: true))
    }

    static func symbol(_ level: Int) -> String {
        switch level {
        case ..<13: "battery.0"
        case ..<38: "battery.25"
        case ..<63: "battery.50"
        case ..<88: "battery.75"
        default: "battery.100"
        }
    }
}
