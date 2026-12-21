import AppKit
import Carbon.HIToolbox

/// Hold fn → record → release → speech model (tinyasr en-ru-uk / uz, tinylid picks in Automatic) → light clean-up →
/// paste at cursor → log.
/// Drives the notch UI.
@MainActor
final class DictationController {
    private let model: NotchModel
    private let recorder: AudioRecorder
    /// Aethera yields the microphone while fn is held and gets it back after.
    var onPressBegan: (() -> Void)?
    var onPressEnded: (() -> Void)?
    private let transcriber: Transcriber
    /// Uzbek dictation (tinyasr uz); nil = Uzbek not offered.
    private let uzbek: UzbekTranscriber?
    /// Automatic language: both models hear the press, `AutoDictationEngine.pick` chooses.
    private let auto: AutoDictationEngine?
    private let log: EventLog?
    private let settings: AppSettings
    /// For "Polished" dictation (shared with Aethera; nil = light clean-up only).
    private let brain: CommandBrain?
    private var pressedAt = ContinuousClock.now
    private var collapseTask: Task<Void, Never>?
    /// Typing on pauses while fn is held (DictationPacer).
    private var paceTask: Task<Void, Never>?
    /// One fn press: its model and language — fixed at key-down, so a press is never split between two models — and
    /// how far its audio was typed during pauses, the typing queue, what was typed. Each press owns its own, so a new
    /// press can't reset one that is still being transcribed (Uzbek takes ~3 s a piece; code review 2026-11-14).
    @MainActor private final class Press {
        let id: Int
        let engine: any DictationEngine
        let uzbek: Bool
        var typedUpTo = 0
        var typedText = ""
        /// A piece found no text field: the press ends with a Copy card instead of a paste.
        var unpasted = false
        var typingQueue: Task<Void, Never>?
        init(id: Int, engine: any DictationEngine, uzbek: Bool) {
            self.id = id
            self.engine = engine
            self.uzbek = uzbek
        }
    }
    private var press: Press?
    /// Id of the press being recorded. Set on begin, cleared synchronously on commit/cancel, so one press can
    /// never be transcribed and pasted twice (owner saw duplicated text on 2026-11-12).
    private var activePress: Int?
    private var pressCounter = 0
    /// After fn is released the microphone stays open this long, so a last word said while letting go is kept
    /// (Coucou keeps 600 ms; ours is shorter because it adds to total_ms — measure before raising it).
    static let releaseTail: Duration = .milliseconds(250)
    /// A commit is inside its release tail. A new press during it takes the old press's audio first (`cutTail`),
    /// so the two presses never share one capture.
    private var inTail = false
    private var cutTail: [Float]?
    private var commitsRunning = 0
    /// A Copy card stays this long (the words are only there), longer than a pasted result.
    static let copyHold: Duration = .seconds(20)

    init(model: NotchModel, transcriber: Transcriber, log: EventLog?, settings: AppSettings,
         recorder: AudioRecorder = AudioRecorder(), brain: CommandBrain? = nil, uzbek: UzbekTranscriber? = nil) {
        self.brain = brain
        self.uzbek = uzbek
        self.auto = uzbek.map { AutoDictationEngine(russianEnglish: transcriber, uzbek: $0) }
        self.recorder = recorder
        self.model = model
        self.transcriber = transcriber
        self.log = log
        self.settings = settings
        recorder.onLevel = { [weak model] rms in
            let level = AudioRecorder.level(fromRMS: rms)
            Task { @MainActor in model?.push(level: level) }
        }
        model.onCopy = { [weak self] text in self?.copyFromCard(text) }
    }

    func handle(_ event: DictationKeyEvent) {
        switch event {
        case .lock:
            guard let id = activePress else { return }
            Log.dictation.notice("hands-free press=\(id)")
        case .begin:
            pressCounter += 1
            activePress = pressCounter
            Log.dictation.notice("begin press=\(self.pressCounter) controller=\(ObjectIdentifier(self).hashValue)")
            onPressBegan?()
            begin()
        case .cancel:
            guard let id = activePress else { return }
            activePress = nil
            paceTask?.cancel()
            Log.dictation.notice("cancel press=\(id)")
            _ = recorder.stop()
            SystemMute.shared.release()
            show(.idle)
            onPressEnded?()
        case .commit:
            guard let id = activePress else {
                Log.dictation.error("commit without an active press — ignored")
                return
            }
            activePress = nil
            Log.dictation.notice("commit press=\(id)")
            let press = self.press
            commitsRunning += 1
            Task {
                await commit(press)
                commitsRunning -= 1
                // A new press started meanwhile: it owns the microphone (Aethera stays paused) and the notch.
                if activePress == nil { onPressEnded?() }
            }
        }
    }

