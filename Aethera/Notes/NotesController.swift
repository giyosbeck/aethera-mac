import AppKit
import Foundation
import Observation

/// What Notes is doing. One job at a time: a recording, or the writing of one note.
enum NotesPhase: Equatable, Sendable {
    case idle
    case recording(since: Date)
    /// Writing a note: from a stopped recording or from a file. `progress` 0…1.
    case processing(title: String, step: String, progress: Double)

    enum Event: Equatable, Sendable {
        case start(Date)
        case stop
        case file(String)
        case step(String, Double)
        case finished
    }

    /// The next phase, or nil when the event isn't allowed now (a second start while recording, a stop with nothing
    /// recording, a file while a note is being written) — decided here, so the voice, the notch and the window agree.
    func next(_ e: Event) -> NotesPhase? {
        switch (self, e) {
        case (.idle, .start(let at)): return .recording(since: at)
        case (.idle, .file(let name)): return .processing(title: name, step: "Reading the file", progress: 0)
        case (.recording, .stop): return .processing(title: "Call notes", step: "Finishing the transcript", progress: 0)
        case (.processing(let title, _, _), .step(let what, let p)): return .processing(title: title, step: what, progress: p)
        case (.processing, .finished): return .idle
        default: return nil
        }
    }

    /// A step or title as shown on screen. The phase keeps the English words — they also go into the answer
    /// context (AssistantController.notesStatus) — and only the display is translated; a file's name passes through.
    static func shown(_ text: String) -> String {
        switch text {
        case "Reading the file": String(localized: "Reading the file")
        case "Call notes": String(localized: "Call notes")
        case "Finishing the transcript": String(localized: "Finishing the transcript")
        case "Transcribing": String(localized: "Transcribing")
        case "Telling the voices apart": String(localized: "Telling the voices apart")
        case "Writing the summary": String(localized: "Writing the summary")
        default: text
        }
    }

    var isRecording: Bool { if case .recording = self { true } else { false } }
    var isBusy: Bool { self != .idle }
}

/// Notes (owner-approved plan C3): record a call or meeting — the microphone is the owner, the Mac's own sound is the
/// others — transcribe it while it runs, and after Stop write a page with the summary, action items and transcript to
/// ~/Documents/Aethera/Notes. Or do the same for an audio/video file. Everything on this Mac. Nothing runs at idle:
/// the microphone engine, the system tap and the live loop exist only while recording.
@MainActor
@Observable
final class NotesController {
    static let shared = NotesController()

    private(set) var phase: NotesPhase = .idle
    /// The newest note written (the window and the done card open it).
    private(set) var lastNote: URL?
    /// The latest problem in words ("The microphone isn't allowed").
    private(set) var problem: String?

    /// Where notes go (tests and snapshots point it at a temp folder).
    @ObservationIgnored var folder = NoteStore.folder
    @ObservationIgnored private var transcriber: Transcriber?
    @ObservationIgnored private var uzbek: UzbekTranscriber?
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private weak var notch: NotchModel?

    @ObservationIgnored private var mic: NoteMicCapture?
    @ObservationIgnored private var tap: SystemAudioTap?
    @ObservationIgnored private var micChannel: NoteChannel?
    @ObservationIgnored private var systemChannel: NoteChannel?
    @ObservationIgnored private var micTrack = NoteTrack()
    @ObservationIgnored private var systemTrack = NoteTrack()
    @ObservationIgnored private var workDir: URL?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?

    /// The app's shared speech models and settings (one copy of each model in memory, not two).
    func configure(transcriber: Transcriber, uzbek: UzbekTranscriber?, settings: AppSettings, notch: NotchModel) {
        self.transcriber = transcriber
        self.uzbek = uzbek
        self.settings = settings
        self.notch = notch
        notch.onNotes = { [weak self] in self?.toggle() }
        notch.onTranscribeFile = { [weak self] url in self?.transcribe(file: url) }
        recoverLeftovers()
    }

