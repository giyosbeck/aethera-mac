import Foundation

/// Every action Aethera can route a spoken command to. The F0 benchmark (its bench/router_spec.py went 2026-12-15) had
/// a longer list: reminders, calendar, mail, messages, notes, weather, Shortcuts, call notes, research and the web
/// agent, and the screen, window, tab, clipboard, Trash, memory and dictation-recall commands were removed on 2026-12-14.
enum Tool: String, CaseIterable, Codable, Sendable {
    case timerSet = "timer_set"
    case browserOpen = "browser_open"
    case webSearch = "web_search"
    case youtubePlay = "youtube_play"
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
    case speakLanguage = "speak_language"
    case endTalk = "end_talk"
    case noise

    /// Part of the conversation itself: nothing on the Mac is done.
    var isTalk: Bool { [.answer, .speakLanguage, .endTalk, .noise].contains(self) }

    /// One-line description shown to the model in the system prompt.
    var promptDescription: String {
        switch self {
        case .timerSet: "Start a countdown timer (it only rings: \"remind me to…\" is answer). args: [duration in digits: 10 min, 45 sec, 1 h 20 min]"
        case .browserOpen: "Open an app, a website or a folder. args: [its name]"
        case .webSearch: "Search the web in the user's browser. args: [query]"
        case .youtubePlay: "Find a song, artist, kind of music or video on YouTube by name or topic and open it. args: [what to find]"
        case .musicControl: "Control what the player already has: resume, pause, next, previous; a YouTube video's full screen. args: [play|pause|next|previous|fullscreen]"
        case .fileFind: "Find a file on the Mac. args: [words of its name]"
        case .systemInfo: "Facts about this Mac, the time and date. args: [battery|disk|apps|front|volume|time|date]"
        case .volumeSet: "Change the sound volume. args: [up|down|mute|unmute|0-100]"
        case .appControl: "Quit or hide an app. args: [quit|hide, app name]"
        case .fileQuery: "Count, list, size or newest files of a folder. args: [count|list|size|recent, Downloads|Documents|Desktop|Pictures|Movies, kind of file if one is named]"
        case .documentRead: "Answer about a Word, Excel, PowerPoint, PDF or CSV file (what is in it, totals, summary). args: [question with the file name]"
        case .appWindow: "Open Aethera's own window. args: [conversations|dictations|dashboards|memory|skills]"
        case .dashboardMake: "Make a dashboard (key numbers, chart, table) from an Excel or CSV file and open it. args: [words of the file's name or its subject]"
        case .answer: "Answer in words; nothing is done. args: []"
        case .speakLanguage: "Listen and talk in another language from now on. args: [russian|english|uzbek|all]"
        case .endTalk: "The user wants Aethera itself to be quiet, or ends the conversation. args: [quiet|bye]"
        case .noise: "Background speech or a cut-off piece that means nothing, even read together with the earlier lines. args: []"
        }
    }
}

/// A routed command: which tool, with which string arguments.
struct Intent: Equatable, Sendable {
    let tool: Tool
    let args: [String]
    /// What else was asked for in the same sentence, in order ("pause the music and set a timer for 10 minutes").
    var then: [Intent] = []

    func arg(_ i: Int) -> String? { args.indices.contains(i) ? args[i] : nil }

    /// Parses the router's compact JSON `{"t": "...", "a": [...], "then": {...}}`. Returns nil for anything else.
    static func parse(json: String) -> Intent? {
        guard let data = json.data(using: .utf8) else { return nil }
        let all = list(try? JSONSerialization.jsonObject(with: data))
        // A sentence with a command in it is that command; the talk around it needs no answer of its own.
        let actions = all.filter { !$0.tool.isTalk }
        guard let first = actions.first else { return all.first { $0.tool != .answer && $0.tool != .noise } ?? all.first }
        return Intent(tool: first.tool, args: first.args, then: Array(actions.dropFirst().prefix(2)))
    }

    private static func list(_ json: Any?) -> [Intent] {
        guard let obj = json as? [String: Any], let t = obj["t"] as? String, let tool = Tool(rawValue: t) else { return [] }
        let args = (obj["a"] as? [Any])?.compactMap { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue } ?? []
        return [Intent(tool: tool, args: args)] + list(obj["then"])
    }
}
