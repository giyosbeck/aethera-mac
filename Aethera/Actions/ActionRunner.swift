import AppKit

/// Executes a routed intent and returns what Aethera should say. Telegram, Mail and Notes arrive in F3/F4; until
/// then Aethera says so honestly instead of pretending.
@MainActor
final class ActionRunner {
    private let brain: CommandBrain
    private let pim = PIMActions()
    let location = LocationProvider.shared
    let timers = TimerCenter()

    init(brain: CommandBrain) {
        self.brain = brain
    }

    func run(_ intent: Intent, command: String, language l: SpokenLanguage,
             preparedAnswer: Task<String, Error>? = nil, answerContext: String? = nil) async -> String {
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
                return Persona.notFound("the \(name) app on this Mac", l)
            }
            guard let url = SiteResolver.url(for: intent.arg(0) ?? command) else { return Persona.failed(l) }
            BrowserOpener.open(url, in: SiteResolver.browser(in: command))
            if let q = SiteResolver.searchQuery(url) { return Persona.searching(q, l) }
            return Persona.opening(SiteResolver.displayName(for: url), l)

        case .musicControl:
            let action = intent.arg(0) ?? "play"
            if ComputerActions.mentionsVideo(command), !MediaAdapter.shared.hasMedia,
               let done = await ComputerActions.youtubeKey(action) { return done }
            await MediaControl.send(action, command: command)
            return Persona.music(action, l)

        case .timerSet:
            let spoken = intent.arg(0) ?? command
            guard let seconds = TimeParser.duration(spoken) else { return Persona.didNotCatch(l) }
            timers.start(seconds: seconds, language: l)
            return Persona.timerSet(spoken, l)

        case .reminderCreate:
            let when = intent.arg(0).flatMap { TimeParser.date($0) }
            let text = intent.arg(1) ?? intent.arg(0) ?? command
            do {
                try await pim.createReminder(title: text, due: when)
                return Persona.reminderSet(text, at: when.map { Self.spokenTime($0, l) }, l)
            } catch {
                PIMActions.openPrivacy("Privacy_Reminders")
                return Persona.needsPermission(l == .russian ? "напоминаниям" : "Reminders", l)
            }

        case .calendarQuery:
            let dayText = intent.arg(0) ?? "today"
            let day = DayParser.day(dayText)
            do {
                let events = try await pim.events(on: day)
                return Persona.calendar(events, day: dayText, l)
            } catch {
                PIMActions.openPrivacy("Privacy_Calendars")
                return Persona.needsPermission(l == .russian ? "календарю" : "your Calendar", l)
            }

        case .weather:
            let day = Int(intent.arg(0) ?? "0") ?? 0
            let loc = await location.location() ?? LocationProvider.tashkent
            let city = await location.cityName(for: loc, language: l) ?? (l == .russian ? "Ташкенте" : "Tashkent")
            do {
                let report = try await WeatherService.fetch(loc)
                return WeatherService.sentence(report, day: day, city: city, l)
            } catch {
                WeatherService.openWeatherApp()
                return l == .russian ? "Сервис погоды недоступен, открыл Погоду." : "Weather service unreachable — opened Weather."
            }

        case .briefing:
            return await Briefing.collect(language: l).spoken(l)

        case .answer:
            if let exact = SmallTalk.reply(command, l) { return exact }
            if let prepared = preparedAnswer, let a = try? await prepared.value, !a.isEmpty { return a }
            let answer = try? await brain.answer(command, language: l,
                                                 context: answerContext ?? location.contextLine())
            return answer.flatMap { $0.isEmpty ? nil : $0 } ?? Persona.didNotCatch(l)