    private func begin() {
        collapseTask?.cancel()
        // Chromium browsers build their page accessibility only when asked; by the paste it is awake.
        TextInserter.wakeAccessibility(of: NSWorkspace.shared.frontmostApplication)
        if inTail, cutTail == nil { cutTail = recorder.endCapture() }
        pressedAt = .now
        let engine: any DictationEngine
        switch settings.language {
        case .uzbek: engine = uzbek ?? transcriber
        case .automatic: engine = auto ?? transcriber
        case .russian, .english: engine = transcriber
        }
        let press = Press(id: pressCounter, engine: engine, uzbek: engine is UzbekTranscriber)
        self.press = press
        do {
            try recorder.start()
            SystemMute.shared.engage()
            model.resetLevels()
            show(.listening)
            // Load the model while the user is still speaking, so the first dictation after idle is not slower.
            Task { try? await engine.warmUp() }
            paceTask?.cancel()
            paceTask = Task { [weak self] in await self?.typeOnPauses(press) }
        } catch {
            show(.error(String(localized: "Mic unavailable")))
        }
    }

    /// While fn is held: each finished piece (speech + 0.7 s pause) is turned into text and typed at once, in order.
    private func typeOnPauses(_ press: Press) async {
        while !Task.isCancelled, activePress == press.id {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, activePress == press.id else { return }
            let audio = recorder.captureSnapshot()
            guard let end = DictationPacer.segmentEnd(audio, from: press.typedUpTo) else { continue }
            let piece = Array(audio[press.typedUpTo..<end])
            press.typedUpTo = end
            let previous = press.typingQueue
            press.typingQueue = Task { [weak self] in
                await previous?.value
                await self?.typePiece(piece, of: press)
            }
        }
    }

    private func typePiece(_ samples: [Float], of press: Press) async {
        guard await Self.worthTranscribing(samples, uzbek: press.uzbek),
              let stt = try? await press.engine.transcribe(samples) else { return }
        let text = await finished(stt)
        guard !text.isEmpty else { return }
        let spaced = press.typedText.isEmpty ? text : " " + text
        if press.unpasted || TextInserter.focusTakesText() == false {
            press.typedText += spaced  // kept for the Copy card at release
            press.unpasted = true
            return
        }
        guard (try? await TextInserter.insert(spaced)) != nil else { return }
        press.typedText += spaced
        if activePress == press.id { show(.listening) }  // still holding fn: keep listening
    }

    /// A speech model can write words where nobody spoke (Kotib, a Whisper model, did), and a press's last part is mostly
    /// the pause before the release — so Uzbek audio goes to it only when Silero hears speech. The Russian/English model
    /// returns nothing on silence.
    private nonisolated static func worthTranscribing(_ samples: [Float], uzbek: Bool) async -> Bool {
        guard uzbek, !samples.isEmpty else { return true }
        return await Task.detached(priority: .userInitiated) { SpeechEndpointer.containsSpeech(samples) ?? true }.value
    }

    /// The dictation level of the app in front (Raw / Light punctuation / Polished), with tinyasr's paragraph breaks
    /// where that app takes them (`DictationParagraphs`): each paragraph leveled on its own, all at once, and joined
    /// back with the same breaks.
    private func finished(_ stt: Transcriber.Output) async -> String {
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let polish = settings.polish(for: app)
        let parts = DictationParagraphs.split(DictationParagraphs.text(stt, in: app))
        guard parts.count > 1 else { return await leveled(stt.text, polish: polish, uzbek: stt.uzbek) }
        let done = await withTaskGroup(of: (Int, String).self) { group in
            for (i, part) in parts.enumerated() {
                group.addTask { (i, await self.leveled(part.text, polish: polish, uzbek: stt.uzbek)) }
            }
            var out: [Int: String] = [:]
            for await (i, text) in group { out[i] = text }
            return out
        }
        let kept = parts.indices.compactMap { i in done[i].flatMap { $0.isEmpty ? nil : ($0, parts[i].separator) } }
        return kept.indices.map { kept[$0].0 + ($0 == kept.count - 1 ? "" : kept[$0].1) }.joined()
    }

