import AppKit

/// "Aethera" mode.
///
/// idle    — waiting for "Aethera" (keyword model + transcript wake for soft pronunciations).
/// session — after the wake word Aethera listens continuously, like a person in a conversation: every utterance is
///           a command (no wake word), it keeps listening while acting and while talking, and the user can talk
///           over it (echo cancellation). Talking over Aethera stops its voice; actions already started are never
///           cancelled. "Stop" silences it; "bye/thanks/пока" ends the session; 8 s of quiet ends it too.
@MainActor
final class AssistantController {
    enum Phase: Equatable { case off, idle, session }

    private(set) var phase: Phase = .off
    let model: NotchModel
    let recorder: AudioRecorder
    let transcriber: Transcriber
    /// Uzbek voice commands: the Uzbek model hears the turn too (set by the app when the model is installed).
    var uzbekEngine: AutoDictationEngine?
    /// Wakes on the sound of his "Aethera" (voice lesson takes), whatever the speech model spells; nil before a lesson.
    var nameMatcher: NameMatcher?
    /// This conversation was opened by the Talk button with listening off: the mic closes when it ends.
    var talkOnly = false
    /// F5: what the power mode allows right now, and whether listening was paused for it (it resumes on power).
    var power = PowerPolicy.resolve(.auto, onBattery: false, lowPower: false)
    var pausedForPower = false
    let brain: CommandBrain
    let runner: ActionRunner
    let speaker: Speaker
    let settings: AppSettings
    let log: EventLog?
    private var wake: WakeWordDetector?
    private(set) var vad: SpeechEndpointer?
    private let silence = SilenceTracker()
    let speculator: Speculator
    private var watch: Task<Void, Never>?
    private var sessionTimer: Task<Void, Never>?
    private var keepWarm: Task<Void, Never>?
    private var micReport: Task<Void, Never>?
    private var talkObserver: NSObjectProtocol?
    /// Model-written variants per situation and language ("ack.english"), pre-rendered so they play instantly.
    private var lines: [String: [String]] = [:]
    private var lastLine: [String: String] = [:]

    /// A short line for `kind`, worded by the model: a pre-rendered variant (never the same twice in a row), or worded
    /// on the spot until the variants exist.
    func line(_ kind: Persona.Line, _ l: SpokenLanguage) async -> String {
        let key = "\(kind.rawValue).\(l.rawValue)"
        let pool = lines[key] ?? []
        if !pool.isEmpty {
            let choice = pool.filter { $0 != lastLine[key] }.randomElement() ?? pool[0]
            lastLine[key] = choice
            return choice
        }
        let worded = await brain.phrase(Persona.facts(kind), userSaid: kind == .ack ? "Aethera" : "bye",
                                        previous: lastLine[key] ?? "", language: l)
        let text = worded == Persona.facts(kind) ? Persona.emergency(kind, l) : worded
        lastLine[key] = text
        return text
    }

    /// Asks the speaking model for fresh variants of the instant lines and pre-renders them (on every launch and
    /// whenever the speaking model changes).
    private func writeLines() async {
        var written: [String: [String]] = [:]
        for l in [SpokenLanguage.english, .russian] {
            for kind in [Persona.Line.ack, .goodbye] {
                let v = await brain.variants(Persona.facts(kind), userSaid: kind == .ack ? "Aethera" : "Thanks, bye",
                                             count: 5, language: l)
                guard !v.isEmpty else { continue }
                written["\(kind.rawValue).\(l.rawValue)"] = v
                await speaker.prerender(v, language: l)
            }
        }
        lines = written
        Log.assistant.notice("instant lines written by the model: \(written.values.map(\.count).reduce(0, +))")
    }

