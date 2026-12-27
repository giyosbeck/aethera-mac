import AVFoundation

/// Topic → script → voice → pictures. Every scene is drawn into a small video of its own, so one can be drawn again
/// without touching the others.
@MainActor
final class FilmMaker {
    enum Failure: Error {
        case noVoice(FilmLanguage)
        /// A topic without a text, and no AI to write it.
        case needsAI
    }

    let writer: FilmWriter
    private let reader: Voices.Reader?
    /// What was wrong with a drawing: for the log, and for the self-test to print.
    var report: (String) -> Void = { Log.app.notice("\($0, privacy: .private)") }
    /// One order in five styles is one script and one voice.
    private var scripts: [UUID: (film: Film, note: String?)] = [:]
    private var said: [String: FilmSpeech] = [:]
    private var voice: (key: String, voice: FilmVoice)?

    init(writer: FilmWriter = .init(), reader: Voices.Reader? = nil) { (self.writer, self.reader) = (writer, reader) }

    /// Nothing is being made: voices and sounds don't stay in memory.
    func rest() { (scripts, said, voice) = ([:], [:], nil) }

    // MARK: Script

    /// Without an AI the person's own text is the script; a bare topic can't be one.
    func script(_ task: FilmOrder.Task, _ stop: StopFlag = .init()) async throws -> (film: Film, note: String?) {
        if var ready = scripts[task.order] {
            ready.film.style = task.style.id
            return ready
        }
        do {
            let film = try await stop.until { [writer] in try await writer.script(task) }
            scripts = [task.order: (film, nil)]
            return (film, nil)
        } catch let e where !(e is CancellationError) {
            var film = FilmWriter.plain(task)
            guard film.scenes.count > 2 else { throw e as? LLMError == .notConnected ? Failure.needsAI : e }
            film.drawnByAI = film.drawnByAI && !(e is LLMError)
            let ready = (film, VideoProject.message(e) + " " + String(localized: "Your own text was used as it is."))
            // The other looks of this order tell the same story, and don't ask again.
            scripts = [task.order: ready]
            return ready
        }
    }

    // MARK: Voice

    /// Scenes shorter than this are gone before they are understood.
    nonisolated static let shortest = 2.6

    func speak(_ text: String, _ film: Film) async throws -> FilmSpeech {
        let key = "\(film.language.rawValue) \(film.voiced)"
        if let ready = said["\(key) \(text)"] { return ready }
        if voice?.key != key {
            let (language, voiced, reader) = (film.language, film.voiced, reader)
            guard let made = try? await Task.detached(operation: { try FilmVoice(language, voiced: voiced, read: reader) }).value else { throw Failure.noVoice(film.language) }
            voice = (key, made)
        }
        let speech = try await voice!.voice.say(text, least: Self.shortest)
        said["\(key) \(text)"] = speech
        return speech
    }

    // MARK: Picture

    /// One scene and everything around it that its drawing depends on.
    struct Shot: Sendable {
        var scene: FilmScene
        let style: FilmStyle
        let film: Film
        let speech: FilmSpeech
        var start = 0.0
        var captions = false
        var last = false
        var chapters: [FilmPage.Chapter] = []
        var before = ""
        /// What the person asked to change in the drawing.
        var wish = ""
        var asksAI = true
        /// Drawn over footage.
        var over = false
        /// A drawing beside the speaker: its own size, and what of it is free.
        var square: (size: CGSize, room: FilmPage.Room)?

        var size: CGSize { square?.size ?? film.shape.pixels }

        func page(_ scene: FilmScene) -> FilmPage {
            FilmPage(scene: scene, style: style, language: film.language, size: size, seconds: speech.seconds, start: start, captions: captions,
                     last: last, opens: start == 0, starts: speech.starts, chapters: chapters, own: square?.room, over: over)
        }

        var canvas: FilmWriter.Canvas {
            .init(scene: scene, style: style, language: film.language, size: size, speech: speech, room: page(scene).room, before: before, wish: wish)
        }
    }

    /// A drawn scene, ready for the timeline.
    struct Take: Sendable {
        let source: VideoEdit.Source
        let media: SourceMedia
        let speech: SpeechMap
        /// Why the AI didn't draw it.
        var refused: LLMError?
    }

