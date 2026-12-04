import Foundation

/// Research mode in a conversation (owner 2026-11-14): "research Bridge II" → Aethera asks "short summary or full report?"
/// unless the request already said → the job runs in the background (the owner keeps talking; the notch shows each
/// step) → a summary is spoken, and a full report opens as a page. A plain "stop" only silences Aethera; "stop the
/// research" ends the job — a 10-minute job shouldn't die from a word meant for the voice.
extension AssistantController {
    typealias ResearchDepth = ResearchPrompts.Depth

    /// What the next utterance is, while "summary or full report?" waits.
    enum ResearchReply: Equatable {
        case start(topic: String, request: String, depth: ResearchDepth)
        case cancelled
        /// Not an answer ("what time is it?", a new request): the question is dropped, the words go on as usual.
        case other
    }

    nonisolated static let stopResearchRE =
        #"^(please )?(stop|cancel|abort|end) (the |this |your )?(research|report|investigation)|^(останови|отмени|прекрати|хватит) (это |твоё |твое )?(исследование|поиск информации|отч[её]т)"#

    /// The depth the owner already named, if any.
    nonisolated static func researchDepth(_ said: String) -> ResearchDepth? {
        let s = said.lowercased()
        if s.range(of: #"\b(detail|detailed|in detail|full|deep|in depth|thorough|complete|file|report|document|everything)\b|подробн|полн|глубок|файл|отч[её]т|документ|вс[её] (о|об|про)"#,
                   options: .regularExpression) != nil { return .detailed }
        if s.range(of: #"\b(short|brief|briefly|summary|summarize|quick|quickly|overview|just tell)\b|кратк|коротк|вкратце|сводк|быстро|в двух словах"#,
                   options: .regularExpression) != nil { return .summary }
        return nil
    }

    /// The owner's reply to the depth question. Only a real answer starts the job: a depth word in a short reply,
    /// "both", "the first/second". Anything else is not taken over — "what time is it?" or "open the report
    /// folder" must not start a 20-minute job (code review 2026-11-14).
    nonisolated static func researchReply(_ said: String, topic: String, request: String) -> ResearchReply {
        let s = said.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        if s.range(of: stopResearchRE, options: .regularExpression) != nil
            || s.range(of: #"^(no|nope|cancel|never ?mind|forget (it|that)|not now|don'?t|нет|не надо|не нужно|отмена|отмени|забудь|потом)\b"#,
                       options: .regularExpression) != nil {
            return .cancelled
        }
        if RuleRouter.research(said) != nil { return .other }  // a new research request, routed as one
        let words = s.split(separator: " ").count
        let command = s.range(of: #"\b(open|close|play|call|send|delete|folder|папк|открой|закрой|включи|позвони|отправь)"#,
                              options: .regularExpression) != nil
        if words <= 8, !command, let depth = researchDepth(s) { return .start(topic: topic, request: request, depth: depth) }
        if s.range(of: #"^(both|оба|и то и другое)\b"#, options: .regularExpression) != nil {
            return .start(topic: topic, request: request, depth: .detailed)
        }
        if s.range(of: #"^(the )?(first|1st)( one)?$|^(перв\w*)$"#, options: .regularExpression) != nil {
            return .start(topic: topic, request: request, depth: .summary)
        }
        if s.range(of: #"^(the )?(second|2nd|last)( one)?$|^(втор\w*)$"#, options: .regularExpression) != nil {
            return .start(topic: topic, request: request, depth: .detailed)
        }
        return .other
    }

    /// What Aethera says when a job starts (facts for `phrase`).
    nonisolated static func researchStarted(_ topic: String, depth: ResearchDepth) -> String {
        depth == .detailed
            ? "Started a full research on \(topic). It takes about ten minutes; the notch shows progress, and the report opens when it is ready."
            : "Looking up \(topic) now; the short version comes in a minute or two."
    }

    /// Asks for the depth and keeps the request until the answer (or 60 s).
    func askResearchDepth(topic: String, request: String, language: SpokenLanguage) async -> String {
        pendingResearch = (topic, request, Date.now.addingTimeInterval(60))
        let question = language == .russian
            ? "Про \(topic): коротко рассказать или сделать полное исследование с отчётом?"
            : "On \(topic): a short summary, or a full research with a report?"
        showQuestion(question, symbol: "magnifyingglass")
        return question
    }

    /// Takes the pending question (if any, unexpired) and classifies the reply; the question is gone either way.
    func takeResearchReply(_ said: String) -> ResearchReply? {
        guard let p = pendingResearch else { return nil }
        pendingResearch = nil
        guard Date.now < p.expires else { return nil }
        return Self.researchReply(said, topic: p.topic, request: p.request)
    }

    func startResearch(topic: String, request: String, depth: ResearchDepth, language: SpokenLanguage) {
        _ = stopResearch()
        let run = ResearchRun(topic: topic, request: request, depth: depth, language: language,
                              search: settings.researchSearch)
        currentResearch = run
        // The notch shows it until it ends — in the closed notch (% beside the camera) and the Research tab.
        model.research = .init(topic: topic, step: "Starting", progress: 0, started: .now)
        run.onStep = { [weak self] what, progress in
            guard let self, self.currentResearch === run else { return }
            self.model.research?.step = what
            self.model.research?.progress = progress
        }
        Log.assistant.notice("research started (\(depth.rawValue))")
        researchTask = Task { [weak self] in
            let outcome = await run.run()
            await self?.researchEnded(run, outcome)
        }
    }

