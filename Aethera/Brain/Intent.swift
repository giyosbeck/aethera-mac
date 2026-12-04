import Foundation

/// Every action Aethera can route a spoken command to. Same list the F0 benchmark measured (bench/router_spec.py).
enum Tool: String, CaseIterable, Codable, Sendable {
    case reminderCreate = "reminder_create"
    case timerSet = "timer_set"
    case calendarQuery = "calendar_query"
    case calendarCreate = "calendar_create"
    case telegramSend = "telegram_send"
    case telegramRead = "telegram_read"
    case mailReadLatest = "mail_read_latest"
    case mailSend = "mail_send"
    case messageSend = "message_send"
    case browserOpen = "browser_open"
    case webSearch = "web_search"
    case musicControl = "music_control"
    case notesCreate = "notes_create"
    case fileFind = "file_find"
    case weather
    case systemInfo = "system_info"
    case volumeSet = "volume_set"
    case appControl = "app_control"
    case windowControl = "window_control"
    case fileQuery = "file_query"
    case fileTrash = "file_trash"
    case clipboardRead = "clipboard_read"
    case screenshot
    case browserTabs = "browser_tabs"
    case shortcutRun = "shortcut_run"
    case uiClick = "ui_click"
    case uiType = "ui_type"
    case uiKey = "ui_key"
    case uiScroll = "ui_scroll"
    case screenRead = "screen_read"
    case textEdit = "text_edit"
    case dictationRecall = "dictation_recall"
    case agentTask = "agent_task"
    case research
    case meetingNotes = "meeting_notes"
    case dictationRetype = "dictation_retype"
    case documentRead = "document_read"
    case dashboardMake = "dashboard_make"
    case appWindow = "app_window"
    case memorySave = "memory_save"
    case memoryForget = "memory_forget"
    case memoryRecall = "memory_recall"
    case offRecord = "off_record"
    case briefing
    case answer

    /// One-line description shown to the model in the system prompt.
    var promptDescription: String {
        switch self {
        case .reminderCreate: "Create a reminder. args: [time, text]"
        case .timerSet: "Start a countdown timer. args: [duration]"
        case .calendarQuery: "Say what is on the calendar. args: [day]"
        case .calendarCreate: "Create a calendar event. args: [time, title]"
        case .telegramSend: "Send a Telegram message, only when the user says Telegram. args: [contact, text]"
        case .telegramRead: "Read latest Telegram messages from a contact. args: [contact]"
        case .mailReadLatest: "Read the newest email(s). args: []"
        case .mailSend: "Send an email (will be confirmed). args: [recipient, text]"
        case .messageSend: "Send a message to a person — Telegram first, else iMessage (will be confirmed). args: [contact, text]"
        case .browserOpen: "Open a website or app page in the browser. args: [site_or_url]"
        case .webSearch: "Search the web. args: [query]"
        case .musicControl: "Control music. args: [play|pause|next|previous]"
        case .notesCreate: "Create a note. args: [text]"
        case .fileFind: "Find a file on the Mac. args: [query]"
        case .weather: "Weather now or for a day. args: [day]"
        case .systemInfo: "Facts about this Mac, the time and date. args: [battery|disk|apps|front|volume|time|date]"
        case .volumeSet: "Change the sound volume. args: [up|down|mute|unmute|0-100]"
        case .appControl: "Quit, hide or switch to a running app. args: [quit|hide|switch, app name]"
        case .windowControl: "Change the front window. args: [minimize|fullscreen|exit_fullscreen|close]"
        case .fileQuery: "Count, list, size or newest files of a folder. args: [count|list|size|recent, folder]"
        case .fileTrash: "Move matching files to the Trash (asks the user first). args: [what, folder]"
        case .clipboardRead: "Read the text on the clipboard. args: []"
        case .screenshot: "Take a screenshot to the Desktop. args: []"
        case .browserTabs: "Browser tabs. args: [list|current|close|switch, tab words]"
        case .shortcutRun: "Run one of the user's Shortcuts by name. args: [shortcut name]"
        case .uiClick: "Press a button or menu item in the app in front. args: [label or \"Menu > Item\"]"
        case .uiType: "Type text into the focused text field. args: [text]"
        case .uiKey: "Press a keyboard key in the app in front. args: [enter|tab|escape|space|backspace|up|down|left|right]"
        case .uiScroll: "Scroll the window in front. args: [up|down|top|bottom]"
        case .screenRead: "Answer about what is on the screen or selected (read, summarise, translate, explain). args: [question]"
        case .agentTask: "Do a multi-step job on the web in Aethera's own browser (find and compare, check a site, look something up and report back). args: [task]"
        case .research: "Research a company, person, product or market on the web and report back with sources (a short summary or a full report). args: [topic]"
        case .meetingNotes: "Record a call or meeting into notes: transcript, summary and action items. args: [start|stop]"
        case .dictationRecall: "Say what the user last dictated (typed by voice with the fn key). args: []"
        case .dictationRetype: "Type the user's last dictation again at the cursor. args: []"
        case .documentRead: "Answer about a Word, Excel, PowerPoint, PDF or CSV file (what is in it, totals, summary). args: [question with the file name]"
        case .appWindow: "Open the Aethera window (conversations, browser, Telegram, dictations, files, memory, skills). args: [section]"
        case .dashboardMake: "Make a dashboard (key numbers, chart, table) from an Excel or CSV file and open it. args: [file words]"
        case .textEdit: "Rewrite the SELECTED text in place (shorter, more formal, fix grammar, translate to …). args: [instruction]"
        case .memorySave: "Remember something the user tells you to remember. args: [text]"
        case .memoryForget: "Forget what you remembered about something. args: [topic]"
        case .memoryRecall: "Say what you remember (about a topic, or about the user). args: [topic or empty]"
        case .offRecord: "Stop writing anything down for 10 minutes. args: []"
        case .briefing: "Brief the user on their day: calendar, reminders due, unread Telegram chats and mail, weather. args: []"
        case .answer: "Answer a general question in words (no app action). args: [question]"
        }
    }
}