    /// Settings → speaking model. Falls back to the 2B if the 4B file isn't installed.
    private func applyTalkModel(reload: Bool = false) async {
        let choice = settings.talkModel
        let path = FileManager.default.fileExists(atPath: choice.path.path) ? choice.path : ModelPaths.routerLLM
        await brain.setTalkModel(path: path.path)
        speculator.speculateAnswers = path == ModelPaths.routerLLM
        talkModelName = path == ModelPaths.routerLLM ? "Qwen3.5 2B" : "Qwen3.5 4B"
        Log.assistant.notice("speaking model: \(path.lastPathComponent, privacy: .public)")
        guard reload, phase != .off else { return }
        try? await brain.prepare()
        await writeLines()
    }
    private let levels = LevelHistory()
    private var probe: Task<Void, Never>?
    /// Smart Turn end-of-turn model (nil = silence alone decides) and the wait after an unfinished-sounding pause.
    private var turnDetector: SmartTurn?
    private var holdTimer: Task<Void, Never>?
    /// Extra silence granted when a pause sounds mid-sentence, before the utterance is taken anyway.
    static let unfinishedHold: Double = 1.2
    /// Utterances are handled in order; each new one waits for the previous to finish (or be superseded).
    var turnChain: Task<Void, Never>?
    var turnCounter = 0
    /// Turns with an id ≤ this were superseded by newer speech: they skip their spoken reply.
    var supersededThrough = 0
    /// The answer being generated (turn id + task) — cancelled when the user moves on or says "stop".
    var pendingAnswer: (id: Int, task: Task<String, Never>)?
    /// Turns heard but not finished yet (the session doesn't time out while any is running).
    var turnsInFlight = 0
    /// Turns accepted since the session started.
    var sessionTurns = 0
    /// A capture is open for the utterance being spoken now.
    var inUtterance = false
    /// The VAD currently hears speech, and since when.
    var vadSpeaking = false
    private var speechSince = Date.distantPast
    var sessionStartedAt = Date.distantPast
    /// Long-term memory (M1). nil only if its database can't be opened — Aethera then works without memory.
    let memory = try? MemoryStore(url: MemoryStore.defaultURL())
    /// The newest explicit memories, always in the answer context (a small "core profile").
    var coreMemories: [String] = []
    /// What he told Aethera about how to behave ("shorter answers"), learned automatically — in every answer.
    var aetheraPrefs: [String] = []
    /// "Off the record": nothing is logged, archived or remembered until then.
    var offRecordUntil = Date.distantPast
    var offRecord: Bool { Date.now < offRecordUntil }

    /// Memory M2: consolidation waiting for the Mac to be quiet (see AssistantMemory.swift).
    var consolidationTask: Task<Void, Never>?
    /// After a Talk conversation the speech models and voices stay only as long as the power mode keeps the brain.
    var releaseSpeechTask: Task<Void, Never>?
    /// What the Mac itself plays — a "Aethera" from a video is not the user (see AssistantComputerAudio.swift).
    var systemAudio: SystemAudioTap?
    /// The rolling summary of what was said before the last eight exchanges (today, yesterday…), for the answer model.
    /// This idle utterance's opening was already read without "Aethera" — its end needs no second check.
    var openingRejected = false
    /// The mic went silent with voice processing once: stay without it until relaunch.
    var echoBroken = false
    /// The Aethera window waiting for the reply to a typed message (see `typed(_:)`).
    var typedWaiter: CheckedContinuation<String?, Never>?
    var earlierSummary = ""
    /// The first sentence of an answer already playing while the rest was generated (turn id, text, the playback,
    /// the speaker's interruption count when it started).
    var earlySpeech: (id: Int, text: String, task: Task<Void, Never>, mark: Int)?
    /// The question whose reply the owner cut off by talking on — his next words are its continuation (14:29: the
    /// second half was answered on its own and the meaning broke).
    var cutOff: (question: String, at: Date)?
    /// The last sentence made by joining (never cut off and joined again).
    var lastJoined: String?
    nonisolated static let cutOffWindow: TimeInterval = 10

    /// The owner talked over a reply: remember what that reply was answering.
    func noteCutOff() {
        // Never a sentence that was itself a join: the joins snowballed ("Не отправь через Телеграм." got glued to every
        // following sentence, 2026-11-13 19:23).
        guard let last = context.lastExchange, Date.now.timeIntervalSince(last.at) < 30, last.user != lastJoined else { return }
        cutOff = (last.user, .now)
    }

    /// The next words joined with the cut-off question — unless they are a command of their own, a stop or a goodbye.
    nonisolated static func joined(_ next: String, cutOff: (question: String, at: Date)?, now: Date = .now) -> String? {
        guard let cut = cutOff, now.timeIntervalSince(cut.at) < cutOffWindow,
              !Conversation.isStop(next), !Conversation.isClosing(next), !Conversation.isDismiss(next),
              RuleRouter.route(next) == nil else { return nil }
        // Only an unfinished sentence (no final . ? !) or words that clearly go on with it.
        let unfinished = cut.question.trimmingCharacters(in: .whitespaces).last.map { !".?!…".contains($0) } ?? false
        let continues = next.lowercased().range(of: #"^(and|but|so|because|cause|or|then|like|i mean|и|а|но|потому|или|то есть|в смысле|ну)\b"#,
                                                options: .regularExpression) != nil
        guard unfinished || continues else { return nil }
        return cut.question + " " + next
    }

