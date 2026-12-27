import AVFoundation
import AppKit
import Observation

/// Every video asked for, made one after another: a Mac does one heavy thing well. The finished ones stay here, open to
/// changes.
@MainActor
@Observable
final class VideoQueue {
    /// Newest order first; the ones being made on top.
    private(set) var projects: [VideoProject] = []
    /// The one in the editor.
    var open: VideoProject.ID? {
        didSet {
            guard open != oldValue else { return }
            projects.first { $0.id == oldValue }?.hide()
            if let project = opened { reopen(project) }
        }
    }
    private(set) var running = false {
        didSet {
            // The Mac doesn't fall asleep over a video that is being made; the screen may.
            if running, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Making a video") }
            if !running, let was = awake {
                ProcessInfo.processInfo.endActivity(was)
                awake = nil
            }
        }
    }
    @ObservationIgnored private var awake: NSObjectProtocol?
    enum Job { case edit(VideoOrder.Task), film(FilmOrder.Task) }
    @ObservationIgnored private var line: [(job: Job, lead: VideoProject)] = []
    @ObservationIgnored let maker: FilmMaker
    /// A finished file for the Works page.
    @ObservationIgnored var onMade: (URL) -> Void = { _ in }
    /// The script of this topic is written: the words have been used.
    @ObservationIgnored var onScript: (String) -> Void = { _ in }
    /// What was asked for, while the app runs: a video that failed can be tried again.
    private var asked: [VideoProject.ID: Job] = [:]
    @ObservationIgnored private let director: Director
    @ObservationIgnored private let language: @Sendable () -> MediaTranscriber.Language
    @ObservationIgnored private var loaded = false

    init(director: Director = .init(), maker: FilmMaker? = nil, language: @escaping @Sendable () -> MediaTranscriber.Language = { .saved() }) {
        (self.director, self.maker, self.language) = (director, maker ?? FilmMaker(), language)
    }

    var opened: VideoProject? { projects.first { $0.id == open } }
    var unfinished: Bool { running || projects.contains { $0.stage.isWorking } }

    /// Edits made earlier.
    func load() {
        guard !loaded else { return }
        loaded = true
        let records = VideoStore.load()
        projects += records.map(VideoProject.init).map(kept)
        Task.detached(priority: .background) { VideoStore.clean(keeping: records) }
    }

    func start(_ order: VideoOrder) {
        add(order.tasks.map { (.edit($0), VideoProject(name: Self.name($0.inputs), card: $0.card, wanted: $0.wanted)) })
    }

    func add(_ new: [(Job, VideoProject)]) {
        projects.insert(contentsOf: new.map { kept($0.1) }, at: 0)
        line += new.map { ($0.0, $0.1) }
        for (job, project) in new { asked[project.id] = job }
        // One video: straight to where it can be watched.
        if new.count == 1 { open = new[0].1.id }
        next()
    }

    /// Nothing came of it, and what was asked for is still known.
    func canRetry(_ project: VideoProject) -> Bool { project.stage.isOver && project.edit == nil && asked[project.id] != nil }

    func retry(_ project: VideoProject) {
        guard canRetry(project), let job = asked[project.id] else { return }
        (project.stage, project.note, project.stop) = (.waiting, nil, StopFlag())
        line.append((job, project))
        next()
    }

    /// The app is about to quit: programs it started end with it, and the last step is on the disk.
    func close() {
        for project in projects { project.stop.set() }
        line = []
        VideoStore.line.sync {}
    }

    func cancel(_ project: VideoProject) {
        project.stop.set()
        line.removeAll { $0.lead === project }
        if project.stage == .waiting { project.stage = .stopped }
    }

    /// The edit goes; the footage and the finished files stay.
    func remove(_ project: VideoProject) {
        cancel(project)
        if open == project.id { open = nil }
        projects.removeAll { $0 === project }
        asked[project.id] = nil
        VideoStore.line.async { [id = project.id] in VideoStore.remove(id) }
    }

    private func kept(_ project: VideoProject) -> VideoProject {
        project.keep = { p in
            guard let record = p.record else { return }
            VideoStore.line.async { VideoStore.save(record) }
        }
        project.illustrate = { [weak self] p, wanted in try await self?.draw(wanted, in: p) }
        return project
    }

    private static func name(_ inputs: [VideoInput]) -> String {
        inputs.count > 1 ? String(localized: "\(inputs[0].name) and \(inputs.count - 1) more") : inputs.first?.name ?? ""
    }

