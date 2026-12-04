import Foundation

/// What the session remembers between commands, so follow-ups work without repeating context:
/// "open YouTube" → (one second later) "search for lo-fi music" searches YouTube, not Google.
struct SessionContext: Sendable {
    var lastSite: URL?
    /// Language of the conversation so far (short utterances keep it — see SpokenLanguage.resolve).
    var language: SpokenLanguage?
    /// The last few exchanges. One was not enough: "How many files in my Downloads?" → "Yes, count" → "Count for me"
    /// and the model no longer knew what to count (owner: "the context problem feels stupid", 2026-11-13).
    private(set) var history: [(user: String, reply: String, at: Date)] = []
    /// The last eight exchanges word for word. Nothing is wiped: older ones live on in the rolling summary and in the
    /// searchable archive (owner 2026-11-13: "Jarvis shouldn't forget — I talk now and continue hours later").
    static let historyLimit = 8
    /// What the model gets of the dialogue at most (the speaking model has a 2048-token window).
    static let dialogueBudget = 900  // 1400 made one answer take 8 s (11:07); every char is re-read per answer

    var lastExchange: (user: String, reply: String, at: Date)? { history.last }

    mutating func remember(_ user: String, _ reply: String, at now: Date = .now) {
        history.append((user, reply, now))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
    }

    /// After a launch: the last exchanges from the archive, oldest first.
    mutating func restore(_ exchanges: [(user: String, reply: String, at: Date)]) {
        history = Array(exchanges.suffix(Self.historyLimit))
    }

    /// "Forget X" also leaves the live conversation.
    mutating func forget(_ phrase: String) {
        let p = phrase.lowercased()
        guard p.count >= 3 else { return }
        history.removeAll { $0.user.lowercased().contains(p) || $0.reply.lowercased().contains(p) }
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
            let line = (age.isEmpty ? "" : "(\(age)) ") + "user: \"\(e.user.prefix(240))\" / you: \"\(e.reply.prefix(240))\""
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
        pattern: #"^(search( for)?|find|look (for|up)|type|play|show me|найди|поищи|ищи|найти|включи|покажи)\s+(.+?)[.!?]*$"#,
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

    private static let aboutItRE = try! NSRegularExpression(
        pattern: #"\b(it|this|that|them|more|again|summari[sz]e|explain|translate|shorter|details?|это|этом|его|её|их|подробнее|ещ[её]|переведи|объясни|перескажи|короче)\b"#,
        options: [.caseInsensitive])

    /// After "what's on my screen?", "So, summarize it" / "переведи это" is about the same screen (owner 10:02: the
    /// follow-up was dropped and he had to wake Aethera again).
    static func screenFollowUp(_ command: String, context: SessionContext) -> Intent? {
        guard context.lastAction?.intent.tool == .screenRead, command.split(separator: " ").count <= 10,
              aboutItRE.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil
        else { return nil }
        return Intent(tool: .screenRead, args: [command])
    }

    private static let againRE = try! NSRegularExpression(
        pattern: #"^(and |please )?(do (it|that|this|the same)( one more time| again)?|(do it |same )?again|one more time|same again|the same( again)?|(open|run|play|start) (it|that|this) again|ещ[её] (раз|разок)|снова|опять|сделай (это |так |то же )?(ещ[её] раз|снова|опять)|то же самое|давай ещ[её])( please| пожалуйста)?[.!?]*$"#,
        options: [.caseInsensitive])
    private static let dayRE = try! NSRegularExpression(
        pattern: #"^(and |а |и )?(what about |how about |same (thing )?for |the same for |то же самое на |а на |на )?(today|tomorrow|the day after tomorrow|сегодня|завтра|послезавтра)( then| тогда)?[.!?]*$"#,
        options: [.caseInsensitive])

    /// "Do it again", "ещё раз": the last command once more (its confirmations still apply — they are in the tools).
    /// "And tomorrow?", "а завтра?": the last weather/calendar/reminder command for another day. Deterministic: the
    /// 2B router got 2 of 6 such follow-ups right even when shown the previous command (2026-11-13).
    /// Words that only steer the last music command: "previous, previous", "next one", "ещё раз".
    private static let musicStepRE = try! NSRegularExpression(
        pattern: #"\b(previous|back|prev|next|skip|предыдущ\w*|назад|следующ\w*|дальше|вперёд|вперед|пропусти)\b"#,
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
        if againRE.firstMatch(in: t, range: range) != nil { return last }
        guard let m = dayRE.firstMatch(in: t, range: range), let r = Range(m.range(at: 4), in: t) else { return nil }
        let day = t[r].lowercased()
        let offset = day.contains("after") || day == "послезавтра" ? 2 : (day == "tomorrow" || day == "завтра") ? 1 : 0
        switch last.tool {
        case .weather: return Intent(tool: .weather, args: [String(offset)])
        case .calendarQuery: return Intent(tool: .calendarQuery, args: [String(day)])
        case .reminderCreate:
            let time = (last.arg(0) ?? "").range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression)
                .map { String((last.arg(0) ?? "")[$0]) } ?? ""
            return Intent(tool: .reminderCreate, args: [[String(day), time].filter { !$0.isEmpty }.joined(separator: " "),
                                                       last.arg(1) ?? ""])
        default: return nil
        }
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

    /// "Telegram" / "в телеграм" right after a message: the same message, through Telegram ("Телеграм." was dropped as a
    /// stray word, 2026-11-13 18:01).
    static func viaTelegram(_ command: String, context: SessionContext) -> Intent? {
        guard let last = context.lastAction?.intent, last.tool == .messageSend || last.tool == .telegramSend else { return nil }
        guard isTelegramFollowUp(command) else { return nil }
        return Intent(tool: .telegramSend, args: last.args)
    }

    /// "Telegram", "в телеграм", "не звони, пиши ему" — said right after a message about the same person.
    static func isTelegramFollowUp(_ command: String) -> Bool {
        let t = command.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        return t.range(of: #"^((send it |do it |write )?(in|on|via|through|by|в|по|через) )?(telegram|телеграм)\w*( then| please| пожалуйста)?$|^(не звони|don'?t call)[, ]+(просто |прям |just )?(пиши|напиши|write|text)\w*( ему| ей| его| её| ее| him| her)?( в телеграм\w*| on telegram)?$"#, options: .regularExpression) != nil
    }

    static func route(_ command: String, context: SessionContext) -> Intent? {
        if let tg = viaTelegram(command, context: context) { return tg }
        if let again = repeatLast(command, context: context) { return again }
        if let fix = correction(command, context: context) { return fix }
        if let narrowed = refineFiles(command, context: context) { return narrowed }
        if let screen = screenFollowUp(command, context: context) { return screen }
        guard let host = context.lastSite?.host,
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
