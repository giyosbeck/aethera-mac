import Foundation

/// One scene as a web page: our stylesheet, our drawing script, the scene's data, and nothing from anywhere else. The
/// page can load nothing, not even a picture from this Mac.
struct FilmPage: Sendable {
    struct Chapter: Codable, Equatable, Sendable {
        let title: String
        let from: Double
        let to: Double
    }

    let scene: FilmScene
    let style: FilmStyle
    let language: FilmLanguage
    let size: CGSize
    let seconds: Double
    /// Where the scene begins in the film: what moves behind the words goes on from the scene before.
    var start = 0.0
    var captions = false
    var last = false
    /// The film's first scene: its title stands from the first frame, which is also the picture the video is shown by.
    var opens = false
    /// When each sentence of the scene begins.
    var starts: [Double] = []
    var chapters: [Chapter] = []
    /// What is free when the scene isn't a whole frame.
    var own: Room?
    /// Shown over footage, between two looks at the speaker.
    var over = false

    /// What buttons, captions and the parts' bar take from the frame; the rest is `#stage`.
    struct Room: Encodable, Equatable, Sendable {
        /// Left and right, in hundredths of the short side.
        let side: Double
        /// Parts of the height.
        let top: Double, bottom: Double

        init(_ size: CGSize, captions: Bool, chapters: Bool) {
            let tall = size.height > size.width * 1.1
            side = tall ? 8 : 12
            top = tall ? (chapters ? 0.175 : 0.135) : 0.09
            bottom = captions ? (tall ? 0.31 : 0.24) : (tall ? 0.19 : 0.09)
        }

        /// A square that shares the frame with the speaker: in a tall one the phone's own buttons lie over its top, and the
        /// captions stand where the two meet; in a wide one they run along the bottom.
        init(besideIn frame: CGSize, captions: Bool) {
            let tall = frame.height > frame.width
            (side, top) = (tall ? 8 : 9, tall ? 0.2 : 0.09)
            bottom = captions ? (tall ? 0.13 : 0.24) : 0.08
        }

        /// `#stage` in hundredths of the short side.
        func stage(_ size: CGSize) -> CGSize {
            let u = min(size.width, size.height) / 100
            return CGSize(width: size.width / u - side * 2, height: size.height * (1 - top - bottom) / u)
        }
    }

    var room: Room { own ?? Room(size, captions: captions, chapters: chapters.count > 1) }

    private struct Data: Encodable {
        struct Scene: Encodable {
            let kind: String, title: String, text: String?, items: [String], number: String?, unit: String?
            let left: FilmScene.Side?, right: FilmScene.Side?, bars: [FilmScene.Bar], icon: [FilmIcons.Line]?, act: String?
        }

        let w: Double, h: Double, seconds: Double, start: Double, language: String, captions: Bool, last: Bool, opens: Bool, custom: Bool, over: Bool
        let at: [Double], style: FilmStyle, scene: Scene, chapters: [Chapter]?, room: Room
    }

    var html: String {
        let s = scene.drawn
        let data = Data(w: size.width, h: size.height, seconds: seconds, start: start, language: language.rawValue, captions: captions, last: last, opens: opens,
                        custom: s.html != nil, over: over, at: starts, style: style,
                        scene: .init(kind: s.kind.rawValue, title: s.title, text: s.text, items: s.items, number: s.number, unit: s.unit,
                                     left: s.left, right: s.right, bars: s.bars, icon: FilmIcons.shared.lines(s.icon), act: FilmAct.named(s.act)?.name),
                        chapters: chapters.count > 1 ? chapters : nil, room: room)
        // Without a single "<" nothing in the data can close the script.
        let json = (try? JSONEncoder().encode(data)).map { String(decoding: $0, as: UTF8.self) }?.replacingOccurrences(of: "<", with: "\\u003c") ?? "{}"
        return """
        <!doctype html><html lang="\(language.rawValue)"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:">
        <style>\(Self.css)</style></head><body>
        <script>window.problems = []; window.onerror = m => { problems.push(String(m)) }; window.FILM = \(json)</script><script>\(Self.js)</script>
        <div id="back"></div><div id="stage">\(s.html.map(Self.own) ?? "")</div><div id="front"></div><script>prepare()</script></body></html>
        """
    }

    /// A scene drawn by the AI: `<icon name="…">` becomes the icon's lines, `<act name="…">` a place for the living picture,
    /// and its scripts can't disturb ours.
    static func own(_ html: String) -> String {
        var out = html.replacingOccurrences(of: "<script[^>]*>", with: "<script>(() => {\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "</script\\s*>", with: "\n})()</script>", options: [.regularExpression, .caseInsensitive])
        out = out.replacingOccurrences(of: "</(icon|act)\\s*>", with: "", options: [.regularExpression, .caseInsensitive])
        while let tag = out.range(of: "<(icon|act)\\b[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            let text = String(out[tag])
            func mark(_ name: String) -> String? {
                text.range(of: "\(name)=\"[^\"]*\"", options: .regularExpression).map { String(text[$0].dropFirst(name.count + 2).dropLast()) }
            }
            let (name, style, more) = (mark("name"), mark("style") ?? "", mark("class") ?? "")
            let act = text.lowercased().hasPrefix("<act") ? FilmAct.named(name) : nil
            out.replaceSubrange(tag, with: act.map { "<div class=\"act \(more)\" data-act=\"\($0.name)\" style=\"\(style)\"></div>" } ?? svg(name, style: style, more: more))
        }
        return out
    }

    private static func svg(_ name: String?, style: String, more: String) -> String {
        let lines = (FilmIcons.shared.lines(name) ?? FilmIcons.shared.lines("circle") ?? []).enumerated().map { i, line in
            "<\(line.tag) pathLength=\"1\" style=\"--n:\(i)\" \(line.marks.sorted { $0.key < $1.key }.map { "\($0.key)=\"\($0.value)\"" }.joined(separator: " "))/>"
        }
        return "<span class=\"art \(more)\" style=\"\(style)\"><svg viewBox=\"0 0 24 24\">\(lines.joined())</svg></span>"
    }

    private static let css = resource("film", "css")
    /// film.js first: the others draw with what it defines.
    private static let js = ["film", "acts", "grounds"].map { resource($0, "js") }.joined(separator: "\n")

    private static func resource(_ name: String, _ ext: String) -> String {
        Bundle.main.url(forResource: name, withExtension: ext).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