    // MARK: Working

    private func next() {
        guard !running else { return }
        guard !line.isEmpty else { return maker.rest() }
        running = true
        let (job, lead) = line.removeFirst()
        Task {
            await run(job, lead)
            running = false
            next()
        }
    }

    private func run(_ job: Job, _ lead: VideoProject) async {
        do {
            guard VideoPaths.hasRoom() else { throw SourceReader.Failure.noDisk }
            guard case .edit(let task) = job else {
                if case .film(let task) = job { try await film(task, lead) }
                return
            }
            let ready = try await prepare(task, lead)
            let videos = try await split(task, lead, ready)
            for (project, start) in videos {
                do { try await make(project, task, ready, start) } catch { fail(project, error) }
            }
        } catch { fail(lead, error) }
    }

    private func fail(_ project: VideoProject, _ error: Error) {
        project.stage = error is CancellationError || project.stop.isSet ? .stopped : .failed(VideoProject.message(error))
        // A provider's message can echo the request, a file error names the person's file: publicly the kind only.
        if !(error is CancellationError) {
            let kind = (error as? LLMError)?.kind ?? "\((error as NSError).domain) \((error as NSError).code)"
            Log.app.error("video not made: \(kind, privacy: .public) \(String(describing: error), privacy: .private)")
        }
        // Stopped is not finished: what was made can still be changed and saved.
        project.stop = StopFlag()
    }

    private struct Ready {
        var edit: VideoEdit
        var context = EditContext()
        var media: [Int: SourceMedia] = [:]
    }

    /// Fetched, opened and heard.
    private func prepare(_ task: VideoOrder.Task, _ lead: VideoProject) async throws -> Ready {
        var sources: [VideoEdit.Source] = [], media: [Int: SourceMedia] = [:], context = EditContext()
        let count = Double(task.inputs.count), stop = lead.stop, language = language()
        for (i, input) in task.inputs.enumerated() {
            @Sendable func part(_ p: Double) -> Double { (Double(i) + p) / count }
            let url: URL
            switch input {
            case .file(let file): url = file
            case .link(let link):
                lead.stage = .fetching(part(0))
                let got = try await LinkFetcher.shared.fetch(link, to: VideoPaths.made(VideoPaths.links), stop: stop) { p in
                    Task { @MainActor in if case .fetching = lead.stage { lead.stage = .fetching(part(p)) } }
                }
                url = got.file
                if task.inputs.count == 1 { lead.name = got.title }
            }
            lead.stage = .opening(part(0))
            var (source, one) = try await SourceReader.open(url, id: i, cache: VideoPaths.cache, stop: stop) { p in
                Task { @MainActor in if case .opening = lead.stage { lead.stage = .opening(part(p)) } }
            }
            source.heard = language.rawValue
            sources.append(source)
            media[i] = one
            // The footage is on screen while it is being listened to.
            lead.begin(VideoEdit(sources: [source]), context, media)
        }
        for source in sources where task.card.recipe.each == nil {
            lead.stage = .hearing(Double(source.id) / count)
            do {
                context.speech[source.id] = try await SpeechReader.hear(media[source.id]!, source, language: language, stop: stop) { p in
                    Task { @MainActor in if case .hearing = lead.stage { lead.stage = .hearing((Double(source.id) + p) / count) } }
                }
            } catch let e where e is MediaTranscriber.Failure || e is MediaAudio.Failure {
                lead.note = ShelfMediaJob.message(e)
            }
            try stop.check()
        }
        return Ready(edit: VideoEdit(sources: sources), context: context, media: media)
    }

