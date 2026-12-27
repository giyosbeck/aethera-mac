import AVFoundation
import CoreImage

/// Everything one frame needs, worked out once per edit. The compositor only looks things up here.
final class EditPlan: @unchecked Sendable {
    let edit: VideoEdit
    let cues: [CaptionCue]
    let titles: [(title: VideoEdit.Title, range: ClosedRange<Double>)]
    let inserts: [ShownInsert]
    let seconds: Double
    let look: VideoLook
    let painter = OverlayPainter()
    private let starts: [Double]
    private let sources: [Int]
    private let focus: [Double]
    /// How each source's stored frames are turned (a phone held upright).
    let turns: [Int: CGAffineTransform]

    init(_ edit: VideoEdit, _ context: EditContext, turns: [Int: CGAffineTransform] = [:], inserts: [ShownInsert] = []) {
        self.edit = edit
        self.inserts = inserts
        self.turns = turns
        cues = CaptionLayout.cues(edit, context)
        titles = edit.titles.compactMap { t in edit.range(of: t).map { (t, $0) } }
        let placed = edit.placed
        starts = placed.map(\.at)
        sources = placed.map(\.clip.source)
        focus = placed.map { edit.focus(of: $0.clip) }
        seconds = edit.seconds
        look = VideoLook.named(edit.look)
    }

    /// The last index whose value is not after `time`.
    private static func last<T>(_ list: [T], _ time: Double, _ key: (T) -> Double) -> Int? {
        var low = 0, high = list.count
        while low < high {
            let mid = (low + high) / 2
            if key(list[mid]) <= time { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? low - 1 : nil
    }

    private func clip(at time: Double) -> Int { Self.last(starts, time) { $0 } ?? 0 }

    func cue(at time: Double) -> (index: Int, cue: CaptionCue)? {
        guard let i = Self.last(cues, time, \.start), time < cues[i].end else { return nil }
        return (i, cues[i])
    }

    // MARK: One frame

    /// `raw` as it comes from the decoder, and what is drawn over it → the finished picture, `frame` pixels large.
    func picture(_ raw: CIImage, drawing: CIImage? = nil, at time: Double, frame: CGSize) -> CIImage {
        // A hair later than asked: a frame that falls on a cut belongs to the piece after it.
        let clip = clip(at: time + 0.0005)
        let upright = turns[sources.isEmpty ? 0 : sources[clip]].map { t in
            // Video transforms count from the top, Core Image from the bottom: turning the other way is the same turn.
            let turned = raw.transformed(by: CGAffineTransform(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: 0, ty: 0))
            return turned.transformed(by: .init(translationX: -turned.extent.minX, y: -turned.extent.minY))
        } ?? raw
        let shown = drawing == nil ? nil : inserts.first { $0.range.contains(time) }
        var out = footage(upright, focus: focus.isEmpty ? 0.5 : focus[clip], shown, at: time, frame)
        if let drawing, let shown { out = lay(drawing, shown, at: time, on: out, frame) }
        for (title, range) in titles where range.contains(time) {
            if title.kind == .end { out = dimmed(out, min(1, (time - range.lowerBound) / 0.4) * 0.55) }
            if let layer = painter.title(title, range, at: time, self, frame) { out = lay(layer, on: out) }
        }
        // A big title has the words to itself: two texts at once are read by nobody.
        let quiet = titles.contains { $0.range.contains(time) && [.hook, .number, .end].contains($0.title.kind) }
        if !quiet, let (i, cue) = cue(at: time), let layer = painter.caption(cue, index: i, at: time, self, frame, over: shown, height: height(beside: shown, frame)) {
            out = lay(layer, on: out)
        }
        if edit.progressBar { out = bar(on: out, share: seconds > 0 ? time / seconds : 0, frame) }
        return out.cropped(to: CGRect(origin: .zero, size: frame))
    }

    /// The footage in what a drawing leaves of the frame: it moves over for one that is beside it.
    private func footage(_ image: CIImage, focus: Double, _ shown: ShownInsert?, at time: Double, _ frame: CGSize) -> CIImage {
        guard let shown else { return look.applied(to: placedIn(frame, image, fit: edit.fit, focus: focus)) }
        let area = shown.insert.place.area(in: frame), there = shown.presence(at: time)
        if area.size == frame { return there >= 1 ? image : look.applied(to: placedIn(frame, image, fit: edit.fit, focus: focus)) }
        let left = area.minX > 0 ? CGSize(width: frame.width - area.width * there, height: frame.height)
            : CGSize(width: frame.width, height: frame.height - area.height * there)
        // A person who stands in a tall picture has the face above its middle.
        let height = image.extent.height > image.extent.width ? 0.5 + 0.12 * there : 0.5
        return look.applied(to: placedIn(left, image, fit: edit.fit, focus: focus, height: height))
    }

    /// The drawing slides in from its own side of the frame and out again.
    private func lay(_ drawing: CIImage, _ shown: ShownInsert, at time: Double, on image: CIImage, _ frame: CGSize) -> CIImage {
        let area = shown.insert.place.area(in: frame), away = 1 - shown.presence(at: time)
        // Drawn for another shape of the frame (it was changed later): whole, on a blur of itself.
        let picture = placedIn(area.size, drawing, fit: .blur, focus: 0.5)
        let move = area.minX > 0 || area.size == frame && frame.width > frame.height ? CGPoint(x: area.width * away, y: 0)
            : CGPoint(x: 0, y: area.height * away * (area.size == frame ? -1 : 1))
        return picture.transformed(by: .init(translationX: area.minX + move.x, y: area.minY + move.y)).composited(over: image)
    }

    /// Captions over a drawing keep to the band it leaves free: under it, or where the drawing and the speaker meet.
    private func height(beside shown: ShownInsert?, _ frame: CGSize) -> Double? {
        guard let shown else { return nil }
        let area = shown.insert.place.area(in: frame), own = CaptionStyle.named(edit.captions?.style ?? "")
        if frame.height <= frame.width { return min(own.wide, 0.12) }
        return area.size == frame ? min(own.tall, 0.24) : area.minY / frame.height
    }

    private func placedIn(_ frame: CGSize, _ image: CIImage, fit: VideoEdit.Fit, focus: Double, height: Double = 0.5) -> CIImage {
        let size = image.extent.size
        guard size.width > 0, size.height > 0 else { return image }
        let fill = max(frame.width / size.width, frame.height / size.height)
        let whole = min(frame.width / size.width, frame.height / size.height)
        // The same shape (within a hair): nothing to cut or to blur.
        if fit == .fill || fill / whole < 1.02 { return Self.scaled(image, fill, frame, x: focus, y: height) }
        let small = 0.125
        let behind = Self.scaled(image, fill * small, CGSize(width: frame.width * small, height: frame.height * small), x: 0.5, y: 0.5)
        let blurred = behind.clampedToExtent().applyingGaussianBlur(sigma: 7)
            .cropped(to: CGRect(x: 0, y: 0, width: frame.width * small, height: frame.height * small))
            .transformed(by: .init(scaleX: 1 / small, y: 1 / small))
        let front = image.transformed(by: .init(scaleX: whole, y: whole))
        let up = fit == .card && frame.height > frame.width ? 0.62 : 0.5
        let y = min(frame.height - front.extent.height, max(0, frame.height * up - front.extent.height / 2))
        return front.transformed(by: .init(translationX: (frame.width - front.extent.width) / 2, y: y))
            .composited(over: dimmed(blurred, 0.35))
    }

    private static func scaled(_ image: CIImage, _ scale: Double, _ frame: CGSize, x: Double, y: Double) -> CIImage {
        let big = image.transformed(by: .init(scaleX: scale, y: scale))
        let dx = min(0, max(frame.width - big.extent.width, frame.width / 2 - big.extent.width * x))
        let dy = min(0, max(frame.height - big.extent.height, frame.height / 2 - big.extent.height * y))
        return big.transformed(by: .init(translationX: dx, y: dy)).cropped(to: CGRect(origin: .zero, size: frame))
    }

    private func dimmed(_ image: CIImage, _ alpha: Double) -> CIImage {
        CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: alpha)).cropped(to: image.extent).composited(over: image)
    }

