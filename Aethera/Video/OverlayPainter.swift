import AppKit
import CoreImage

/// Captions, titles and the progress bar for one moment of the edit, in pixels of the frame being drawn. Pictures of
/// words are kept while they are on screen: a caption is drawn once, not sixty times a second.
final class OverlayPainter: @unchecked Sendable {
    struct Layer {
        let painted: PaintedText
        let centre: CGPoint
        var scale = 1.0
        var alpha = 1.0
    }

    private let lock = NSLock()
    private var kept: [String: PaintedText] = [:]
    static let keep = 40

    private func painted(_ key: String, _ make: () -> PaintedText?) -> PaintedText? {
        if let old = lock.withLock({ kept[key] }) { return old }
        guard let new = make() else { return nil }
        lock.withLock {
            if kept.count >= Self.keep { kept.removeAll(keepingCapacity: true) }
            kept[key] = new
        }
        return new
    }

    static func cg(_ accent: VideoAccent, _ alpha: Double = 1) -> CGColor {
        let c = accent.rgb
        return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: alpha)
    }

    // MARK: Captions

    /// `height`: where a drawing leaves room for them.
    func caption(_ cue: CaptionCue, index: Int, at time: Double, _ plan: EditPlan, _ frame: CGSize, over drawing: ShownInsert? = nil, height: Double? = nil) -> Layer? {
        // It slides in from below in a tall frame and from the right in a wide one: only then does it lie under the words.
        let under = drawing.map { $0.presence(at: time) > (frame.height > frame.width ? 0.35 : 0.9) } ?? false
        let style = CaptionStyle.named(plan.edit.captions?.style ?? "").on(
            light: under && drawing.map { FilmStyle.light.contains($0.insert.style) } ?? false, alone: drawing?.insert.place.area(in: frame).size == frame)
        let short = min(frame.width, frame.height)
        let now = cue.words.lastIndex { $0.start <= time } ?? 0
        let state = style.motion == .none ? 0 : now
        let p = painted("c\(index)/\(state)/\(style.plate)\(style.ink)/\(Int(frame.width))x\(Int(frame.height))") {
            Self.paint(cue, now: now, style, plan.edit.accent, short: short, width: frame.width * 0.84)
        }
        guard let p else { return nil }
        let tall = frame.height > frame.width
        let height = height ?? plan.edit.captions?.height ?? (tall ? style.tall : style.wide)
        let centre = CGPoint(x: frame.width / 2, y: max(p.size.height / 2, frame.height * height))
        let age = time - cue.start
        return Layer(painted: p, centre: centre, scale: style.pops ? Self.pop(age) : 1, alpha: min(1, max(0, age / 0.06 + 0.4)))
    }

    /// 0.9 → 1.04 → 1 in the first 0.16 s.
    static func pop(_ age: Double) -> Double {
        switch age {
        case ..<0: 0.9
        case ..<0.1: 0.9 + age / 0.1 * 0.14
        case ..<0.16: 1.04 - (age - 0.1) / 0.06 * 0.04
        default: 1
        }
    }

    private static func paint(_ cue: CaptionCue, now: Int, _ style: CaptionStyle, _ accent: VideoAccent, short: Double,
                              width: Double) -> PaintedText? {
        let size = short * style.size
        let letters = style.ink || style.plate == .accent && accent.isLight ? TextPainter.ink : TextPainter.white
        let runs = cue.words.enumerated().map { i, w in
            TextPainter.Run(text: style.capitals ? w.text.uppercased() : w.text,
                            color: style.motion == .follow && i == now ? cg(accent) : letters,
                            plate: style.motion == .plate && i == now ? cg(accent, 0.95) : nil,
                            hidden: style.motion == .build && i > now)
        }
        var look = TextPainter.Look(font: TextPainter.font(style.face, weight: style.weight, size: size))
        look.outline = style.outline
        look.shadow = style.shadow
        look.padding = style.plate == .none ? .zero : CGSize(width: size * 0.62, height: size * 0.3)
        look.radius = size * 0.6
        dress(&look, style.plate, accent)
        if style.plate == .accent, style.face != .rounded { look.radius *= 0.3 }
        return TextPainter.paint(runs, look, width: width - 2 * look.padding.width)
    }

    private static func dress(_ look: inout TextPainter.Look, _ plate: CaptionStyle.Plate, _ accent: VideoAccent) {
        switch plate {
        case .none: break
        case .glass:
            // Smoked: white letters stay readable on a white shirt.
            look.plate = CGColor(srgbRed: 0.07, green: 0.08, blue: 0.11, alpha: 0.46)
            look.plateEdge = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.38)
            look.glass = true
        case .dark: look.plate = CGColor(srgbRed: 0.04, green: 0.05, blue: 0.08, alpha: 0.78)
        case .light: look.plate = CGColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 0.96)
        case .accent: look.plate = cg(accent, 0.96)
        }
    }

    // MARK: Titles

    func title(_ title: VideoEdit.Title, _ range: ClosedRange<Double>, at time: Double, _ plan: EditPlan, _ frame: CGSize) -> Layer? {
        let short = min(frame.width, frame.height), tall = frame.height > frame.width
        let p = painted("t\(title.id)/\(title.text.hashValue)/\(title.detail?.hashValue ?? 0)/\(plan.edit.accent)/\(Int(frame.width))") {
            Self.paint(title, plan.edit.accent, short: short, width: frame.width)
        }
        guard let p else { return nil }
        let margin = short * 0.05
        let centre: CGPoint = switch title.kind {
        // At the chest: over the eyes it would hide the one thing that holds the viewer.
        case .hook: CGPoint(x: frame.width / 2, y: frame.height * (tall ? 0.33 : 0.24))
        case .chapter: CGPoint(x: margin + p.size.width / 2, y: frame.height * (tall ? 0.84 : 0.93) - p.size.height / 2)
        case .name: CGPoint(x: margin + p.size.width / 2, y: frame.height * (tall ? 0.27 : 0.22))
        case .number: CGPoint(x: frame.width / 2, y: frame.height * (tall ? 0.33 : 0.3))
        case .end: CGPoint(x: frame.width / 2, y: frame.height * (tall ? 0.33 : 0.24))
        }
        let edge = min(time - range.lowerBound, range.upperBound - time)
        let shown = min(1, max(0, edge / 0.25))
        let opening = title.kind == .hook && range.lowerBound == 0 && time < 0.5
        return Layer(painted: p, centre: centre, scale: opening ? 1 : 0.96 + 0.04 * shown, alpha: opening ? 1 : shown)
    }

    private static func paint(_ title: VideoEdit.Title, _ accent: VideoAccent, short: Double, width: Double) -> PaintedText? {
        let share: Double = switch title.kind {
        case .hook: 0.092
        case .number: 0.24
        case .end: 0.08
        case .chapter, .name: 0.052
        }
        let size = short * share
        var look = TextPainter.Look(font: TextPainter.font(.sans, weight: title.kind == .number ? 1 : 0.85, size: size))
        look.radius = size * 0.42
        if title.kind == .number {
            look.outline = 0.02
        } else {
            look.padding = CGSize(width: size * 0.55, height: size * 0.32)
            dress(&look, .glass, accent)
            look.radius = size * 0.42
        }
        let colour = title.kind == .number ? cg(accent) : TextPainter.white
        let main = TextPainter.paint(words(title.text, colour), look, width: width * (title.kind == .chapter || title.kind == .name ? 0.6 : 0.78))
        guard let detail = title.detail, !detail.isEmpty, let main else { return main }
        var small = TextPainter.Look(font: TextPainter.font(.sans, weight: 0.6, size: short * 0.042))
        small.padding = .zero
        guard let under = TextPainter.paint(words(detail, TextPainter.white), small, width: width * 0.7) else { return main }
        return stacked(main, under, centred: title.kind != .name && title.kind != .chapter)
    }

    private static func words(_ text: String, _ color: CGColor) -> [TextPainter.Run] {
        text.split(whereSeparator: \.isWhitespace).map { TextPainter.Run(text: String($0), color: color) }
    }

    /// `below` right under `above`.
    private static func stacked(_ above: PaintedText, _ below: PaintedText, centred: Bool) -> PaintedText {
        let w = max(above.size.width, below.size.width), h = above.size.height + below.size.height * 0.8
        let up = CGAffineTransform(translationX: centred ? (w - above.size.width) / 2 : 0, y: h - above.size.height)
        let down = CGAffineTransform(translationX: centred ? (w - below.size.width) / 2 : 0, y: 0)
        let room = CGRect(x: 0, y: 0, width: w, height: h)
        let clear = CIImage(color: .clear).cropped(to: room)
        return PaintedText(image: above.image.transformed(by: up).composited(over: below.image.transformed(by: down)).composited(over: clear),
                           glass: above.glass.map { $0.transformed(by: up).composited(over: clear) })
    }
}
