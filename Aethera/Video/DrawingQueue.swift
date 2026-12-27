import Foundation

/// Drawings over footage: made like a film's scenes, each landing in the edit as a step of its own.
extension VideoQueue {
    /// Draws what is wanted into the video. A drawing that can't be made costs only itself.
    func draw(_ wanted: [VideoDrawing], in project: VideoProject) async throws {
        guard let edit = project.edit else { return }
        let shots = Self.shots(wanted, edit, project.context, name: project.name)
        guard !shots.isEmpty else {
            if !wanted.isEmpty { project.add(note: String(localized: "There is no room for a drawing there.")) }
            return
        }
        let stop = project.stop, maker = maker
        let progress = DrawingProgress(shots.map(\.shot.speech.seconds)) { project.stage = .drawing($0) }
        var refused = false
        try await Self.threeAtATime(shots.count) { i in
            var (shot, insert) = shots[i]
            shot.asksAI = !refused
            do {
                let take = try await maker.take(shot, id: insert.source, in: VideoPaths.scenes(project.id), stop: stop) { progress.part(i, $0) }
                if let why = take.refused, !refused {
                    refused = true
                    project.add(note: VideoProject.message(why) + " " + String(localized: "The rest is drawn from ready-made layouts."))
                }
                project.know(take.media, insert.source)
                project.apply(Self.clearing(insert, project.edit) + [.insert(take.source, insert)], byAI: true)
            } catch let e where !(e is CancellationError) {
                try stop.check()
                project.add(note: String(localized: "A drawing couldn't be made: \(shot.scene.name).") + " " + VideoProject.message(e))
            }
            progress.part(i, 1)
        }
    }

    /// Titles that stood where the drawing comes: two texts at once are read by nobody.
    static func clearing(_ insert: VideoInsert, _ edit: VideoEdit?) -> [EditOp] {
        guard let edit, let there = edit.room(for: insert) else { return [] }
        return edit.titles.filter { title in
            guard ![.hook, .end].contains(title.kind), let range = edit.range(of: title) else { return false }
            return min(range.upperBound, there.upperBound) - max(range.lowerBound, there.lowerBound) > 0.3
        }
        .map { .removeTitle($0.id) }
    }

    /// Every drawing with its place, laid out together first: only then is it known how long each one has.
    static func shots(_ wanted: [VideoDrawing], _ edit: VideoEdit, _ context: EditContext, name: String) -> [(shot: FilmMaker.Shot, insert: VideoInsert)] {
        let first = (edit.sources.map(\.id).max() ?? 0) + 1
        var trial = edit, inserts: [(drawing: VideoDrawing, insert: VideoInsert)] = []
        for (i, drawing) in wanted.enumerated() {
            guard let insert = drawing.insert(id: first + i, in: edit, context) else { continue }
            let blank = VideoEdit.Source(id: insert.source, url: URL(fileURLWithPath: "/"), seconds: 3_600, width: 1, height: 1, hasSound: false)
            trial = trial.applying(.insert(blank, insert))
            inserts.append((drawing, insert))
        }
        let shown = Dictionary(uniqueKeysWithValues: trial.shownInserts.map { ($0.insert.id, $0.range) })
        return inserts.compactMap { drawing, insert in
            guard let range = shown[insert.id], let style = FilmStyle.named(insert.style) ?? FilmStyle.usual else { return nil }
            let language = Director.language(insert.over, context)
            let film = Film(title: name, style: style.id, language: language, shape: edit.ratio, voiced: false, drawnByAI: !drawing.scene.show.isEmpty, scenes: [])
            var shot = FilmMaker.Shot(scene: drawing.scene, style: style, film: film, speech: drawing.speech(range, edit, context),
                                      start: max(0.01, range.lowerBound), captions: edit.captions != nil, before: "the speaker, on camera", over: true)
            let area = insert.place.area(in: edit.ratio.pixels)
            if area.size != edit.ratio.pixels { shot.square = (area.size, .init(besideIn: edit.ratio.pixels, captions: edit.captions != nil)) }
            return (shot, insert)
        }
    }

    /// Work for `count` things, three side by side; the first error ends it all.
    static func threeAtATime(_ count: Int, _ work: @escaping @MainActor (Int) async throws -> Void) async throws {
        var next = 0
        let workers = (0..<3).map { _ in
            Task {
                while next < count {
                    let i = next
                    next += 1
                    do { try await work(i) } catch {
                        next = count
                        throw error
                    }
                }
            }
        }
        do { for worker in workers { try await worker.value } } catch {
            for worker in workers { worker.cancel() }
            for worker in workers { _ = await worker.result }
            throw error
        }
    }
}
