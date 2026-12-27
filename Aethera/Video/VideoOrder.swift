import Foundation

/// What a video is made from: a file of the person's own, or a link to a YouTube video.
enum VideoInput: Equatable, Hashable, Identifiable, Sendable {
    case file(URL)
    case link(VideoLink)

    var id: String {
        switch self {
        case .file(let url): url.standardizedFileURL.path
        case .link(let link): link.url.absoluteString
        }
    }

    var name: String {
        switch self {
        case .file(let url): url.deletingPathExtension().lastPathComponent
        case .link(let link): "youtu.be/\(link.id)"
        }
    }
}

/// What the person asked for on the Video page: these files, in these styles, so many of each.
struct VideoOrder: Equatable, Sendable {
    enum Count: Hashable, Sendable {
        case one
        case some(Int)
        /// As many good moments as there are.
        case all
    }

    var inputs: [VideoInput] = []
    /// `StyleCard` ids, in the order they were picked.
    var styles: [String] = []
    /// Short videos out of each long one (cards that pick a part of the footage).
    var count = Count.one
    /// All files become one video, one after another.
    var together = false
    var wanted = ""
    var music: URL?

    /// One run of the queue; it makes one video, or several short ones out of long footage.
    struct Task: Sendable {
        let inputs: [VideoInput]
        let card: StyleCard
        let count: Count
        let wanted: String
        let music: URL?
    }

    var cards: [StyleCard] { styles.compactMap(StyleCard.named) }
    var words: String { wanted.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Without a card the person's own words are the style.
    var ready: Bool { !inputs.isEmpty && (!cards.isEmpty || !words.isEmpty) }
    /// A card that picks parts of the footage is among the chosen: then "how many?" is a question.
    var canSplit: Bool { cards.contains { $0.recipe.length != nil } }

    /// Every file in every style. Cards made of many short shots take all files at once, as "together" does.
    var tasks: [Task] {
        guard ready else { return [] }
        return (cards.isEmpty ? [StyleCard.words] : cards).flatMap { card in
            let groups = together || card.recipe.each != nil ? [inputs] : inputs.map { [$0] }
            return groups.map { Task(inputs: $0, card: card, count: card.recipe.length == nil ? .one : count, wanted: words, music: music) }
        }
    }

    /// How many videos come out; nil: it depends on what is found.
    var total: Int? {
        tasks.reduce(0 as Int?) { sum, task in
            switch task.count {
            case .one: sum.map { $0 + 1 }
            case .some(let n): sum.map { $0 + n }
            case .all: nil
            }
        }
    }

    /// Dropped or pasted: links are found in text, files must be media, each thing once.
    mutating func add(_ urls: [URL]) {
        let new = urls.compactMap { url -> VideoInput? in
            if url.isFileURL { return MediaAudio.isMedia(url) ? .file(url) : nil }
            return VideoLink(url.absoluteString).map { .link($0) }
        }
        inputs += new.reduce(into: []) { if !inputs.contains($1), !$0.contains($1) { $0.append($1) } }
    }
}

extension StyleCard {
    /// No card picked: only what the person wrote, over a plain clean-up.
    static let words = StyleCard("words", .talk, "In your words", "No style: Aethera does what you write.",
                                 Recipe(pause: 0.5, speed: 1), "No style: do exactly what the user asks, nothing more.")
}