    /// A session started (voice wake, notch button) — the notch moves to the screen the owner is working on.
    var onSessionStart: (() -> Void)?
    /// The agent task running in Aethera's browser, and one waiting for the owner's answer to its question.
    var currentAgent: AgentRun?
    var waitingAgent: (run: AgentRun, expires: Date)?
    /// Research mode: the running job, and a request waiting for "summary or full report?".
    var currentResearch: ResearchRun?
    var researchTask: Task<Void, Never>?
    var pendingResearch: (topic: String, request: String, expires: Date)?
    /// The model that words replies now (for "what model are you?").
    var talkModelName = "Qwen3.5 4B"

    func refreshCoreMemories() async {
        // A balanced profile (people, work, places, preferences, plans), not just the newest six (M3).
        let all = await memory?.recent(limit: 300) ?? []
        coreMemories = MemoryProfile.core(all).map(\.text)
        aetheraPrefs = all.filter { MemoryProfile.topic(of: $0) == .aethera }.prefix(5).map(\.text)
    }

    /// A command waiting for one missing piece ("Remind me to call mom" → "When?"): the next utterance fills it.
    var pendingSlot: (intent: Intent, expires: Date)?
    /// "What should I write to your daughter?" — the next utterance is the message (it sent the command itself as the
    /// text: "Sent a message to my daughter", 2026-11-13 19:08).
    var pendingSend: (tool: Tool, who: String, expires: Date)?

    /// A risky action waiting for the user's yes (Trash, pressing "Send"/"Delete"): runs only on "yes" within 20 s;
    /// "no" or any other utterance cancels it. Decided in code, never by the model.
    var pendingConfirmation: (run: @MainActor () async -> String, expires: Date)?
    /// The next utterance is the one that woke Aethera (its first word may be a bent "Jarvis": "Java").
    var wakeTurnPending = false
    /// A keyword-model wake is being confirmed by the transcript.
    private var verifyingWake = false
    var context = SessionContext()
    /// What Aethera said last and when (echo guard).
    var lastSpoken = ""
    var lastSpokenAt = Date.distantPast
    /// Set while fn-dictation owns the microphone, so saying "Aethera" mid-dictation doesn't hijack it.
    var suspended = false

    /// Time without a real exchange that ends a session (dropped echo / stray words don't extend it).
    static let sessionIdle: Double = 8

    init(model: NotchModel, recorder: AudioRecorder, transcriber: Transcriber, brain: CommandBrain,
         speaker: Speaker, settings: AppSettings, log: EventLog?) {
        self.model = model
        self.recorder = recorder
        self.transcriber = transcriber
        self.brain = brain
        self.speaker = speaker
        self.settings = settings
        self.log = log
        runner = ActionRunner(brain: brain)
        speculator = Speculator(transcriber: transcriber, brain: brain)
        speculator.onPartial = { [weak self] text in self?.heardPartial(text) }
        speculator.answerContext = { [weak self] in self?.answerContext() ?? LocationProvider.shared.contextLine() }
        runner.timers.onFire = { [weak self] l in
            Task { @MainActor in await self?.announce(Persona.timerDone(l), language: l) }
        }
        runner.timers.onChange = { [weak model] ends in model?.timerEnds = ends }
        model.onConfirm = { [weak self] yes in Task { await self?.answerFromNotch(yes) } }
        model.onTalk = { [weak self] in self?.talkFromNotch() }
        model.onHomeOpened = { [weak self] in
            // Not on Battery: there the models leave after a minute anyway, so a hover would only churn the disk.
            guard let self, self.power.keepWarm else { return }
            self.prewarm()
        }
        model.onCancelTimer = { [weak self] end in self?.runner.timers.cancel(end: end) }
        // A search engine asks "are you human?": the owner answers it himself in the notch browser (code never does).
        BrowserSearch.onCaptcha = { [weak self] url in
            guard let self else { return }
            AgentBrowser.shared.open(url)
            let ru = self.context.language == .russian
            await self.announce(ru ? "Поисковик просит подтвердить, что вы человек — это в браузере в вырезе, после этого исследование продолжится."
                                : "The search engine wants to check you're human — it's in the notch browser; the research carries on after.",
                                language: ru ? .russian : .english)
        }
        model.onStopResearch = { [weak self] in
            guard let self, self.stopResearch() else { return }
            self.model.card = NotchCard(kind: .result, symbol: "magnifyingglass", title: String(localized: "Research stopped"))
        }
    }

    // MARK: - On / off