    private func lay(_ layer: OverlayPainter.Layer, on image: CIImage) -> CIImage {
        let size = layer.painted.size
        let place = CGAffineTransform(translationX: layer.centre.x, y: layer.centre.y).scaledBy(x: layer.scale, y: layer.scale)
            .translatedBy(x: -size.width / 2, y: -size.height / 2)
        var under = image
        if let glass = layer.painted.glass?.transformed(by: place) {
            let area = glass.extent.intersection(image.extent)
            if !area.isEmpty {
                let blurred = image.cropped(to: area).clampedToExtent().applyingGaussianBlur(sigma: 18).cropped(to: area)
                under = blurred.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image,
                                                                               kCIInputMaskImageKey: faded(glass, layer.alpha)])
            }
        }
        return faded(layer.painted.image.transformed(by: place), layer.alpha).composited(over: under)
    }

    private func faded(_ image: CIImage, _ alpha: Double) -> CIImage {
        alpha >= 1 ? image : image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: alpha, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: alpha, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: alpha, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha),
        ])
    }

    private func bar(on image: CIImage, share: Double, _ frame: CGSize) -> CIImage {
        let height = max(6, min(frame.width, frame.height) * 0.009)
        let c = edit.accent.rgb
        let track = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.22)).cropped(to: CGRect(x: 0, y: 0, width: frame.width, height: height))
        let done = CIImage(color: CIColor(red: c.red, green: c.green, blue: c.blue))
            .cropped(to: CGRect(x: 0, y: 0, width: max(1, frame.width * min(1, max(0, share))), height: height))
        return done.composited(over: track.composited(over: image))
    }
}