    private func leveled(_ heard: String, polish: AppSettings.DictationPolish, uzbek: Bool) async -> String {
        let table = Vocabulary.table()
        let light = Vocabulary.apply(TextCleaner.clean(heard), table: table)
        // Uzbek: the Uzbek model already writes punctuation, and the punctuation/polish prompts don't know Uzbek — they
        // would "correct" Uzbek words. Fillers and spacing only.
        if uzbek, polish != .raw { return light }
        // A password field has the keyboard (secure input): the text never goes to the AI.
        if polish != .raw, IsSecureEventInputEnabled() { return light }
        switch polish {
        case .raw: return Vocabulary.apply(heard.trimmingCharacters(in: .whitespacesAndNewlines), table: table)
        case .light:
            // Punctuation where it belongs — Parakeet added almost none (owner 2026-11-13: "where is the
            // punctuation"). By the connected AI since 2026-12-14; no AI → the light clean-up as heard.
            return await brain?.punctuate(light).map { Vocabulary.apply($0, table: table) } ?? light
        case .polished:
            // The vocabulary goes on again after: the model may "correct" a name back to what the speech model heard.
            return await brain?.polish(light).map { Vocabulary.apply($0, table: table) } ?? light
        }
    }

    private func commit(_ press: Press?) async {
        let releasedAt = ContinuousClock.now
        paceTask?.cancel()
        inTail = true
        try? await Task.sleep(for: Self.releaseTail)
        inTail = false
        SystemMute.shared.release()  // a press that starts right away keeps the silence (engage cancels this)
        let whole: [Float]
        if let cut = cutTail {
            whole = cut  // a new press began during the tail and owns the recorder now
            cutTail = nil
        } else {
            whole = recorder.stop()
        }
        guard let press else { report(.idle); return }
        // Pieces typed while holding go first, in order. Say so while they finish (Uzbek: seconds, or minutes on
        // the model's first load) instead of a notch that still looks like it is listening.
        if press.typingQueue != nil { report(await press.engine.isReady ? .transcribing : .preparing) }
        await press.typingQueue?.value
        let typedBefore = press.typedText
        var samples = Array(whole[min(press.typedUpTo, whole.count)...])
        if await !Self.worthTranscribing(samples, uzbek: press.uzbek) { samples = [] }
        let audioMs = whole.count * 1000 / Int(AudioRecorder.sampleRate)
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        var entry = EventLog.Entry(kind: "dictation", app: app, transcript: "", output: typedBefore, audioMs: audioMs,
                                   sttMs: 0, insertMs: 0, totalMs: 0, confidence: 0,
                                   audioFile: nil)  // no audio is ever kept (2026-12-14)
        guard samples.count * 1000 / Int(AudioRecorder.sampleRate) >= 300 else {
            // Everything was typed during pauses — only the tail of silence is left.
            if typedBefore.isEmpty { report(.idle); return }
            DictationHistory.shared.add(typedBefore, app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "an app")
            if press.unpasted {
                entry.error = "no_field"
                offerCopy(typedBefore)
            } else {
                report(.result(typedBefore))
                scheduleCollapse()
            }
            await write(entry, from: releasedAt)
            return
        }
        report(await press.engine.isReady ? .transcribing : .preparing)
        do {
            let stt = try await press.engine.transcribe(samples)
            if stt.uzbek { Log.dictation.notice("uzbek stt ms=\(Int(stt.seconds * 1000)) audio_ms=\(audioMs)") }
            entry.transcript = stt.text
            entry.sttMs = Int(stt.seconds * 1000)
            entry.confidence = Double(stt.confidence)
            if settings.polish(for: app) != .raw, !stt.uzbek { report(.thinking) }
            let piece = await finished(stt)
            let text = typedBefore.isEmpty || piece.isEmpty ? piece : " " + piece
            entry.output = typedBefore + text
            guard !text.isEmpty else {
                if typedBefore.isEmpty { report(.idle) } else { report(.result(typedBefore)); scheduleCollapse() }
                await write(entry, from: releasedAt)
                return
            }
            if press.unpasted || TextInserter.focusTakesText() == false {
                // Nowhere to type: the words wait in the notch with a Copy button instead of vanishing.
                entry.error = "no_field"
                DictationHistory.shared.add(typedBefore + text, app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "an app")
                offerCopy((typedBefore + text).trimmingCharacters(in: .whitespaces))
                await write(entry, from: releasedAt)
                return
            }
            let insertStart = ContinuousClock.now
            try await TextInserter.insert(text)
            entry.insertMs = ms(insertStart.duration(to: .now))
            DictationHistory.shared.add(typedBefore + text, app: NSWorkspace.shared.frontmostApplication?.localizedName ?? "an app")
            report(.result(typedBefore + text))
            scheduleCollapse()
        } catch TextInserter.Failure.secureInput {
            entry.error = "secure_input"
            report(.error(String(localized: "Password field — not typing")))
            scheduleCollapse()
        } catch UzbekTranscriber.Failure.modelMissing {
            entry.error = "uzbek_model_missing"
            report(.error(String(localized: "Uzbek model not installed")))
            scheduleCollapse()
        } catch TinyASR.Failure.modelMissing {
            // No Parakeet to fall back on since 2026-12-04: without tinyasr's models nothing is heard — say why.
            entry.error = "speech_model_missing"
            report(.error(String(localized: "Speech model not installed")))
            scheduleCollapse()
        } catch TextInserter.Failure.notTrusted {
            entry.error = "no_accessibility"
            report(.error(String(localized: "Allow Accessibility for Aethera")))
            scheduleCollapse()
        } catch {
            entry.error = String(describing: error)
            report(.error(String(localized: "Could not transcribe")))
            scheduleCollapse()
        }
        await write(entry, from: releasedAt)
    }

