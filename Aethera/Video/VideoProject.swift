import AVFoundation
import Observation

/// One video being made or changed: its edit with every step, what the player shows, and how far the work is. The AI, the
/// style cards and the person's own hand all go through `apply`.
@MainActor
@Observable
final class VideoProject: Identifiable {
    enum Stage: Equatable {
        case waiting, fetching(Double), opening(Double), hearing(Double), looking, thinking, editing, ready
        /// A film: its script, its voice, its pictures.
        case writing, voicing(Double), drawing(Double)
        case saving(Double)
        case failed(String)
        case stopped

        var isWorking: Bool {
            switch self {
            case .waiting, .ready, .failed, .stopped: false
            default: true
            }
        }

        /// It ended without a video.
        var isOver: Bool { symbol != nil }

        var symbol: String? {
            switch self {
            case .failed: "exclamationmark.triangle"
            case .stopped: "stop.circle"
            default: nil
            }
        }
    }

    let id: UUID
    var name: String
    let card: StyleCard?
    let wanted: String
    /// Set when Aethera draws the video itself.
    var film: Film?
    let made: Date
    var stage: Stage
    private(set) var history: EditHistory?
    private(set) var context = EditContext()
    private(set) var media: [Int: SourceMedia] = [:]
    /// The finished file saved last.
    private(set) var file: URL?
    /// What the AI said about its work, or why it wasn't asked.
    var note: String?
    /// The AI is working on a wish typed beside the player.
    private(set) var asking = false

    /// The player's own things.
    @ObservationIgnored let player = AVPlayer()
    /// Seconds on the timeline.
    private(set) var time = 0.0
    private(set) var playing = false
    /// The piece the person clicked on.
    var selected: UUID?
    /// Somebody looks at it: only then is the player kept up to date.
    @ObservationIgnored private(set) var shown = false
    @ObservationIgnored private var built: VideoEdit?
    @ObservationIgnored private var music: (url: URL, voice: SourceMedia.Voice)?
    @ObservationIgnored private var making: [String: Task<SourceMedia.Voice, Error>] = [:]
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var observers: [Any] = []
    @ObservationIgnored var stop = StopFlag()
    /// Every change is written down here (the queue's store; tests pass nothing).
    @ObservationIgnored var keep: (VideoProject) -> Void = { _ in }
    /// Makes drawings and lays them in (the queue's maker).
    @ObservationIgnored var illustrate: (VideoProject, [VideoDrawing]) async throws -> Void = { _, _ in }

    init(name: String, card: StyleCard?, wanted: String = "") {
        (id, self.name, self.card, self.wanted, made, stage) = (UUID(), name, card, wanted, .now, .waiting)
    }

