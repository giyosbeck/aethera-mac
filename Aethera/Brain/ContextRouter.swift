import Foundation

/// What the session remembers between commands, so follow-ups work without repeating context:
/// "open YouTube" → (one second later) "search for lo-fi music" searches YouTube, not Google.
struct SessionContext: Sendable {
    var lastSite: URL?
    /// Language of the conversation so far (short utterances keep it — see SpokenLanguage.resolve).
    var language: SpokenLanguage?
    /// The last few exchanges. One was not enough: "How many files in my Downloads?" → "Yes, count" → "Count for me"
    /// and the model no longer knew what to count (owner: "the context problem feels stupid", 2026-11-13).
    /// `did`: what was really done for it ("volume_set mute"), empty for talk.
    private(set) var history: [(user: String, reply: String, did: String, at: Date)] = []
    /// The last eight exchanges word for word. Nothing is wiped: older ones live on in the rolling summary and in the
    /// searchable archive (owner 2026-11-13: "Jarvis shouldn't forget — I talk now and continue hours later").
    static let historyLimit = 8
    /// What the model gets of the dialogue at most (set for the local speaking model's 2048-token window, removed
    /// 2026-12-14).
    static let dialogueBudget = 900  // 1400 made one answer take 8 s (11:07); every char is re-read per answer

    mutating func remember(_ user: String, _ reply: String, did: String = "", at now: Date = .now) {
        history.append((user, reply, did, now))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
    }

    /// After a launch: the last exchanges from the archive, oldest first.
    mutating func restore(_ exchanges: [(user: String, reply: String, at: Date)]) {
        history = exchanges.suffix(Self.historyLimit).map { ($0.user, $0.reply, "", $0.at) }
    }

    /// The last exchanges of this talk for the router — what "it", "again" or a bare name points back to. Until
    /// 2026-12-15 it saw one earlier command, and only when the sentence had a word like "again" in it.
    /// One line each, whatever is in them: a file's text or a video's title must not be able to write a "Now:" line or
    /// close its quotes and speak as the user.
    func recent(now: Date = .now) -> String {
        func quoted(_ s: String) -> String {
            "\"" + s.prefix(200).split(whereSeparator: \.isNewline).joined(separator: " ").replacingOccurrences(of: "\"", with: "'") + "\""
        }
        return history.filter { now.timeIntervalSince($0.at) < 600 }.suffix(3).map { e in
            "user: " + quoted(e.user) + (e.did.isEmpty ? "" : " / did: " + quoted(e.did)) + " / you: " + quoted(e.reply)
        }.joined(separator: "\n")
    }

    var dialogue: String { dialogue(now: .now) }

    /// "user: … / you: …" lines, oldest first — given to the model with every question. Exchanges from a while ago
    /// carry their age ("2 h ago") so a conversation picked up later reads as one. The newest are kept whole; older
    /// ones drop off once the budget is used.
    func dialogue(now: Date) -> String {
        var lines: [String] = []
        var size = 0
        for e in history.reversed() {
            let age = Self.age(of: e.at, now: now)
            let line = (age.isEmpty ? "" : "(\(age)) ") + "user: \"\(e.user.prefix(240))\""
                + (e.did.isEmpty ? "" : " / did: \(e.did)") + " / you: \"\(e.reply.prefix(240))\""
            guard size + line.count <= Self.dialogueBudget || lines.isEmpty else { break }
            lines.insert(line, at: 0)
            size += line.count + 2
        }
        return lines.joined(separator: "; ")
    }

    /// "", "25 min ago", "3 h ago", "2 days ago" — only past 20 minutes.
    static func age(of date: Date, now: Date) -> String {
        let s = now.timeIntervalSince(date)
        if s < 1200 { return "" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86_400 * 2 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86_400)) days ago"
    }
    /// The last thing searched, for corrections: "search for Claude" → "No, I mean on YouTube".
    var lastQuery: String?
    /// The last command acted on, with what was said — "How many files in Downloads?" → "I was asking for images".
    var lastAction: (intent: Intent, said: String)?
}

enum ContextRouter {
    private static let searchRE = try! NSRegularExpression(
        pattern: #"^(search( for)?|find|look (for|up)|найди|поищи|ищи|найти)\s+(.+?)[.!?]*$"#,
        options: [.caseInsensitive])

    private static let correctionRE = try! NSRegularExpression(
        pattern: #"^(no[,.]?\s+)?(i mean\s+|i said\s+)?(from|on|in|at|via)\s+(the\s+)?(youtube|google|github|yandex)\b|^(нет[,.]?\s+)?(я имел в виду\s+)?(на|в|из)\s+(ютуб\w*|ютьюб\w*|гугл\w*|яндекс\w*)"#,
        options: [.caseInsensitive])

    /// "No, I mean from YouTube" after a search: the same query, on the site named now.
    static func correction(_ command: String, context: SessionContext) -> Intent? {
        guard let query = context.lastQuery,
              let m = correctionRE.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
              let site = [5, 9].compactMap({ Range(m.range(at: $0), in: command) }).first.map({ String(command[$0]) }),
              let host = SiteResolver.url(for: canonicalSite(site))?.host,
              let url = searchURL(host: host, query: query)
        else { return nil }
        return Intent(tool: .browserOpen, args: [url.absoluteString])
    }

    /// Russian case forms ("на ютубе", "в гугле") to the site name.
    private static func canonicalSite(_ word: String) -> String {
        let w = word.lowercased()
        if w.hasPrefix("ютуб") || w.hasPrefix("ютьюб") { return "youtube" }
        if w.hasPrefix("гугл") { return "google" }
        if w.hasPrefix("яндекс") { return "yandex" }
        return w
    }

