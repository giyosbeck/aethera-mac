import Foundation

/// What Aethera knows about itself — kept current without anyone remembering to (owner 2026-11-13: "Aethera must know
/// everything about itself, and whatever we add later too — what it can and can't do"):
/// - what it can do comes from the tool list itself, so a new tool appears here the moment it exists;
/// - the rest of the app (dictation, notch, memory) and what it can't do are two short lists next to it;
/// - what's new is written into the app at every build from the feat/fix commit subjects (scripts/build.sh).
enum SelfKnowledge {
    /// "Create a reminder; Start a countdown timer; …" — every tool's description without its argument notes.
    static var tools: String {
        Tool.allCases.filter { $0 != .answer }
            .map { $0.promptDescription.replacingOccurrences(of: #"\s*(\(.*?\)\s*)?args:.*$"#, with: "",
                                                             options: .regularExpression) }
            .joined(separator: "; ")
    }

    static let alsoCan = "Besides commands: the user holds fn to dictate into any app (clean-up Raw, Light or "
        + "Polished; double-tap fn = hands-free); the notch shows a player for any media (YouTube too), a file shelf, timers, the next meeting with "
        + "Join, and every action as a card with Yes/No; you remember conversations for two days and facts the user "
        + "asks you to remember; you ignore 'Aethera' said by videos; you speak English and Russian; your thinking is the AI "
        + "connected in Settings → AI."

    static let limits = "You cannot: make phone calls; see what is in photos or videos; type passwords or card "
        + "details (the user does that part); read Telegram until it is connected in Settings; buy or pay anything "
        + "yourself; know live facts (news, prices) without opening a web page; run when the Mac is asleep; read "
        + "old .doc/.xls/.ppt files, scanned PDFs or Excel sheets after the first; edit or save Word/Excel files; "
        + "read more than the first part of a long document."

