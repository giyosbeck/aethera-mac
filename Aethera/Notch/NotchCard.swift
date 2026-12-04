import Foundation

/// A card in the notch: what Aethera is asking or has just done — shown, not only spoken (owner 2026-11-13:
/// "everything should work on the notch"). Built from the action's facts in code; the model only words the title.
struct NotchCard: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Waits for yes/no — by voice or by the buttons.
        case confirm
        case result
        /// A spoken answer: more lines, no list.
        case answer
        case problem
        /// Dictated words with nowhere to go (no text field): shown with a Copy button.
        case copy
        /// A note is written: its first lines, Copy (the whole transcript) and Open (the page).
        case note
    }

    var kind: Kind
    var symbol: String
    var title: String
    var detail: String?
    var items: [String] = []
    /// A note card: the whole transcript for Copy, and the page for Open.
    var copyText: String?
    var page: URL?
    /// New identity per card, so the same text twice still animates in.
    var serial = UUID()

    /// Height of the visible notch for this card.
    var height: CGFloat {
        var h: CGFloat = 96  // notch strip + title + bottom room (was 76: cramped)
        if detail != nil { h += CGFloat(detailLines) * Tokens.Size.rowHeight + 4 }
        h += CGFloat(titleLines - 1) * Tokens.Size.rowHeight
        h += CGFloat(items.count) * (Tokens.Size.rowHeight + 2)
        if kind == .confirm || kind == .copy || kind == .note { h += Tokens.Size.button + Tokens.Space.s }
        return min(h, Tokens.Size.cardMaxHeight)
    }

    /// The detail is one quoted line; a copy card shows up to three lines of the words.
    var detailLines: Int {
        guard kind == .copy || kind == .note, let detail else { return 1 }
        return min(max(1, Int((Double(detail.count) / 60).rounded(.up))), 3)
    }

    /// Words dictated where nothing takes text.
    static func copy(_ text: String) -> NotchCard {
        NotchCard(kind: .copy, symbol: "text.cursor", title: String(localized: "No text field here — copy the words"), detail: text)
    }

    /// A finished note (a recorded call or a transcribed file).
    static func note(title: String, firstLines: String, transcript: String, page: URL) -> NotchCard {
        NotchCard(kind: .note, symbol: "doc.text", title: String(localized: "Notes ready: \(title)"), detail: firstLines,
                  copyText: transcript, page: page)
    }

    /// Lines the title wraps to at the card width (~52 characters a line), capped like the view caps them.
    var titleLines: Int {
        let lines = Int((Double(title.count) / 52).rounded(.up))
        return min(max(1, lines), kind == .answer ? 4 : 2)
    }

    // MARK: - Building

    static func confirm(_ symbol: String, _ title: String, detail: String? = nil, items: [String] = []) -> NotchCard {
        NotchCard(kind: .confirm, symbol: symbol, title: title, detail: detail, items: Array(items.prefix(4)))
    }

    /// The card after an action: its icon, the spoken reply as the title, and any list the facts carry.
    static func result(for tool: Tool, spoken: String, facts: String) -> NotchCard {
        if tool == .answer || tool == .screenRead {
            return NotchCard(kind: .answer, symbol: symbol(for: tool), title: spoken)
        }
        return NotchCard(kind: isProblem(facts) ? .problem : .result, symbol: symbol(for: tool), title: spoken,
                         items: items(fromFacts: facts))
    }

    /// "5 tabs open in Chrome: Inbox; YouTube; Docs." → ["Inbox", "YouTube", "Docs"] (at most 5).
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
        case .reminderCreate: "bell.fill"
        case .timerSet: "timer"
        case .calendarQuery, .calendarCreate: "calendar"
        case .telegramSend, .telegramRead: "paperplane.fill"
        case .messageSend: "message.fill"
        case .mailReadLatest, .mailSend: "envelope.fill"
        case .browserOpen, .webSearch, .browserTabs: "safari.fill"
        case .musicControl: "music.note"
        case .notesCreate: "note.text"
        case .fileFind, .fileQuery: "folder.fill"
        case .fileTrash: "trash.fill"
        case .weather: "cloud.sun.fill"
        case .briefing: "sun.horizon.fill"
        case .systemInfo: "laptopcomputer"
        case .volumeSet: "speaker.wave.2.fill"
        case .appControl: "app.badge"
        case .windowControl: "macwindow"
        case .clipboardRead: "doc.on.clipboard"
        case .screenshot: "camera.viewfinder"
        case .shortcutRun: "square.stack.3d.up.fill"
        case .uiClick: "cursorarrow.click"
        case .uiType, .uiKey: "keyboard"
        case .uiScroll: "arrow.up.and.down"
        case .memorySave, .memoryForget, .memoryRecall, .offRecord: "brain"
        case .screenRead: "text.viewfinder"
        case .textEdit: "pencil.and.outline"
        case .dictationRecall, .dictationRetype: "mic.fill"
        case .agentTask: "globe"
        case .research: "doc.text.magnifyingglass"
        case .meetingNotes: "waveform.badge.mic"
        case .documentRead: "doc.text.magnifyingglass"
        case .appWindow: "macwindow"
        case .dashboardMake: "chart.bar.doc.horizontal"
        case .answer: "text.bubble.fill"
        }
    }
}