    /// Long footage and a card for short videos: the AI finds the moments, each becomes a video of its own.
    private func split(_ task: VideoOrder.Task, _ lead: VideoProject, _ ready: Ready) async throws -> [(VideoProject, [EditOp])] {
        guard let length = task.card.recipe.length, !ready.context.speech.values.allSatisfy(\.words.isEmpty),
              task.count != .one || ready.edit.seconds > length.upperBound * 1.4 else { return [(lead, [])] }
        lead.stage = .thinking
        let wanted: Int = switch task.count { case .one: 1; case .some(let n): n; case .all: 10 }
        var moments: [Director.Moment] = []
        do {
            moments = try await lead.stop.until { [director] in
                try await director.moments(wanted, seconds: length, brief: task.card.brief, wanted: task.wanted, edit: ready.edit, context: ready.context)
            }
        } catch let e where !(e is CancellationError) {
            // Honest: without an AI nobody can say which minute is the best one.
            lead.note = VideoProject.message(e) + " " + String(localized: "The whole video was edited instead of its best part.")
        }
        if task.count == .all { moments = moments.filter { $0.score >= 60 } }
        guard !moments.isEmpty else { return [(lead, [])] }
        let more = moments.dropFirst().map { _ in kept(VideoProject(name: lead.name, card: task.card, wanted: task.wanted)) }
        if let at = projects.firstIndex(where: { $0 === lead }) { projects.insert(contentsOf: more, at: at + 1) }
        if moments.count > 1, open == lead.id { open = nil }
        let name = lead.name
        return zip([lead] + more, moments).enumerated().map { i, pair in
            if moments.count > 1 { pair.0.name = pair.1.hook.isEmpty ? "\(name) \(i + 1)" : pair.1.hook }
            return (pair.0, [.keepWords([pair.1.words])] + (pair.1.hook.isEmpty || !task.card.recipe.titles.contains(.hook) ? []
                : [.title(.init(text: pair.1.hook, kind: .hook, anchor: .opening, seconds: 2.6))]))
        }
    }

    /// One video, step by step: the card's recipe, then the AI, then the file.
    private func make(_ project: VideoProject, _ task: VideoOrder.Task, _ ready: Ready, _ start: [EditOp]) async throws {
        let recipe = task.card.recipe, stop = project.stop
        if stop.isSet { throw CancellationError() }
        project.replace(ready.edit, ready.context, ready.media)
        project.stage = .editing
        await project.perform(start)
        project.stage = .looking
        await findFaces(project, stop)
        guard let edit = project.edit else { return }
        project.stage = .editing
        await project.perform(recipe.ops(for: edit, faces: !edit.focus.isEmpty) + (task.music.map { [.music($0, volume: 0.5)] } ?? []))
        var drawings: [VideoDrawing]?
        if recipe.asksAI || !task.wanted.isEmpty { drawings = try await think(project, task, hooked: start.count > 1) }
        // An AI that was told what to do and drew nothing had its reasons.
        if drawings?.isEmpty != false, drawings == nil || task.wanted.isEmpty, let wanted = recipe.draws, let edit = project.edit {
            drawings = Self.plain(wanted, edit, project.context)
        }
        try await draw(drawings ?? [], in: project)
        // Key words nobody picked would be no captions at all.
        if let c = project.edit?.captions, c.words == .key, c.key.isEmpty { project.apply([.captions(style: c.style, words: .all)], byAI: true) }
        if stop.isSet { throw CancellationError() }
        try await save(project)
    }

    /// Without an AI the sentences that name a picture or a figure get it.
    private static func plain(_ wanted: Recipe.Drawings, _ edit: VideoEdit, _ context: EditContext) -> [VideoDrawing] {
        let phrases = Phrases.split(context, sources: edit.sources.map(\.id)).filter { $0.isIn(edit) }
        return VideoDrawing.plain(phrases, { Director.language($0, context) }, most: wanted.count(edit.seconds), wanted, captions: edit.captions != nil)
    }

    /// What the AI makes of it; its drawings come back, to be made when every cut is done. nil: it couldn't be asked.
    private func think(_ project: VideoProject, _ task: VideoOrder.Task, hooked: Bool) async throws -> [VideoDrawing]? {
        guard let edit = project.edit else { return nil }
        project.stage = .thinking
        do {
            let titles = task.card.recipe.titles.subtracting(hooked ? [.hook] : [])
            let plan = try await project.stop.until { [director, context = project.context] in
                try await director.plan(brief: task.card.brief, wanted: task.wanted, titles: titles, draws: task.card.recipe.draws, length: task.card.recipe.length,
                                        edit: edit, context: context)
            }
            project.stage = .editing
            await project.perform(plan.ops)
            project.note = plan.note ?? project.note
            return plan.drawings.map { d in
                var d = d
                d.style = d.style ?? task.card.recipe.draws?.style
                return d
            }
        } catch let e where !(e is CancellationError) {
            project.note = VideoProject.message(e) + " " + String(localized: "The style's own rules were used without the AI.")
            return nil
        }
    }

