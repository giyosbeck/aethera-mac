import ApplicationServices
import Foundation

/// Headless checks run from the command line, so the pipeline is measured on this Mac without anyone speaking:
///   Aethera.app/Contents/MacOS/Aethera --selftest-router bench/router_tests.json
///   Aethera.app/Contents/MacOS/Aethera --selftest-audio bench/audio
/// Prints one JSON line per case plus a summary, then exits.
enum SelfTest {
    struct RouterCase: Decodable {
        let utt: String
        let tool: String
        let needles: [String]
    }

    static func runIfRequested() async -> Bool {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest-router"), args.indices.contains(i + 1) {
            // --uzbek ru|en: each utterance is Uzbek — read by the 4B into that language first, as a voice turn does.
            let uzbek = args.firstIndex(of: "--uzbek").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                .map { $0 == "en" ? SpokenLanguage.english : .russian }
            await router(file: URL(fileURLWithPath: args[i + 1]), uzbekInto: uzbek ?? (args.contains("--uzbek") ? .english : nil))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-caught"), args.indices.contains(i + 1) {
            // Calibration's offline keyword check vs. the live, chunked way of feeding — on the owner's real clips.
            let dir = URL(fileURLWithPath: args[i + 1])
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "wav" }
            let clips = files.compactMap(AudioSelfTest.load)
            let extra = ProcessInfo.processInfo.environment["AETHERA_KWS_EXTRA"].map { $0.replacingOccurrences(of: ";", with: "\n") + "\n" } ?? ""
            for t: Float in [0.2, 0.15, 0.1, 0.05] {
                let norm = ProcessInfo.processInfo.environment["AETHERA_NORM"] == "1"
                let fed = clips.map { c -> [Float] in
                    guard norm, let peak = c.map(abs).max(), peak > 0 else { return InputGain().process(c) }
                    return c.map { $0 * 0.5 / peak }
                }
                let whole = WakeWordDetector.caught(fed, modelDir: ModelPaths.kws, threshold: t,
                                                    keywords: WakeWordDetector.keywords + extra)
                print("{\"threshold\":\(t),\"clips\":\(clips.count),\"caught\":\(whole)}")
            }
            return true
        }
        if let i = args.firstIndex(of: "--selftest-wakehead"), args.indices.contains(i + 1) {
            // The idle wake check reads only the opening: does it find "Aethera" wherever the whole clip has it?
            let dir = URL(fileURLWithPath: args[i + 1])
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "wav" }
            let transcriber = Transcriber()
            var whole = 0, head = 0, both = 0
            for clip in files.compactMap(AudioSelfTest.load) {
                let a = WakePhrase.startsWithWake((try? await transcriber.transcribe(clip).text) ?? "")
                let b = WakePhrase.startsWithWake((try? await transcriber.transcribe(AssistantController.wakeHead(clip)).text) ?? "")
                whole += a ? 1 : 0; head += b ? 1 : 0; both += a && b ? 1 : 0
            }
            print("{\"clips\":\(files.count),\"wake_whole\":\(whole),\"wake_opening\":\(head),\"both\":\(both)}")
            fflush(stdout)
            return true
        }
        if let i = args.firstIndex(of: "--selftest-gate"), args.indices.contains(i + 1) {
            // Wake word through the loudness gate vs. straight: each clip inside 2 s of quiet room noise, fed in
            // 100 ms chunks like the mic. Same catches = the gate costs nothing in detection.
            let dir = URL(fileURLWithPath: args[i + 1])
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "wav" }
            var rng = SystemRandomNumberGenerator()
            let room = (0..<32_000).map { _ in Float.random(in: -0.0008...0.0008, using: &rng) }
            let clips = files.compactMap(AudioSelfTest.load).map { room + InputGain().process($0) + room }
            let gated = clips.map { clip -> [Float] in
                let gate = WakeGate()
                return stride(from: 0, to: clip.count, by: 1600).flatMap { start -> [Float] in
                    let chunk = Array(clip[start..<min(clip.count, start + 1600)])
                    return gate.gate(chunk, rms: AudioRecorder.rms(chunk)).audio
                }
            }
            let t = Float(0.15)
            let straight = WakeWordDetector.caught(clips, modelDir: ModelPaths.kws, threshold: t)
            let through = WakeWordDetector.caught(gated, modelDir: ModelPaths.kws, threshold: t)
            let share = Double(gated.map(\.count).reduce(0, +)) / Double(max(1, clips.map(\.count).reduce(0, +)))
            print("{\"clips\":\(clips.count),\"caught_straight\":\(straight),\"caught_gated\":\(through),\"audio_through_gate\":\(String(format: "%.2f", share))}")
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-gmail") {
            // Counts only — never prints the owner's mail.
            let facts = await GmailReader.latest()
            let rows = facts.hasPrefix("Newest in Gmail:") ? facts.components(separatedBy: "; ").count : 0
            print("{\"signedIn\":\(!facts.contains("sign in")),\"rows\":\(rows),\"loaded\":\(!facts.contains("in time"))}")
            await MainActor.run { AgentBrowser.shared.close() }
            return true
        }
        if args.contains("--selftest-agent-form") {
            await AgentEval.form()
            return true
        }
        if let i = args.firstIndex(of: "--selftest-agent-eval"), args.indices.contains(i + 1) {
            await AgentEval.run(tasksFile: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-agent"), args.indices.contains(i + 1) {
            // A real web job in Aethera's own browser window (read-only tasks only): prints every step and the outcome.
            let task = args[i + 1]
            await MainActor.run { BrowserOpener.useOwnBrowser = true }
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            try? await brain.prepare()
            let t0 = ContinuousClock.now
            let (steps, outcome) = await Task { @MainActor in
                let run = AgentRun(task: task)
                run.onStep = { n, what in print("step \(n): \(what)") }
                let o = await run.run(brain: brain)
                return (run.steps, o)
            }.value
            print(steps.joined(separator: "\n"))
            print("outcome: \(outcome) — \(ms(t0.duration(to: .now))) ms")
            await MainActor.run { AgentBrowser.shared.close() }
            await brain.unload()
            return true
        }
        if args.contains("--selftest-edit") {
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            let dictated = ["um so I think we should uh meet on friday at 3 to discuss the the budget for the new warehouse",
                            "ну короче надо э заказать 200 мешков муки до среды и это позвонить Анвару"]
            for d in dictated {
                let t0 = ContinuousClock.now
                let p = await brain.polish(TextCleaner.clean(d))
                print("{\"polish_ms\":\(ms(t0.duration(to: .now))),\"in\":\"\(d)\",\"out\":\"\(p ?? "(fallback: light)")\"}")
            }
            let text = "hey can u send me the invoice asap, the client is waiting and we cant ship till its paid"
            for instruction in ["Make this more formal", "Translate this to Russian", "Shorten this"] {
                let t0 = ContinuousClock.now
                let r = await brain.rewrite(text, instruction: instruction) ?? "?"
                print("{\"rewrite_ms\":\(ms(t0.duration(to: .now))),\"how\":\"\(instruction)\",\"out\":\"\(r)\"}")
            }
            await brain.unload()
            return true
        }
        if args.contains("--selftest-followups") {
            await followUps()
            return true
        }
        if args.contains("--selftest-chat") {
            await chat()
            return true
        }
        if args.contains("--selftest-answers") {
            await answers()
            return true
        }
        if let i = args.firstIndex(of: "--selftest-voice-samples"), args.indices.contains(i + 1) {
            await voiceSamples(out: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-ui"), args.indices.contains(i + 1) {
            // Finds (never presses) a control in the app in front: proves the Accessibility path works.
            let label = args[i + 1]
            let (found, app) = await Task { @MainActor in
                ((await UIControl.find(label))?.title ?? "", UIControl.frontAppName)
            }.value
            print("{\"app\":\"\(app)\",\"label\":\"\(args[i + 1])\",\"found\":\"\(found)\","
                + "\"trusted\":\(AXIsProcessTrusted())}")
            return true
        }
        if let i = args.firstIndex(of: "--selftest-doc"), args.indices.contains(i + 2) {
            // A file + questions (|-separated): what the speaking model answers from the computed facts.
            guard let doc = DocumentReader.read(URL(fileURLWithPath: args[i + 1])) else {
                print("{\"error\":\"unreadable\"}")
                return true
            }
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            print("{\"facts\":\(json(String(DocumentReader.facts(doc).prefix(600))))}")
            for q in args[i + 2].split(separator: "|").map(String.init) {
                let t0 = ContinuousClock.now
                let l: SpokenLanguage = q.range(of: #"\p{Cyrillic}"#, options: .regularExpression) != nil ? .russian : .english
                let a = (try? await brain.answer(q, language: l, context: DocumentReader.context(doc))) ?? "?"
                print("{\"ms\":\(ms(t0.duration(to: .now))),\"q\":\(json(q)),\"a\":\(json(a))}")
            }
            return true
        }
        if let i = args.firstIndex(of: "--selftest-dashboard"), args.indices.contains(i + 2) {
            let made = DocumentReader.read(URL(fileURLWithPath: args[i + 1]))
                .flatMap { DashboardMaker.make($0, in: URL(fileURLWithPath: args[i + 2])) }
            print("{\"dashboard\":\(json(made?.url.path ?? "none")),\"facts\":\(json(made?.facts ?? ""))}")
            return true
        }
        if let i = args.firstIndex(of: "--selftest-research"), args.indices.contains(i + 2) {
            // Topic + summary|detailed [+ ru] [--out dir]: the whole research job headless (live web, local 4B);
            // prints each step and the counts, writes the report. Searches the web — nothing is sent anywhere else.
            setvbuf(stdout, nil, _IOLBF, 0)  // steps show as they happen when piped to a file
            let topic = args[i + 1]
            let depth = ResearchPrompts.Depth(rawValue: args[i + 2]) ?? .summary
            let language: SpokenLanguage = args.indices.contains(i + 3) && args[i + 3] == "ru" ? .russian : .english
            let out = args.firstIndex(of: "--out").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                .map { URL(fileURLWithPath: $0) } ?? ResearchReport.folder
            // --urls FILE: pages (one per line) instead of the web search.
            let urls = args.firstIndex(of: "--urls").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
                .map { $0.split(separator: "\n").compactMap { URL(string: String($0).trimmingCharacters(in: .whitespaces)) } }
            let t0 = ContinuousClock.now
            let outcome = await Task { @MainActor in
                // --search automatic|tavily|searxng|brave|duckDuckGo (default: automatic)
                let search = args.firstIndex(of: "--search").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
                    .flatMap(AppSettings.ResearchSearch.init(rawValue:)) ?? .automatic
                let run = ResearchRun(topic: topic, request: "Research \(topic)", depth: depth, language: language,
                                      search: search)
                run.onStep = { what, _ in print("{\"step\":\(json(what))}") }
                run.presetPages = urls
                if args.contains("--facts") {
                    run.onFact = { text, kept, host in print("{\"fact\":\(json(text)),\"kept\":\(kept),\"host\":\(json(host))}") }
                }
                return await run.run()
            }.value
            switch outcome {
            case .failed(let why):
                print("{\"failed\":\(json(why)),\"ms\":\(ms(t0.duration(to: .now)))}")
            case .done(let r):
                let url = ResearchReport.save(r, in: out)
                let factCount = r.sections.reduce(0) { $0 + $1.facts.count }
                print("{\"ms\":\(ms(t0.duration(to: .now))),\"sources\":\(r.sources.count),\"sections\":\(r.sections.count),"
                      + "\"facts\":\(r.facts.count),\"proposed\":\(r.factsProposed),\"inSections\":\(factCount),\"missing\":\(r.missing.count),\"skipped\":\(r.pagesSkipped),"
                      + "\"report\":\(json(url?.path ?? "none")),\"summary\":\(json(r.summary))}")
            }
            return true
        }
        if args.contains("--selftest-screen") {
            // Reads the front window like "what's on my screen?" — prints only sizes, never the text itself.
            let r = await Task { @MainActor in await ScreenContext.read() }.value
            switch r {
            case .success(let s): print("{\"app\":\"\(s.app)\",\"source\":\"\(s.source)\",\"chars\":\(s.text.count)}")
            case .failure(let f): print("{\"failure\":\"\(f)\"}")
            }
            return true
        }
        if args.contains("--selftest-facts") {
            // Automatic memory on demo talk (a temp store, never the owner's): which facts the 4B keeps.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-facts-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            guard let memory = try? MemoryStore(url: dir.appendingPathComponent("m.sqlite")) else { return true }
            let talk = [("My brother Anvar lives in Samarkand.", "Nice — Samarkand is beautiful."),
                        ("Play some music.", "Playing music."),
                        ("I usually drink green tea in the morning, not coffee.", "Got it, green tea it is."),
                        ("Мой офис находится в Мирабаде.", "Понял, офис в Мирабаде."),
                        ("What's the weather tomorrow?", "Opening the forecast.")]
            for (i, t) in talk.enumerated() {
                await memory.addRound(user: t.0, reply: t.1, at: .now.addingTimeInterval(Double(i - 10) * 30))
            }
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            let rounds = await memory.rounds(from: .distantPast, to: .distantFuture)
            let t0 = ContinuousClock.now
            let saved = await AssistantController.extractFacts(from: rounds, memory: memory, brain: brain).count
            let facts = await memory.recent(limit: 20).map(\.text)
            print("{\"ms\":\(ms(t0.duration(to: .now))),\"saved\":\(saved),\"facts\":\(json(facts.joined(separator: " | ")))}")
            // M3: a later talk — a changed fact replaces the old one, a repeated one is not saved twice.
            let later = [("We moved our office to Yunusobod last week.", "Noted, the office is in Yunusobod now."),
                         ("Remember, my brother Anvar lives in Samarkand.", "Yes, I know.")]
            for (i, t) in later.enumerated() {
                await memory.addRound(user: t.0, reply: t.1, at: .now.addingTimeInterval(Double(i - 2) * 30))
            }
            let newer = await memory.rounds(from: .distantPast, to: .distantFuture).suffix(later.count)
            if ProcessInfo.processInfo.environment["AETHERA_DEBUG_FACTS"] == "1" {
                for chunk in Consolidation.userLines(Array(newer)) {
                    let raw = await brain.digest(system: Consolidation.factSystem, key: "digest.facts", text: chunk, maxTokens: 160)
                    print("{\"chunk\":\(json(chunk)),\"raw\":\(json(raw ?? "nil"))}")
                }
            }
            let t1 = ContinuousClock.now
            let saved2 = await AssistantController.extractFacts(from: Array(newer), memory: memory, brain: brain).count
            let now = await memory.recent(limit: 20).map(\.text)
            print("{\"ms\":\(ms(t1.duration(to: .now))),\"saved\":\(saved2),\"current\":\(json(now.joined(separator: " | ")))}")
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-punct") {
            // Demo dictations with no punctuation (like Parakeet's output): time and result on the 2B and the 4B.
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            let texts = ["so I think we should meet on friday at three and discuss the budget for the new warehouse then we can decide who will call the supplier do you agree or should we wait until next week",
                         "ну короче надо заказать двести мешков муки до среды потом позвонить Анвару и спросить когда он сможет привезти товар как думаешь успеем"]
            _ = await brain.punctuate("warm up the models now please", fast: true)
            _ = await brain.punctuate("warm up the models now please", fast: false)
            for t in texts {
                for fast in [true, false] {
                    let t0 = ContinuousClock.now
                    let out = await brain.punctuate(t, fast: fast) ?? "(nil — words changed or failed)"
                    print("{\"model\":\"\(fast ? "2B" : "4B")\",\"ms\":\(ms(t0.duration(to: .now))),\"out\":\(json(out))}")
                }
            }
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-recall") {
            // M3 bake-off on demo facts: word search vs. meaning, questions in English and Russian worded differently.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-recall-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            guard let memory = try? MemoryStore(url: dir.appendingPathComponent("m.sqlite")) else { return true }
            let facts = ["The user's car is parked on level 2 of the mall garage.",
                         "The user usually drinks green tea in the morning instead of coffee.",
                         "The user's brother Anvar lives in Samarkand.",
                         "The user's office is in Yunusobod.",
                         "The user is allergic to peanuts.",
                         "The user's weekly team call is on Wednesdays at 10.",
                         "The user's wife is called Malika.",
                         "The user's company Aethera sells ERP software to wholesalers."]
            var ids: [Int64] = []
            for f in facts { if let id = try? await memory.save(f, kind: "extracted") { ids.append(id) } }
            let t0 = ContinuousClock.now
            for (id, f) in zip(ids, facts) {
                if let v = try? await Embedder.shared.embed(f) { await memory.setVector(v, kind: "memory", ref: id) }
            }
            let indexMs = ms(t0.duration(to: .now))
            let questions: [(String, Int)] = [
                ("Where did I leave my vehicle?", 0), ("What do I like to drink when I wake up?", 1),
                ("Who in my family is in Samarkand?", 2), ("Where do we work from?", 3),
                ("Is there any food I must avoid?", 4), ("When do I talk with my team each week?", 5),
                ("What's my spouse's name?", 6), ("What does my business do?", 7),
                ("Где я оставил машину?", 0), ("Что я пью по утрам?", 1), ("Кто из родных живёт в Самарканде?", 2),
                ("Где находится наш офис?", 3), ("На что у меня аллергия?", 4), ("Как зовут мою жену?", 6),
            ]
            var words = 0, meaning = 0, queryMs = 0
            for (q, want) in questions {
                if await memory.search(q, limit: 1).first?.id == ids[want] { words += 1 }
                let t1 = ContinuousClock.now
                if let v = try? await Embedder.shared.embed(q, query: true),
                   await memory.nearest(v, kind: "memory", limit: 1, minimum: 0).first?.ref == ids[want] { meaning += 1 }
                queryMs += ms(t1.duration(to: .now))
            }
            // Scores: the weakest right answer vs. the strongest match for questions with no answer in memory.
            var weakestRight: Float = 1, strongestUnrelated: Float = 0
            for (q, want) in questions {
                if let v = try? await Embedder.shared.embed(q, query: true),
                   let top = await memory.nearest(v, kind: "memory", limit: 1, minimum: 0).first, top.ref == ids[want] {
                    weakestRight = min(weakestRight, top.score)
                }
            }
            for q in ["What's the weather in Paris?", "Play some jazz", "How many files are in Downloads?",
                      "Сколько стоит биткоин?", "Open YouTube", "What time is it?"] {
                if let v = try? await Embedder.shared.embed(q, query: true),
                   let top = await memory.nearest(v, kind: "memory", limit: 1, minimum: 0).first {
                    strongestUnrelated = max(strongestUnrelated, top.score)
                }
            }
            print("{\"questions\":\(questions.count),\"hit_words\":\(words),\"hit_meaning\":\(meaning),\"index_ms\":\(indexMs),\"query_ms_avg\":\(queryMs / questions.count),\"weakest_right\":\(weakestRight),\"strongest_unrelated\":\(strongestUnrelated)}")
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-telegram") {
            // Connect only — up to the login step, no login. Prints the state's kind, never names or links.
            let t = await Task { @MainActor in
                TelegramService.shared.connect()
                for _ in 0..<60 where TelegramService.shared.state == .connecting {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                return switch TelegramService.shared.state {
                case .chooseLogin: "chooseLogin"
                case .waitQR: "waitQR"
                case .waitCode: "waitCode"
                case .waitPassword: "waitPassword"
                case .ready: "ready"
                case .failed: "failed"
                case .connecting: "still connecting"
                case .notConfigured: "notConfigured"
                case .disconnected: "disconnected"
                }
            }.value
            print("{\"telegram\":\"\(t)\"}")
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-notes") { await NotesSelfTest.run(args); return true }
        if let i = args.firstIndex(of: "--selftest-telegram-page"), args.indices.contains(i + 1) {
            await TelegramSnapshots.render(to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-window"), args.indices.contains(i + 1) {
            await WindowSnapshots.render(to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if args.contains("--selftest-avatar-cost") { await AvatarCostSelfTest.run(args); return true }
        if let i = args.firstIndex(of: "--selftest-notch"), args.indices.contains(i + 1) {
            await NotchSnapshots.render(to: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if args.contains("--selftest-resources") {
            // F5's table: this process's memory footprint as each model comes in, then after the release.
            var rows: [String] = ["{\"state\":\"idle\",\"mb\":\(footprintMB())}"]
            let russianEnglish = Transcriber()
            try? await russianEnglish.warmUp()
            rows.append("{\"state\":\"+ tinyasr en-ru-uk\",\"mb\":\(footprintMB())}")
            let uzbek = UzbekTranscriber()
            if UzbekTranscriber.isInstalled() {
                try? await uzbek.warmUp()
                rows.append("{\"state\":\"+ tinyasr uz (Uzbek)\",\"mb\":\(footprintMB())}")
            }
            let brain = CommandBrain(talkPath: ModelPaths.talkLLM4B.path)
            try? await brain.prepare()
            rows.append("{\"state\":\"+ 2B + 4B\",\"mb\":\(footprintMB())}")
            // The idle timer itself does the release (2 s here instead of the mode's minutes).
            await brain.setIdleRelease(.seconds(2))
            try? await Task.sleep(for: .seconds(4))
            rows.append("{\"state\":\"after idle release\",\"mb\":\(footprintMB()),\"loaded\":\(await brain.isReady)}")
            rows.forEach { print($0) }
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-briefing") {
            // The briefing from his calendar, reminders and weather — counts only (titles and names stay private).
            let t0 = ContinuousClock.now
            let b = await Briefing.collect(language: .english, accounts: false)
            print("{\"ms\":\(ms(t0.duration(to: .now))),\"line\":\(json(b.notchLine)),\"weather\":\(b.weather != nil),"
                  + "\"reminders\":\(b.reminders.map { String($0.count) } ?? "null"),\"chars\":\(b.spoken(.english).count)}")
            return true
        }
        if args.contains("--selftest-memory-eval") {
            await MemoryEval.run()
            return true
        }
        if let i = args.firstIndex(of: "--selftest-facts-real"), args.indices.contains(i + 1) {
            await MemoryEval.real(URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if args.contains("--selftest-reply-language") {
            // Owner 2026-11-14: Uzbek mode spoke English text in the Russian voice. English facts and questions (what
            // an Uzbek command reads into) must come out in Russian — demo lines only.
            let brain = CommandBrain()
            await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
            var ok = 0, total = 0
            for f in ["Opened YouTube.", "Reminder set for tomorrow at 09:00.", "Research on Bridge II started; it takes about 4 minutes.",
                      "Timer set for 10 minutes.", "Telegram: 3 unread chats."] {
                let t = await brain.phrase(f, userSaid: "open youtube", previous: "", language: .russian)
                total += 1; if !CommandBrain.needsTranslation(t, to: .russian) { ok += 1 }
                print("{\"facts\":\(json(f)),\"ru\":\(json(t))}")
            }
            for q in ["What is the capital of France?", "How many days are in a leap year?", "Tell me a short joke."] {
                let a = (try? await brain.answer(q, language: .russian)) ?? "?"
                total += 1; if !CommandBrain.needsTranslation(a, to: .russian) { ok += 1 }
                print("{\"q\":\(json(q)),\"ru\":\(json(a))}")
            }
            print("{\"russian\":\(ok),\"of\":\(total)}")
            fflush(stdout)
            return true
        }
        if args.contains("--selftest-phrase") {
            await phrases()
            return true
        }
        if args.contains("--selftest-latency") {
            await LatencySelfTest.run(contention: !args.contains("--no-contention"), coldOnly: args.contains("--cold-only"),
                                      cloudOnly: args.contains("--cloud"))
            return true
        }
        if args.contains("--selftest-tts") {
            await tts()
            return true
        }
        if args.contains("--selftest-tinyvoca") {
            let value = { (flag: String) in args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
            TinyVocaSelfTest.run(directory: value("--dir").map { URL(fileURLWithPath: $0) },
                                 out: value("--out").map { URL(fileURLWithPath: $0) })
            return true
        }
        if let i = args.firstIndex(of: "--selftest-voice-fit"), args.indices.contains(i + 1) {
            // A voice lesson folder (WakeSamples format) against the owner's own saved speech: how well the voice match
            // separates them. Numbers only.
            let takes = WakeSamples.load(from: URL(fileURLWithPath: args[i + 1]))
            let negatives = await WakeSamples.ownSpeech()
            let t0 = ContinuousClock.now
            let ((matcher, fit), pos, neg) = WakeSamples.fitWithScores(takes, negatives: negatives)
            let fmt = { (a: [Float]) in a.sorted().map { String(format: "%.1f", $0) }.joined(separator: " ") }
            print("{\"positives\":\"\(fmt(pos))\"}")
            print("{\"negatives_lowest\":\"\(fmt(Array(neg.sorted().prefix(12))))\"}")
            let probe = takes.first.map { t in (0..<20).reduce(0) { a, _ in a + (matcher?.distance(t.samples) ?? 0) * 0 } } ?? 0
            _ = probe
            print("{\"takes\":\(takes.count),\"threshold\":\(fit.threshold ?? -1),\"caught\":\"\(fit.caught)/\(fit.takes)\",\"false\":\"\(fit.falseMatches)/\(fit.others)\",\"fit_ms\":\(ms(t0.duration(to: .now)))}")
            if let m = matcher, let j = args.firstIndex(of: "--extra-neg"), args.indices.contains(j + 1) {
                let dir = URL(fileURLWithPath: args[j + 1])
                let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                for f in files {
                    guard let a = AudioSelfTest.load(f) else { continue }
                    let d = m.distance(a)
                    print("{\"clip\":\"\(f.lastPathComponent)\",\"distance\":\(String(format: "%.2f", d)),\"wakes\":\(d < m.threshold)}")
                }
            }
            if let m = matcher, let t = takes.first {
                let c0 = ContinuousClock.now
                for _ in 0..<10 { _ = m.best(t.samples) }
                print("{\"one_check_ms\":\(ms(c0.duration(to: .now)) / 10)}")
            }
            return true
        }
        if args.contains("--selftest-wake-history") {
            // False wakes on everything the owner said before (local event log), with his learned spellings, as live.
            // Prints counts and only the word that woke — never the rest of what was said.
            WakePhrase.setLearned(await MainActor.run { AppSettings().wakeLearned })
            let log = try? EventLog(url: EventLog.defaultURL())
            let all = (try? await log?.recent(limit: 5000)) ?? []
            let said = all.map(\.transcript).filter { !$0.isEmpty }
            let woke = said.filter(WakePhrase.startsWithWake)
            let firstWords = woke.map { WakePhrase.words(WakePhrase.folded($0)).first?.word ?? "?" }
            print("{\"utterances\":\(said.count),\"would_wake\":\(woke.count),\"words\":\"\(firstWords.joined(separator: ","))\"}")
            return true
        }
        if let i = args.firstIndex(of: "--selftest-wake-spellings"), args.indices.contains(i + 1) {
            // How the speech model writes the wake word: each clip's transcript and whether it would wake (for test clips only —
            // synthetic voices and public video, never the owner's private audio).
            let dir = URL(fileURLWithPath: args[i + 1])
            let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "wav" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            let transcriber = Transcriber()
            print("{\"models\":\"\(ModelPaths.tinyasr.path)\"}")
            for file in files {
                guard let clip = AudioSelfTest.load(file), let out = try? await transcriber.transcribe(clip) else { continue }
                let row: [String: Any] = ["clip": file.lastPathComponent, "text": out.text,
                                          "starts": WakePhrase.startsWithWake(out.text), "anywhere": WakePhrase.containsWake(out.text)]
                if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
                    print(String(decoding: data, as: UTF8.self))
                }
            }
            fflush(stdout)
            return true
        }
        if let i = args.firstIndex(of: "--selftest-dictation-auto"), args.indices.contains(i + 1) {
            await UzbekSelfTest.runAuto(directory: URL(fileURLWithPath: args[i + 1]), voice: args.contains("--voice"))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-voice-embeddings"), args.indices.contains(i + 1) {
            let out = args.firstIndex(of: "--out").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            await UzbekSelfTest.runVoiceEmbeddings(directory: URL(fileURLWithPath: args[i + 1]), out: out.map { URL(fileURLWithPath: $0) })
            return true
        }
        if let i = args.firstIndex(of: "--selftest-crm-dialogue"), args.indices.contains(i + 1) {
            let out = args.firstIndex(of: "--out").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            await UzbekSelfTest.runCRMDialogue(directory: URL(fileURLWithPath: args[i + 1]), out: out.map { URL(fileURLWithPath: $0) })
            return true
        }
        if let i = args.firstIndex(of: "--selftest-export-chat"), args.indices.contains(i + 1) {
            let name = args.firstIndex(of: "--name").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            let days = args.firstIndex(of: "--days").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 60
            await ChatExport.run(directory: URL(fileURLWithPath: args[i + 1]), name: name, days: days)
            return true
        }
        if let i = args.firstIndex(of: "--selftest-export-voices"), args.indices.contains(i + 1) {
            let hours = args.firstIndex(of: "--hours").flatMap { args.indices.contains($0 + 1) ? Double(args[$0 + 1]) : nil } ?? 10
            await VoiceExport.run(directory: URL(fileURLWithPath: args[i + 1]), hours: hours)
            return true
        }
        if let i = args.firstIndex(of: "--selftest-crm-voice"), args.indices.contains(i + 1) {
            let out = args.firstIndex(of: "--out").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            await UzbekSelfTest.runCRMVoice(directory: URL(fileURLWithPath: args[i + 1]), out: out.map { URL(fileURLWithPath: $0) })
            return true
        }
        if let i = args.firstIndex(of: "--selftest-uzbek-stt"), args.indices.contains(i + 1) {
            let out = args.firstIndex(of: "--out").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            await UzbekSelfTest.run(directory: URL(fileURLWithPath: args[i + 1]), out: out.map { URL(fileURLWithPath: $0) },
                                    press: args.contains("--press"))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-audio"), args.indices.contains(i + 1) {
            await AudioSelfTest.run(directory: URL(fileURLWithPath: args[i + 1]))
            return true
        }
        if let i = args.firstIndex(of: "--selftest-turn"), args.indices.contains(i + 2) {
            turn(reference: URL(fileURLWithPath: args[i + 1]),
                 clips: args[(i + 2)...].map { URL(fileURLWithPath: $0) })
            return true
        }
        return false
    }

    /// Smart Turn port check: features vs bench/smart_turn_ref.py (max abs diff) and p(complete) + timing per clip.
    static func turn(reference: URL, clips: [URL]) {
        guard let detector = try? SmartTurn(model: ModelPaths.smartTurn) else {
            print("{\"error\":\"cannot load \(ModelPaths.smartTurn.lastPathComponent)\"}"); return
        }
        _ = try? detector.probability([Float](repeating: 0, count: 16_000))  // first run initialises the graph
        for clip in clips {
            guard let audio = AudioSelfTest.load(clip) else { continue }
            let t0 = ContinuousClock.now
            let f = detector.features(audio)
            let featureMs = ms(t0.duration(to: .now))
            let p = (try? detector.probability(audio)) ?? -1
            let totalMs = ms(t0.duration(to: .now))
            var diff: Float = -1
            if let ref = try? Data(contentsOf: reference.appendingPathComponent(clip.lastPathComponent + ".f32")) {
                let r = ref.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                diff = r.count == f.count ? zip(r, f).map { abs($0 - $1) }.max() ?? 0 : -2
            }
            print("{\"clip\":\"\(clip.lastPathComponent)\",\"p\":\(String(format: "%.4f", p)),"
                + "\"max_feature_diff\":\(diff),\"features_ms\":\(featureMs),\"total_ms\":\(totalMs)}")
        }
    }

    /// Same pass/fail rule as bench/router_spec.py `check()`.
    static func passes(_ intent: Intent, tool: String, needles: [String]) -> Bool {
        guard intent.tool.rawValue == tool else { return false }
        let blob = intent.args.joined(separator: " ").lowercased()
        return needles.allSatisfy { n in n.split(separator: "|").contains { blob.contains($0.lowercased()) } }
    }

    private static func router(file: URL, uzbekInto: SpokenLanguage? = nil) async {
        let brain = CommandBrain()
        let loadStart = ContinuousClock.now
        do { try await brain.prepare() } catch { print("{\"error\":\"prepare: \(error)\"}"); return }
        print("{\"prepare_ms\":\(ms(loadStart.duration(to: .now)))}")
        guard let data = try? Data(contentsOf: file),
              let cases = try? JSONDecoder().decode([RouterCase].self, from: data) else {
            print("{\"error\":\"cannot read \(file.path)\"}"); return
        }
        var ok = 0, rules = 0
        var times: [Int] = []
        for c in cases {
            var text = c.utt
            var reading: UzbekCommand.Reading?
            var readMs = 0
            if let target = uzbekInto {
                let t0 = ContinuousClock.now
                _ = target  // the reading is always English now; the flag only switches Uzbek mode on
                reading = await brain.readUzbek(c.utt)
                readMs = ms(t0.duration(to: .now))
                text = reading?.command ?? c.utt
            }
            guard let r = try? await brain.route(text) else { continue }
            let intent = UzbekCommand.withPayload(r.intent, reading?.payload)
            let pass = passes(intent, tool: c.tool, needles: c.needles)
            ok += pass ? 1 : 0
            rules += r.viaRules ? 1 : 0
            times.append(r.milliseconds + readMs)
            var line: [String: Any] = ["utt": c.utt, "tool": intent.tool.rawValue, "args": intent.args,
                                       "ok": pass, "ms": r.milliseconds, "rules": r.viaRules]
            if uzbekInto != nil {
                line["read"] = reading?.command ?? "-"
                line["payload"] = reading?.payload ?? "-"
                line["read_ms"] = readMs
            }
            if let d = try? JSONSerialization.data(withJSONObject: line), let s = String(data: d, encoding: .utf8) {
                print(s)
            }
        }
        let sorted = times.sorted()
        let p50 = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let p90 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        print("{\"summary\":\"\(ok)/\(cases.count) correct, \(rules) via rules, p50 \(p50) ms, p90 \(p90) ms\"}")
        await brain.unload()
    }

    /// Real questions from the owner's first session — answers must be one short sentence and never invent live data.
    private static func answers() async {
        let brain = CommandBrain()
        do { try await brain.prepare() } catch { print("{\"error\":\"\(error)\"}"); return }
        let qs = ["Good morning, Aethera!", "What day is it today?", "What time is it?", "How are you doing?",
                  "We are not in London.", "What are we doing now?", "So user is me. You can call me Giyos.",
                  "What is my current location?", "Who won the football match yesterday?",
                  "How far is the Moon?", "Сколько будет 17 умножить на 23?", "Как дела?", "Что такое MCP?"]
        for q in qs {
            let lang = SpokenLanguage.detect(q)
            let t0 = ContinuousClock.now
            let a = (try? await brain.answer(q, language: lang, context: LocationProvider.shared.contextLine())) ?? "?"
            let words = a.split(separator: " ").count
            print("{\"q\":\"\(q)\",\"ms\":\(ms(t0.duration(to: .now))),\"words\":\(words),\"a\":\"\(a.replacingOccurrences(of: "\"", with: "'"))\"}")
        }
        await brain.unload()
    }

    /// Follow-ups that need the previous command ("do it again") — and plain commands that must ignore it.
    private static func followUps() async {
        let brain = CommandBrain()
        do { try await brain.prepare() } catch { print("{\"error\":\"\(error)\"}"); return }
        let cases: [(String, Intent, String, Tool, String)] = [
            ("Set a timer for 10 minutes", Intent(tool: .timerSet, args: ["10 min"]), "Do it again", .timerSet, "10"),
            ("Open YouTube", Intent(tool: .browserOpen, args: ["youtube.com"]), "Open it again please", .browserOpen, "youtube"),
            ("Remind me at 5 to call mom", Intent(tool: .reminderCreate, args: ["17:00", "call mom"]),
             "Same thing for tomorrow", .reminderCreate, "mom"),
            ("Email Lola that I'm late", Intent(tool: .mailSend, args: ["Lola", "I'm late"]),
             "Can you send the same to Ali too", .mailSend, "Ali"),
            ("Поставь таймер на пять минут", Intent(tool: .timerSet, args: ["5 min"]), "Ещё раз", .timerSet, "5"),
            ("Open YouTube", Intent(tool: .browserOpen, args: ["youtube.com"]), "What is that thing called MCP?", .answer, ""),
        ]
        var ok = 0
        for (said, intent, now, want, needle) in cases {
            let prev = Conversation.isFollowUp(now) ? (said, intent) : nil
            let r = try? await brain.route(now, previous: prev)
            let got = r?.intent
            let pass = got?.tool == want && (needle.isEmpty || got?.args.joined(separator: " ").lowercased()
                .contains(needle.lowercased()) == true)
            if pass { ok += 1 }
            print("{\"now\":\"\(now)\",\"got\":\"\(got.map(AssistantController.json) ?? "-")\",\"ok\":\(pass)}")
        }
        print("{\"summary\":\"\(ok)/\(cases.count)\"}")
        await brain.unload()
    }

    /// A conversation on one topic with the 4B, the way the app builds context (dialogue with ages + summary): does it
    /// follow the thread, stay at one or two sentences, and never call the user "Aethera"?
    private static func chat() async {
        let brain = CommandBrain()
        await brain.setTalkModel(path: ModelPaths.talkLLM4B.path)
        do { try await brain.prepare() } catch { print("{\"error\":\"\(error)\"}"); return }
        var ctx = SessionContext()
        ctx.remember("I'm choosing between two flour suppliers, Anvar and Bekzod.", "Tell me what matters most to you: price or delivery?",
                     at: Date.now.addingTimeInterval(-3 * 3600))
        let summary = "This morning the user said Anvar's flour is 8 percent cheaper and Bekzod delivers in one day instead of three."
        let turns = ["Let's continue about the suppliers.", "Which one would you pick?", "And why not the other one?",
                     "So conversation words you are choosing are not good, be more human.", "Summarise what we decided."]
        for q in turns {
            let place = await LocationProvider.shared.contextLine()
            let context = [place, SelfKnowledge.brief(talkModel: "Qwen3.5 4B"),
                           "Earlier conversations (summary): " + summary, "Conversation so far: " + ctx.dialogue]
                .joined(separator: " · ")
            let t0 = ContinuousClock.now
            final class FirstAt: @unchecked Sendable { var value = 0 }
            let firstAt = FirstAt()
            let a = (try? await brain.answer(q, language: .english, context: context, firstSentence: { _ in
                firstAt.value = ms(t0.duration(to: .now))
            })) ?? "?"
            ctx.remember(q, a)
            print("{\"q\":\"\(q)\",\"first_ms\":\(firstAt.value),\"ms\":\(ms(t0.duration(to: .now))),\"a\":\"\(a.replacingOccurrences(of: "\"", with: "'"))\"}")
        }
        await brain.unload()
    }

    /// First-sentence synthesis time per installed neural voice (no playback).
    private static func tts() async {
        let cases: [(SpokenLanguage, String)] = [
            (.english, "Done. Reminder set for five p.m."),
            (.russian, "Готово. Напоминание на пять вечера."),
        ]
        for (lang, text) in cases {
            for v in VoiceCatalog.piperVoices(for: lang) {
                guard let folder = v.piperFolder,
                      let synth = PiperSynth(voiceDir: PiperSynth.voicesRoot.appendingPathComponent(folder),
                                             prosody: PiperSynth.chosen[folder]) else {
                    print("{\"voice\":\"\(v.id)\",\"error\":\"load\"}"); continue
                }
                _ = await synth.synthesize("Warm up.")
                let t0 = ContinuousClock.now
                let pcm = await synth.synthesize(SpeechAudio.sentences(text)[0])
                let ms = Self.ms(t0.duration(to: .now))
                let audioS = Double(pcm.count) / synth.sampleRate
                print("{\"voice\":\"\(v.id)\",\"first_sentence_ms\":\(ms),\"audio_s\":\(String(format: "%.2f", audioS))}")
            }
        }
    }

    /// Action results phrased by the model: 3 runs per fact to see variety, latency, and whether facts survive.
    static func phrases() async {
        // AETHERA_PHRASE_MODEL=/path/to/other.gguf compares a bigger model for phrasing.
        let brain = ProcessInfo.processInfo.environment["AETHERA_PHRASE_MODEL"].map { CommandBrain(modelPath: $0) }
            ?? CommandBrain()
        do { try await brain.prepare() } catch { print("{\"error\":\"\(error)\"}"); return }
        let cases: [(String, String, SpokenLanguage)] = [
            ("Tashkent: 4°, cloudy, up to 7 today.", "What's the weather?", .english),
            ("Opening youtube.com.", "Open YouTube", .english),
            ("I need access to your Calendar. I've opened the settings.", "What's on my calendar?", .english),
            ("Couldn't find portrait in Downloads.", "Find my portrait in downloads", .english),
            ("Reminder set for tomorrow at 09:00.", "Remind me tomorrow at nine to call mom", .english),
            ("В Ташкенте сейчас 4°, облачно, днём до 7.", "Какая погода?", .russian),
        ]
        for l in [SpokenLanguage.english, .russian] {
            for kind in [Persona.Line.ack, .goodbye] {
                let t0 = ContinuousClock.now
                let v = await brain.variants(Persona.facts(kind), userSaid: kind == .ack ? "Aethera" : "Thanks, bye",
                                             count: 5, language: l)
                print("\(ms(t0.duration(to: .now))) ms | \(kind.rawValue).\(l.rawValue) → \(v.joined(separator: " | "))")
            }
        }
        for (facts, said, l) in cases {
            var previous = ""
            for _ in 0..<3 {
                let t0 = ContinuousClock.now
                let out = await brain.phrase(facts, userSaid: said, previous: previous, language: l)
                print("\(ms(t0.duration(to: .now))) ms | \(facts) → \(out)")
                previous = out
            }
        }
    }

    /// Renders the same two-sentence reply with several prosody settings into WAVs for listening (A/B/C).
    static func voiceSamples(out: URL) async {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let variants: [(String, PiperSynth.Prosody?)] = [
            ("A-current", nil),
            ("B-natural", .init(noise: 0.6, noiseW: 0.8, length: 1.3)),
            ("C-calm", .init(noise: 0.667, noiseW: 0.9, length: 1.45)),
        ]
        let texts: [(String, String)] = [
            ("dmitri-ru", "Добрый вечер. В Ташкенте сейчас четыре градуса и облачно, лучше взять куртку."),
        ]
        for (folder, text) in texts {
            for (name, prosody) in variants {
                guard let synth = PiperSynth(voiceDir: PiperSynth.voicesRoot.appendingPathComponent(folder),
                                             prosody: prosody) else { continue }
                var samples: [Float] = []
                for (i, sentence) in SpeechAudio.sentences(text).enumerated() {
                    if i > 0 { samples += [Float](repeating: 0, count: Int(0.22 * synth.sampleRate)) }
                    samples += await synth.synthesize(sentence)
                }
                let url = out.appendingPathComponent("\(folder)-\(name).wav")
                writeWAV(samples, sampleRate: synth.sampleRate, to: url)
                let seconds = Double(samples.count) / synth.sampleRate
                let words = text.split(separator: " ").count
                print("{\"file\":\"\(url.lastPathComponent)\",\"seconds\":\(String(format: "%.2f", seconds)),"
                    + "\"words_per_s\":\(String(format: "%.2f", Double(words) / seconds))}")
            }
        }
    }

    static func writeWAV(_ samples: [Float], sampleRate: Double, to url: URL) {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let sr = UInt32(sampleRate), bytes = UInt32(samples.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(sr); u32(sr * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for x in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, x)) * 32767))) }
        try? d.write(to: url)
    }

    /// A JSON string literal (quotes, newlines and Cyrillic escaped properly).
    /// This process's physical footprint in MB (what Activity Monitor's "Memory" column shows).
    /// Plus the resident size: the models are memory-mapped files, which the footprint leaves out.
    static func footprintMB() -> String {
        var usage = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &usage) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        guard r == 0 else { return "-1" }
        return "\(usage.ri_phys_footprint / 1_048_576),\"resident_mb\":\(usage.ri_resident_size / 1_048_576)"
    }

    static func json(_ s: String) -> String {
        (try? String(data: JSONEncoder().encode(s), encoding: .utf8)) ?? "\"\""
    }

    static func ms(_ d: Duration) -> Int {
        Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
    }
}