extension Intent {
    /// Tools that change something (create, send, set). The 2B router once picked calendar_create "17:00 Open the
    /// requested file" for a complaint about permissions (2026-11-13) — such routes need an explicit action verb.
    var hasSideEffects: Bool {
        [.reminderCreate, .calendarCreate, .timerSet, .telegramSend, .mailSend, .messageSend, .notesCreate, .fileTrash, .appControl,
         .windowControl, .volumeSet, .screenshot, .shortcutRun, .uiClick, .uiType, .uiKey, .uiScroll, .textEdit, .dictationRetype, .agentTask, .dashboardMake,
         // Opening a site or searching acts on the screen too: talking ABOUT my.telegram.org opened Telegram Web
         // (owner 2026-11-13 11:12, "it does things immediately, I was only asking").
         .browserOpen, .webSearch, .musicControl, .meetingNotes].contains(tool)
    }

    /// Destructive or outward actions: done only after the user says yes, decided here in code — never by the model
    /// (lesson from the Aethera audit: a model-set "confirmed" flag was bypassed in iliaPas5555's repo).
    var needsConfirmation: Bool { [.fileTrash, .telegramSend, .mailSend, .messageSend].contains(tool) }

    private static let actionVerb = try! NSRegularExpression(
        pattern: #"\b(remind|reminder|add|create|schedule|set|book|put|make|send|write|note|timer|wake me|email|mail|message|text|tell|скинь|кинь|пришли|сообщи|delete|remove|trash|run|shortcut|click|press|tap|choose|select|type|scroll|paste|вставь|rewrite|rephrase|shorten|translate|fix|перепиши|сократи|исправь|переведи|сделай|напечатай|набери|прокрути|листай|нажми|кликни|выбери|запусти|quit|close|hide|switch|minimi|full ?screen|volume|louder|quieter|mute|screenshot|напомни|напоминани|добавь|создай|запланируй|поставь|установи|отправь|напиши|запиши|заметк|таймер|разбуди|удали|выкинь|закрой|выйди|скрой|сверни|переключ|громк|тише|звук|скриншот|снимок)"#,
        options: [.caseInsensitive])

    /// Opening a site / searching / music need their own words — one shared list let "you open it … my calendar"
    /// create a calendar event (test, 2026-11-13).
    private static let browseVerb = try! NSRegularExpression(
        pattern: #"\b(open|launch|go to|show|search|find|google|look up|browse|check|compare|открой|зайди|перейди|покажи|найди|поищи|загугли|запусти|проверь|сравни|узнай)"#,
        options: [.caseInsensitive])
    private static let dashboardVerb = try! NSRegularExpression(
        pattern: #"\b(make|create|build|generate|draw|show|сделай|создай|построй|собери|нарисуй|покажи)"#,
        options: [.caseInsensitive])
    /// Recording a call starts or stops only on its own words — "what notes do I have?" must never start a recording.
    private static let notesVerb = try! NSRegularExpression(
        pattern: #"\b(record|recording|transcribe|take notes|taking notes|start|stop|end|finish|запиши|записывай|запись|веди|конспект|останови|законч|хватит запис)"#,
        options: [.caseInsensitive])
    private static let musicVerb = try! NSRegularExpression(
        pattern: #"\b(play|pause|resume|next|skip|previous|music|song|track|включи|выключи|пауз|следующ|предыдущ|музык|песн|трек)"#,
        options: [.caseInsensitive])

    /// The LLM's route, unless it would act without the user asking for that kind of action — then it becomes a
    /// question.
    func guarded(for command: String) -> Intent {
        // Telegram only when it was said: "Can you text Ali that …" went to Telegram after the router prompt grew.
        if tool == .telegramSend,
           command.range(of: #"(telegram|телеграм|телег|\btg\b)"#, options: [.regularExpression, .caseInsensitive]) == nil {
            return Intent(tool: .messageSend, args: args).guarded(for: command)
        }
        guard hasSideEffects else { return self }
        let verbs = [.browserOpen, .webSearch, .agentTask].contains(tool) ? Self.browseVerb
            : tool == .musicControl ? Self.musicVerb : tool == .dashboardMake ? Self.dashboardVerb
            : tool == .meetingNotes ? Self.notesVerb : Self.actionVerb
        let asked = verbs.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) != nil
        return asked ? self : Intent(tool: .answer, args: [command])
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
