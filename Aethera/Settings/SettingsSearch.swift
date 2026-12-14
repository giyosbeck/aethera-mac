import Foundation

/// The settings window's tabs, in order.
enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general, aethera, permissions, data, about
    var id: Self { self }
    /// The tab's name in the interface language (search results show it next to each setting).
    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .aethera: "Aethera"
        case .permissions: String(localized: "Permissions")
        case .data: String(localized: "Data")
        case .about: String(localized: "About")
        }
    }
}

/// Search over every setting by its label and a few other words people use for it (English, Russian, Uzbek),
/// ignoring case and accents — "ё" finds "е", "o'" finds "oʻ" (idea from Coucou's settings search; own code).
enum SettingsSearch {
    struct Entry: Equatable, Identifiable, Sendable {
        /// The English wording: a stable id whatever the interface language, and always searchable.
        let title: String
        /// The same label in the interface language — what the results list shows.
        let displayTitle: String
        let tab: SettingsTab
        var keywords = ""
        /// Lives in the Aethera window, not in Settings: the result opens that page instead of a tab.
        var window: AppSection?
        var id: String { "\(tab.rawValue)/\(title)" }

        init(title: LocalizedStringResource, tab: SettingsTab, keywords: String = "", window: AppSection? = nil) {
            self.title = title.key
            self.displayTitle = String(localized: title)
            self.tab = tab
            self.keywords = keywords
            self.window = window
        }
    }

    static let entries: [Entry] = [
        Entry(title: "Open Aethera at login", tab: .general, keywords: "startup launch автозапуск"),
        Entry(title: "Dictation key", tab: .general,
              keywords: "dictate fn globe hands free double tap your own key shortcut right option command диктовка клавиша diktovka tugma"),
        Entry(title: "Mute the Mac while you dictate", tab: .general, keywords: "sound audio volume звук ovoz"),
        Entry(title: "Clean-up level", tab: .general, keywords: "polish punctuation raw light grammar пунктуация"),
        Entry(title: "Interface language", tab: .general,
              keywords: "menus buttons ui menu язык интерфейса interfeys tili english русский oʻzbekcha"),
        Entry(title: "Aethera speaks", tab: .general,
              keywords: "language russian english uzbek mixed язык til gapiradi говорит"),
        Entry(title: "AI", tab: .general, keywords: "api key claude anthropic openai chatgpt gemini groq model ии нейросеть sun'iy intellekt"),
        Entry(title: "Screen and notch placement", tab: .general, keywords: "display monitor экран ekran"),
        Entry(title: "Conversation mode — keep listening after each answer until you go quiet", tab: .aethera,
              keywords: "talk follow up conversation listening разговор suhbat tinglash"),
        Entry(title: "Let me talk over Aethera (echo cancellation)", tab: .aethera, keywords: "echo interrupt эхо"),
        Entry(title: "Power mode", tab: .aethera,
              keywords: "performance battery economy fast memory производительность батарея unumdorlik quvvat"),
        Entry(title: "In Oʻzbekcha (and Mixed), reply in", tab: .aethera, keywords: "oʻzbekcha uzbek reply javob"),
        Entry(title: "Microphone", tab: .permissions, keywords: "mic access микрофон"),
        Entry(title: "Accessibility", tab: .permissions, keywords: "typing paste access доступ"),
        Entry(title: "fn key action", tab: .general, keywords: "globe emoji keyboard клавиатура"),
        Entry(title: "Music and Spotify", tab: .permissions, keywords: "automation playing музыка musiqa"),
        Entry(title: "Safari and Chrome", tab: .permissions, keywords: "automation browser youtube браузер brauzer"),
        Entry(title: "Finder", tab: .permissions, keywords: "automation file dashboard файл fayl"),
        Entry(title: "Documents folder", tab: .permissions, keywords: "files dashboards документы hujjatlar"),
        Entry(title: "What Aethera records", tab: .data, keywords: "privacy collection logs приватность"),
        Entry(title: "Remember automatically", tab: .data, keywords: "memory facts память xotira"),
        Entry(title: "Words and app styles (Aethera window → Dictations)", tab: .general,
              keywords: "vocabulary replace style per app словарь lugʻat uslub", window: .dictations),
        Entry(title: "Version and acknowledgements", tab: .about, keywords: "licence license credits coucou"),
        Entry(title: "Check for updates when Aethera opens", tab: .general, keywords: "update version new обновление yangilash"),
        Entry(title: "Smart notch", tab: .general,
              keywords: "music video media full screen battery dynamic island вырез музыка видео aqlli musiqa"),
    ]

    /// Entries where every word of the query is found in the title or its other words.
    static func results(_ query: String, in entries: [Entry] = entries) -> [Entry] {
        let words = TextFold.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return entries.filter { e in
            let hay = TextFold.fold([e.title, e.displayTitle, e.keywords, e.tab.rawValue, e.tab.title].joined(separator: " "))
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
