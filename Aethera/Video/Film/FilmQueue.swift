import Foundation

/// The Create side of the queue: a topic becomes a video in the same list, the same editor, with the same undo.
extension VideoQueue {
    func start(_ order: FilmOrder) {
        add(order.tasks.map { task in
            let project = VideoProject(name: FilmScene.short(task.topic, words: 6), card: nil)
            project.film = Film(title: project.name, style: task.style.id, language: task.language, shape: task.shape, voiced: task.voiced,
                                drawnByAI: task.drawnByAI, scenes: [])
            return (.film(task), project)
        })
    }

    /// Script, voices, then the pictures; every finished scene joins the video on screen at once.
    func film(_ task: FilmOrder.Task, _ project: VideoProject) async throws {
        let stop = project.stop
        project.stage = .writing
        let (film, note) = try await maker.script(task)
        (project.film, project.note, project.name) = (film, note, film.title)
        try stop.check()

        // The words on screen are the words said: captions would only repeat them.
        let captions = task.captions && film.scenes.contains { !$0.say.hasPrefix($0.title.trimmingCharacters(in: CharacterSet(charactersIn: "…"))) }
        var speeches: [FilmSpeech] = []
        for (i, scene) in film.scenes.enumerated() {
            project.stage = .voicing(Double(i) / Double(film.scenes.count))
            speeches.append(try await maker.speak(scene.say.isEmpty ? scene.title : scene.say, film))
            try stop.check()
        }
        let takes = try await draw(shots(film, task, speeches, captions), project)
        project.stage = .editing
        guard project.edit != nil else { throw EditComposer.Failure.nothing }
        for take in takes { project.know(take.speech, take.source.id) }
        await project.perform((captions ? [.captions(style: "glass", words: .all)] : []) + (task.music.map { [.music($0, volume: 0.4)] } ?? []))
        try stop.check()
        try await save(project)
    }

    private func shots(_ film: Film, _ task: FilmOrder.Task, _ speeches: [FilmSpeech], _ captions: Bool) -> [FilmMaker.Shot] {
        let seconds = speeches.map(\.seconds)
        let bar = task.style.chapters == true || seconds.reduce(0, +) > 100
        let chapters = bar ? FilmMaker.chapters(film.scenes, seconds) : []
        var at = 0.0
        return film.scenes.indices.map { i in
            defer { at += seconds[i] }
            return FilmMaker.Shot(scene: film.scenes[i], style: task.style, film: film, speech: speeches[i], start: at, captions: captions,
                                  last: i == film.scenes.count - 1, chapters: chapters, before: i > 0 ? film.scenes[i - 1].show : "")
        }
    }

    /// Three at a time: a snapshot waits for the web view's own process, so three share the Mac well (measured: a minute of
    /// video in about half a minute).
    private func draw(_ shots: [FilmMaker.Shot], _ project: VideoProject) async throws -> [FilmMaker.Take] {
        let folder = VideoPaths.scenes(project.id), stop = project.stop, maker = maker
        let progress = DrawingProgress(shots.map(\.speech.seconds)) { project.stage = .drawing($0) }
        var done: [Int: FilmMaker.Take] = [:], shown = 0, next = 0
        func finished(_ i: Int, _ take: FilmMaker.Take) {
            done[i] = take
            progress.part(i, 1)
            // In the film's own order: nobody is shown the third scene before the second.
            let ready = (0..<shots.count).map { done[$0] }.prefix { $0 != nil }.compactMap(\.self)
            guard ready.count > shown else { return }
            shown = ready.count
            project.replace(VideoEdit(scenes: ready.map(\.source), shape: shots[0].film.shape), EditContext(),
                            Dictionary(uniqueKeysWithValues: ready.map { ($0.source.id, $0.media) }))
        }
        let workers = (0..<3).map { _ in
            Task {
                while next < shots.count {
                    let i = next
                    next += 1
                    finished(i, try await maker.take(shots[i], id: i, in: folder, stop: stop) { progress.part(i, $0) })
                }
            }
        }
        do { for worker in workers { try await worker.value } } catch {
            for worker in workers { worker.cancel() }
            for worker in workers { _ = await worker.result }
            throw error
        }
        return (0..<shots.count).compactMap { done[$0] }
    }

    // MARK: One scene again

    /// Draws one scene anew: with other words, or as the wish says. It is one step of the edit, so it can be taken back.
    func redraw(_ clip: UUID, of project: VideoProject, as changed: FilmScene, wish: String = "") {
        guard !project.stage.isWorking, let edit = project.edit, let at = edit.clips.firstIndex(where: { $0.id == clip }),
              let film = project.film, let style = FilmStyle.named(film.style) else { return }
        project.stop = StopFlag()
        project.note = nil
        project.stage = .writing
        Task {
            do {
                var scene = changed
                if !wish.isEmpty { scene = try await maker.writer.change(scene, wish, film) }
                // The old drawing shows the old words.
                scene.html = nil
                project.stage = .voicing(0)
                let speech = try await maker.speak(scene.say.isEmpty ? scene.title : scene.say, film)
                let scenes = edit.clips.map { edit.source($0.source)?.scene ?? FilmScene() }
                let chapters = style.chapters == true || edit.seconds > 100 ? FilmMaker.chapters(scenes, edit.clips.map(\.length)) : []
                let shot = FilmMaker.Shot(scene: scene, style: style, film: film, speech: speech, start: edit.placed[at].at, captions: edit.captions != nil,
                                          last: at == edit.clips.count - 1, chapters: chapters, before: at > 0 ? scenes[at - 1].show : "", wish: wish)
                project.stage = .drawing(0)
                let id = (edit.sources.map(\.id).max() ?? 0) + 1
                let take = try await maker.take(shot, id: id, in: VideoPaths.scenes(project.id), stop: project.stop) { project.stage = .drawing($0) }
                project.know(take.speech, id, take.media)
                project.stage = .ready
                project.apply([.scene(take.source, clip: clip)], byAI: true)
            } catch {
                project.note = error is CancellationError ? nil : VideoProject.message(error)
                project.stage = .ready
            }
            if !running { maker.rest() }
        }
    }
}

/// How far all scenes together are, the long ones counting for more.
@MainActor
private final class DrawingProgress {
    private var parts: [Double]
    private let seconds: [Double]
    private let show: (Double) -> Void

    init(_ seconds: [Double], show: @escaping (Double) -> Void) {
        (parts, self.seconds, self.show) = (Array(repeating: 0, count: seconds.count), seconds, show)
        show(0)
    }

    func part(_ i: Int, _ done: Double) {
        parts[i] = max(parts[i], done)
        show(zip(parts, seconds).reduce(0) { $0 + $1.0 * $1.1 } / max(0.001, seconds.reduce(0, +)))
    }
}

extension StopFlag {
    func check() throws { if isSet { throw CancellationError() } }
}

extension VideoEdit {
    /// A film: one piece a scene.
    init(scenes: [Source], shape: Ratio) {
        self.init(sources: scenes)
        ratio = shape
    }
}
