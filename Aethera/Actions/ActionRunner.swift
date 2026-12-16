import AppKit

/// Executes a routed intent and returns what came of it: facts for the AI, and a line to say without it.
@MainActor
final class ActionRunner {
    private let brain: CommandBrain
    let timers = TimerCenter()
    /// `--selftest-requests`: notes what would be done and returns its facts; nothing is done on this Mac.
    var standIn: ((Intent, String, SpokenLanguage, CommandBrain) async -> Told)?
    /// How a video is found and a page opened; tests and timings put their own here, so nothing opens on this Mac.
    var findOnYouTube: (String) async -> YouTubeFinder.Found = YouTubeFinder.find
    var openPage: @MainActor (URL, SiteResolver.Browser) -> Void = BrowserOpener.open

    init(brain: CommandBrain) {
        self.brain = brain
    }

    /// The AI's answer, or — with no AI connected or reachable — a line saying which (never a guess).
    private func answered(_ question: String, _ l: SpokenLanguage, context: String) async -> Told {
        do { return Told(said: try await brain.answer(question, language: l, context: context)) } catch { return Told(said: Persona.aiTrouble(error, l)) }
    }

    /// `heardUzbek`: the request was heard in Uzbek (texts Aethera writes may be Uzbek; replies are never spoken in it).
    func run(_ intent: Intent, command: String, language l: SpokenLanguage,
             answerContext: String? = nil, heardUzbek: Bool = false) async -> Told {
        if let standIn, intent.tool != .answer { return await standIn(intent, command, l, brain) }
        switch intent.tool {
        case .browserOpen:
            // "Open my downloads" reaches here through the "open …" rule — a folder, not a website.
            if let folder = FileFinder.folder(in: intent.arg(0) ?? command) {
                NSWorkspace.shared.open(folder)
                return Told(said: Persona.opening(folder.lastPathComponent, l))
            }
            // An installed app beats a website — known sites too ("open Spotify" opened open.spotify.com, owner 14:15) —
            // unless the user said "site"/".com"/"in the browser".
            let target = intent.arg(0) ?? command
            if !AppLauncher.wantsWebsite(command),
               let app = AppLauncher.find(target) ?? AppLauncher.find(Conversation.core(command)
                   .replacingOccurrences(of: #"^(?i)(can you |please )?(open|launch|start|run|открой|запусти)\s+"#,
                                         with: "", options: .regularExpression)) {
                AppLauncher.open(app)
                return Told(said: Persona.opening(app.deletingPathExtension().lastPathComponent, l))
            }
            if !AppLauncher.wantsWebsite(command), !SiteResolver.isKnownSite(target),
               let name = AppLauncher.knownAppName(target) {
                return Told(said: Persona.notFound(Persona.pick(l, ru: "приложение \(name) на этом Mac",
                                                                uz: "bu Macʼdagi \(name) ilovasi", en: "the \(name) app on this Mac"), l))
            }
            guard let url = SiteResolver.url(for: intent.arg(0) ?? command) else { return Told(said: Persona.failed(l)) }
            BrowserOpener.open(url, in: SiteResolver.browser(in: command))
            if let q = SiteResolver.searchQuery(url) { return Told(said: Persona.searching(q, l)) }
            return Told(said: Persona.opening(SiteResolver.displayName(for: url), l))

        case .musicControl:
            guard let action = MediaControl.action(intent.arg(0) ?? "play") else { return Told(l, Persona.playerUntouched) }
            // Full screen is the YouTube player's own key (moved here from the window commands, 2026-12-14).
            if action == "fullscreen" {
                return await ComputerActions.youtubeKey(action, l) ?? Told(l, Persona.fullScreenOnlyYouTube)
            }
            if ComputerActions.mentionsVideo(command), !MediaAdapter.shared.hasMedia,
               let done = await ComputerActions.youtubeKey(action, l) { return done }
            guard await MediaControl.send(action, command: command) else { return Told(said: Persona.nothingToPlay(action, l)) }
            return Told(said: Persona.music(action, l))

        case .youtubePlay:
            let words = intent.arg(0) ?? command
            let browser = SiteResolver.browser(in: command)
            let found = await findOnYouTube(words)
            let page = switch found {
            case .video(let url), .channel(let url, _): url
            case .nothing: ContextRouter.searchURL(host: "youtube.com", query: words)
            }
            guard let page else { return Told(said: Persona.failed(l)) }
            openPage(page, browser)
            var title: String?
            if case .video(let url) = found { title = await YouTubeFinder.title(of: url) }
            let name = title
            return Told(l) { Persona.youTube(words, found, title: name, command: command, $0) }

        case .timerSet:
            let spoken = intent.arg(0) ?? command
            guard let seconds = TimeParser.duration(spoken) else { return Told(said: Persona.didNotCatch(l)) }
            timers.start(seconds: seconds, language: l)
            return Told(said: Persona.timerSet(spoken, seconds: seconds, l))

        case .answer, .speakLanguage, .endTalk, .noise:
            if let exact = SmallTalk.reply(command, l) { return Told(said: exact) }
            return await answered(command, l, context: answerContext ?? AssistantController.nowLine())

        case .appWindow:
            guard let window = MainWindowController.shared else { return Told(l, Persona.windowNotReady) }
            let section = AppSection(rawValue: (intent.arg(0) ?? "").lowercased()) ?? .conversations
            window.present(section)
            return Told(l) { Persona.window(section, $0) }

        case .documentRead:
            // Files: the text (or, for a table, totals computed in code) goes to the speaking model as facts.
            let spoken = intent.arg(0) ?? command
            guard let url = await DocumentLocator.locate(spoken) else { return Told(said: Persona.whichFile(l)) }
            guard let doc = await Task.detached(operation: { DocumentReader.read(url) }).value else {
                return Told(l) { Persona.cannotRead(url.lastPathComponent, $0) }
            }
            guard !DocumentReader.facts(doc).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return Told(l) { Persona.noText(doc.name, $0) }
            }
            let context = [answerContext ?? AssistantController.nowLine(), DocumentReader.context(doc)].joined(separator: " · ")
            return await answered(spoken, l, context: context)

        case .dashboardMake:
            let spoken = intent.arg(0) ?? command
            guard let url = await DocumentLocator.locate(spoken) else { return Told(said: Persona.whichFile(l)) }
            let language = DashboardMaker.Language.of(request: spoken, reply: l, heardUzbek: heardUzbek)
            guard let made = await Task.detached(operation: {
                DocumentReader.read(url).flatMap { DashboardMaker.make($0, language: language) }
            }).value else {
                return Told(l) { Persona.noTable(url.lastPathComponent, $0) }
            }
            BrowserOpener.open(made.url, in: SiteResolver.browser(in: command))
            let folder = made.url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory() + "/", with: "")
            return Told(l) { Persona.dashboard(url.lastPathComponent, rows: made.rows, chart: made.chart, folder: folder, $0) }