    func enable() async {
        guard phase == .off else { return }
        releaseSpeechTask?.cancel()
        WakePhrase.setLearned(settings.wakeLearned)
        await applyTalkModel()
        if talkObserver == nil {
            talkObserver = NotificationCenter.default.addObserver(forName: AppSettings.TalkModel.changed, object: nil,
                                                                  queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.applyTalkModel(reload: true) }
            }
        }
        guard ModelPaths.missing.isEmpty,
              let w = WakeWordDetector(modelDir: ModelPaths.kws, threshold: Float(settings.wakeThreshold)),
              let v = SpeechEndpointer(model: ModelPaths.vad)
        else {
            Log.assistant.error("models missing: \(ModelPaths.missing.joined(separator: ","), privacy: .public)")
            model.state = .error(String(localized: "Aethera models missing"))
            return
        }
        w.onWake = { [weak self] _ in Task { @MainActor in self?.keywordWake() } }
        v.onEvent = { [weak self] event, _ in Task { @MainActor in self?.vadEvent(event) } }
        wake = w
        vad = v
        let silence = self.silence
        let levels = self.levels
        let agc = InputGain()
        let gate = WakeGate()
        recorder.onChunk = { chunk in
            let boosted = agc.process(chunk)  // quiet mics: the wake word needs ~−20 dBFS (see InputGain)
            let rms = AudioRecorder.rms(chunk)
            let heard = gate.gate(boosted, rms: rms)  // the wake-word network only while there is sound
            if heard.opened { w.reset() }
            if !heard.audio.isEmpty { w.feed(heard.audio) }
            v.feed(boosted)
            levels.add(rms)
            if silence.observe(rms, samples: chunk.count) { w.reset() }
        }
        recorder.keepRunning = true
        recorder.setEchoCancellation(false)  // on only during a conversation — see conversationAudio(_:)
        do { try recorder.startEngine() } catch {
            Log.assistant.error("mic start failed")
            return
        }
        speaker.attach(recorder: recorder)
        startSystemAudio()
        // Resolve the city once up front, so "where am I?" and the answer context know it (only if already allowed —
        // the permission prompt belongs to onboarding/settings).
        if LocationProvider.shared.isAllowed { LocationProvider.shared.requestAccess() }
        phase = .idle
        v.reset()  // in idle the VAD watches for speech so the transcript wake can run
        speaker.warmUp()
        Log.assistant.notice("jarvis on (echo cancellation in conversations: \(self.settings.echoCancellation ? "on" : "off", privacy: .public))")
        Task {
            await refreshCoreMemories()
            await restoreConversation()
        }
        let voiceThreshold = settings.wakeVoiceThreshold
        Task.detached(priority: .utility) { [weak self] in
            let matcher = WakeSamples.matcher(threshold: voiceThreshold)
            await MainActor.run { self?.nameMatcher = matcher }
        }
        // The LLMs load next to the speech models (GPU vs Neural Engine), not after them: after Talk the first words
        // come within ~2 s and used to wait for both speech models + both LLMs in a row.
        prewarm()
        Task.detached(priority: .utility) { [weak self, brain, transcriber, uzbekEngine] in
            await transcriber.setKeepLoaded(true)
            try? await transcriber.warmUp()
            await uzbekEngine?.keepUzbekLoaded(true)
            try? await brain.prepare()
            await self?.writeLines()
            await self?.scheduleConsolidation()
        }
        if turnDetector == nil, FileManager.default.fileExists(atPath: ModelPaths.smartTurn.path) {
            Task.detached(priority: .utility) { [weak self] in
                do {
                    let detector = try SmartTurn(model: ModelPaths.smartTurn)
                    _ = try detector.probability([Float](repeating: 0, count: 16_000))  // first run builds the graph
                    await MainActor.run { self?.turnDetector = detector }
                    Log.assistant.notice("smart turn ready")
                } catch {
                    Log.assistant.error("smart turn unavailable: \(String(describing: error), privacy: .public)")
                }
            }
        }
        micReport = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(first ? 5 : 30))
                first = false
                guard let self else { return }
                let s = self.recorder.takeStats()
                let db = s.peak > 0 ? 20 * log10(s.peak) : -120
                Log.assistant.notice("mic: \(s.chunks) chunks, peak \(db, format: .fixed(precision: 1)) dBFS, convert errors \(s.convertErrors), input \(s.inputFormat, privacy: .public), echo cancellation \(self.recorder.echoCancellation ? "on" : "off", privacy: .public)")
                // Safety net: real microphones are never exactly 0. Digital silence with voice processing on means
                // this input/voice-processing combination is broken — run without it rather than go deaf.
                if s.chunks > 0, s.peak == 0, self.recorder.echoCancellation {
                    Log.assistant.error("mic delivers digital silence with echo cancellation — turning it off")
                    self.echoBroken = true
                    self.recorder.setEchoCancellation(false)
                }
            }
        }
        // macOS pages out a model nobody touched for a while and the next reply then waits on the disk
        // (ykdojo/super-voice-assistant, MIT): once a minute, while idle, run 1 s of silence through the speech model.
        keepWarm = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                guard self.phase == .idle, !self.recorder.isCapturing, self.power.keepWarm else { continue }
                _ = try? await self.transcriber.transcribe([Float](repeating: 0, count: 16_000))
            }
        }
    }

    /// The speech models were kept resident for good after a Talk conversation (861 MB with Aethera idle and listening
    /// off, 2026-11-17). Now they stay for the power mode's window, like the brain, then go back to their own 5-minute
    /// idle unload; the voices go too.
    func scheduleSpeechRelease() {
        releaseSpeechTask?.cancel()
        let after = power.releaseModelsAfter
        releaseSpeechTask = Task { [weak self] in
            try? await Task.sleep(for: after)
            guard !Task.isCancelled, let self, self.phase == .off else { return }
            await self.transcriber.setKeepLoaded(false)
            await self.uzbekEngine?.keepUzbekLoaded(false)
            self.speaker.releaseVoices()
            Log.assistant.notice("speech models may unload now")
        }
    }

    /// `keepModels`: only the mic closes (after a Talk-button conversation); the models stay loaded for the next one.
    func disable(keepModels: Bool = false) {
        guard phase != .off else { return }
        endSession()
        keepWarm?.cancel()
        keepWarm = nil
        micReport?.cancel()
        micReport = nil
        recorder.onChunk = nil
        recorder.keepRunning = false
        recorder.stopEngine()
        recorder.setEchoCancellation(false)
        systemAudio?.stop()
        systemAudio = nil
        wake = nil
        vad = nil
        phase = .off
        context = SessionContext()
        // After a Talk-button conversation the memory pass goes on with the mic closed; switching Aethera off stops it.
        if keepModels {
            Log.assistant.notice("talk over: mic closed")
            scheduleSpeechRelease()
            return
        }
        consolidationTask?.cancel()
        Task {
            await brain.unload()
            await transcriber.setKeepLoaded(false)
            await self.uzbekEngine?.keepUzbekLoaded(false)
        }
        Log.assistant.notice("jarvis off")
    }

    /// fn pressed: dictation takes the microphone; any session ends.
    func yieldToDictation() {
        suspended = true
        model.card = nil
        if phase == .session { endSession() }
        watch?.cancel()
    }

    // MARK: - Wake

    /// The keyword model also fires on video speech (2026-11-12 23:17: a session started from a YouTube clip), so
    /// its wake is confirmed by transcribing the last 2 s: "Aethera" must actually be in the words (~0.1 s).
    private func keywordWake() {
        guard !suspended, phase == .idle, !verifyingWake else { return }
        verifyingWake = true
        if !recorder.isCapturing { recorder.beginCapture(preRoll: 2) }
        let window = Array(recorder.captureSnapshot().suffix(32_000))
        let computer = computerAudio(seconds: 2.5)
        Task { [weak self] in
            guard let self else { return }
            let text = (try? await self.transcriber.transcribe(window).text) ?? ""
            self.verifyingWake = false
            guard self.phase == .idle, !self.suspended else { return }
            guard WakePhrase.containsWake(text) else {
                Log.assistant.notice("wake rejected: keyword fired but no 'Aethera' in the words")
                if !self.vadSpeaking { _ = self.recorder.endCapture() }
                return
            }
            if await self.cameFromComputer(computer, heard: nil) {
                Log.assistant.notice("wake rejected: 'Aethera' came from the computer's own audio")
                if !self.vadSpeaking { _ = self.recorder.endCapture() }
                return
            }
            guard self.phase == .idle, !self.suspended else { return }
            Log.assistant.notice("wake (keyword)")
            self.startSession(continuing: self.vadSpeaking)
        }
    }

    /// Enters conversation mode. `continuing` = the user is still mid-utterance ("Aethera, open…"): keep (or open)
    /// the capture so the VAD's end of speech delivers the whole utterance — no pause after "Aethera" needed.
    func startSession(continuing: Bool) {
        consolidationTask?.cancel()  // the user comes first: a running summary stops at the next token
        if Embedder.available { Task.detached(priority: .utility) { try? await Embedder.shared.load() } }  // M3 recall
        watch?.cancel()
        watch = nil
        phase = .session
        onSessionStart?()
        model.card = nil
        sessionTurns = 0
        sessionStartedAt = .now
        wakeTurnPending = continuing
        NSSound(named: "Tink")?.play()
        inUtterance = continuing
        if continuing {
            if !recorder.isCapturing { recorder.beginCapture(preRoll: 0.6) }
            startSpeculating()
        }
        model.resetLevels()
        model.state = .listening
        touchSession()
    }

    /// Echo cancellation only while a conversation runs. macOS lowers every other sound while voice processing is
    /// on — even at the lowest ducking level — so music and videos were quieter for as long as Aethera ran and came
    /// back at Quit (owner 2026-11-13). Turned on after the owner's first sentence (he has stopped talking, so the
    /// engine restart loses nothing) and before Aethera's first reply, which is when it is needed.
    func conversationAudio(_ on: Bool) {
        let want = on && settings.echoCancellation && !echoBroken
        guard recorder.echoCancellation != want else { return }
        let t0 = ContinuousClock.now
        recorder.setEchoCancellation(want)
        Log.assistant.notice("echo cancellation \(want ? "on" : "off", privacy: .public) in \(SelfTest.ms(t0.duration(to: .now))) ms")
    }

    func endSession() {
        guard phase == .session else { return }
        defer { conversationAudio(false) }
        sessionTimer?.cancel()
        probe?.cancel()
        probe = nil
        holdTimer?.cancel()
        holdTimer = nil
        pendingAnswer?.task.cancel()
        pendingAnswer = nil
        supersededThrough = turnCounter
        speaker.stop()
        speculator.stop()
        _ = recorder.endCapture()
        inUtterance = false
        phase = .idle  // the conversation is kept — a pause is not a goodbye (see AssistantContext.swift)
        if talkOnly {
            talkOnly = false
            Task { @MainActor [weak self] in self?.disable(keepModels: true) }  // mic closed; replies stay quick
        }
        vad?.reset()
        vadSpeaking = false
        model.card = nil
        pendingConfirmation = nil
        model.state = .idle
        Log.assistant.notice("session end")
        scheduleConsolidation()
    }

    /// A real exchange (accepted command, Aethera's reply) pushes the end of the session back. Speech that turns out
    /// not to be for Aethera doesn't — otherwise a video playing nearby would keep the session open forever.
    func touchSession(after seconds: Double = sessionIdle) {
        sessionTimer?.cancel()
        sessionTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.phase == .session else { return }
            let userMidSentence = self.vadSpeaking && Date.now.timeIntervalSince(self.speechSince) < 10
            // A yes/no question on screen keeps the conversation open until it expires.
            let asking = self.pendingConfirmation.map { Date.now < $0.expires } ?? false
            if self.speaker.isSpeaking || self.turnsInFlight > 0 || userMidSentence || self.holdTimer != nil || asking {
                self.touchSession(after: 1)  // busy: look again soon, don't grant a whole new window
            } else {
                self.endSession()
            }
        }
    }

    /// Time, place and the conversation so far — the first line of every question the model answers.
    func answerContext() -> String {
        var line = LocationProvider.shared.contextLine() + " · " + Persona.selfFacts(talkModel: talkModelName)
        if !coreMemories.isEmpty { line += " · The user asked you to remember: " + coreMemories.joined(separator: "; ") }
        if !aetheraPrefs.isEmpty { line += " · How the user wants you to behave — follow it: " + aetheraPrefs.joined(separator: "; ") }
        if !earlierSummary.isEmpty { line += " · Earlier conversations (summary): \(earlierSummary)" }
        let dictated = DictationHistory.shared.contextLine()
        if !dictated.isEmpty { line += " · \(dictated)" }
        if !context.history.isEmpty { line += " · Conversation so far: \(context.dialogue)" }
        if let research = researchStatus() { line += " · \(research)" }
        if let notes = notesStatus() { line += " · \(notes)" }
        return line
    }

    private func startSpeculating() {
        let recorder = self.recorder
        speculator.start { recorder.captureSnapshot() }
        speculator.speechStarted = true
    }

    // MARK: - Microphone events

    private func vadEvent(_ event: SpeechEndpointer.Event) {
        vadSpeaking = event == .speechStarted
        if vadSpeaking { speechSince = .now }
        switch phase {
        case .idle: idleSpeech(event)
        case .session: sessionSpeech(event)
        case .off: break
        }
    }

    private func sessionSpeech(_ event: SpeechEndpointer.Event) {
        switch event {
        case .speechStarted:
            holdTimer?.cancel()  // the user went on after an unfinished-sounding pause: keep the same utterance
            holdTimer = nil
            if !inUtterance {
                inUtterance = true
                recorder.beginCapture(preRoll: 0.6)
                startSpeculating()
            }
            if speaker.isSpeaking {
                // Possible barge-in: drop Aethera's volume at once. Two independent checks decide whether it is the
                // user (stop talking) or Aethera's own echo (carry on): the loudness probe below (~0.45 s) and the
                // first partial transcript (heardPartial). Either one saying "person" stops the voice.
                startBargeInProbe()
            } else {
                model.state = .listening
            }
        case .speechEnded:
            guard inUtterance else { return }
            guard let detector = turnDetector else { return finishUtterance() }
            // Silence alone cut the owner off mid-sentence; ask Smart Turn whether the pause sounds finished (~30 ms).
            let audio = recorder.captureSnapshot()
            Task.detached(priority: .userInitiated) { [weak self] in
                let p = (try? detector.probability(audio)) ?? 1
                await MainActor.run { self?.turnChecked(p) }
            }
        }
    }

    private func turnChecked(_ p: Float) {
        guard phase == .session, inUtterance, !vadSpeaking, holdTimer == nil else { return }  // resumed meanwhile
        if p >= 0.5 { return finishUtterance() }
        Log.assistant.notice("pause sounds unfinished (p=\(p, format: .fixed(precision: 2))) — waiting")
        holdTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.unfinishedHold))
            guard let self, !Task.isCancelled, self.phase == .session, self.inUtterance, !self.vadSpeaking else { return }
            self.holdTimer = nil
            self.finishUtterance()
        }
    }

    /// The utterance is over: hand it to the turn queue and keep listening.
    private func finishUtterance() {
        guard inUtterance else { return }
        holdTimer?.cancel()
        holdTimer = nil
        inUtterance = false
        let samples = recorder.endCapture()
        let harvest = speculator.harvest(sampleCount: samples.count)
        speaker.duck(false)
        enqueueTurn(samples: samples, knownText: harvest.transcript, harvest: harvest)
    }

    private func startBargeInProbe() {
        guard probe == nil else { return }
        let before = levels.mean(last: 0.25)
        speaker.duck(true)
        probe = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled else { return }
            self.probe = nil
            guard self.phase == .session, self.speaker.isSpeaking else { return }
            let during = self.levels.bins(last: 0.4)
            if BargeInProbe.isPerson(before: before, during: during) {
                Log.assistant.notice("barge-in (loudness probe)")
                self.noteCutOff()
                self.speaker.stop()
                self.model.state = .listening
            } else {
                Log.assistant.notice("probe: own echo, carrying on")
                self.speaker.duck(false)
            }
        }
    }

    /// Partial transcript while the user is talking. If Aethera is talking too and these aren't its own words
    /// coming back through the mic, the user is interrupting: stop the voice (never the actions).
    private func heardPartial(_ text: String) {
        guard phase == .session, speaker.isSpeaking,
              Conversation.isInterruption(heard: text, spoken: speaker.currentText) else { return }
        Log.assistant.notice("barge-in (words)")
        noteCutOff()
        speaker.stop()
        model.state = .listening
    }

    // MARK: - Transcript wake (the owner's "Jarvis" is too soft for the keyword model — see 2026-11-12 notes)

    private func idleSpeech(_ event: SpeechEndpointer.Event) {
        guard !suspended else { return }
        switch event {
        case .speechStarted:
            openingRejected = false
            recorder.beginCapture(preRoll: 0.5)
            watch?.cancel()
            watch = Task { [weak self] in await self?.watchForWake() }
        case .speechEnded:
            watch?.cancel()
            watch = nil
            let samples = recorder.endCapture()
            vad?.reset()
            // His voice first: the sound of his "Aethera" at the start wakes it however the speech model spells it —
            // even when the watcher already gave up on the words ("ethereum", "Айср"…).
            if let matcher = nameMatcher, samples.count <= 16_000 * 8, let nameEnds = matcher.match(samples) {
                let computer = computerAudio(seconds: Double(samples.count) / 16_000 + 0.5)
                Task { [weak self] in await self?.voiceWake(samples, nameEnds: nameEnds, computer: computer) }
                return
            }
            guard samples.count <= 16_000 * 6, !openingRejected else { return }
            let computer = computerAudio(seconds: Double(samples.count) / 16_000 + 0.5)
            // Short commands ("Jarvis, pause") can end before the watcher's first look — check once: the opening
            // first, the whole sentence only when it starts with "Aethera" (most speech near the Mac is not for him).
            Task { [weak self] in
                guard let self else { return }
                let head = Self.wakeHead(samples)
                guard let openingOut = try? await self.transcriber.transcribe(head) else { return }
                let opening = openingOut.text
                guard WakePhrase.startsWithWake(opening), !self.suspended else {
                    if let miss = WakePhrase.nearMiss(opening) { Log.assistant.notice("wake near-miss: \(miss, privacy: .public)") }
                    return
                }
                let whole = head.count == samples.count ? openingOut
                    : ((try? await self.transcriber.transcribe(samples)) ?? openingOut)
                let t = whole.text
                guard WakePhrase.startsWithWake(t) else { return }
                if await self.cameFromComputer(computer, heard: nil) {
                    Log.assistant.notice("wake rejected: 'Aethera' came from the computer's own audio")
                    return
                }
                if self.phase == .idle {
                    Log.assistant.notice("wake (transcript, whole utterance)")
                    self.startSession(continuing: false)
                    self.wakeTurnPending = true  // this whole utterance is the wake one
                } else if !(self.phase == .session && self.sessionTurns == 0 && !self.inUtterance) {
                    return  // the keyword model already woke a session that has this utterance
                }
                self.enqueueTurn(samples: samples, knownText: t, harvest: nil, knownConfidence: whole.confidence)
            }
        }
    }

    /// The voice match woke it: the rest of the utterance (after the name) is the command; just the name opens a
    /// session like "Aethera?" does.
    private func voiceWake(_ samples: [Float], nameEnds: Int, computer: [Float]?) async {
        if await cameFromComputer(computer, heard: nil) {
            Log.assistant.notice("wake rejected: the name came from the computer's own audio")
            return
        }
        guard phase == .idle, !suspended else { return }
        Log.assistant.notice("wake (voice match)")
        startSession(continuing: false)
        let rest = Array(samples[min(nameEnds, samples.count)...])
        if rest.count >= 16_000 / 2, SpeechEndpointer.containsSpeech(rest) != false {
            enqueueTurn(samples: rest, knownText: nil, harvest: nil)
        } else {
            wakeTurnPending = true
            enqueueTurn(samples: samples, knownText: "Aethera", harvest: nil)
        }
    }

    /// "Jarvis" counts only at the start of a sentence, so the idle check reads only the opening. It used to
    /// re-transcribe the whole growing recording every 0.45 s for any speech near the Mac — most of the remaining
    /// idle CPU (profile 2026-11-13 17:30: CoreML/Parakeet on worker threads).
    nonisolated static let wakeWindow = 2.5

    nonisolated static func wakeHead(_ audio: [Float]) -> [Float] { Array(audio.prefix(Int(wakeWindow * 16_000))) }

    private func watchForWake() async {
        var looked = 0
        while !Task.isCancelled, phase == .idle {
            try? await Task.sleep(for: .milliseconds(450))
            let audio = Self.wakeHead(recorder.captureSnapshot())
            if looked >= Int(Self.wakeWindow * 16_000) { openingRejected = true; return }  // read: not for Aethera
            guard audio.count - looked >= 3_200 else { continue }
            looked = audio.count
            guard let t = try? await transcriber.transcribe(audio).text, !Task.isCancelled, phase == .idle else {
                continue
            }
            if WakePhrase.startsWithWake(t) {
                guard !suspended else { return }
                if await cameFromComputer(computerAudio(seconds: Double(audio.count) / 16_000 + 0.7), heard: nil) {
                    Log.assistant.notice("wake rejected: 'Aethera' came from the computer's own audio")
                    return
                }
                guard phase == .idle else { return }
                Log.assistant.notice("wake (transcript)")
                startSession(continuing: true)
                return
            }
            let words = t.split(whereSeparator: { $0 == " " }).count
            if words >= 4 {  // normal speech, not for Aethera
                if let miss = WakePhrase.nearMiss(t) { Log.assistant.notice("wake near-miss: \(miss, privacy: .public)") }
                openingRejected = true
                return
            }
        }
    }

    // MARK: - Unprompted speech

    /// Timer done etc. Waits for Aethera to finish talking instead of being dropped in a conversation.
    func announce(_ text: String, language: SpokenLanguage) async {
        while speaker.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
        model.state = .result(text)
        await speaker.say(text, language: language)
        model.state = phase == .session ? .listening : .idle
    }

    nonisolated static func json(_ i: Intent) -> String {
        let d = try? JSONSerialization.data(withJSONObject: ["t": i.tool.rawValue, "a": i.args])
        return d.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

/// Counts consecutive quiet audio on the audio thread; returns true once when ~3 s of silence is reached.
final class SilenceTracker: @unchecked Sendable {
    private var quietSamples = 0
    private var fired = false
    private let lock = NSLock()

    func observe(_ rms: Float, samples: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        // 0.0015 RMS ≈ −56 dBFS: owner's room noise is 0.0001–0.0003, his speech 0.003–0.01 (measured).
        if rms > 0.0015 { quietSamples = 0; fired = false; return false }
        quietSamples += samples
        if !fired, quietSamples >= 48_000 { fired = true; return true }
        return false
    }
}
