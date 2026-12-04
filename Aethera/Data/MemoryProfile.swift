import Foundation

/// M3: the small profile that goes into every answer — a balanced picture of the owner (people, work, places,
/// preferences, plans) instead of just the six newest facts. Facts are written in plain English by the extractor
/// ("The user's brother Anvar…"), so their topic is a word match in code; an explicit "remember" in Russian too.
enum MemoryProfile {
    enum Topic: String, CaseIterable, Sendable {
        case aethera, people, work, places, preferences, plans, other

        var title: String {
            switch self {
            case .aethera: String(localized: "How you like Aethera")
            case .people: String(localized: "People")
            case .work: String(localized: "Work")
            case .places: String(localized: "Places")
            case .preferences: String(localized: "Preferences")
            case .plans: String(localized: "Plans")
            case .other: String(localized: "Other")
            }
        }

        var symbol: String {
            switch self {
            case .aethera: "slider.horizontal.3"
            case .people: "person.2"
            case .work: "briefcase"
            case .places: "mappin.and.ellipse"
            case .preferences: "heart"
            case .plans: "calendar"
            case .other: "note.text"
            }
        }
    }

    private static let patterns: [(Topic, String)] = [
        (.plans, #"\b(plans?|planning|going to|will|meeting|appointment|deadline|trip|on (monday|tuesday|wednesday|thursday|friday|saturday|sunday)|tomorrow|next (week|month))\b|планир|встреч|поездк|завтра|на следующей"#),
        (.people, #"\b(brother|sister|wife|husband|son|daughter|mother|mom|father|dad|friend|colleague|partner|co-?founder|investor|boss|uncle|aunt|cousin|child|children|family|named|name is)\b|брат|сестр|жена|муж|сын|доч|мам|пап|друг|коллег|партн[её]р|инвестор"#),
        (.work, #"\b(company|business|work|works|job|client|customer|project|startup|team|office|sells|product|aethera)\b|компани|бизнес|работ|клиент|проект|офис"#),
        (.places, #"\b(lives?|living|home|address|city|street|district|moved|parked|located)\b|живу|живет|дом|адрес|город|улиц|район|переех"#),
        (.preferences, #"\b(likes?|loves?|prefers?|favou?rite|usually|always|never|drinks?|eats?|hates?|enjoys?|allergic)\b|люблю|любит|предпочит|обычно|всегда|никогда|пь[юё]|ем |не ем"#),
    ]

    /// Learned preferences about Aethera itself and ongoing things go by their kind; the rest by their words.
    static func topic(of m: MemoryStore.Memory) -> Topic {
        switch m.kind {
        case Consolidation.Fact.Kind.prefers.stored: .aethera
        case Consolidation.Fact.Kind.ongoing.stored: .plans
        default: topic(of: m.text)
        }
    }

    static func topic(of text: String) -> Topic {
        let t = text.lowercased()
        return patterns.first { t.range(of: $0.1, options: .regularExpression) != nil }?.0 ?? .other
    }

    /// Up to `perTopic` newest facts of each topic, in topic order, then the newest of the rest — at most `limit`.
    static func core(_ memories: [MemoryStore.Memory], limit: Int = 8, perTopic: Int = 2) -> [MemoryStore.Memory] {
        let newest = memories.sorted { $0.created > $1.created }
        // Preferences about Aethera go into every answer on their own line (AssistantController.aetheraPrefs).
        let about = newest.filter { Self.topic(of: $0) != .aethera }
        let balanced = Topic.allCases.filter { $0 != .other && $0 != .aethera }.flatMap { topic in
            about.filter { Self.topic(of: $0) == topic }.prefix(perTopic)
        }
        let rest = about.filter { m in !balanced.contains { $0.id == m.id } }
        return Array((balanced + rest).prefix(limit))
    }
}
