import AppKit

/// `--selftest-requests FILE… [--shard K/N] [--only ID]`: what people ask, judged by what came of it. Each request goes
/// through the real conversation code as if it had just been heard — the filters, the rules, the connected AI, the
/// wording — with two stand-ins: the words are given instead of recognised, and `ActionRunner` does nothing on this
/// Mac; it writes down what it was told to do and answers with what would have come of it. One JSON line per turn:
/// what was done, the reply, and how the turn was logged. `bench/voice_requests.py` runs it and scores the lines.
///
/// `--voice`: the same end to end — the words spoken by the voice of their language into the microphone's place, in real
/// time, with the noise or the pause a case asks for. `--hear`: only what each recogniser makes of them (no AI request).
///
/// Why: the older benches (94 clean one-line phrases) checked only which tool the AI named, and stayed at 100 % while
/// the owner's requests were thrown away after that step and then promised in words (2026-12-15).
@MainActor
enum RequestSelfTest {
    struct Turn: Decodable { let say: String }
    struct Case: Decodable {
        let id: String
        let lang: String
        let say: String?
        let turns: [Turn]?
        /// `--voice`: how far the speech is above the noise in dB, and a pause in the middle of it in seconds.
        let noise: Float?
        let pause: Float?
        /// `--hear`: a recording to use in place of the voice (an accent the bundled voices don't have).
        let clip: String?
        var said: [String] { say.map { [$0] } ?? (turns ?? []).map(\.say) }
    }

