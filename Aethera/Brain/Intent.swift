import Foundation

/// Every action Aethera can route a spoken command to. The F0 benchmark (its bench/router_spec.py went 2026-12-15) had
/// a longer list: reminders, calendar, mail, messages, notes, weather, Shortcuts, call notes, research and the web
/// agent, and the screen, window, tab, clipboard, Trash, memory and dictation-recall commands were removed on 2026-12-14.
enum Tool: String, CaseIterable, Codable, Sendable {
    case timerSet = "timer_set"
    case browserOpen = "browser_open"
    case webSearch = "web_search"
    case musicControl = "music_control"
    case fileFind = "file_find"
    case systemInfo = "system_info"
    case volumeSet = "volume_set"
    case appControl = "app_control"
    case fileQuery = "file_query"
    case documentRead = "document_read"
    case dashboardMake = "dashboard_make"
    case appWindow = "app_window"
    case answer

    /// One-line description shown to the model in the system prompt.
    var promptDescription: String {
        switch self {
        case .timerSet: "Start a countdown timer. args: [duration]"
        case .browserOpen: "Open a website or app page in the browser. args: [site_or_url]"
        case .webSearch: "Search the web. args: [query]"
        case .musicControl: "Control music and videos. args: [play|pause|next|previous|fullscreen]"
        case .fileFind: "Find a file on the Mac. args: [query]"
        case .systemInfo: "Facts about this Mac, the time and date. args: [battery|disk|apps|front|volume|time|date]"
        case .volumeSet: "Change the sound volume. args: [up|down|mute|unmute|0-100]"
        case .appControl: "Quit, hide or switch to a running app. args: [quit|hide|switch, app name]"
        case .fileQuery: "Count, list, size or newest files of a folder. args: [count|list|size|recent, folder]"
        case .documentRead: "Answer about a Word, Excel, PowerPoint, PDF or CSV file (what is in it, totals, summary). args: [question with the file name]"
        case .appWindow: "Open the Aethera window (conversations, dictations, dashboards, memory, skills). args: [section]"
        case .dashboardMake: "Make a dashboard (key numbers, chart, table) from an Excel or CSV file and open it. args: [file words]"
        case .answer: "Answer a general question in words (no app action). args: [question]"
        }
    }
}

extension Intent {
    /// Tools that change something (create, send, set). The 2B router once picked calendar_create "17:00 Open the
    /// requested file" for a complaint about permissions (2026-11-13) — such routes need an explicit action verb.
    var hasSideEffects: Bool {
        [.timerSet, .appControl, .volumeSet, .dashboardMake,
         // Opening a site or searching acts on the screen too: talking ABOUT my.telegram.org opened Telegram Web
         // (owner 2026-11-13 11:12, "it does things immediately, I was only asking").
         .browserOpen, .webSearch, .musicControl].contains(tool)
    }

    private static let actionVerb = try! NSRegularExpression(
        pattern: #"\b(remind|reminder|add|create|schedule|set|book|put|make|send|write|note|timer|wake me|email|mail|message|text|tell|скинь|кинь|пришли|сообщи|delete|remove|trash|run|shortcut|click|press|tap|choose|select|type|scroll|paste|вставь|rewrite|rephrase|shorten|translate|fix|перепиши|сократи|исправь|переведи|сделай|напечатай|набери|прокрути|листай|нажми|кликни|выбери|запусти|quit|close|hide|switch|minimi|full ?screen|volume|louder|quieter|mute|screenshot|напомни|напоминани|добавь|создай|запланируй|поставь|установи|отправь|напиши|запиши|заметк|таймер|разбуди|удали|выкинь|закрой|выйди|скрой|сверни|переключ|громк|тише|звук|скриншот|снимок|taymer|qo['ʻ’]y(ing|gin)?\b|yop(ing|gin)?\b|yashir|ovoz|baland|past(roq|ayt)|o['ʻ’]chir|yoq(ing|gin)?\b)"#,
        options: [.caseInsensitive])

    // Uzbek verbs since 2026-12-14, when Uzbek requests stopped being read into English first: verb-final and with
    // suffixes, so a trailing boundary keeps "ochiq" (open, the adjective) from counting as "och" (open!), and "top"
    // (find) counts only at the end — "top 10" is English.
    /// Opening a site / searching / music need their own words — one shared list let "you open it … my calendar"
    /// create a calendar event (test, 2026-11-13).
    private static let browseVerb = try! NSRegularExpression(
        pattern: #"\b(open|launch|go to|show|search|find|google|look up|browse|check|compare|открой|зайди|перейди|покажи|найди|поищи|загугли|запусти|проверь|сравни|узнай|och(ing|gin|ib)?\b|qidir|izla|ko['ʻ’]rsat|top(ing|gin)?[.!?]*$)"#,
        options: [.caseInsensitive])
    private static let dashboardVerb = try! NSRegularExpression(
        pattern: #"\b(make|create|build|generate|draw|show|сделай|создай|построй|собери|нарисуй|покажи)"#,
        options: [.caseInsensitive])
    private static let musicVerb = try! NSRegularExpression(
        pattern: #"\b(play|pause|resume|next|skip|previous|music|song|track|video|full ?screen|включи|выключи|пауз|следующ|предыдущ|музык|песн|трек|видео|весь экран|полноэкран|musiqa|qo['ʻ’]shiq|keyingi|oldingi|to['ʻ’]xtat|pauza)"#,
        options: [.caseInsensitive])

    /// The LLM's route, unless it would act without the user asking for that kind of action — then it becomes a
    /// question.
    func guarded(for command: String) -> Intent {
        guard hasSideEffects else { return self }
        let verbs = [.browserOpen, .webSearch].contains(tool) ? Self.browseVerb
            : tool == .musicControl ? Self.musicVerb : tool == .dashboardMake ? Self.dashboardVerb : Self.actionVerb
        let asked = verbs.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil
        // Quit / hide / switch act on an app only: "close the deal" routed to app_control is a question.
        let isApp = tool != .appControl || AppLauncher.isAppName(arg(1) ?? "")
        return asked && isApp ? self : Intent(tool: .answer, args: [command])
    }
}

/// A routed command: which tool, with which string arguments.
struct Intent: Equatable, Sendable {
    let tool: Tool
    let args: [String]

    func arg(_ i: Int) -> String? { args.indices.contains(i) ? args[i] : nil }

    /// Parses the router's compact JSON `{"t": "...", "a": [...]}`. Returns nil for anything else.
    static func parse(json: String) -> Intent? {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = obj["t"] as? String, let tool = Tool(rawValue: t)
        else { return nil }
        let args = (obj["a"] as? [Any])?.compactMap { $0 as? String } ?? []
        return Intent(tool: tool, args: args)
    }
}
