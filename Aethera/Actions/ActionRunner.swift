import AppKit

/// Executes a routed intent and returns what Aethera should say.
@MainActor
final class ActionRunner {
    private let brain: CommandBrain
    let timers = TimerCenter()
    /// `--selftest-requests`: notes what would be done and returns its facts; nothing is done on this Mac.
    var standIn: ((Intent, String, SpokenLanguage, CommandBrain) async -> String)?

    init(brain: CommandBrain) {
        self.brain = brain
    }

    /// The AI's answer, or — with no AI connected or reachable — a line saying which (never a guess).
    private func answered(_ question: String, _ l: SpokenLanguage, context: String) async -> String {
        do { return try await brain.answer(question, language: l, context: context) } catch { return Persona.aiTrouble(error, l) }
    }

    /// `heardUzbek`: the request was heard in Uzbek (texts Aethera writes may be Uzbek; replies are never spoken in it).
    func run(_ intent: Intent, command: String, language l: SpokenLanguage,
             answerContext: String? = nil, heardUzbek: Bool = false) async -> String {
        if let standIn, intent.tool != .answer { return await standIn(intent, command, l, brain) }
        switch intent.tool {
        case .browserOpen:
            // "Open my downloads" reaches here through the "open …" rule — a folder, not a website.
            if let folder = FileFinder.folder(in: intent.arg(0) ?? command) {
                NSWorkspace.shared.open(folder)
                return Persona.opening(folder.lastPathComponent, l)
            }
            // An installed app beats a website — known sites too ("open Spotify" opened open.spotify.com, owner 14:15) —
            // unless the user said "site"/".com"/"in the browser".
            let target = intent.arg(0) ?? command
            if !AppLauncher.wantsWebsite(command),
               let app = AppLauncher.find(target) ?? AppLauncher.find(Conversation.core(command)
                   .replacingOccurrences(of: #"^(?i)(can you |please )?(open|launch|start|run|открой|запусти)\s+"#,
                                         with: "", options: .regularExpression)) {
                AppLauncher.open(app)
                return Persona.opening(app.deletingPathExtension().lastPathComponent, l)
            }
            if !AppLauncher.wantsWebsite(command), !SiteResolver.isKnownSite(target),
               let name = AppLauncher.knownAppName(target) {
                return Persona.notFound(Persona.pick(l, ru: "приложение \(name) на этом Mac",
                                                     uz: "bu Macʼdagi \(name) ilovasi", en: "the \(name) app on this Mac"), l)
            }
            guard let url = SiteResolver.url(for: intent.arg(0) ?? command) else { return Persona.failed(l) }
            BrowserOpener.open(url, in: SiteResolver.browser(in: command))
            if let q = SiteResolver.searchQuery(url) { return Persona.searching(q, l) }
            return Persona.opening(SiteResolver.displayName(for: url), l)

        case .musicControl:
            guard let action = MediaControl.action(intent.arg(0) ?? "play") else { return "Nothing was done to the player." }
            // Full screen is the YouTube player's own key (moved here from the window commands, 2026-12-14).
            if action == "fullscreen" {
                return await ComputerActions.youtubeKey(action)
                    ?? "Full screen works for a YouTube video open in Chrome or Safari in front."
            }
            if ComputerActions.mentionsVideo(command), !MediaAdapter.shared.hasMedia,
               let done = await ComputerActions.youtubeKey(action) { return done }
            guard await MediaControl.send(action, command: command) else { return Persona.nothingToPlay(action, l) }
            return Persona.music(action, l)

        case .youtubePlay:
            let words = intent.arg(0) ?? command
            let browser = SiteResolver.browser(in: command)
            let video = await YouTubeFinder.find(words)
            guard let page = video ?? ContextRouter.searchURL(host: "youtube.com", query: words) else { return Persona.failed(l) }
            BrowserOpener.open(page, in: browser)
            var title: String?
            if let video { title = await YouTubeFinder.title(of: video) }
            return YouTubeFinder.facts(words, found: video != nil, title: title, command: command)

        case .timerSet:
            let spoken = intent.arg(0) ?? command
            guard let seconds = TimeParser.duration(spoken) else { return Persona.didNotCatch(l) }
            timers.start(seconds: seconds, language: l)
            return Persona.timerSet(spoken, seconds: seconds, l)

        case .answer, .speakLanguage, .endTalk, .noise:
            if let exact = SmallTalk.reply(command, l) { return exact }
            return await answered(command, l, context: answerContext ?? AssistantController.nowLine())

        case .appWindow:
            guard let window = MainWindowController.shared else { return "The Aethera window isn't ready yet." }
            let section = AppSection(rawValue: (intent.arg(0) ?? "").lowercased()) ?? .conversations
            window.present(section)
            return "Opened the Aethera window at \(section.rawValue)."

        case .documentRead:
            // Files: the text (or, for a table, totals computed in code) goes to the speaking model as facts.
            let spoken = intent.arg(0) ?? command
            guard let url = await DocumentLocator.locate(spoken) else { return Persona.whichFile(l) }
            guard let doc = await Task.detached(operation: { DocumentReader.read(url) }).value else {
                return "Couldn't read \(url.lastPathComponent)."
            }
            guard !DocumentReader.facts(doc).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return "\(doc.name) has no text to read (maybe a scanned PDF)."
            }
            let context = [answerContext ?? AssistantController.nowLine(), DocumentReader.context(doc)].joined(separator: " · ")
            return await answered(spoken, l, context: context)

        case .dashboardMake:
            let spoken = intent.arg(0) ?? command
            guard let url = await DocumentLocator.locate(spoken) else { return Persona.whichFile(l) }
            let language = DashboardMaker.Language.of(request: spoken, reply: l, heardUzbek: heardUzbek)
            guard let made = await Task.detached(operation: {
                DocumentReader.read(url).flatMap { DashboardMaker.make($0, language: language) }
            }).value else {
                return "\(url.lastPathComponent) has no table to make a dashboard from — it needs an Excel or CSV file."
            }
            BrowserOpener.open(made.url, in: SiteResolver.browser(in: command))
            return made.facts

        case .webSearch:
            let query = intent.arg(0) ?? command
            guard let url = SiteResolver.search(query) else { return Persona.failed(l) }
            BrowserOpener.open(url, in: SiteResolver.browser(in: command))
            return Persona.searching(query, l)

        case .fileFind:
            let spoken = intent.arg(0) ?? command
            if let folder = FileFinder.folder(in: spoken) {
                NSWorkspace.shared.open(folder)
                return Persona.opening(folder.lastPathComponent, l)
            }
            let words = FileFinder.keywords(spoken)
            let scope = FileFinder.folder(in: command)  // "in my downloads folder I had a portrait…"
            guard let found = await FileFinder.find(words, in: scope) else {
                return Persona.notFound(words.joined(separator: " ") + (scope.map { " in \($0.lastPathComponent)" } ?? ""), l)
            }
            NSWorkspace.shared.activateFileViewerSelecting([found])
            return Persona.found(found.lastPathComponent, l)

        case .systemInfo:
            switch (intent.arg(0) ?? "").lowercased() {
            case "battery": return ComputerActions.battery()
            case "disk": return ComputerActions.disk()
            case "front": return ComputerActions.frontmost()
            case "time", "date": return Persona.now(.now, date: intent.arg(0) == "date", l)
            case "volume": return ComputerActions.volume().map { "Volume is at \(Int(($0 * 100).rounded()))%." }
                ?? "Couldn't read the volume."
            default: return ComputerActions.runningApps()
            }
        case .volumeSet: return ComputerActions.setVolume(intent.arg(0) ?? command)
        case .appControl: return ComputerActions.app(intent.arg(0) ?? "switch", intent.arg(1) ?? command)
        case .fileQuery:
            let question = [intent.arg(0) ?? command, intent.arg(2)].compactMap { $0 }.joined(separator: " ")
            return ComputerActions.files(question, intent.arg(1) ?? command, command: command)
        }
    }
}