    func take(_ shot: Shot, id: Int, in folder: URL, stop: StopFlag? = nil, progress: @escaping (Double) -> Void = { _ in }) async throws -> Take {
        var shot = shot, refused: LLMError?
        if shot.film.drawnByAI, shot.asksAI, shot.scene.html == nil {
            do { shot.scene.html = try await drawing(shot, stop ?? .init()) } catch let e as LLMError { refused = e }
        }
        try stop?.check()
        let url = VideoPaths.made(folder).appendingPathComponent("\(UUID().uuidString).mp4")
        let fps = shot.film.shape.framesPerSecond
        do {
            try await FilmRenderer.render(shot.page(shot.scene), speech: shot.speech, fps: fps, to: url, stop: stop, progress: progress)
        } catch is FilmStage.Failure where shot.scene.html != nil {
            // A drawing that broke in the middle: the ready-made layout never does.
            shot.scene.html = nil
            try await FilmRenderer.render(shot.page(shot.scene), speech: shot.speech, fps: fps, to: url, stop: stop, progress: progress)
        }
        var (source, media) = try await SourceReader.open(url, id: id, cache: VideoPaths.cache, stop: stop)
        source.scene = shot.scene
        // Made here, beside the other scenes' drawing; the player and the saving would make them one after another.
        if source.hasSound { media.voices[SourceMedia.key(1)] = try await SourceReader.voice(media, speed: 1, cache: VideoPaths.cache, stop: stop) }
        let (samples, words, language) = (shot.speech.samples, shot.speech.words, shot.film.language.rawValue)
        let map = await Task.detached { SpeechMap(words: words, levels: SpeechMap.levels(samples, rate: FilmSpeech.rate), language: language) }.value
        if source.hasSound { SpeechReader.keep(map, for: source) }
        return Take(source: source, media: media, speech: map, refused: refused)
    }

    /// The AI's own drawing, tried out before it is filmed. nil: the ready-made layout is used. Throws only what makes the
    /// next request pointless too.
    private func drawing(_ shot: Shot, _ stop: StopFlag) async throws -> String? {
        let canvas = shot.canvas, writer = writer
        var html: String
        do { html = try await stop.until { try await writer.draw(canvas) } } catch FilmWriter.Failure.unreadable { return nil }
        var best: (html: String, problems: Int)?
        for round in 0...1 {
            try stop.check()
            let (problems, broken) = await trial(shot, html)
            if problems.isEmpty { return html }
            report("drawing of “\(shot.scene.title)”, try \(round + 1): \(problems.joined(separator: "; "))")
            if !broken, problems.count < best?.problems ?? 2 { best = (html, problems.count) }
            guard round == 0, let again = try? await stop.until({ [html] in try await writer.repair(html, problems, canvas) }) else { break }
            html = again
        }
        try stop.check()
        return best?.html
    }

    /// Looks at a drawing at a few moments. Broken: it has an error, never finishes or shows nothing.
    func trial(_ shot: Shot, _ html: String) async -> (problems: [String], broken: Bool) {
        var scene = shot.scene
        scene.html = html
        let stage = FilmStage(size: shot.size, patience: 6)
        defer { stage.close() }
        do {
            try await stage.load(shot.page(scene))
            var found: [String] = []
            for part in [0.35, 0.65, 0.92] {
                try await stage.seek(shot.speech.seconds * part)
                for problem in try await stage.check() where !found.contains(problem) { found.append(problem) }
            }
            return (Array(found.prefix(8)), found.contains(FilmStage.empty))
        } catch FilmStage.Failure.page(let why) {
            return (["JavaScript error: \(why)"], true)
        } catch {
            return (["it never finished: a loop without an end, or far too much work in one frame"], true)
        }
    }

    // MARK: Parts

    /// The named parts of the film, with when they run.
    static func chapters(_ scenes: [FilmScene], _ seconds: [Double]) -> [FilmPage.Chapter] {
        var out: [FilmPage.Chapter] = [], at = 0.0
        for (scene, length) in zip(scenes, seconds) {
            if let name = scene.chapter, name != out.last?.title {
                // Whatever comes before the first named part belongs to it.
                out.append(.init(title: name, from: out.isEmpty ? 0 : at, to: at))
            }
            at += length
            if let now = out.last { out[out.count - 1] = .init(title: now.title, from: now.from, to: at) }
        }
        return out.count > 1 ? out : []
    }
}