    /// Stops the running job for real: its flag and its task (a model call in progress ends at the next token).
    func stopResearch() -> Bool {
        guard let run = currentResearch else { return false }
        run.cancel()
        researchTask?.cancel()
        researchTask = nil
        currentResearch = nil
        model.research = nil
        return true
    }

    /// What the running research is doing, for "are you researching?" — and for the model's context, so it never
    /// claims a report is ready while it isn't (it did, 2026-11-14 14:56).
    func researchStatus() -> String? {
        guard let r = model.research else { return nil }
        let minutes = Int(Date.now.timeIntervalSince(r.started) / 60)
        return "A web research on \(r.topic) is running: \(r.step), about \(Int(r.progress * 100))% done, started "
            + (minutes < 1 ? "just now" : "\(minutes) min ago") + ". The report is not ready yet."
    }

    enum ResearchTalk: Equatable { case stop, status }

    /// While a research runs: "stop the research" / "стоп, research" / "tadqiqotni to'xtat" ends it, "are you
    /// researching?" asks how far it is. Both kinds of word must be there — a plain "stop" only silences the voice.
    nonisolated static func researchTalk(_ said: String) -> ResearchTalk? {
        let s = said.lowercased()
        guard s.range(of: #"research|исследован|изучени|tadqiqot|izlanish|report|отч[её]т|hisobot"#,
                      options: .regularExpression) != nil else { return nil }
        if s.range(of: #"\b(stop|cancel|abort|enough|kill)\b|стоп|останови|отмени|хватит|прекрати|to'?xtat|bekor"#,
                   options: .regularExpression) != nil { return .stop }
        if s.range(of: #"\?|\b(are you|still|status|how (far|long|much)|progress|doing)\b|ещё|еще|сколько|как там|qancha|hali|qilyapsan"#,
                   options: .regularExpression) != nil { return .status }
        return nil
    }

    /// A research request that is really about the one running ("you can continue"), or the router echoing its own
    /// tool description as the topic (14:57 it started a research on "research a company, person, product…").
    nonisolated static func sameOrNoTopic(_ topic: String, running: String) -> Bool {
        let t = topic.lowercased(), r = running.lowercased()
        return t.isEmpty || t.contains("report back with sources") || t.contains("company, person, product")
            || t.contains(r) || r.contains(t)
    }

    /// A reason without the topic, for the log.
    nonisolated static func failureCode(_ why: String) -> String {
        let w = why.lowercased()
        if w.contains("refusing") || w.contains("limiting") { return "search-refused" }
        if w.contains("found nothing") { return "no-results" }
        if w.contains("could be read") { return "pages-unreadable" }
        if w.contains("memory") || w.contains("model") { return "model" }
        if w.contains("stopped") { return "stopped" }
        return "other"
    }

    private func researchEnded(_ run: ResearchRun, _ outcome: ResearchRun.Outcome) async {
        guard currentResearch === run else { return }  // stopped or replaced
        currentResearch = nil
        researchTask = nil
        model.research = nil
        let language = run.language
        switch outcome {
        case .failed(let why):
            Log.assistant.notice("research failed: \(Self.failureCode(why), privacy: .public)")
            let spoken = await brain.phrase(why, userSaid: run.request, previous: lastSpoken, language: language)
            model.card = NotchCard(kind: .problem, symbol: "magnifyingglass", title: spoken)
            await announce(spoken, language: language)
        case .done(let result):
            let file = ResearchReport.save(result)
            Log.assistant.notice("research done: \(result.sources.count) sources, \(result.facts.count) facts, \(result.seconds) s")
            var spoken = ResearchReport.spoken(result)
            if result.depth == .detailed {
                if let file { BrowserOpener.open(file, in: .systemDefault) }
                let first = spoken.components(separatedBy: ". ").first ?? spoken
                spoken = (language == .russian ? "Исследование про \(result.topic) готово, отчёт открыт. "
                          : "The research on \(result.topic) is ready; the report is open. ") + first
                    + (first.hasSuffix(".") ? "" : ".")
            }
            model.card = NotchCard(kind: .answer, symbol: "doc.text.magnifyingglass", title: result.topic,
                                   items: [result.depth == .detailed ? String(localized: "Report: \(result.sources.count) sources")
                                           : String(localized: "Summary from \(result.sources.count) sources")])
            await rememberResearch(result, file: file)
            await announce(spoken, language: language)
        }
    }

    /// A memory note, so "what did you find about Bridge II?" works next week: the topic, the date, the report and up to
    /// three checked facts — saved as its own kind, never reconciled with (or replacing) the owner's own notes.
    private func rememberResearch(_ r: ResearchRun.Result, file: URL?) async {
        guard let memory, !r.facts.isEmpty else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let top = ResearchRun.roundRobin(r.facts, questions: 6, limit: 3).map(\.text).joined(separator: " ")
        let text = "Web research on \(r.topic) (\(f.string(from: r.started)), \(r.sources.count) sources): \(top)"
            + (file.map { " Report: \($0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))" } ?? "")
        _ = try? await memory.save(String(text.prefix(700)), kind: "research", source: "research")
    }
}