    /// The newest changes, from the build (one per line, newest first). Empty when running unbuilt (tests).
    static var whatsNew: [String] {
        guard let url = Bundle.main.url(forResource: "whatsnew", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// Always in the answer context: who Aethera is and the latest few changes.
    /// Skills as a person says them, grouped. A switch without `default`: a new tool doesn't compile until it has a
    /// group, so Aethera can't have a skill it doesn't know about.
    enum Group: CaseIterable {
        case time, messages, media, web, files, screen, memory, mac

        func phrase(_ l: SpokenLanguage) -> String {
            let ru = l == .russian
            switch self {
            case .time: return ru ? "таймеры, напоминания, календарь и погода" : "timers, reminders, your calendar and the weather"
            case .messages: return ru ? "сообщения и письма — с вашего подтверждения, чтение почты, Gmail и Telegram"
                : "messages and emails — after you confirm — and reading your mail, Gmail and Telegram"
            case .media: return ru ? "музыка и видео, громкость" : "music and videos, and the volume"
            case .web: return ru ? "приложения и сайты, поиск, задачи в моём браузере и исследования с отчётом"
                : "opening apps and sites, searching, web tasks in my own browser, and research with a report"
            case .files: return ru ? "поиск файлов, чтение Word, Excel и PDF и дашборды из таблиц"
                : "finding files, reading Word, Excel and PDF files, and dashboards from tables"
            case .screen: return ru ? "чтение экрана, правка выделенного текста, печать и клики за вас"
                : "reading your screen, rewriting selected text, typing and clicking for you"
            case .memory: return ru ? "заметки, записи звонков и то, что вы просите запомнить"
                : "notes, call notes, and remembering what you tell me"
            case .mac: return ru ? "время, заряд, место на диске и ваши Shortcuts" : "the time, battery, disk space and your Shortcuts"
            }
        }
    }

    /// What to say for each group (the Skills page of the window).
    static func examples(_ g: Group) -> [String] {
        switch g {
        case .time: ["Set a timer for 10 minutes", "Remind me at 6 to call Anvar", "What's on my calendar tomorrow?"]
        case .messages: ["Text Ali that I'm late", "Read my last Telegram messages from Zafar", "Any new emails?"]
        case .media: ["Play music", "Next song", "Pause the video"]
        case .web: ["Open YouTube", "Research the company Bridge II", "Find the cheapest flight to Istanbul and tell me"]
        case .files: ["What's the total in the sales Excel?", "Summarize contract.pdf", "Make a dashboard from sales"]
        case .screen: ["What's on my screen?", "Make this more formal", "Type it again"]
        case .memory: ["Remember that my car is parked on level 2", "What do you know about me?", "Write our conversation to my notes",
                       "Take notes of this call"]
        case .mac: ["What time is it?", "How much battery is left?", "Run my Morning shortcut"]
        }
    }

    static func title(_ g: Group) -> String {
        switch g {
        case .time: "Time and plans"
        case .messages: "Messages and mail"
        case .media: "Music and video"
        case .web: "Apps and the web"
        case .files: "Files"
        case .screen: "Your screen and text"
        case .memory: "Notes and memory"
        case .mac: "This Mac"
        }
    }

    static func symbol(_ g: Group) -> String {
        switch g {
        case .time: "clock"
        case .messages: "envelope"
        case .media: "play.circle"
        case .web: "globe"
        case .files: "doc.text"
        case .screen: "text.viewfinder"
        case .memory: "brain"
        case .mac: "laptopcomputer"
        }
    }

    static func group(_ t: Tool) -> Group? {
        switch t {
        case .reminderCreate, .timerSet, .calendarQuery, .calendarCreate, .weather, .briefing: .time
        case .telegramSend, .telegramRead, .mailReadLatest, .mailSend, .messageSend: .messages
        case .musicControl, .volumeSet: .media
        case .browserOpen, .webSearch, .agentTask, .research, .browserTabs, .appControl: .web
        case .fileFind, .fileQuery, .fileTrash, .documentRead, .dashboardMake: .files
        case .screenRead, .textEdit, .uiClick, .uiType, .uiKey, .uiScroll, .screenshot, .windowControl, .clipboardRead,
             .dictationRecall, .dictationRetype: .screen
        case .notesCreate, .meetingNotes, .memorySave, .memoryForget, .memoryRecall, .offRecord: .memory
        case .systemInfo, .shortcutRun, .appWindow: .mac
        case .answer: nil
        }
    }

    /// Every group that has at least one tool, in order.
    static var groups: [Group] {
        let used = Set(Tool.allCases.compactMap(group))
        return Group.allCases.filter(used.contains)
    }

    /// "Which commands can I use?" — said from code (short, complete, always current).
    static func spokenSkills(_ l: SpokenLanguage) -> String {
        let list = groups.map { $0.phrase(l) }.joined(separator: "; ")
        return l == .russian
            ? "Я умею: \(list). А если держать fn — диктую текст в любое приложение. Просто попросите своими словами."
            : "I can help with \(list). Hold fn and I'll type what you say into any app. Just ask in your own words."
    }

    /// `ai`: the connected service and model ("Claude (Anthropic), claude-opus-5-5"), or that none is connected.
    static func brief(ai: String) -> String {
        let news = whatsNew.prefix(4).joined(separator: "; ")
        return "Facts about yourself (you are Aethera, the assistant; the user is not Aethera): commands are understood "
            + "and replies worded by the AI the user connected in Settings (now: \(ai)), so what the user asks goes to "
            + "that service. Speech is recognised on this Mac by Telegram's tinyasr models, Telegram's tinylid tells "
            + "Uzbek, Russian and English apart, and the wake word, the voice and memory search also run on this Mac. "
            + "The app is Aethera, made by the owner's company." + (news.isEmpty ? "" : " Changed lately: \(news).")
    }

    /// For questions about Aethera itself or "can you …?": everything, so the answer is a fact, not a guess.
    static var full: String {
        // Groups, not every tool description: the full list (~2,700 chars) was cut by the context limit (2,600) and the
        // model answered "I know my limits…" (owner 2026-11-13 14:56).
        "What you can do: \(groups.map { $0.phrase(.english) }.joined(separator: "; ")). \(alsoCan) \(limits)"
    }
}
