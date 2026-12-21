import Foundation

/// A card in the notch: what Aethera has just done — shown, not only spoken (owner 2026-11-13:
/// "everything should work on the notch"). Built from the action's facts in code; the model only words the title.
struct NotchCard: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case result
        /// A spoken answer: more lines, no list.
        case answer
        case problem
        /// Dictated words with nowhere to go (no text field): shown with a Copy button.
        case copy
    }

    var kind: Kind
    var symbol: String
    var title: String
    var detail: String?
    var items: [String] = []
    /// New identity per card, so the same text twice still animates in.
    var serial = UUID()

    /// Height of the visible notch for this card.
    var height: CGFloat {
        var h: CGFloat = 96  // notch strip + title + bottom room (was 76: cramped)
        if detail != nil { h += CGFloat(detailLines) * Tokens.Size.rowHeight + 4 }
        h += CGFloat(titleLines - 1) * Tokens.Size.rowHeight
        h += CGFloat(items.count) * (Tokens.Size.rowHeight + 2)
        if kind == .copy { h += Tokens.Size.button + Tokens.Space.s }
        return min(max(h, Tokens.Size.talk.height), Tokens.Size.cardMaxHeight)  // room for the character beside it
    }

    /// The detail is one quoted line; a copy card shows up to three lines of the words.
    var detailLines: Int {
        guard kind == .copy, let detail else { return 1 }
        return min(max(1, Int((Double(detail.count) / 60).rounded(.up))), 3)
    }

    /// Words dictated where nothing takes text.
    static func copy(_ text: String) -> NotchCard {
        NotchCard(kind: .copy, symbol: "text.cursor", title: String(localized: "No text field here — copy the words"), detail: text)
    }

    /// Lines the title wraps to at the card width (~52 characters a line), capped like the view caps them.
    var titleLines: Int {
        let lines = Int((Double(title.count) / 52).rounded(.up))
        return min(max(1, lines), kind == .answer ? 4 : 2)
    }

    // MARK: - Building

    /// The card after an action: its icon, the spoken reply as the title, and any list the facts carry.
    static func result(for tool: Tool, spoken: String, facts: String) -> NotchCard {
        if tool == .answer {
            return NotchCard(kind: .answer, symbol: symbol(for: tool), title: spoken)
        }
        return NotchCard(kind: isProblem(facts) ? .problem : .result, symbol: symbol(for: tool), title: spoken,
                         items: items(fromFacts: facts))
    }

    /// "3 PDFs in Downloads, newest: a.pdf; b.pdf; c.pdf." → ["a.pdf", "b.pdf", "c.pdf"] (at most 5).
    static func items(fromFacts facts: String) -> [String] {
        guard let colon = facts.range(of: ": "), facts[colon.upperBound...].contains("; ") else { return [] }
        return facts[colon.upperBound...]
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "."))) }
            .filter { !$0.isEmpty }
            .prefix(5)
            .map { String($0.prefix(70)) }
    }

    static func isProblem(_ facts: String) -> Bool {
        let f = facts.lowercased()
        return ["couldn't", "can't", "no ", "nothing ", "not "].contains { f.hasPrefix($0) }
            || f.contains("permission") || f.contains("wasn't") || f.contains("failed")
    }

    static func symbol(for tool: Tool) -> String {
        switch tool {
        case .timerSet: "timer"
        case .browserOpen, .webSearch: "safari.fill"
        case .musicControl: "music.note"
        case .youtubePlay: "play.rectangle.fill"
        case .fileFind, .fileQuery: "folder.fill"
        case .systemInfo: "laptopcomputer"
        case .volumeSet: "speaker.wave.2.fill"
        case .appControl: "app.badge"
        case .documentRead: "doc.text.magnifyingglass"
        case .appWindow: "macwindow"
        case .dashboardMake: "chart.bar.doc.horizontal"
        case .answer, .speakLanguage, .endTalk, .noise: "text.bubble.fill"
        }
    }
}