    static func run(_ args: [String]) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let value = { (flag: String) in args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        let files = args.filter { $0.hasSuffix(".jsonl") }
        let shard = (value("--shard") ?? "0/1").split(separator: "/").compactMap { Int($0) }, only = value("--only")
        let cases = files.flatMap { file in
            ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").split(separator: "\n")
                .compactMap { try? JSONDecoder().decode(Case.self, from: Data($0.utf8)) }
        }.enumerated().filter { i, c in (only.map { c.id.hasPrefix($0) } ?? true) && i % shard[1] == shard[0] }.map(\.element)
        if args.contains("--hear") { return await hear(cases) }
        let voice = args.contains("--voice")
        guard let config = LLMConfig.current() else { print(#"{"error":"no AI connected"}"#); return }
        print(TurnLatencySelfTest.line(["provider": config.provider.rawValue, "model": config.model, "cases": cases.count]))
        NSSound(named: "Tink")?.volume = 0  // the conversation's opening sound
        LLMUsage.shared.caches = true
        guard let stage = Stage(voice: voice) else { print(#"{"error":"stage"}"#); return }
        for c in cases {
            stage.newConversation(c.lang)
            for (i, said) in c.said.enumerated() {
                var clip: TurnLatencySelfTest.Clip?
                if voice {
                    clip = await spoken(said, c.lang, noise: c.noise, pause: c.pause)
                    guard clip != nil else { print(TurnLatencySelfTest.line(["id": c.id, "turn": i, "say": said, "error": "no clip"])); continue }
                }
                let row = await stage.turn(said, clip)
                print(TurnLatencySelfTest.line(["id": c.id, "turn": i, "say": said].merging(row) { a, _ in a }))
            }
        }
        print(TurnLatencySelfTest.line(["usage": LLMUsage.shared.totals]))
    }

    static func language(_ code: String) -> SpokenLanguage { code == "uz" ? .uzbek : code == "ru" ? .russian : .english }

    private static func spoken(_ said: String, _ lang: String, noise: Float?, pause: Float?) async -> TurnLatencySelfTest.Clip? {
        guard let clip = await TurnLatencySelfTest.Clip(said, voice: language(lang)) else { return nil }
        var s = clip.samples, end = clip.speechEnd
        // He stops to think between two words of one sentence, said as one: where the recogniser hears the gap nearest
        // the middle.
        if let pause, let heard = try? await TinyASR.shared.transcribe(s, model: lang == "uz" ? .uzbek : .russianEnglish),
           let gap = zip(heard.words, heard.words.dropFirst()).map({ ($0.endTime + $1.startTime) / 2 })
               .min(by: { abs($0 * 16_000 - Double(end) / 2) < abs($1 * 16_000 - Double(end) / 2) }) {
            let silence = [Float](repeating: 0, count: Int(pause * 16_000))
            s.insert(contentsOf: silence, at: min(s.count, Int(gap * 16_000)))
            end += silence.count
        }
        if let noise {  // a low rumble like a fan's or a street's, as loud as asked
            var level: Float = 0
            let hum = s.map { _ in level = 0.97 * level + Float.random(in: -1...1); return level }
            let gain = AudioRecorder.rms(s) / max(AudioRecorder.rms(hum), 1e-6) * powf(10, -noise / 20)
            s = zip(s, hum).map { $0 + $1 * gain }
            return TurnLatencySelfTest.Clip(samples: s, speechEnd: end)
        }
        return TurnLatencySelfTest.Clip(samples: s, speechEnd: end)
    }

    /// What Uzbek mode has to decide on, for each request: both models' words, tinylid's guess, and the decision.
    private static func hear(_ cases: [Case]) async {
        let transcriber = Transcriber(), engine = AutoDictationEngine(russianEnglish: transcriber, uzbek: UzbekTranscriber())
        for c in cases {
            for (i, said) in c.said.enumerated() {
                var clip = c.clip.flatMap { AudioSelfTest.load(URL(fileURLWithPath: $0)) }.map { TurnLatencySelfTest.Clip(samples: $0, speechEnd: $0.count) }
                if c.clip == nil { clip = await spoken(said, c.lang, noise: c.noise, pause: c.pause) }
                guard let clip else { continue }
                let ruEn = try? await transcriber.transcribe(clip.samples), uz = await engine.uzbekOnly(clip.samples)
                let lid = await AutoDictationEngine.language(clip.samples)
                print(TurnLatencySelfTest.line([
                    "id": c.id, "turn": i, "lang": c.lang, "say": said, "ru_en": ruEn?.text ?? "", "uz": uz?.text ?? "",
                    "as_ru": (try? await transcriber.transcribe(clip.samples, only: .russian))?.text ?? "",
                    "as_en": (try? await transcriber.transcribe(clip.samples, only: .english))?.text ?? "",
                    "lid": lid.map { "\($0.language)" } ?? "", "share": uz.map { UzbekText.share($0.text) } ?? 0,
                    "outside": ruEn.map { AssistantController.saidInRussianOrEnglish($0, uzbek: uz?.text, voice: lid?.language) } ?? false]))
            }
        }
    }

    @MainActor
    private final class Stage {
        private let controller: AssistantController
        private let settings: AppSettings
        private let log: EventLog
        private var did: [[String: Any]] = []
        private var rows = 0
        private var feeder: TurnLatencySelfTest.Feeder?

        init?(voice: Bool) {
            let suite = "aethera-requests-\(ProcessInfo.processInfo.processIdentifier)"
            guard let defaults = UserDefaults(suiteName: suite), let log = try? EventLog(url: EventLog.defaultURL()) else { return nil }
            settings = AppSettings(defaults: defaults)
            self.log = log
            let recorder = AudioRecorder(rehearsalSwitch: 0)
            let transcriber = Transcriber()
            controller = AssistantController(model: NotchModel(), recorder: recorder, transcriber: transcriber,
                                             brain: CommandBrain(), speaker: Speaker(settings: settings, output: FirstSoundSelfTest.Probe()),
                                             settings: settings, log: log)
            controller.writesLines = false
            controller.remembers = false
            if voice {
                controller.uzbekEngine = AutoDictationEngine(russianEnglish: transcriber, uzbek: UzbekTranscriber())
                feeder = TurnLatencySelfTest.Feeder(recorder: recorder)
            }
            controller.heardAs = voice ? nil : { [weak self, settings] text in
                // As `hear` decides it in each mode, with both models having written these words and tinylid right about
                // the voice (it is for 236 of the 251 Uzbek ones; `--voice` runs the real thing).
                let out = Transcriber.Output(text: text, confidence: 1, seconds: 0)
                let uzbek = settings.language == .uzbek
                let outside = uzbek && AssistantController.saidInRussianOrEnglish(
                    out, uzbek: text, voice: .uzbek, answering: self?.controller.lastSpoken.hasSuffix("?") == true)
                return AssistantController.Heard(text: text, uzbek: uzbek && !outside, output: out,
                                                 switchTo: LanguageSwitch.target(WakePhrase.strip(text)), outside: outside)
            }
            controller.runner.standIn = { [weak self] intent, command, l, brain in
                let (effect, told) = await StandIn.run(intent, command: command, l, brain: brain)
                self?.did.append(["effect": effect, "facts": told.facts, "line": told.line, "tool": intent.tool.rawValue, "args": intent.args])
                return told
            }
        }

        func newConversation(_ lang: String) {
            StandIn.volume = 40
            settings.language = lang == "uz" ? .uzbek : lang == "ru" ? .russian : .english
            controller.context = SessionContext()
            controller.lastSpoken = ""
            controller.lastSpokenAt = .distantPast
            controller.cutOff = nil
        }

        func turn(_ said: String, _ clip: TurnLatencySelfTest.Clip?) async -> [String: Any] {
            if controller.phase != .session {
                await wait(5) { self.controller.phase == .off }
                controller.talkFromNotch()
                guard await wait(20, until: { self.controller.phase == .session }) else { return ["error": "no session"] }
            }
            controller.sessionTurns = max(1, controller.sessionTurns)  // in the middle of a talk, where more is filtered out
            // He answers after the voice has finished, not over it: nothing of it is an echo.
            controller.lastSpokenAt = .distantPast
            did = []
            let language = settings.language
            let failed = LLMUsage.shared.totals["failed"] ?? 0
            let t0 = ContinuousClock.now
            if let clip, let feeder {
                try? await Task.sleep(for: .milliseconds(600))
                let turns = controller.turnCounter
                _ = await feeder.say(clip)
                guard await wait(8, until: { self.controller.turnCounter > turns }) else {
                    return ["did": did, "reply": "", "intent": "", "output": "", "heard": ""]  // the pipeline took it for silence
                }
            } else {
                controller.enqueueTurn(samples: [], knownText: said, harvest: nil)
            }
            var quietSince = ContinuousClock.now
            let finished = await wait(90) {
                if self.controller.speaker.isSpeaking { self.controller.speaker.stop() }  // nobody listens
                if self.controller.turnsInFlight > 0 { quietSince = .now }
                // After a pause the rest of the sentence is a turn of its own.
                return self.controller.turnsInFlight == 0 && (clip == nil || quietSince.duration(to: .now) > .seconds(1.2))
            }
            try? await Task.sleep(for: .milliseconds(30))
            if settings.language != language {
                did.append(["effect": ["language", settings.language.rawValue], "tool": "speak_language", "args": [],
                            "facts": "From now on Aethera listens and talks in this language."])
            }
            var row: [String: Any] = ["did": did, "ms": SelfTest.ms(t0.duration(to: .now)), "reply": "", "intent": "", "output": ""]
            if let all = try? await log.recent(limit: 5000), all.count > rows, let e = all.first {
                if all.count - rows > 1 { row["turns"] = all.prefix(all.count - rows).reversed().map { "\($0.transcript) → \($0.intent ?? "")" } }
                rows = all.count
                row["reply"] = e.reply ?? ""
                row["intent"] = e.intent ?? ""
                row["output"] = e.output
                row["heard"] = e.transcript
            }
            let lost = (LLMUsage.shared.totals["failed"] ?? 0) - failed
            if !finished || lost > 0 { row["error"] = finished ? "\(lost) AI requests lost" : "no end after 90 s" }
            return row
        }

        @discardableResult
        private func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + .seconds(seconds)
            while !done() {
                guard ContinuousClock.now < end else { return false }
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
    }

    /// The Mac the requests are about: what each action would do there, and the facts Aethera would be told.
    @MainActor
    enum StandIn {
        static let apps = ["Safari", "Google Chrome", "Telegram", "Spotify", "Notes", "Mail", "Calendar", "Finder",
                           "Visual Studio Code", "Figma", "Zoom", "Word", "Excel", "Photos", "Terminal", "Music"]
        static var volume = 40
        static let running = ["Safari", "Google Chrome", "Telegram", "Notes", "Spotify", "Finder"]
        /// Words people use for each file → its name and what is in it.
        static let files: [(words: String, name: String, text: String)] = [
            ("savdo|sotuv|sales|продаж", "savdo-noyabr.xlsx", "Sheet Savdo. Columns: kun, mahsulot, soni, summa. 30 rows. Total summa: 48200000 so'm. Average per day: 1606667. Best seller: Non 18400000; Somsa 12100000; Tort 9700000; Pishiriq 8000000. Best day: 21-noyabr 3100000."),
            ("budget|byudjet|бюджет", "budget-2026.xlsx", "Sheet Budget. Columns: item, plan, fact. Total plan: 120000000. Total fact: 98500000. Largest item: Rent 36000000; Salaries 30000000; Marketing 14000000."),
            ("ijara|shartnoma|contract|rent|lease|agreement|аренд|договор", "ijara-shartnoma.pdf", "Rental agreement. Office, 64 m², Chilonzor. Term: 12 months from 1 September 2026. Rent: 6000000 so'm a month, paid by the 5th. Deposit: one month. Either side may end it with 30 days' notice."),
            ("taklif|offer|proposal|коммерч|предложени", "taklif.docx", "Commercial offer: website and CRM for a bakery. Price 45000000 so'm, 8 weeks, payment 50/50, support 3 months."),
            ("demo|prezentat|presentation|презентац|slayd|слайд|deck", "demo-presentation.pptx", "12 slides: problem, solution, demo, market, prices, team, plan. The plan slide: launch in March."),
            ("ombor|stock|warehouse|inventory|склад|остатк", "ombor.csv", "Columns: mahsulot, qoldiq, narx. 25 rows. Total qoldiq: 1840. Least: Vanil 4; Shakar 12. Most: Un 620."),
            ("cv|resume|rezyume|резюме", "CV-2026.pdf", "CV. Frontend developer, 6 years. Skills: TypeScript, React, Swift."),
            ("pas+port|паспорт", "passport-scan.pdf", ""),
        ]

        static func file(_ said: String) -> (words: String, name: String, text: String)? {
            files.first { said.range(of: "(?i)(\($0.words))", options: .regularExpression) != nil
                || said.lowercased().contains($0.name.lowercased()) }
        }

        private static func app(_ said: String) -> String? {
            let names = AppLauncher.candidates(said) + [said.lowercased()]
            let short = ["chrome": "Google Chrome", "хром": "Google Chrome", "code": "Visual Studio Code", "vs code": "Visual Studio Code",
                         "vscode": "Visual Studio Code", "microsoft word": "Word", "microsoft excel": "Excel", "apple music": "Music",
                         "zoom.us": "Zoom"]
            return names.compactMap { n in short[n] ?? apps.first { $0.lowercased() == n } }.first
                ?? AppLauncher.find(said).map { $0.deletingPathExtension().lastPathComponent }
        }

        static func run(_ i: Intent, command: String, _ l: SpokenLanguage, brain: CommandBrain) async -> (effect: [String], told: Told) {
            let a = i.arg(0) ?? command
            switch i.tool.rawValue {
            case "browser_open": return open(a, command: command, l)
            case "web_search": return (["search", a], Told(said: Persona.searching(a, l)))
            case "youtube_play": 
                let video = YouTubeFinder.Found.video(URL(fileURLWithPath: "/"))
                return (["youtube", a], Told(l) { Persona.youTube(a, video, title: nil, command: command, $0) })
            case "music_control":
                return (["music", a], a == "fullscreen" ? Told(l) { Persona.youTubeKey(fullScreen: true, $0) } : Told(said: Persona.music(a, l)))
            case "timer_set":
                guard let s = TimeParser.duration(a) else { return (["timer", "0", a], Told(said: Persona.didNotCatch(l))) }
                return (["timer", String(Int(s)), a], Told(said: Persona.timerSet(a, seconds: s, l)))
            case "volume_set":
                // The runner's own reading of the argument (ComputerActions.setVolume).
                let s = a.lowercased()
                if s.contains("unmute") || s.contains("включи") { return (["volume", "unmute"], Told(l) { Persona.muted(false, $0) }) }
                if s.contains("mute") || s.contains("выключи") { return (["volume", "mute"], Told(l) { Persona.muted(true, $0) }) }
                if let n = Int(s.filter(\.isNumber)) { volume = min(100, n); return (["volume", String(min(100, n))], Told(l) { Persona.volumeSet(min(100, n), $0) }) }
                let down = s.contains("down") || s.contains("тише") || s.contains("lower")
                volume = max(0, min(100, volume + (down ? -15 : 15)))
                let now = volume
                return (["volume", down ? "down" : "up"], Told(l) { Persona.volumeSet(now, $0) })
            case "app_control":
                let name = i.arg(1) ?? command, found = app(name)
                if a == "switch" || a == "open" {
                    return (["app", "switch", found ?? name], Told(l) { l in found.map { Persona.switched($0, l) } ?? Persona.notFound(name, l) })
                }
                guard let found, running.contains(found) else { return (["app", a, found ?? name], Told(l) { Persona.notRunning(name, $0) }) }
                return (["app", a, found], Told(l) { a == "hide" ? Persona.hidden(found, $0) : Persona.quitting(found, $0) })
            case "file_find":
                if let folder = FileFinder.folder(in: a) { return (["open", folder.lastPathComponent], Told(said: Persona.opening(folder.lastPathComponent, l))) }
                let f = file(a)
                return (["file_find", a, f?.name ?? ""], Told(said: f.map { Persona.found($0.name, l) } ?? Persona.notFound(a, l)))
            case "file_query":
                let said = [a, i.arg(1) ?? "", command].joined(separator: " ")
                let folder = (FileFinder.folder(in: i.arg(1) ?? "") ?? FileFinder.folder(in: said))?.lastPathComponent ?? "Downloads"
                let q = (a + " " + command).lowercased()
                let kind = FileKind.detect(said)
                let action = ["count", "list", "size", "recent"].first(where: a.lowercased().contains) ?? "count"
                let counted: Persona.Counted = (kind == nil ? 37 : kind == .image ? 12 : 5, kind, 37, folder)
                let told = switch action {
                case "size": Told(l) { Persona.files(counted, megabytes: 4200, $0) }
                case "list": Told(l) { Persona.files(counted, newest: ["report.pdf", "photo-12.jpg", "setup.dmg"], $0) }
                case "recent": Told(l) { Persona.newest(["report.pdf", "photo-12.jpg"], kind, in: folder, $0) }
                default: Told(l) { Persona.files(counted, $0) }
                }
                return (["files", action, folder, kind.map { FileKind.noun($0, .english) } ?? "", q], told)
            case "document_read":
                guard let f = file(a) ?? file(command) else { return (["document", "", a], Told(said: Persona.whichFile(l))) }
                guard !f.text.isEmpty else { return (["document", f.name, a], Told(l) { Persona.noText(f.name, $0) }) }
                let context = AssistantController.nowLine() + " · File \(f.name): " + f.text
                return (["document", f.name, a], Told(said: (try? await brain.answer(a, language: l, context: context)) ?? ""))
            case "dashboard_make":
                guard let f = file(a) ?? file(command) else { return (["dashboard", "", a], Told(said: Persona.whichFile(l))) }
                guard f.name.hasSuffix("xlsx") || f.name.hasSuffix("csv") else {
                    return (["nothing"], Told(l) { Persona.noTable(f.name, $0) })
                }
                return (["dashboard", f.name, a], Told(l) { Persona.dashboard(f.name, rows: 30, chart: nil, folder: "Documents/Aethera", $0) })
            case "system_info":
                let level = volume
                let told = switch a.lowercased() {
                case "battery": Told(l) { Persona.battery((84, true, true), $0) }
                case "disk": Told(l) { Persona.disk((112, 494), $0) }
                case "front": Told(l) { Persona.front("Safari", $0) }
                case "volume": Told(l) { Persona.volume(level, $0) }
                case "time", "date": Told(said: Persona.now(.now, date: a == "date", l))
                default: Told(l) { Persona.running(running, front: "Safari", $0) }
                }
                return (["info", a.lowercased()], told)
            case "app_window":
                let section = AppSection(rawValue: a.lowercased()) ?? .conversations
                return (["window", section.rawValue], Told(l) { Persona.window(section, $0) })
            default: return ([i.tool.rawValue] + i.args, Told(said: ""))
            }
        }

        /// As the runner decides it: a folder, an installed app, a site, or a search.
        private static func open(_ target: String, command: String, _ l: SpokenLanguage) -> (effect: [String], told: Told) {
            if let folder = FileFinder.folder(in: target) { return (["open", folder.lastPathComponent], Told(said: Persona.opening(folder.lastPathComponent, l))) }
            if !AppLauncher.wantsWebsite(command), let name = app(target) { return (["open", name, target], Told(said: Persona.opening(name, l))) }
            guard let url = SiteResolver.url(for: target) else { return (["failed", target], Told(said: Persona.failed(l))) }
            if let q = SiteResolver.searchQuery(url) {
                let youtube = url.host?.contains("youtube") == true
                return ([youtube ? "youtube-results" : "search", q], Told(said: Persona.searching(q, l)))
            }
            let site = SiteResolver.displayName(for: url)
            return (["open", site, target], Told(said: Persona.opening(site, l)))
        }
    }
}