    init(_ record: VideoRecord) {
        (id, name, card, wanted, made, stage) = (record.id, record.name, record.card.flatMap(StyleCard.named), record.wanted, record.made, .ready)
        history = EditHistory(record.edit, line: record.lines.last ?? "")
        film = record.film
        file = record.file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    var edit: VideoEdit? { history?.edit }
    var isOpen: Bool { !media.isEmpty }
    /// The name of the style it is made in.
    var style: String? { film.flatMap { FilmStyle.named($0.style)?.name } ?? card.map { String(localized: $0.title) } }

    var record: VideoRecord? {
        edit.map { VideoRecord(id: id, name: name, card: card?.id, wanted: wanted, made: made, edit: $0, film: film,
                               lines: history?.steps.map(\.line).filter { !$0.isEmpty } ?? [], file: file) }
    }

    // MARK: Changing

    func begin(_ edit: VideoEdit, _ context: EditContext, _ media: [Int: SourceMedia]) {
        if history == nil { history = EditHistory(edit) }
        (self.context, self.media) = (context, media)
        update()
    }

    /// One more thing worth knowing, beside what is already said.
    func add(note more: String) { note = [note, more].compactMap(\.self).joined(separator: " ") }

    func forget() { (history, built) = (nil, nil) }

    /// Where the faces are is something learned about the footage, not a step.
    func see(_ points: [VideoEdit.FocusPoint], in source: Int) {
        history?.learn { $0.focus[source] = points }
        update()
    }

    /// What is said in a source, and its file when that is new: learned, not a step.
    func know(_ speech: SpeechMap, _ source: Int, _ file: SourceMedia? = nil) {
        context.speech[source] = speech
        if let file { media[source] = file }
    }

    func know(_ file: SourceMedia, _ source: Int) { media[source] = file }

    /// One step, whoever makes it. False: it changed nothing.
    @discardableResult
    func apply(_ ops: [EditOp], line: String? = nil, byAI: Bool = false) -> Bool {
        guard let before = edit else { return false }
        let after = before.applying(ops, context)
        guard after != before else { return false }
        history?.add(after, line: line ?? ops.last?.line(before, after, context) ?? "", byAI: byAI)
        if let selected, !after.clips.contains(where: { $0.id == selected }) { self.selected = nil }
        changed(from: before, to: after, look: byAI)
        return true
    }

    func undo() { travel { $0.undo() } }
    func redo() { travel { $0.redo() } }
    func go(to step: UUID) { travel { $0.go(to: step) } }

    private func travel(_ move: (inout EditHistory) -> Void) {
        guard let before = edit else { return }
        if history != nil { move(&history!) }
        if let after = edit, after != before { changed(from: before, to: after, look: true) }
    }

    private func changed(from before: VideoEdit, to after: VideoEdit, look: Bool) {
        time = min(look ? after.firstChange(since: before) ?? time : before.follow(time, in: after), after.seconds)
        update()
        keep(self)
    }

    func saved(_ url: URL) {
        file = url
        keep(self)
    }

    // MARK: The AI, asked from the editor

    func ask(_ words: String, director: Director = .init()) {
        work { [self] edit in
            let plan = try await plan(words, director, edit)
            let changed = await perform(plan.ops)
            note = plan.note ?? (changed || !plan.drawings.isEmpty ? nil : String(localized: "Nothing changed. Say it another way."))
            try await illustrate(self, plan.drawings)
        }
    }

    /// A picture over one phrase. The AI says what it shows; without one it is the phrase itself, with the picture it names.
    func draw(_ phrase: Phrase, director: Director = .init()) {
        work { [self] edit in
            let wish = "One drawing over phrase \(phrase.id), and nothing else: send only \"draw\"."
            var drawings: [VideoDrawing] = []
            do { drawings = try await plan(wish, director, edit).drawings } catch let e where !(e is CancellationError) {
                add(note: Self.message(e) + " " + String(localized: "The rest is drawn from ready-made layouts."))
            }
            let own = VideoDrawing.plain(phrase, Director.language(phrase.source, context), captions: edit.captions != nil)
            try await illustrate(self, drawings.isEmpty ? [own].compactMap(\.self) : drawings)
        }
    }

    /// Stop ends the wait for the AI at once.
    private func plan(_ words: String, _ director: Director, _ edit: VideoEdit) async throws -> (ops: [EditOp], drawings: [VideoDrawing], note: String?) {
        try await stop.until { [brief = card?.brief ?? StyleCard.words.brief, context] in
            try await director.plan(brief: brief, wanted: words, titles: [], edit: edit, context: context)
        }
    }

    /// Something asked for beside the player: one thing at a time, and Stop ends it.
    private func work(_ what: @escaping (VideoEdit) async throws -> Void) {
        guard !asking, let edit else { return }
        let before = stage
        (asking, note, stage) = (true, nil, .thinking)
        Task {
            do { try await what(edit) } catch let e where !(e is CancellationError) { note = Self.message(e) } catch {}
            if stage.isWorking { stage = before }
            if stop.isSet { stop = StopFlag() }
            asking = false
        }
    }

    /// The steps one by one, slowly enough to be watched; many cuts go faster.
    @discardableResult
    func perform(_ ops: [EditOp], pause: Double = 0.45) async -> Bool {
        let wait = shown ? min(pause, 9 / Double(max(ops.count, 1))) : 0
        var changed = false
        for op in ops where !stop.isSet {
            changed = apply([op], byAI: true) || changed
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        }
        return changed
    }

    // MARK: Playing

    func show() {
        shown = true
        if observers.isEmpty { observe() }
        update()
    }

    func hide() {
        shown = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        built = nil
    }

    func toggle() {
        guard let edit, player.currentItem != nil else { return }
        if playing { return player.pause() }
        if time > edit.seconds - 0.15 { seek(0) }
        player.play()
    }

    func seek(_ to: Double) {
        time = min(max(0, to), edit?.seconds ?? 0)
        player.seek(to: CMTime(seconds: time, preferredTimescale: EditComposer.scale), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func observe() {
        observers = [
            player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] at in
                MainActor.assumeIsolated { if let self, self.playing { self.time = at.seconds } }
            },
            player.observe(\.timeControlStatus) { [weak self] player, _ in
                let on = player.timeControlStatus != .paused
                Task { @MainActor in self?.playing = on }
            },
        ]
    }

    /// Gives the player the edit as it is now. Colours, captions and titles change under the running player; new cuts need
    /// a new item, at the same moment of the video.
    private func update() {
        guard shown, isOpen else { return }
        refresh?.cancel()
        refresh = Task { [weak self] in
            guard let self, let edit = self.edit, edit != self.built else { return }
            guard let ready = try? await self.composed(edit, longSide: 1280), !Task.isCancelled else { return }
            if let old = self.built, old.clips == edit.clips, old.ratio == edit.ratio, old.music == edit.music, old.shownInserts == edit.shownInserts,
               let item = self.player.currentItem {
                item.videoComposition = ready.video
            } else {
                let item = AVPlayerItem(asset: ready.composition)
                (item.videoComposition, item.audioMix) = (ready.video, ready.mix)
                let was = self.playing
                self.player.replaceCurrentItem(with: item)
                self.seek(self.time)
                if was { self.player.play() }
            }
            self.built = edit
        }
    }

    /// The edit as something to play or save; missing voices (a new speed) are made first.
    func composed(_ edit: VideoEdit, longSide: Double? = nil) async throws -> ComposedEdit {
        for source in edit.sources where source.hasSound {
            for speed in Set(edit.clips.filter { $0.source == source.id }.map(\.speed)) { try await voice(source.id, speed) }
        }
        if let wanted = edit.music?.url, music?.url != wanted {
            do { music = (wanted, try await SourceReader.music(wanted, cache: VideoPaths.cache, stop: stop)) } catch {
                try stop.check()
                // The player goes on without it; a finished video without its music would pass for a good one.
                if longSide == nil { throw SourceReader.Failure.noMusic }
            }
        }
        let (context, media, voice) = (context, media, edit.music.flatMap { m in music?.url == m.url ? music?.voice : nil })
        return try await Task.detached(priority: .userInitiated) {
            try EditComposer.compose(edit, context, media: media, music: voice, longSide: longSide)
        }.value
    }

    /// The player and the saving want the same voice at the same moment: it is made once, both wait for it.
    private func voice(_ source: Int, _ speed: Double) async throws {
        let key = SourceMedia.key(speed)
        guard let one = media[source], one.voices[key] == nil else { return }
        let name = "\(one.url.path) \(key)"
        let (cache, stop) = (VideoPaths.cache, stop)
        let task = making[name] ?? Task { try await SourceReader.voice(one, speed: speed, cache: cache, stop: stop) }
        making[name] = task
        defer { making[name] = nil }
        let made = try await task.value
        if media[source]?.url == one.url { media[source]?.voices[key] = made }
    }

    /// Why something didn't work, in the interface language.
    static func message(_ error: Error) -> String {
        switch error {
        case let e as LLMError: e.message
        case is CancellationError: String(localized: "Stopped.")
        case SourceReader.Failure.noPicture, SourceReader.Failure.unreadable: String(localized: "Couldn't read this video.")
        case SourceReader.Failure.noMusic: String(localized: "Couldn't read the music file. Choose another one, or take the music off.")
        case SourceReader.Failure.noDisk: String(localized: "Not enough free space on the disk.")
        case LinkFetcher.Failure.tools: String(localized: "Couldn't fetch the downloader. Check the internet and try again.")
        case LinkFetcher.Failure.tooLong: String(localized: "This video is longer than 4 hours.")
        case LinkFetcher.Failure.live: String(localized: "This is a live stream. Try again when it is over.")
        case LinkFetcher.Failure.unavailable(let why):
            why.isEmpty ? String(localized: "YouTube didn't give this video.") : String(localized: "YouTube didn't give this video: \(why)")
        case FilmMaker.Failure.needsAI: String(localized: "A topic alone needs an AI: connect one in Settings, or write the whole text here.")
        case FilmMaker.Failure.noVoice: String(localized: "The voice couldn't be loaded.")
        case Director.Failure.unreadable, FilmWriter.Failure.unreadable: String(localized: "The AI's answer couldn't be used. Try again.")
        case is MediaTranscriber.Failure: ShelfMediaJob.message(error)
        case VideoFFmpeg.Failure.failed(let why), EditSaver.Failure.failed(let why), FilmRenderer.Failure.failed(let why): String(localized: "Something went wrong: \(why.split(separator: "\n").last.map(String.init) ?? "")")
        default: String(localized: "Something went wrong: \(error.localizedDescription)")
        }
    }
}

extension VideoEdit {
    /// The same moment of the footage after a change; cut out: the nearest place.
    func follow(_ time: Double, in after: VideoEdit) -> Double {
        guard let here = under(min(time, max(0, seconds - 0.001))) else { return 0 }
        return after.timeline(of: here.source, in: clips[here.index].source) ?? min(time, max(0, after.seconds - 0.05))
    }

    /// Where a change can be seen: the first piece that differs, a new title, the first words for captions.
    func firstChange(since before: VideoEdit) -> Double? {
        if let new = titles.first(where: { !before.titles.contains($0) }), let range = range(of: new) {
            return range.lowerBound + min(0.8, (range.upperBound - range.lowerBound) / 2)
        }
        if let new = shownInserts.first(where: { shown in !before.shownInserts.contains { $0.insert == shown.insert } }) {
            return min(new.range.lowerBound + 1.5, (new.range.lowerBound + new.range.upperBound) / 2)
        }
        guard clips != before.clips else { return nil }
        func same(_ a: Clip, _ b: Clip) -> Bool { a.source == b.source && a.start == b.start && a.end == b.end && a.speed == b.speed }
        let first = zip(placed, before.clips).first { !same($0.0.clip, $0.1) }
        return first.map { max(0, $0.0.at) } ?? max(0, seconds - 0.5)
    }
}