    /// A crash or force quit mid-call left its WAVs in notes-work, where nobody would look. They may be the only copy
    /// of the call, so they are never deleted: they move to Notes/Unfinished (Notes → Show folder, then Transcribe a
    /// file…), and the notch says so. Empty leftovers go.
    func recoverLeftovers() {
        guard phase == .idle else { return }
        let moved = NoteStore.moveLeftovers(from: NoteStore.workFolder, to: NoteStore.unfinishedFolder,
                                            name: String(localized: "Unfinished recording"))
        guard moved > 0 else { return }
        Log.app.notice("notes: \(moved) unfinished recording(s) moved to Notes/Unfinished")
        notch?.showPeek(.init(symbol: "waveform", text: String(localized: "An unfinished recording was kept in Notes"),
                              urgency: 2), for: 6)
    }

    private var engines: NoteEngines? {
        guard let transcriber, let settings else { return nil }
        return NoteEngines(russianEnglish: transcriber, uzbek: uzbek,
                           mode: NoteEngines.mode(for: settings.language, uzbekInstalled: UzbekTranscriber.isInstalled()))
    }

    /// The notch's button: start, or stop what is recording.
    func toggle() {
        if phase.isRecording { _ = stop() } else { Task { _ = await start() } }
    }

    // MARK: - Recording

