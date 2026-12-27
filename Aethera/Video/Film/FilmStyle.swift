import Foundation

/// How a created video looks: colours, letters, what moves behind the words and how the words come in. The list is
/// `Resources/Film/styles.json` (scripts/film_styles.py, film_own.py); the same fields go to the drawing page as they are.
struct FilmStyle: Codable, Equatable, Identifiable, Sendable {
    enum Group: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Drawn here, not collected (scripts/film_own.py).
        case own
        case tech, clean, data, bold, story, paper, playful, retro, nature, luxury, abstract
        var id: Self { self }

        var title: String {
            switch self {
            case .own: "Aethera"
            case .tech: String(localized: "Technology")
            case .clean: String(localized: "Clean")
            case .data: String(localized: "Numbers")
            case .bold: String(localized: "Bold")
            case .story: String(localized: "Story")
            case .paper: String(localized: "Paper and craft")
            case .playful: String(localized: "Playful")
            case .retro: String(localized: "Retro")
            case .nature: String(localized: "Nature")
            case .luxury: String(localized: "Luxury")
            case .abstract: String(localized: "Abstract")
            }
        }
    }

    let id: String
    let group: Group
    /// By language: "en", "ru", "uz".
    let title: [String: String]
    let detail: [String: String]
    let bg: String
    let ink: String
    let accent: String
    let accent2: String
    let sheet: String
    let backdrop: String
    let motion: String
    let layout: String
    let display: String
    let text: String
    let weight: Double
    var plate: String?
    var mark: String?
    var big: Double?
    var caps: Bool?
    var lower: Bool?
    var slant: Bool?
    /// A bar with the film's parts, filling up.
    var chapters: Bool?
    /// For the AI that draws.
    let brief: String
    /// What it suits, in English.
    let best: String

    var name: String { Self.inInterface(title) }
    var about: String { Self.inInterface(detail) }

    static let all: [FilmStyle] = {
        guard let url = Bundle.main.url(forResource: "styles", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        do { return try JSONDecoder().decode([FilmStyle].self, from: data) } catch {
            Log.app.error("film styles not read: \(error, privacy: .public)")
            return []
        }
    }()

    static func named(_ id: String) -> FilmStyle? { all.first { $0.id == id } }
    /// The looks with a light ground: white words need a plate on them.
    static let light = Set(all.filter { style in
        let rgb = Int(style.bg.dropFirst().prefix(6), radix: 16) ?? 0
        return 0.299 * Double(rgb >> 16 & 255) + 0.587 * Double(rgb >> 8 & 255) + 0.114 * Double(rgb & 255) > 140
    }.map(\.id))
    /// When nobody picked one.
    static let usual = named("line-explainer") ?? all.first

    private static func inInterface(_ words: [String: String]) -> String {
        let language = Bundle.main.preferredLocalizations.first?.prefix(2).lowercased() ?? "en"
        return words[language] ?? words["en"] ?? ""
    }
}

/// Lucide's line icons: every one drawn by a stroke, so they can draw themselves on screen.
struct FilmIcons: Sendable {
    /// "path": {"d": "M3 3…"}, … as SVG elements.
    struct Line: Codable, Equatable, Sendable {
        let tag: String
        let marks: [String: String]

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            (tag, marks) = (try c.decode(String.self), try c.decode([String: String].self))
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(tag)
            try c.encode(marks)
        }
    }

    private struct File: Decodable {
        let icons: [String: [Line]]
        let words: [String: String]
    }

    private let file: File?

    static let shared = FilmIcons()

    private init() {
        file = Bundle.main.url(forResource: "icons", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(File.self, from: $0) }
    }

    /// An icon by its name, or by any word that means it: "shopping-cart", "rocket launch", "money".
    func lines(_ asked: String?) -> [Line]? {
        guard let file, let asked, !asked.isEmpty else { return nil }
        let name = asked.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if let exact = file.icons[name] { return exact }
        for word in name.split(separator: "-").map(String.init) {
            if let found = file.icons[word] ?? file.words[word].flatMap({ file.icons[$0] }) { return found }
        }
        return nil
    }
}
