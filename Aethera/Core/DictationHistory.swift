import Foundation

/// The last few dictations (fn key), for ⌃⌘V "type the last dictation again". RAM only — the event log already keeps
/// dictations by the owner's data setting. (Asking Aethera about them by voice went on 2026-12-14.)
@MainActor
final class DictationHistory {
    struct Item: Equatable {
        let text: String
        let app: String
        let at: Date
    }

    static let shared = DictationHistory()
    static let keep = 5
    private(set) var items: [Item] = []

    func add(_ text: String, app: String, at: Date = .now) {
        guard !text.isEmpty else { return }
        items = Array((items + [Item(text: text, app: app, at: at)]).suffix(Self.keep))
    }

    var last: Item? { items.last }
}
