import Foundation

/// After an update, the newest change shows once in the notch (idea from Coucou's What's new card; own code). The
/// lines come from the build (feat/fix commit subjects → Resources/whatsnew.txt, the same list Aethera knows itself
/// from). A first install shows nothing: onboarding explains everything then.
enum WhatsNew {
    static let seenKey = "whatsnew.seen"

    /// The peek's line: the first part of the newest subject ("…; the Mac goes quiet…" is cut at the semicolon).
    static func headline(_ line: String) -> String {
        let first = line.split(separator: ";", maxSplits: 1).first.map(String.init) ?? line
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// Show when the newest line differs from the one seen last — but not on the very first launch.
    static func shouldShow(latest: String?, seen: String?) -> Bool {
        guard let latest, !latest.isEmpty, let seen else { return false }
        return latest != seen
    }

    @MainActor
    static func peekIfNew(on model: NotchModel, defaults: UserDefaults = .standard) {
        let latest = SelfKnowledge.whatsNew.first
        let seen = defaults.string(forKey: seenKey)
        if let latest { defaults.set(latest, forKey: seenKey) }
        guard shouldShow(latest: latest, seen: seen), let latest else { return }
        model.showPeek(.init(symbol: "sparkles", text: String(localized: "New in Aethera"), detail: headline(latest), mark: true,
                             urgency: 2), for: 8)
    }
}
