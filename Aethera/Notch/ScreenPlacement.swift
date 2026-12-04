import Foundation

/// A connected display, reduced to what placement decisions need. Built from NSScreen in `DisplayInfo+NSScreen`.
struct DisplayInfo: Equatable, Sendable, Identifiable {
    /// Stable across reconnects and reboots (CoreGraphics display UUID).
    let id: String
    let name: String
    let isBuiltIn: Bool
    let hasNotch: Bool
    /// The display that carries the menu bar (System Settings → Displays → "Main display").
    let isPrimary: Bool
    /// The mouse pointer is on this display right now.
    let containsPointer: Bool
}

/// Where the notch UI should live. Chosen by the owner; persisted.
enum PlacementMode: Codable, Equatable, Sendable {
    /// The MacBook's own screen (real notch). Falls back to the primary display when the lid is closed.
    case builtIn
    /// Whatever display has the menu bar.
    case primary
    /// The display the user is working on — resolved at key-down from the pointer, so it costs nothing at idle.
    case active
    /// One specific display; if it is disconnected we fall back and move back automatically when it returns.
    case specific(id: String)
}

/// Pure decision logic: which display to use, and whether to ask the owner first.
/// Why ask: on a multi-display desk the built-in screen is often closed or off to the side, so silently
/// picking it puts the UI where the user is not looking.
enum ScreenPlacement {
    struct Decision: Equatable, Sendable {
        let displayID: String?
        /// True the first time a given set of displays is seen without an explicit choice for it.
        let shouldAsk: Bool
        /// True when the chosen `.specific` display is missing and we fell back.
        let usedFallback: Bool
    }

    /// Identifies a desk setup ("MacBook + Dell", "MacBook alone") independent of display order.
    static func configurationKey(_ displays: [DisplayInfo]) -> String {
        displays.map(\.id).sorted().joined(separator: "+")
    }

    static func resolve(displays: [DisplayInfo], mode: PlacementMode?, askedConfigurations: Set<String>) -> Decision {
        guard !displays.isEmpty else { return Decision(displayID: nil, shouldAsk: false, usedFallback: false) }
        let key = configurationKey(displays)
        let multi = displays.count > 1
        guard let mode else {
            // No choice saved yet: single display → just use it; several → ask once for this setup.
            return Decision(displayID: fallback(displays).id,
                            shouldAsk: multi && !askedConfigurations.contains(key), usedFallback: false)
        }
        switch mode {
        case .builtIn:
            return Decision(displayID: (displays.first(where: \.isBuiltIn) ?? fallback(displays)).id,
                            shouldAsk: false, usedFallback: false)
        case .primary:
            return Decision(displayID: fallback(displays).id, shouldAsk: false, usedFallback: false)
        case .active:
            let d = displays.first(where: \.containsPointer) ?? fallback(displays)
            return Decision(displayID: d.id, shouldAsk: false, usedFallback: false)
        case .specific(let id):
            if displays.contains(where: { $0.id == id }) {
                return Decision(displayID: id, shouldAsk: false, usedFallback: false)
            }
            // Chosen monitor unplugged: use the primary one now; the saved choice is kept, so we move back on reconnect.
            return Decision(displayID: fallback(displays).id, shouldAsk: false, usedFallback: true)
        }
    }

    /// Primary display first (where the menu bar is), then built-in, then anything.
    private static func fallback(_ displays: [DisplayInfo]) -> DisplayInfo {
        displays.first(where: \.isPrimary) ?? displays.first(where: \.isBuiltIn) ?? displays[0]
    }
}
