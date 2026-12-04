import Foundation

/// Turns a spoken site ("YouTube", "инстаграм", "github.com") into a URL, and notices "in Chrome / в хроме".
enum SiteResolver {
    private static let known: [String: String] = [
        "youtube": "youtube.com", "ютуб": "youtube.com", "ютюб": "youtube.com",
        "instagram": "instagram.com", "инстаграм": "instagram.com", "инстаграмм": "instagram.com",
        "telegram": "web.telegram.org", "телеграм": "web.telegram.org",
        "gmail": "mail.google.com", "почта": "mail.google.com", "почту": "mail.google.com",
        "google": "google.com", "гугл": "google.com", "github": "github.com", "гитхаб": "github.com",
        "chatgpt": "chatgpt.com", "чатгпт": "chatgpt.com", "claude": "claude.ai", "клод": "claude.ai",
        "linkedin": "linkedin.com", "facebook": "facebook.com", "twitter": "x.com", "x": "x.com",
        "netflix": "netflix.com", "spotify": "open.spotify.com", "yandex": "ya.ru", "яндекс": "ya.ru",
    ]

    enum Browser: Equatable { case chrome, safari, systemDefault, own, mine }

    /// Where "weather" opens — the owner lives in Tashkent.
    static let homeCity = "Tashkent"

    static func url(for spoken: String) -> URL? {
        let s = spoken.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if s == "weather" || s == "погода" { return search("weather \(homeCity)") }
        // my.telegram.org (the api_id page) said aloud: "my telegram", "майтелеграм", "мой телеграм точка орг" — it
        // opened web.telegram.org (owner 2026-11-13 11:12).
        let squeezed = s.replacingOccurrences(of: #"[\s.]+"#, with: "", options: .regularExpression)
        if squeezed.range(of: #"(my|май|мой)(telegram|телеграм)"#, options: .regularExpression) != nil {
            return URL(string: "https://my.telegram.org")
        }
        // A known site anywhere in the phrase wins: "youtube from my google" → YouTube, not a search for that text.
        let words = Set(s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        if let hit = knownOrder.first(where: { words.contains($0) }), let host = known[hit] {
            return URL(string: "https://\(host)")
        }
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) }
        if let host = known[s] ?? known[s.replacingOccurrences(of: ".com", with: "")] {
            return URL(string: "https://\(host)")
        }
        if s.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+(/.*)?$"#, options: .regularExpression) != nil {
            return URL(string: "https://\(s)")
        }
        // Unknown name: search for it rather than guessing a domain.
        return search(spoken)
    }

    /// Hosts of the known sites named in `text` ("open YouTube and…" → youtube.com) — exact words only.
    static func knownHosts(in text: String) -> [String] {
        let words = Set(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })
        return words.compactMap { known[$0] }
    }

    /// A site from the list ("YouTube", "github.com", "ютуб") — those stay websites even if an app has the same name.
    static func isKnownSite(_ spoken: String) -> Bool {
        let s = spoken.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let bare = s.replacingOccurrences(of: #"^(www\.)?([^.]+)\..*$"#, with: "$2", options: .regularExpression)
        return known[s] != nil || known[bare] != nil
    }

    /// Specific sites before generic ones, so "YouTube … Google" opens YouTube.
    private static let knownOrder: [String] = {
        let generic: Set = ["google", "гугл", "yandex", "яндекс", "x"]
        return known.keys.sorted().filter { !generic.contains($0) } + ["google", "гугл", "yandex", "яндекс"]
    }()

    static func search(_ query: String) -> URL? {
        var c = URLComponents(string: "https://www.google.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: query)]
        return c?.url
    }

    /// The search text when `url` is a Google search, else nil.
    static func searchQuery(_ url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first { ["q", "search_query", "text"].contains($0.name) }?.value
    }

    /// Which browser the user named: Chrome / Safari / "your browser" (Aethera's) / "my browser" — else the default.
    static func browser(in command: String) -> Browser {
        let s = command.lowercased()
        if s.range(of: #"(your (own )?browser|(aethera|ethera|jarvis)'?s? browser|in the island|в (сво[её]м|тво[её]м) браузере|в браузере (джарвиса|этеры|aethera))"#,
                   options: .regularExpression) != nil { return .own }
        if s.range(of: #"(my browser|в мо[её]м браузере)"#, options: .regularExpression) != nil { return .mine }
        if s.contains("chrome") || s.contains("хром") { return .chrome }
        if s.contains("safari") || s.contains("сафари") { return .safari }
        return .systemDefault
    }

    /// Human name for the reply ("Opening YouTube, sir.").
    static func displayName(for url: URL) -> String {
        guard let host = url.host?.replacingOccurrences(of: "www.", with: "") else { return url.absoluteString }
        if host.hasSuffix("google.com"), url.path == "/search" { return "a search" }
        return host
    }
}
