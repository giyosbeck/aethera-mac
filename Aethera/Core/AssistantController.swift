import AppKit

/// "Aethera" mode: a conversation opened by the Talk button in the notch (the wake word went on 2026-12-14).
///
/// off     — the microphone is closed.
/// idle    — the microphone has just opened and the conversation is about to start.
/// session — Aethera listens continuously, like a person in a conversation: every utterance is a command, it keeps
///           listening while acting and while talking, and the user can talk over it (echo cancellation). Talking
///           over Aethera stops its voice; actions already started are never cancelled. "Stop" silences it;
///           "bye/thanks/пока" ends the session; 8 s of quiet ends it too, and the microphone closes.
@MainActor
final class AssistantController {
    enum Phase: Equatable { case off, idle, session }

    private(set) var phase: Phase = .off
    let model: NotchModel
    let recorder: AudioRecorder
    let transcriber: Transcriber
    /// Uzbek voice commands: the Uzbek model hears the turn too (set by the app when the model is installed).
    var uzbekEngine: AutoDictationEngine?
    /// F5: what the power mode allows right now.
    var power = PowerPolicy.resolve(.auto, onBattery: false, lowPower: false)
    let brain: CommandBrain
    let runner: ActionRunner
    /// `--selftest-requests`: words given instead of heard, nothing kept in memory, and no AI requests for the instant lines.
    var heardAs: ((String) -> Heard)?
    /// Tests: what the AI would choose, without asking it.
    var routedAs: ((String) async throws -> Intent)?
    var remembers = true
    var writesLines = true
    let speaker: Speaker
    let settings: AppSettings
    let log: EventLog?
    private(set) var vad: SpeechEndpointer?
    let speculator: Speculator
    private var sessionTimer: Task<Void, Never>?
    private var micReport: Task<Void, Never>?
    private var aiObserver: NSObjectProtocol?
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
        let text = await brain.phrase(Told(facts: Persona.facts(kind), line: Persona.emergency(kind, l)),
                                      userSaid: kind == .ack ? "Aethera" : "bye", previous: lastLine[key] ?? "", language: l)
        lastLine[key] = text
        return text
    }

    /// Asks the AI for fresh variants of the instant lines and pre-renders them (on every launch and whenever the AI
    /// in Settings changes).
    private func writeLines() async {
        guard writesLines else { return }
        var written: [String: [String]] = [:]
        // Uzbek lines only for someone who talks Uzbek: two more AI requests at every launch otherwise.
        let uzbek = settings.language.usesUzbek && !Voices.usable(for: .uzbek).isEmpty
        for l in [SpokenLanguage.english, .russian] + (uzbek ? [.uzbek] : []) {
            for kind in [Persona.Line.ack, .goodbye] {
                guard !Task.isCancelled else { return }
                let v = await brain.variants(Persona.facts(kind), userSaid: kind == .ack ? "Aethera" : "Thanks, bye",
                                             count: 5, language: l)
                guard !v.isEmpty else { continue }
                written["\(kind.rawValue).\(l.rawValue)"] = v
                await speaker.prerender(v, language: l)
            }
        }
        // Only kinds that came back are replaced: a failed AI keeps the lines it wrote before.
        lines.merge(written) { _, new in new }
        Log.assistant.notice("instant lines written by the model: \(written.values.map(\.count).reduce(0, +))")
    }

    /// Settings → AI (and at launch): the name Aethera gives for itself, and fresh instant lines from the new AI.
    private func applyAI(reload: Bool = false) async {
        let name = await Task.detached { LLMConfig.current().map { "\($0.provider.title), \($0.model)" } }.value  // Keychain
        aiName = name ?? "no AI connected yet"
        Log.assistant.notice("AI: \(name ?? "none", privacy: .public)")
        guard reload, phase != .off, name != nil else { return }
        // Settings changes come in bursts (service, model, check): write once, a moment after the last one.
        linesTask?.cancel()
        linesTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            try? await self.brain.prepare()
            await self.writeLines()
        }
    }
    private var linesTask: Task<Void, Never>?
    private let levels = LevelHistory()
    private var probe: Task<Void, Never>?
    /// Smart Turn end-of-turn model (nil = silence alone decides) and the wait after an unfinished-sounding pause.
    private var turnDetector: SmartTurn?
    private var holdTimer: Task<Void, Never>?
    /// When the voice activity detector last heard the user stop (the closing silence is over by then).
    private var speechEndedAt: ContinuousClock.Instant?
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

    /// Memory M2: consolidation waiting for the Mac to be quiet (see AssistantMemory.swift).
    var consolidationTask: Task<Void, Never>?
    /// After a Talk conversation the speech models and voices stay only as long as the power mode keeps the brain.
    var releaseSpeechTask: Task<Void, Never>?
    /// The mic went silent with voice processing once: stay without it until relaunch.
    var echoBroken = false
    /// The Aethera window waiting for the reply to a typed message (see `typed(_:)`).
    var typedWaiter: CheckedContinuation<String?, Never>?
    /// The rolling summary of what was said before the last eight exchanges (today, yesterday…), for the answer model.
    var earlierSummary = ""
    /// The first sentence of an answer already playing while the rest was generated (turn id, what was asked, the
    /// sentence, the playback, the speaker's interruption count when it started). No question: "Let me look", said
    /// while a command is being carried out, and not a part of its result.
    var earlySpeech: (id: Int, question: String?, text: String, task: Task<ContinuousClock.Instant?, Never>, mark: Int)?
    /// The question whose reply the owner cut off by talking on — his next words are its continuation (14:29: the
    /// second half was answered on its own and the meaning broke).
    var cutOff: (question: String, at: Date)?
    /// The answer being said now (its first sentence or the whole of it) and the question it belongs to. An action's
    /// confirmation is not one: it is never cut by the next sentence.
    var answering: (id: Int, question: String)?
    /// Turns up to this one were followed by another sentence he meant for Aethera (a "stop" doesn't count).
    var overtakenThrough = 0
    /// The last sentence made by joining (never cut off and joined again).
    var lastJoined: String?
    nonisolated static let cutOffWindow: TimeInterval = 10

    /// The owner talked over a reply: remember what that reply was answering.
    func noteCutOff() {
        // Never a sentence that was itself a join: the joins snowballed ("Не отправь через Телеграм." got glued to every
        // following sentence, 2026-11-13 19:23).
        // An answer's first sentence plays before its question is in the history: it is that question he cut off.
        // Nor a command that was carried out: joined to the next words it was asked for, and done, a second time.
        let last = context.history.last.flatMap { $0.did.isEmpty && Date.now.timeIntervalSince($0.at) < 30 ? $0.user : nil }
        // Nor the command being carried out right now, talked over while "Let me look" is said.
        if let early = earlySpeech, early.question == nil { return }
        guard let question = earlySpeech?.question ?? last else { return }
        setCutOff(question)
    }

    func setCutOff(_ question: String) {
        guard Speculator.key(question) != lastJoined.map(Speculator.key) else { return }
        cutOff = (question, .now)
    }

    /// Aethera's words as the mic could hear them now: it is talking, or stopped less than 3 s ago. A reply is spoken in
    /// parts (its first sentence, then the rest), and an echo can run across two of them: all of it counts.
    var ownWords: String {
        Self.ownWords(current: speaker.isSpeaking ? speaker.currentText : nil, last: lastSpoken,
                      quietFor: Date.now.timeIntervalSince(lastSpokenAt))
    }

    /// `current`: what the voice is saying, nil when it is quiet.
    nonisolated static func ownWords(current: String?, last: String, quietFor: TimeInterval) -> String {
        guard let current else { return quietFor < 3 ? last : "" }
        return last.contains(current) ? last : current
    }

    /// The next words joined with the cut-off question — unless they are a command of their own, a stop or a goodbye.
    nonisolated static func joined(_ next: String, cutOff: (question: String, at: Date)?, now: Date = .now) -> String? {
        guard let cut = cutOff, now.timeIntervalSince(cut.at) < cutOffWindow,
              !Conversation.isStop(next), !Conversation.isClosing(next), !Conversation.isDismiss(next),
              RuleRouter.route(Conversation.core(next)) == nil else { return nil }
        // Only an unfinished sentence (no final . ? !) or words that clearly go on with it.
        let unfinished = cut.question.trimmingCharacters(in: .whitespaces).last.map { !".?!…".contains($0) } ?? false
        let continues = next.lowercased().range(of: #"^(and|but|so|because|cause|or|then|like|i mean|и|а|но|потому|или|то есть|в смысле|ну)\b"#,
                                                options: .regularExpression) != nil
        guard unfinished || continues else { return nil }
        return cut.question + " " + next
    }

    /// A session started (the notch's Talk button) — the notch moves to the screen the owner is working on.
    var onSessionStart: (() -> Void)?
    /// The AI that words replies now (for "what model are you?").
    var aiName = "no AI connected yet"

    func refreshCoreMemories() async {
        // A balanced profile (people, work, places, preferences, plans), not just the newest six (M3).
        let all = await memory?.recent(limit: 300) ?? []
        coreMemories = MemoryProfile.core(all).map(\.text)
        aetheraPrefs = all.filter { MemoryProfile.topic(of: $0) == .aethera }.prefix(5).map(\.text)
    }

    var context = SessionContext()
    /// What Aethera said last and when (echo guard).
    var lastSpoken = ""
    var lastSpokenAt = Date.distantPast
    /// Set while fn-dictation owns the microphone, so a conversation doesn't start under it.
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
        speculator = Speculator(transcriber: transcriber)
        speculator.onPartial = { [weak self] text in self?.heardPartial(text) }
        runner.timers.onFire = { [weak self] l in
            Task { @MainActor in await self?.announce(Persona.timerDone(l), language: l) }
        }
        runner.timers.onChange = { [weak model] ends in model?.timerEnds = ends }
        model.onTalk = { [weak self] in self?.talkFromNotch() }
        model.onHomeOpened = { [weak self] in
            // Not on Battery: there the models leave after a minute anyway, so a hover would only churn the disk.
            guard let self, self.power.keepWarm else { return }
            self.prewarm()
        }
        model.onCancelTimer = { [weak self] end in self?.runner.timers.cancel(end: end) }
    }

    // MARK: - On / off

    func enable() async {
        guard phase == .off else { return }
        releaseSpeechTask?.cancel()
        await applyAI()
        if aiObserver == nil {
            aiObserver = NotificationCenter.default.addObserver(forName: LLMConfig.changed, object: nil,
                                                                queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.applyAI(reload: true) }
            }
        }
        guard let v = SpeechEndpointer(model: ModelPaths.vad) else {
            Log.assistant.error("models missing: \(ModelPaths.missing.joined(separator: ","), privacy: .public)")
            model.state = .error(String(localized: "Aethera models missing"))
            return
        }
        v.onEvent = { [weak self] event, _ in Task { @MainActor in self?.vadEvent(event) } }
        vad = v
        let levels = self.levels
        let agc = InputGain()
        recorder.onChunk = { chunk in
            v.feed(agc.process(chunk))  // quiet mics: the VAD is tuned on boosted audio (see InputGain)
            levels.add(AudioRecorder.rms(chunk))  // talking over Aethera (startBargeInProbe)
        }
        recorder.keepRunning = true
        recorder.setEchoCancellation(false)  // on only during a conversation — see conversationAudio(_:)
        do { try recorder.startEngine() } catch {
            Log.assistant.error("mic start failed")
            return
        }
        speaker.attach(recorder: recorder)
        phase = .idle
        v.reset()
        speaker.warmUp(uzbek: settings.language.usesUzbek)
        Log.assistant.notice("jarvis on (echo cancellation in conversations: \(self.settings.echoCancellation ? "on" : "off", privacy: .public))")
        Task {
            await refreshCoreMemories()
            await restoreConversation()
        }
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
        micReport?.cancel()
        micReport = nil
        recorder.onChunk = nil
        recorder.keepRunning = false
        recorder.stopEngine()
        recorder.setEchoCancellation(false)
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
    }

    /// Enters conversation mode.
    func startSession() {
        consolidationTask?.cancel()  // the user comes first: a running summary stops at the next token
        if Embedder.available, heardAs == nil { Task.detached(priority: .utility) { try? await Embedder.shared.load() } }  // M3 recall
        phase = .session
        onSessionStart?()
        model.card = nil
        sessionTurns = 0
        sessionStartedAt = .now
        NSSound(named: "Tink")?.play()
        inUtterance = false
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
        Task { @MainActor [weak self] in self?.disable(keepModels: true) }  // mic closed; replies stay quick
        vad?.reset()
        vadSpeaking = false
        model.card = nil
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
            if self.speaker.isSpeaking || self.turnsInFlight > 0 || userMidSentence || self.holdTimer != nil {
                self.touchSession(after: 1)  // busy: look again soon, don't grant a whole new window
            } else {
                self.endSession()
            }
        }
    }

    /// The clock in words for the model: the 2B read "01:32" as 1:32 PM; the part of day fixes that (and "Good
    /// morning" at night). The time zone stands in for a place — Aethera doesn't use Location Services.
    nonisolated static func nowLine(now: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEEE, d MMMM yyyy, HH:mm"
        let hour = Calendar.current.component(.hour, from: now)
        let part = hour < 5 ? "night" : hour < 12 ? "morning" : hour < 17 ? "afternoon" : hour < 22 ? "evening" : "night"
        return "Now: \(f.string(from: now)) (\(part)) · Time zone: \(TimeZone.current.identifier)"
    }

    /// Time and the conversation so far — the first line of every question the model answers.
    func answerContext() -> String {
        var line = Self.nowLine() + " · " + Persona.selfFacts(ai: aiName)
        if !coreMemories.isEmpty { line += " · The user asked you to remember: " + coreMemories.joined(separator: "; ") }
        if !aetheraPrefs.isEmpty { line += " · How the user wants you to behave — follow it: " + aetheraPrefs.joined(separator: "; ") }
        if !earlierSummary.isEmpty { line += " · Earlier conversations (summary): \(earlierSummary)" }
        if !context.history.isEmpty { line += " · Conversation so far: \(context.dialogue)" }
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
        case .session: sessionSpeech(event)
        case .idle, .off: break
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
            speechEndedAt = .now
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
        // From his last pause, not an earlier one he talked on after: that one cost him nothing.
        let hold = speechEndedAt.map { SelfTest.ms($0.duration(to: .now)) }
        enqueueTurn(samples: samples, knownText: harvest.transcript, harvest: harvest, holdMs: hold)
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
              Conversation.isInterruption(heard: text, spoken: ownWords) else { return }
        Log.assistant.notice("barge-in (words)")
        noteCutOff()
        speaker.stop()
        model.state = .listening
    }

    // MARK: - Unprompted speech

    /// Timer done etc. Waits for Aethera to finish talking instead of being dropped in a conversation. Over a full-screen
    /// app it is only heard.
    func announce(_ text: String, language: SpokenLanguage) async {
        while speaker.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
        model.dictating = false
        if !model.isAway { model.state = .result(text) }
        await speaker.say(text, language: language)
        model.state = phase == .session ? .listening : .idle
    }

    nonisolated static func json(_ i: Intent) -> String {
        let d = try? JSONSerialization.data(withJSONObject: ["t": i.tool.rawValue, "a": i.args], options: .sortedKeys)
        return ([d.map { String(decoding: $0, as: UTF8.self) } ?? ""] + i.then.map(json)).joined(separator: " ")
    }
}