    /// Question/correction openers — "open Photos" after a file count is a new command, not a follow-up.
    private static let followUpRE = try! NSRegularExpression(
        pattern: #"^(and|what about|how about|how many|how much|i (was asking|asked|meant|mean)|no,? i mean|only|just|а|и|сколько|я (про|имел в виду|спрашивал))\b"#,
        options: [.caseInsensitive])

    /// A short follow-up that narrows the last file question: "and images?", "I was asking for images", "а видео?".
    /// The folder comes from the last question.
    static func refineFiles(_ command: String, context: SessionContext) -> Intent? {
        guard let last = context.lastAction, last.intent.tool == .fileQuery, FileKind.detect(command) != nil,
              command.split(separator: " ").count <= 3 || followUpRE.firstMatch(
                  in: command, range: NSRange(command.startIndex..., in: command)) != nil
        else { return nil }
        let folder = FileFinder.folder(in: command) != nil ? command
            : ([last.said] + last.intent.args).joined(separator: " ")
        return Intent(tool: .fileQuery, args: [command, folder])
    }

    private static let againRE = try! NSRegularExpression(
        pattern: #"^(and |please )?(do (it|that|this|the same)( one more time| again)?|(do it |same )?again|one more time|same again|the same( again)?|(open|run|play|start) (it|that|this) again|ещ[её] (раз|разок)|снова|опять|сделай (это |так |то же )?(ещ[её] раз|снова|опять)|то же самое|давай ещ[её])( please| пожалуйста)?[.!?]*$"#,
        options: [.caseInsensitive])

    /// "Do it again", "ещё раз": the last command once more (its confirmations still apply — they are in the tools).
    /// Deterministic: the 2B router got 2 of 6 such follow-ups right even when shown the previous command (2026-11-13).
    /// Words that only steer the last music command: "previous, previous", "next one", "ещё раз".
    private static let musicStepRE = try! NSRegularExpression(
        // The whole sentence: "go back to Safari" and "call me back later" skipped a track until 2026-12-15.
        pattern: #"^(?:(?:now|and|ok|okay|pr|the|a|one|track|song|to|go|play|please|ну|и|а|теперь|давай|ещ[её]|включи|на|трек|песню),? )*(previous|back|prev|next|skip|предыдущ\w*|назад|следующ\w*|дальше|вперёд|вперед|пропусти)(?:,? (?:one|track|song|it|this|please|previous|back|prev|next|skip|трек|песн\w*|пожалуйста|назад|дальше|предыдущ\w*|следующ\w*))*[.!?]*$"#,
        options: [.caseInsensitive])

    static func repeatLast(_ command: String, context: SessionContext) -> Intent? {
        guard let last = context.lastAction?.intent, last.tool != .answer else { return nil }
        // Stammers and doubles ("One more, one more time", "previous, previous") collapse to their last words.
        let t = Self.collapseRepeats(command.trimmingCharacters(in: .whitespacesAndNewlines))
        let words = t.split(separator: " ").count
        if last.tool == .musicControl, words <= 5,
           let m = musicStepRE.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let r = Range(m.range(at: 1), in: t) {
            let w = t[r].lowercased()
            let back = ["previous", "back", "prev", "назад"].contains(w) || w.hasPrefix("предыдущ")
            return Intent(tool: .musicControl, args: [back ? "previous" : "next"])
        }
        let range = NSRange(t.startIndex..., in: t)
        return againRE.firstMatch(in: t, range: range) != nil ? last : nil
    }

    /// "One more, one more time." → "one more time"; "previous, previous." → "previous".
    static func collapseRepeats(_ s: String) -> String {
        let words = s.lowercased().split(whereSeparator: { $0 == " " || $0 == "," })
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        // Drop a leading fragment that the rest repeats ("one more, one more time").
        for k in stride(from: words.count / 2, through: 1, by: -1) {
            let head = Array(words.prefix(k)), rest = Array(words.dropFirst(k))
            if rest.starts(with: head) { return rest.joined(separator: " ") }
        }
        return words.joined(separator: " ")
    }

    static func route(_ command: String, context: SessionContext) -> Intent? {
        if let again = repeatLast(command, context: context) { return again }
        if let fix = correction(command, context: context) { return fix }
        if let narrowed = refineFiles(command, context: context) { return narrowed }
        // Right after a site was opened, or searched, a search is meant there; files are looked for on the Mac.
        guard let last = context.lastAction?.intent.tool, last == .browserOpen || last == .webSearch,
              command.range(of: #"(?i)\b(file|folder|файл|папк|document|документ)"#, options: .regularExpression) == nil,
              let host = context.lastSite?.host,
              let m = searchRE.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
              let r = Range(m.range(at: 4), in: command)
        else { return nil }
        let query = String(command[r])
        guard let url = searchURL(host: host, query: query) else { return nil }
        return Intent(tool: .browserOpen, args: [url.absoluteString])
    }

    /// Site-specific search pages for the sites people actually ask Aethera to open.
    static func searchURL(host: String, query: String) -> URL? {
        let h = host.replacingOccurrences(of: "www.", with: "")
        var c: URLComponents?
        switch h {
        case "youtube.com", "m.youtube.com":
            c = URLComponents(string: "https://www.youtube.com/results")
            c?.queryItems = [URLQueryItem(name: "search_query", value: query)]
        case "google.com":
            c = URLComponents(string: "https://www.google.com/search")
            c?.queryItems = [URLQueryItem(name: "q", value: query)]
        case "github.com":
            c = URLComponents(string: "https://github.com/search")
            c?.queryItems = [URLQueryItem(name: "q", value: query)]
        case "ya.ru", "yandex.ru":
            c = URLComponents(string: "https://ya.ru/search/")
            c?.queryItems = [URLQueryItem(name: "text", value: query)]
        default:
            return nil
        }
        return c?.url
    }
}