    /// Starts recording; returns what happened in words (for Aethera to say).
    func start() async -> String {
        if phase.isRecording { return "Already taking notes." }
        if case .processing = phase { return "Still writing the last note — one moment." }
        guard Permissions.microphoneGranted else {
            problem = String(localized: "The microphone isn't allowed — Settings, Privacy, Microphone.")
            return "Taking notes needs the microphone — it isn't allowed yet."
        }
        guard engines != nil, let next = phase.next(.start(.now)) else { return "Notes aren't ready yet." }
        let dir = NoteStore.workFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let origin = DispatchTime.now().uptimeNanoseconds
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let micChannel = try NoteChannel(url: dir.appendingPathComponent("mic.wav"), origin: origin)
            let systemChannel = try NoteChannel(url: dir.appendingPathComponent("system.wav"), origin: origin)
            let mic = NoteMicCapture()
            try mic.start { micChannel.append($0) }
            let resampler = NoteResampler()
            let tap = SystemAudioTap { samples, rate in systemChannel.append(resampler.convert(samples, rate: rate)) }
            tap.start { ok in if !ok { Log.app.error("notes: the Mac's sound can't be recorded (tap unavailable)") } }
            self.mic = mic
            self.tap = tap
            self.micChannel = micChannel
            self.systemChannel = systemChannel
        } catch {
            try? FileManager.default.removeItem(at: dir)
            problem = String(localized: "The microphone couldn't start.")
            return "Couldn't start recording — the microphone didn't open."
        }
        workDir = dir
        micTrack = NoteTrack()
        systemTrack = NoteTrack()
        problem = nil
        set(next)
        Log.app.notice("notes: recording")
        startLiveLoop()
        return "Taking notes. Tell the others they are being recorded; say “stop the notes” when you are done."
    }

    /// Every second while recording: the pieces that ended on a pause go to the speech model, so the transcript is
    /// ready seconds after Stop.
    private func startLiveLoop() {
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.phase.isRecording, let engines = self.engines else { return }
                for (channel, isMic) in [(self.micChannel, true), (self.systemChannel, false)] {
                    guard let channel, !Task.isCancelled else { continue }
                    var track = isMic ? self.micTrack : self.systemTrack
                    await NotesPipeline.drain(channel, into: &track, engines: engines, force: false)
                    if isMic { self.micTrack = track } else { self.systemTrack = track }
                }
            }
        }
    }

    /// Stops recording; the note is written in the background (the notch shows it). Returns what happened in words.
    func stop() -> String {
        guard let next = phase.next(.stop) else { return "No notes are being taken." }
        mic?.stop()
        tap?.stop()
        mic = nil
        tap = nil
        set(next)
        Log.app.notice("notes: stopped")
        let live = liveTask
        liveTask = nil
        let mc = micChannel, sc = systemChannel, dir = workDir
        micChannel = nil
        systemChannel = nil
        workDir = nil
        job = Task {
            await live?.value  // the piece being transcribed finishes first
            guard let engines = self.engines, let mc, let sc else { return }
            var m = self.micTrack, s = self.systemTrack
            await NotesPipeline.drain(mc, into: &m, engines: engines, force: true)
            await NotesPipeline.drain(sc, into: &s, engines: engines, force: true)
            m = await NotesPipeline.finish(mc, m)
            s = await NotesPipeline.finish(sc, s)
            // Diagnosis without content: a silent Mac channel on a call usually means the system-audio permission.
            Log.app.notice("notes: mic \(Int(m.seconds)) s (\(Int(m.voicedSeconds)) s voiced, \(m.words.count) words), Mac sound \(Int(s.seconds)) s (\(Int(s.voicedSeconds)) s voiced, \(s.words.count) words)")
            self.step("Telling the voices apart", 0.2)
            let built = await NotesPipeline.assembleCall(mic: m, system: s)
            let started = Date.now.addingTimeInterval(-max(m.seconds, s.seconds))
            let uzbekShare = Double(m.uzbekPieces + s.uzbekPieces) / Double(max(1, m.pieces + s.pieces))
            await self.write(built, source: .call, started: started, seconds: max(m.seconds, s.seconds),
                             uzbekShare: uzbekShare, audio: [m.wav, s.wav].compactMap { $0 }, workDir: dir)
        }
        return "Stopped the notes. The transcript and summary will be ready in a minute."
    }

    // MARK: - Files

    /// "Transcribe a file…" and files dropped on the notch: the same steps without the echo filter.
    func transcribe(file: URL) {
        guard let engines, let next = phase.next(.file(file.deletingPathExtension().lastPathComponent)) else {
            notch?.showPeek(.init(symbol: "waveform", text: String(localized: "Still writing a note — try again after it"), urgency: 2), for: 4)
            return
        }
        set(next)
        let dir = NoteStore.workFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        job = Task {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let channel = try NoteChannel(url: dir.appendingPathComponent("audio.wav"), origin: nil)
                var track = NoteTrack()
                try await NotesPipeline.read(file, into: channel, track: &track, engines: engines) { p in
                    Task { @MainActor in self.step("Transcribing", 0.6 * p) }
                }
                track = await NotesPipeline.finish(channel, track)
                self.step("Telling the voices apart", 0.62)
                let built = await NotesPipeline.assembleRoom(track)
                let date = (try? file.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
                await self.write(built, source: .file(file.lastPathComponent), started: date, seconds: track.seconds,
                                  uzbekShare: Double(track.uzbekPieces) / Double(max(1, track.pieces)),
                                  audio: [], workDir: dir)
            } catch {
                try? FileManager.default.removeItem(at: dir)
                self.failed((error as? LocalizedError)?.errorDescription ?? String(localized: "That file couldn't be transcribed."))
            }
        }
    }

    // MARK: - Writing the note

    private func write(_ built: NotesPipeline.Built, source: NoteDocument.Source, started: Date, seconds: Double,
                       uzbekShare: Double, audio: [URL], workDir: URL?) async {
        let replyUz = settings?.uzbekReply ?? .russian
        let plain = NoteBuilder.plain(built.lines, speakers: built.speakers)
        let language = NotesPipeline.summaryLanguage(transcript: plain, uzbekShare: uzbekShare, uzbekReply: replyUz)
        step("Writing the summary", 0.7)
        let summary = built.lines.isEmpty ? nil
            : await NoteSummarizer().summarize(plain.components(separatedBy: "\n"), language: language) { p in
                Task { @MainActor in self.step("Writing the summary", 0.7 + 0.28 * p) }
            }
        let fallback: String = {
            if case .file(let name) = source { return (name as NSString).deletingPathExtension }
            return language == .russian ? "Звонок" : "Call notes"
        }()
        let doc = NoteDocument(title: summary?.title ?? fallback, started: started, seconds: seconds, source: source,
                               speakers: built.speakers, lines: built.lines, summary: summary, language: language,
                               remarks: built.remarks + (summary?.skippedParts ?? 0 > 0
                                   ? ["\(summary?.skippedParts ?? 0) part(s) of the call got no notes from the model — read the transcript for them."] : []))
        do {
            let page = try NoteStore.save(doc, in: folder)
            if NotesController.keepsAudio(setting: settings?.notesKeepAudio ?? false,
                                          level: settings?.dataLevel ?? .minimal) {
                NoteStore.keepAudio(audio, for: page)
            }
            if let workDir { try? FileManager.default.removeItem(at: workDir) }
            lastNote = page
            Log.app.notice("notes: written — \(built.lines.count) lines, \(built.speakers.count) speakers, echo words removed \(built.echoRemoved), summary \(summary != nil)")
            finished(doc, page: page)
        } catch {
            if let workDir { try? FileManager.default.removeItem(at: workDir) }
            failed(String(localized: "The note couldn't be saved."))
        }
    }

    /// Audio is kept only when the owner asked for it AND Settings → Data keeps audio at all.
    nonisolated static func keepsAudio(setting: Bool, level: DataCollectionLevel) -> Bool { setting && level.keepsAudio }

    private func step(_ what: String, _ progress: Double) {
        if let next = phase.next(.step(what, progress)) { set(next) }
    }

    private func finished(_ doc: NoteDocument, page: URL) {
        set(phase.next(.finished) ?? .idle)
        guard let notch else { return }
        let card = NotchCard.note(title: doc.title, firstLines: NotesController.firstLines(doc), transcript: doc.transcript, page: page)
        // Aethera busy talking: a peek instead of taking the notch over.
        guard notch.state == .idle, !notch.browserOpen else {
            notch.showPeek(.init(symbol: "doc.text", text: String(localized: "Notes ready: \(doc.title)"), urgency: 2), for: 5)
            return
        }
        notch.card = card
        notch.state = .result(doc.title)
        Task { [weak notch] in
            try? await Task.sleep(for: .seconds(15))
            // Only if the card is still ours and nothing else took the notch meanwhile (a dictation, a turn).
            guard let notch, notch.card?.serial == card.serial, notch.state == .result(doc.title) else { return }
            notch.card = nil
            notch.state = .idle
        }
    }

    private func failed(_ why: String) {
        set(phase.next(.finished) ?? .idle)
        problem = why
        notch?.showPeek(.init(symbol: "exclamationmark.triangle", text: why, urgency: 2), for: 5)
    }

    /// The first lines of the transcript for the done card ("Me: …").
    nonisolated static func firstLines(_ doc: NoteDocument, count: Int = 3) -> String {
        let names = Dictionary(uniqueKeysWithValues: doc.speakers.map { ($0.id, $0.name) })
        let lines = doc.lines.prefix(count).map { "\(names[$0.speaker] ?? $0.speaker): \($0.text)" }
        return lines.isEmpty ? String(localized: "No speech was heard.") : lines.joined(separator: " · ")
    }

    private func set(_ p: NotesPhase) {
        phase = p
        notch?.notes = NotchModel.NotesActivity(p)
    }

    /// Aethera quits: the recording stops where it is (the WAVs stay in notes-work; nothing is half-written to Notes).
    func shutdown() {
        mic?.stop()
        tap?.stop()
        liveTask?.cancel()
        job?.cancel()
    }
}