    private func findFaces(_ project: VideoProject, _ stop: StopFlag) async {
        guard let edit = project.edit else { return }
        for source in edit.sources {
            guard let one = project.media[source.id] else { continue }
            let ranges = edit.clips.filter { $0.source == source.id }.map { $0.start...$0.end }
            let points = await Task.detached(priority: .userInitiated) { await SourceReader.faces(one, in: ranges, stop: stop) }.value
            if !points.isEmpty { project.see(points, in: source.id) }
        }
    }

    // MARK: Saving

    /// Writes the video into Movies → Aethera Studio, never over another file.
    func save(_ project: VideoProject) async throws {
        guard let edit = project.edit else { return }
        project.stage = .saving(0)
        let folder = VideoPaths.made(VideoPaths.results)
        guard let target = MediaTranscriber.free(Self.fileName(project), "mp4", in: folder) else { throw MediaTranscriber.Failure.cannotWrite }
        let ready = try await project.composed(edit)
        let file = try await EditSaver.save(ready, to: target, progress: { p in
            Task { @MainActor in if case .saving(let was) = project.stage, p > was + 0.005 { project.stage = .saving(p) } }
        }, stop: project.stop)
        // What was written is opened again: a file that is too short is a failure, not a result.
        let length = try await AVURLAsset(url: file).load(.duration).seconds
        guard abs(length - edit.seconds) < 0.5 else { throw EditSaver.Failure.failed("\(length) s of \(edit.seconds) s") }
        await poster(project, edit)
        project.saved(file)
        // Stop pressed on the last frame came too late, and must not stop what is done next.
        project.stop = StopFlag()
        project.stage = .ready
        onMade(file)
    }

    /// "Save again" beside the player.
    func saveAgain(_ project: VideoProject) {
        guard !project.stage.isWorking else { return }
        project.stop = StopFlag()
        Task { do { try await save(project) } catch { fail(project, error) } }
    }

    private static func fileName(_ project: VideoProject) -> String {
        let name = [project.name, project.card?.id == StyleCard.words.id ? nil : project.style].compactMap(\.self).joined(separator: " — ")
        return String(name.map { "/:\\\n".contains($0) ? "-" : $0 }.prefix(90))
    }

    private func poster(_ project: VideoProject, _ edit: VideoEdit) async {
        guard let small = try? await project.composed(edit, longSide: 480),
              let image = await EditSaver.frame(small, at: min(1, edit.seconds / 2)) else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        VideoPaths.made(VideoPaths.projects)
        try? data?.write(to: VideoStore.poster(project.id))
    }

    /// An edit from another day: its files are opened again; if one is gone, the page says which.
    private func reopen(_ project: VideoProject) {
        project.show()
        guard !project.isOpen, let edit = project.edit, !project.stage.isWorking else { return }
        project.stop = StopFlag()
        project.stage = .opening(0)
        Task {
            do {
                var media: [Int: SourceMedia] = [:], context = EditContext()
                let played = Set(edit.clips.map(\.source)), drawn = Set((edit.inserts ?? []).map(\.source))
                // A drawing that was taken off or drawn anew is still among the sources; nobody needs its file.
                for source in edit.sources where source.scene == nil || played.union(drawn).contains(source.id) {
                    do {
                        media[source.id] = try await SourceReader.open(source.url, id: source.id, cache: VideoPaths.cache, stop: project.stop).1
                    } catch let e where !played.contains(source.id) && !(e is CancellationError) {
                        // The video is whole without it.
                        if drawn.contains(source.id) { project.add(note: String(localized: "The drawing “\(source.scene?.name ?? "")” is gone: remove it and draw it again.")) }
                        continue
                    }
                    if project.card?.recipe.each != nil { continue }
                    context.speech[source.id] = try? await SpeechReader.hear(media[source.id]!, source, language: language(), stop: project.stop) { p in
                        Task { @MainActor in if project.stage != .ready { project.stage = .hearing(p) } }
                    }
                    try project.stop.check()
                }
                project.begin(edit, context, media)
                project.stage = .ready
            } catch { fail(project, error) }
        }
    }
}

extension VideoProject {
    /// The full footage in place of the first look at it.
    func replace(_ edit: VideoEdit, _ context: EditContext, _ media: [Int: SourceMedia]) {
        forget()
        begin(edit, context, media)
    }
}

extension Recipe {
    /// Cards that change nothing in what is said need no AI.
    var asksAI: Bool { pause != nil && each == nil }
}
