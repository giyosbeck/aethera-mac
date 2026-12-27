import AppKit
import AVFoundation

/// `Aethera --selftest-video FILE_OR_LINK… --out DIR [--card ID]… [--count N|all] [--answer FILE] [--want TEXT] [--lang uz]`:
/// the Video page's whole way without a window or a sound. No AI is called: `--answer` is what it would have said.
/// `--film TEXT_FILE --card STYLE… [--shape 9:16] [--drawings FILE]` makes a film instead; `--drawings` holds the AI's
/// drawings, parted by lines of `=====`; the first line of each is a piece of its scene's title. `--silent`: nobody speaks;
/// `--again TEXT`: the second scene is drawn again with this title, then taken back.
/// `--ai DIR` tries the real requests: each is written there as N.ask.txt and goes on when somebody has put N.answer.txt
/// beside it. `--film-cards DIR` draws the picture of every look's card.
@MainActor
enum VideoSelfTest {
    static func run(_ args: [String], first: Int) async {
        if let i = args.firstIndex(of: "--film-cards"), args.indices.contains(i + 1) { return await cards(to: URL(fileURLWithPath: args[i + 1])) }
        func values(_ flag: String) -> [String] { args.indices.filter { args[$0] == flag && args.indices.contains($0 + 1) }.map { args[$0 + 1] } }
        var order = VideoOrder()
        order.add(args[first...].prefix { !$0.hasPrefix("--") }.compactMap { $0.hasPrefix("http") ? URL(string: $0) : URL(fileURLWithPath: $0) })
        order.styles = values("--card")
        order.wanted = values("--want").first ?? ""
        order.count = values("--count").first.map { $0 == "all" ? .all : .some(Int($0) ?? 1) } ?? .one
        let answer = values("--answer").first.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        var film = FilmOrder()
        film.topic = values("--film").first.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        film.styles = order.styles
        film.shape = values("--shape").first.flatMap(VideoEdit.Ratio.init) ?? .tall
        film.captions = !args.contains("--no-captions")
        film.voiced = !args.contains("--silent")
        let drawings = Drawings(values("--drawings").first.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) })
        let mail = values("--ai").first.map { Mail(URL(fileURLWithPath: $0)) }
        film.drawnByAI = drawings.any || (mail != nil && !args.contains("--templates"))
        guard order.ready || film.ready, let out = values("--out").first else { return print(#"{"error":"files, --card and --out DIR"}"#) }
        let maker = FilmMaker(writer: FilmWriter { system, user, _ in
            if let mail { return try await mail.ask(system, user) }
            if system == FilmWriter.drawing { return try await drawings.next(user) }
            guard let answer else { throw LLMError.notConnected }
            return answer
        })
        let language = values("--lang").first.flatMap { MediaTranscriber.Language.named($0) } ?? .saved()
        let queue = VideoQueue(director: Director { system, user, _ in
            if let mail { return try await mail.ask(system, user) }
            guard let answer else { throw LLMError.notConnected }
            return answer
        }, maker: maker, language: { language })
        maker.report = { print("! \($0)") }
        let started = Date(), folder = VideoPaths.made(URL(fileURLWithPath: out))
        if film.ready { queue.start(film) } else { queue.start(order) }
        // As in the editor: somebody watches the first one.
        queue.open = queue.projects.first?.id
        queue.projects.first?.player.isMuted = true
        await wait(queue, started)
        if let title = values("--again").first, let project = queue.projects.first { await again(title, project, queue, started) }
        for project in queue.projects { print(row(project, folder)) }
        print("# \(Int(Date().timeIntervalSince(started))) s in all")
        VideoPaths.sweep()
    }

    private static func wait(_ queue: VideoQueue, _ started: Date) async {
        var last = ""
        while queue.unfinished {
            let now = queue.projects.first { $0.stage.isWorking }?.stage.title ?? ""
            if now.prefix(9) != last.prefix(9) { print("# \(Int(Date().timeIntervalSince(started))) s \(now)") }
            last = now
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// The editor's "Draw this scene again", and Undo.
    private static func again(_ title: String, _ project: VideoProject, _ queue: VideoQueue, _ started: Date) async {
        guard let edit = project.edit, edit.clips.count > 1, var scene = edit.source(edit.clips[1].source)?.scene else { return print("! no scene to draw again") }
        (scene.title, scene.say) = (title, title)
        queue.redraw(edit.clips[1].id, of: project, as: scene)
        await wait(queue, started)
        let now = project.edit.flatMap { $0.source($0.clips[1].source)?.scene?.title }
        project.undo()
        print("# again: \(now ?? "-"), undone: \(project.edit == edit)")
        project.redo()
        queue.saveAgain(project)
        try? await Task.sleep(for: .milliseconds(100))
        await wait(queue, started)
    }

    private static func row(_ project: VideoProject, _ folder: URL) -> String {
        var row: [String: Any] = ["name": project.name, "stage": project.stage.title, "steps": project.history?.steps.map(\.line).filter { !$0.isEmpty } ?? [],
                                  "seconds": project.edit?.seconds ?? 0, "pieces": project.edit?.clips.count ?? 0, "note": project.note ?? ""]
        if let file = project.file {
            let to = folder.appendingPathComponent("\(project.film?.style ?? project.card?.id ?? "words")-\(file.lastPathComponent)")
            try? FileManager.default.removeItem(at: to)
            try? FileManager.default.moveItem(at: file, to: to)
            row["file"] = to.path
        }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), as: UTF8.self)
    }

    private static func cards(to dir: URL) async {
        let started = Date()
        let folder = VideoPaths.made(dir)
        let all = FilmStyle.all.enumerated().map { i, style in
            Task {
                guard let image = await FilmPictures.shared.still(style) else { return print("! \(style.id): not drawn") }
                let file = folder.appendingPathComponent(String(format: "%03d-%@.png", i, style.id))
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
            }
        }
        for one in all { await one.value }
        print("{\"cards\":\(FilmStyle.all.count),\"seconds\":\(Int(Date().timeIntervalSince(started)))}")
        VideoPaths.sweep()
    }

    /// Requests and answers as files, for whoever stands in for the AI.
    private actor Mail {
        private let folder: URL
        private var asked = 0

        init(_ folder: URL) { self.folder = VideoPaths.made(folder) }

        func ask(_ system: String, _ user: String) async throws -> String {
            asked += 1
            let number = asked, answer = folder.appendingPathComponent("\(number).answer.txt")
            try Data("SYSTEM:\n\(system)\n\nUSER:\n\(user)\n".utf8).write(to: folder.appendingPathComponent("\(number).ask.txt"), options: .atomic)
            print("? \(number)")
            for _ in 0..<3_000 {
                if let text = try? String(contentsOf: answer, encoding: .utf8) { return text }
                try await Task.sleep(for: .milliseconds(200))
            }
            throw LLMError.notConnected
        }
    }

    /// The AI's drawings; the second one for a scene is its repair.
    private actor Drawings {
        private var left: [(title: String, html: String)]
        nonisolated let any: Bool

        init(_ text: String?) {
            left = (text?.components(separatedBy: "\n=====\n") ?? []).compactMap { part in
                part.firstIndex(of: "\n").map { (String(part[..<$0]), String(part[$0...])) }
            }
            any = !left.isEmpty
        }

        func next(_ asked: String) throws -> String {
            guard let i = left.firstIndex(where: { asked.contains("Title: " + $0.title) }) else { throw LLMError.notConnected }
            return left.remove(at: i).html
        }
    }
}
