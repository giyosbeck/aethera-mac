import Foundation

/// Every step in words, for the list beside the player: the person sees what was done, by whom, and can go back to it.
extension EditOp {
    func line(_ before: VideoEdit, _ after: VideoEdit, _ context: EditContext) -> String {
        let saved = Self.time(before.seconds - after.seconds)
        switch self {
        case .cutPauses: return String(localized: "Silences cut: \(saved) shorter")
        case .cutFillers: return String(localized: "“Um” and “eh” cut: \(saved) shorter")
        case .cutWords(let source, let from, let to): return String(localized: "Cut: “\(Self.said(source, from, to, context))”")
        case .keepWords: return String(localized: "Best part chosen: \(Self.time(after.seconds))")
        case .restoreWords(let source, let from, let to): return String(localized: "Back in: “\(Self.said(source, from, to, context))”")
        case .cutTime: return String(localized: "Part cut: \(saved) shorter")
        case .split: return String(localized: "Split")
        case .removeClip: return String(localized: "Piece removed: \(saved) shorter")
        case .moveClip: return String(localized: "Piece moved")
        case .trimClip: return String(localized: "Piece trimmed")
        case .speed(let speed, _): return String(localized: "Speed: \(speed.formatted(.number.precision(.fractionLength(0...2))))×")
        case .clipVolume(let volume, _): return String(localized: "Volume: \(Int(volume * 100))%")
        case .frame(let ratio, _): return String(localized: "Frame: \(ratio.rawValue)")
        case .fit(let fit): return String(localized: "Picture: \(fit.title)")
        case .captions(let style, let words):
            guard let style else { return String(localized: "Captions off") }
            if before.captions?.style == style, let words, words != before.captions?.words {
                return words == .all ? String(localized: "Captions: every word") : String(localized: "Captions: key words only")
            }
            return String(localized: "Captions: \(CaptionStyle.named(style).title)")
        case .keyWords(let source, let words): return String(localized: "Key words: \(Self.words(source, words, context))")
        case .title(let title): return String(localized: "Title: “\(title.text)”")
        case .removeTitle: return String(localized: "Title removed")
        case .look(let name): return String(localized: "Colour: \(VideoLook.named(name).title)")
        case .accent(let accent): return String(localized: "Accent: \(accent.title)")
        case .music(let url, let volume):
            guard let url else { return String(localized: "Music off") }
            return String(localized: "Music: \(url.deletingPathExtension().lastPathComponent), \(Int(volume * 100))%")
        case .progressBar(let on): return on ? String(localized: "Progress bar on") : String(localized: "Progress bar off")
        case .scene(let source, let clip):
            let n = before.clips.firstIndex { $0.id == clip }.map { $0 + 1 } ?? 0
            return String(localized: "Scene \(n) drawn again: “\(source.scene?.name ?? "")”")
        case .insert(let source, _): return String(localized: "Drawn: “\(source.scene?.name ?? "")”")
        case .removeInsert: return String(localized: "Drawing removed")
        }
    }

    /// Many cuts of the same kind are one line: "12 cuts: 0:48 shorter".
    static func cuts(_ count: Int, _ before: VideoEdit, _ after: VideoEdit) -> String {
        String(localized: "\(count) cuts: \(time(before.seconds - after.seconds)) shorter")
    }

    private static func said(_ source: Int, _ from: Int, _ to: Int, _ context: EditContext) -> String {
        guard let words = context.speech[source]?.words, words.indices.contains(from), words.indices.contains(to), from <= to else { return "…" }
        let shown = words[from...min(to, from + 5)].map(\.text).joined(separator: " ")
        return to > from + 5 ? shown + "…" : shown
    }

    private static func words(_ source: Int, _ list: [Int], _ context: EditContext) -> String {
        let all = context.speech[source]?.words ?? []
        return list.filter(all.indices.contains).map { all[$0].text }.joined(separator: " ")
    }

    /// 0:08, 12:05, 1:02:30.
    static func time(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension VideoEdit.Fit {
    var title: String {
        switch self {
        case .fill: String(localized: "Fills the frame")
        case .blur: String(localized: "Whole, on a blur")
        case .card: String(localized: "Whole, on top")
        }
    }
}

extension VideoAccent {
    var title: String {
        switch self {
        case .lapis: String(localized: "Blue")
        case .amber: String(localized: "Amber")
        case .mint: String(localized: "Mint")
        case .coral: String(localized: "Coral")
        case .paper: String(localized: "Paper")
        }
    }
}

extension VideoLook {
    var title: String {
        switch name {
        case "natural": String(localized: "Natural")
        case "clean": String(localized: "Clean light")
        case "punch": String(localized: "Punchy")
        case "warm": String(localized: "Warm")
        case "cool": String(localized: "Cool")
        case "film": String(localized: "Film")
        case "documentary": String(localized: "Documentary")
        case "mono": String(localized: "Black and white")
        case "night": String(localized: "Night")
        default: name
        }
    }
}

extension CaptionStyle {
    var title: String {
        switch name {
        case "glass": String(localized: "Glass")
        case "story": String(localized: "Story")
        case "tag": String(localized: "Tag")
        case "classic": String(localized: "Classic")
        case "bold": String(localized: "Bold")
        case "marker": String(localized: "Marker")
        case "one": String(localized: "One word")
        case "build": String(localized: "Word by word")
        case "paper": String(localized: "Paper")
        case "news": String(localized: "News")
        case "terminal": String(localized: "Terminal")
        case "quiet": String(localized: "Quiet")
        default: name
        }
    }
}
