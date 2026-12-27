import AppKit

/// The small scene on a style's card, in the interface language (`Resources/Film/samples.json`: a few for every group).
enum FilmSample {
    private struct Line: Decodable {
        struct Bar: Decodable {
            let label: String, value: Double

            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                (label, value) = (try c.decode(String.self), try c.decode(Double.self))
            }
        }

        let kind: FilmScene.Kind
        let title: [String: String]
        var icon: String?, act: String?, number: String?, unit: String?
        var items: [String: [String]]?, left: [String: [String]]?, right: [String: [String]]?
        var bars: [Bar]?

        func scene(_ language: String) -> FilmScene {
            var scene = FilmScene(kind: kind, title: title[language] ?? "")
            (scene.icon, scene.act, scene.number, scene.unit, scene.items) = (icon, act, number, unit, items?[language] ?? [])
            func side(_ words: [String]?) -> FilmScene.Side? { words.map { .init(title: $0.first ?? "", items: Array($0.dropFirst())) } }
            (scene.left, scene.right) = (side(left?[language]), side(right?[language]))
            scene.bars = (bars ?? []).map { .init(label: $0.label, value: $0.value) }
            return scene
        }
    }

    private static let lines: [String: [Line]] = Bundle.main.url(forResource: "samples", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: [Line]].self, from: $0) } ?? [:]

    /// Neighbours in a group show different scenes.
    static func scene(_ style: FilmStyle, _ language: FilmLanguage) -> FilmScene {
        let all = lines[style.group.rawValue] ?? [], place = FilmStyle.all.filter { $0.group == style.group }.firstIndex(of: style) ?? 0
        return all.isEmpty ? FilmScene(title: style.name) : all[place % all.count].scene(language.rawValue)
    }

    static let seconds = 5.0
    /// Everything has come in, nothing has left.
    static let still = 3.6
    static let size = CGSize(width: 340, height: 420)

    static func page(_ style: FilmStyle, _ language: FilmLanguage) -> FilmPage {
        FilmPage(scene: scene(style, language), style: style, language: language, size: size, seconds: seconds, last: true)
    }

    /// The same scene as a drawing over footage.
    static func page(_ style: FilmStyle, _ language: FilmLanguage, _ place: VideoInsert.Place, in frame: CGSize) -> FilmPage {
        let k = 340 / min(frame.width, frame.height), area = place.area(in: frame).size
        var page = FilmPage(scene: scene(style, language), style: style, language: language, size: CGSize(width: (area.width * k).rounded(), height: (area.height * k).rounded()),
                            seconds: seconds, captions: true, last: true, over: true)
        if area != frame { page.own = .init(besideIn: frame, captions: true) }
        return page
    }

    static var language: FilmLanguage { Bundle.main.preferredLocalizations.first.flatMap { FilmLanguage(rawValue: String($0.prefix(2))) } ?? .english }
}

/// The cards' pictures. Each is drawn once on this Mac, by the same page that draws the films, and kept until the next
/// version; so a card shows exactly what the video will look like.
@MainActor
final class FilmPictures {
    static let shared = FilmPictures()
    /// More at once don't come sooner.
    private static let most = 3
    private var ready: [String: CGImage] = [:]
    private var busy = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private let folder = VideoPaths.cache.appendingPathComponent("film-cards-\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")-\(FilmSample.language.rawValue)", isDirectory: true)

    func still(_ style: FilmStyle) async -> CGImage? { await picture(style.id, FilmSample.page(style, FilmSample.language)) }

    /// As it lies over footage.
    func still(_ style: FilmStyle, _ place: VideoInsert.Place, in ratio: VideoEdit.Ratio) async -> CGImage? {
        let page = FilmSample.page(style, FilmSample.language, place, in: ratio.pixels)
        return await picture("\(style.id)-\(Int(page.size.width))x\(Int(page.size.height))", page)
    }

    private func picture(_ name: String, _ page: FilmPage) async -> CGImage? {
        if let image = ready[name] { return image }
        let file = folder.appendingPathComponent("\(name).heic")
        if let kept = await Task.detached(operation: { Self.read(file) }).value { return keep(kept, name) }
        await turn()
        defer { done() }
        // Scrolled away while it waited.
        if Task.isCancelled { return nil }
        if let image = ready[name] { return image }
        guard let image = await draw(name, page) else { return nil }
        let folder = folder
        Task.detached(priority: .utility) { Self.write(image, to: VideoPaths.made(folder).appendingPathComponent(file.lastPathComponent)) }
        return keep(image, name)
    }

    private func keep(_ image: CGImage, _ name: String) -> CGImage {
        ready[name] = image
        return image
    }

    private func draw(_ name: String, _ page: FilmPage) async -> CGImage? {
        let stage = FilmStage(size: page.size, patience: 6)
        defer { stage.close() }
        do {
            try await stage.load(page)
            try await stage.seek(FilmSample.still)
            return try await stage.picture()
        } catch {
            Log.app.error("style card \(name, privacy: .public) not drawn: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// The card asked for last is on screen now: it goes first.
    private func turn() async {
        if busy < Self.most { busy += 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }

    private func done() {
        if let next = waiting.popLast() { next.resume() } else { busy -= 1 }
    }

    private nonisolated static func read(_ file: URL) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) }
    }

    private nonisolated static func write(_ image: CGImage, to file: URL) {
        guard let out = CGImageDestinationCreateWithURL(file as CFURL, "public.heic" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(out)
    }
}