        case .agentTask:
            return "The web job runs in the background."  // started by the turn (AssistantAgent)
        case .research:
            return "The research runs in the background."  // started by the turn (AssistantResearch)
        case .meetingNotes:
            return "Notes are started and stopped by the turn."  // AssistantNotes
        case .dictationRecall:
            guard let d = DictationHistory.shared.last else { return "Nothing has been dictated since Aethera started." }
            return "You dictated into \(d.app): \(d.text)"
        case .dictationRetype:
            guard let d = DictationHistory.shared.last else { return "Nothing has been dictated since Aethera started." }
            return await UIControl.type(d.text)
        case .textEdit:
            // Edit Mode: the selection, rewritten by the speaking model, typed over the selection (⌘Z undoes it).
            guard let selected = UIControl.selectedText() else {
                return "Nothing is selected in \(UIControl.frontAppName); select the text first, then ask."
            }
            guard selected.count <= 2500 else { return "That selection is too long; select up to a few paragraphs." }
            guard let edited = await brain.rewrite(selected, instruction: intent.arg(0) ?? command) else {
                return "Couldn't rewrite it right now."
            }
            if UIControl.selectionIsEditable() {
                do {
                    try await TextInserter.insert(edited)
                    return "Replaced the selected text; Command-Z undoes it. New text: \(edited.prefix(80))."
                } catch {
                    return "Couldn't replace the text — it may be a password field."
                }
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(edited, forType: .string)
            return "That text can't be edited here, so the rewritten version is on the clipboard."

        case .screenRead:
            // Aethera's own browser is in view (the island) or named: read its page, not the app behind it.
            if AgentBrowser.shared.isOpen, AgentBrowser.shared.model?.browserOpen == true
                || SiteResolver.browser(in: command) == .own,
               let page = await AgentPage.observe() {
                let text = (page.els.map(\.label).joined(separator: " · ") + " " + page.text).prefix(ScreenContext.budget)
                let context = [answerContext ?? location.contextLine(), "On Aethera's own browser page \"\(page.title)\" "
                    + "(\(page.url)) — answer from this, don't invent what isn't there: \(text)"].joined(separator: " · ")
                let answer = try? await brain.answer(intent.arg(0) ?? command, language: l, context: context)
                return answer.flatMap { $0.isEmpty ? nil : $0 } ?? Persona.didNotCatch(l)
            }
            switch await ScreenContext.read() {
            case .failure(.needsScreenRecording):
                return "This app shows no text to read; Screen Recording permission is needed (the request is open)."
            case .failure:
                return "Couldn't read anything in \(UIControl.frontAppName)."
            case .success(let screen):
                let context = [answerContext ?? location.contextLine(), ScreenContext.contextLine(screen)]
                    .joined(separator: " · ")
                let answer = try? await brain.answer(intent.arg(0) ?? command, language: l, context: context)
                return answer.flatMap { $0.isEmpty ? nil : $0 } ?? Persona.didNotCatch(l)
            }

        case .appWindow:
            guard let window = MainWindowController.shared else { return "The Aethera window isn't ready yet." }
            window.present(AppSection(rawValue: intent.arg(0) ?? "") ?? .conversations)
            return "Opened the Aethera window."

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
            let context = [answerContext ?? location.contextLine(), DocumentReader.context(doc)].joined(separator: " · ")
            let answer = try? await brain.answer(spoken, language: l, context: context)
            return answer.flatMap { $0.isEmpty ? nil : $0 } ?? Persona.didNotCatch(l)

        case .dashboardMake:
            let spoken = intent.arg(0) ?? command
            guard let url = await DocumentLocator.locate(spoken) else { return Persona.whichFile(l) }
            guard let made = await Task.detached(operation: {
                DocumentReader.read(url).flatMap { DashboardMaker.make($0) }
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

        case .calendarCreate:
            guard let start = intent.arg(0).flatMap({ TimeParser.date($0) }) else { return Persona.didNotCatch(l) }
            let title = intent.arg(1) ?? command
            do {
                try await pim.createEvent(title: title, start: start)
                return Persona.eventCreated(title, at: Self.spokenTime(start, l), l)
            } catch {
                PIMActions.openPrivacy("Privacy_Calendars")
                return Persona.needsPermission(l == .russian ? "календарю" : "your Calendar", l)
            }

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
        case .windowControl:
            let action = ComputerActions.windowAction(intent.arg(0) ?? "minimize", command: command)
            if action.hasSuffix("fullscreen"), ComputerActions.mentionsVideo(command),
               let done = await ComputerActions.youtubeKey("fullscreen") { return done }
            return ComputerActions.window(action)
        case .fileQuery: return ComputerActions.files(intent.arg(0) ?? command, intent.arg(1) ?? command, command: command)
        case .clipboardRead: return ComputerActions.clipboard()
        case .screenshot: return ComputerActions.screenshot()
        case .fileTrash:
            return "Moving files to the Trash needs your yes first."  // the turn asks; see AssistantTurns

        case .memorySave, .memoryForget, .memoryRecall, .offRecord:
            return "Memory commands are handled in the conversation."  // see AssistantTurns.memoryTurn
        case .uiClick:  // handled in the turn (it may need a yes); direct use presses only harmless labels
            let label = intent.arg(0) ?? command
            guard let target = await UIControl.find(label) else { return "Couldn't find \(label) in \(UIControl.frontAppName)." }
            return UIControl.isRisky(target.title) ? "Pressing \(target.title) needs your yes first."
                : await UIControl.press(target)
        case .uiType: return await UIControl.type(intent.arg(0) ?? "")
        case .uiKey:  // Enter in a chat app sends a message — the turn asks first (see AssistantTurns)
            return UIControl.pressKey(intent.arg(0) ?? "")
        case .uiScroll: return UIControl.scroll(intent.arg(0) ?? "down")
        case .browserTabs:
            if intent.arg(0) == "close-own" {
                guard AgentBrowser.shared.isOpen else {
                    return "My browser isn't open. To quit your own browser, say which one: quit Chrome or quit Safari."
                }
                AgentBrowser.shared.close()
                return "Closed my browser."
            }
            return await ScriptActions.tabs(intent.arg(0) ?? "list", intent.arg(1) ?? command)
        case .shortcutRun: return await ScriptActions.runShortcut(intent.arg(0) ?? command)
        case .notesCreate: return await ScriptActions.createNote(intent.arg(0) ?? command)
        case .mailReadLatest:
            // Gmail connected directly (IMAP) answers every mail question; the Gmail page is only the fallback.
            if GmailDirect.isSetUp {
                if let q = intent.arg(0), !q.isEmpty { return await GmailDirect.search(q) }
                return await GmailDirect.latest()
            }
            if GmailReader.isAboutGmail(command) {
                if let q = intent.arg(0), !q.isEmpty { return await GmailReader.search(q) }
                return await GmailReader.latest()
            }
            return await ScriptActions.latestMail()

        case .mailSend, .messageSend, .telegramSend:
            return "Sending needs your yes first."  // the turn resolves the contact and asks; see AssistantTurns
        case .telegramRead:
            return "Reading Telegram messages needs the full Telegram connection, which isn't set up yet."
        }
    }

    /// "tomorrow at 9:00" / "завтра в 09:00" — how a due time is read back.
    nonisolated static func spokenTime(_ date: Date, _ l: SpokenLanguage, now: Date = .now) -> String {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: l == .russian ? "ru_RU" : "en_GB")
        fmt.dateFormat = "HH:mm"
        let time = fmt.string(from: date)
        if cal.isDate(date, inSameDayAs: now) { return l == .russian ? "сегодня в \(time)" : "today at \(time)" }
        if let t = cal.date(byAdding: .day, value: 1, to: now), cal.isDate(date, inSameDayAs: t) {
            return l == .russian ? "завтра в \(time)" : "tomorrow at \(time)"
        }
        fmt.dateFormat = l == .russian ? "d MMMM 'в' HH:mm" : "d MMMM 'at' HH:mm"
        return fmt.string(from: date)
    }
}