        case .webSearch:
            let query = intent.arg(0) ?? command
            guard let url = SiteResolver.search(query) else { return Told(said: Persona.failed(l)) }
            BrowserOpener.open(url, in: SiteResolver.browser(in: command))
            return Told(said: Persona.searching(query, l))

        case .fileFind:
            let spoken = intent.arg(0) ?? command
            if let folder = FileFinder.folder(in: spoken) {
                NSWorkspace.shared.open(folder)
                return Told(said: Persona.opening(folder.lastPathComponent, l))
            }
            let words = FileFinder.keywords(spoken)
            let scope = FileFinder.folder(in: command)  // "in my downloads folder I had a portrait…"
            guard let found = await FileFinder.find(words, in: scope) else {
                let said = words.joined(separator: " ")
                return Told(said: scope.map { Persona.notFound(said, in: $0.lastPathComponent, l) } ?? Persona.notFound(said, l))
            }
            NSWorkspace.shared.activateFileViewerSelecting([found])
            return Told(said: Persona.found(found.lastPathComponent, l))

        case .systemInfo:
            switch (intent.arg(0) ?? "").lowercased() {
            case "battery": return ComputerActions.battery(l)
            case "disk": return ComputerActions.disk(l)
            case "front": return ComputerActions.frontmost(l)
            case "time", "date": return Told(said: Persona.now(.now, date: intent.arg(0) == "date", l))
            case "volume":
                let percent = ComputerActions.volume().map { Int(($0 * 100).rounded()) }
                return Told(l) { Persona.volume(percent, $0) }
            default: return ComputerActions.runningApps(l)
            }
        case .volumeSet: return ComputerActions.setVolume(intent.arg(0) ?? command, l)
        case .appControl: return ComputerActions.app(intent.arg(0) ?? "switch", intent.arg(1) ?? command, l)
        case .fileQuery:
            let question = [intent.arg(0) ?? command, intent.arg(2)].compactMap { $0 }.joined(separator: " ")
            return ComputerActions.files(question, intent.arg(1) ?? command, command: command, l)
        }
    }
}
