import Foundation

/// The last few dictations (fn key), so Aethera knows them: "what did I just dictate?", "type it again", "improve this
/// idea" (owner 2026-11-13: he dictated, asked Aethera what he said, and Aethera had no idea). RAM only — the event log
/// already keeps dictations by the owner's data setting.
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

    /// For the answer model: the newest dictation of the last half hour.
    func contextLine(now: Date = .now) -> String {
        guard let d = last, now.timeIntervalSince(d.at) < 1800 else { return "" }
        let age = SessionContext.age(of: d.at, now: now)
        return "The user's last dictation (\(age.isEmpty ? "just now" : age), typed into \(d.app)): \"\(d.text.prefix(400))\""
    }
}
