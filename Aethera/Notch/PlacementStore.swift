import Foundation

/// Persists the owner's screen choice and which desk setups we have already asked about.
@MainActor
final class PlacementStore {
    private let defaults: UserDefaults
    private let modeKey = "placement.mode"
    private let askedKey = "placement.askedConfigurations"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var mode: PlacementMode? {
        get { defaults.data(forKey: modeKey).flatMap { try? JSONDecoder().decode(PlacementMode.self, from: $0) } }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: modeKey)
            } else {
                defaults.removeObject(forKey: modeKey)
            }
        }
    }

    var askedConfigurations: Set<String> {
        Set(defaults.stringArray(forKey: askedKey) ?? [])
    }

    func markAsked(_ configuration: String) {
        defaults.set(Array(askedConfigurations.union([configuration])).sorted(), forKey: askedKey)
    }
}