    /// ⌃⌘V: the last dictation typed again where the cursor is (it is also on the voice: "type it again").
    func repasteLast() async {
        // Not while dictating or while a dictation is still being typed — it would land out of order.
        guard activePress == nil, commitsRunning == 0 else { return }
        guard let last = DictationHistory.shared.last else {
            show(.error(String(localized: "Nothing dictated yet")))
            scheduleCollapse()
            return
        }
        do {
            try await TextInserter.insert(last.text)
            show(.result(last.text))
        } catch TextInserter.Failure.secureInput {
            show(.error(String(localized: "Password field — not typing")))
        } catch {
            show(.error(String(localized: "Allow Accessibility for Aethera")))
        }
        scheduleCollapse()
    }

    /// total_ms = from key release to text inserted — the number the ≤1 s target is about.
    private func write(_ entry: EventLog.Entry, from releasedAt: ContinuousClock.Instant) async {
        var e = entry
        e.totalMs = ms(releasedAt.duration(to: .now))
        try? await log?.append(e)
    }

    private func scheduleCollapse(after hold: Duration = Tokens.Motion.resultHold) {
        collapseTask?.cancel()
        collapseTask = Task {
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled, activePress == nil else { return }
            if model.card?.kind == .copy { model.card = nil }
            show(.idle)
        }
    }

    /// The words had nowhere to go: shown with a Copy button (also ⌃⌘V later, once a field has the focus).
    private func offerCopy(_ text: String) {
        guard activePress == nil else { return }  // a new press has the notch
        model.card = .copy(text)
        show(.result(text))
        scheduleCollapse(after: Self.copyHold)
    }

    private func copyFromCard(_ text: String) {
        TextInserter.copy(text)
        model.card = nil
        show(.result(String(localized: "Copied")))
        scheduleCollapse()
    }

    private func show(_ state: NotchState) {
        model.dictating = state != .idle
        model.state = state
    }
    /// A finishing press's states; skipped once a new press has the notch (it shows listening).
    private func report(_ state: NotchState) { if activePress == nil { show(state) } }

    private func ms(_ d: Duration) -> Int {
        Int(d.components.seconds * 1000) + Int(d.components.attoseconds / 1_000_000_000_000_000)
    }
}
