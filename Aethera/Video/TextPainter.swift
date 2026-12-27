import AppKit
import CoreImage
import CoreText

/// Words drawn once into a picture, then laid over every frame that needs them.
struct PaintedText {
    /// Origin at 0,0.
    let image: CIImage
    /// White where the frame behind is blurred (glass plates); nil: no glass.
    let glass: CIImage?
    var size: CGSize { image.extent.size }
}

/// Core Text into bitmaps. Everything here is safe on any thread: the live player and the saver draw on their own.
enum TextPainter {
    struct Run {
        var text: String
        var color: CGColor
        /// A plate behind this word alone.
        var plate: CGColor?
        /// Drawn as empty room: words that appear later keep the line from jumping.
        var hidden = false
    }

    struct Look {
        var font: CTFont
        var outline = 0.0
        var shadow = true
        var plate: CGColor?
        var plateEdge: CGColor?
        var glass = false
        /// Room between the text and the plate's edge.
        var padding = CGSize.zero
        var radius = 0.0
        var centred = true
        var lineHeight = 1.12
    }

    static let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    static let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    static let ink = CGColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1)

    static func font(_ face: CaptionStyle.Face, weight: Double, size: Double) -> CTFont {
        // 0…1 → AppKit's -1…1 scale: regular 0.4 → 0, bold 0.7 → 0.4, black 1 → 0.62.
        let w = NSFont.Weight(weight <= 0.4 ? 0 : (weight - 0.4) / 0.6 * 0.62)
        let system = NSFont.systemFont(ofSize: size, weight: w)
        let design: NSFontDescriptor.SystemDesign = switch face {
        case .rounded: .rounded
        case .serif: .serif
        case .mono: .monospaced
        case .sans, .condensed: .default
        }
        if face == .condensed { return NSFont.systemFont(ofSize: size, weight: w, width: .condensed) as CTFont }
        return (system.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? system) as CTFont
    }

    /// The runs as words with spaces between, broken into lines no wider than `width`.
    static func paint(_ runs: [Run], _ look: Look, width: Double) -> PaintedText? {
        let size = Double(CTFontGetSize(look.font))
        let space = measure(" ", look.font)
        var lines: [[(run: Run, x: Double, w: Double)]] = [[]]
        var x = 0.0
        for run in runs {
            let w = measure(run.text, look.font)
            if x > 0, x + w > width {
                lines.append([])
                x = 0
            }
            lines[lines.count - 1].append((run, x, w))
            x += w + space
        }
        let widths = lines.map { ($0.last?.x ?? 0) + ($0.last?.w ?? 0) }
        guard let widest = widths.max(), widest > 0 else { return nil }
        let step = size * look.lineHeight
        // Room for outline, shadow and a word's plate, so nothing is cut at the bitmap's edge.
        let bleed = size * 0.3
        let box = CGSize(width: widest + 2 * look.padding.width, height: step * Double(lines.count) + 2 * look.padding.height)
        let full = CGSize(width: ceil(box.width + 2 * bleed), height: ceil(box.height + 2 * bleed))
        guard let c = context(full) else { return nil }
        let plate = CGRect(origin: CGPoint(x: bleed, y: bleed), size: box)
        let shape = CGPath(roundedRect: plate, cornerWidth: min(look.radius, box.height / 2), cornerHeight: min(look.radius, box.height / 2),
                           transform: nil)
        if let fill = look.plate {
            c.addPath(shape)
            c.setFillColor(fill)
            c.fillPath()
        }
        if let edge = look.plateEdge {
            c.addPath(shape)
            c.setStrokeColor(edge)
            c.setLineWidth(max(1.5, size * 0.03))
            c.strokePath()
        }
        let ascent = Double(CTFontGetAscent(look.font)), descent = Double(CTFontGetDescent(look.font))
        for (i, line) in lines.enumerated() {
            let left = plate.minX + look.padding.width + (look.centred ? (widest - widths[i]) / 2 : 0)
            let top = plate.maxY - look.padding.height - Double(i) * step
            let base = top - (step - ascent - descent) / 2 - ascent
            for word in line where !word.run.hidden {
                draw(word.run, at: CGPoint(x: left + word.x, y: base), width: word.w, look, size: size,
                     box: CGRect(x: left + word.x, y: base - descent, width: word.w, height: ascent + descent), in: c)
            }
        }
        guard let drawn = c.makeImage() else { return nil }
        return PaintedText(image: CIImage(cgImage: drawn), glass: look.glass ? mask(shape, full) : nil)
    }

    private static func draw(_ run: Run, at p: CGPoint, width: Double, _ look: Look, size: Double, box: CGRect, in c: CGContext) {
        if let plate = run.plate {
            let r = box.insetBy(dx: -size * 0.14, dy: size * 0.02)
            c.addPath(CGPath(roundedRect: r, cornerWidth: size * 0.16, cornerHeight: size * 0.16, transform: nil))
            c.setFillColor(plate)
            c.fillPath()
        }
        c.saveGState()
        if look.shadow { c.setShadow(offset: CGSize(width: 0, height: -size * 0.04), blur: size * 0.14, color: black.copy(alpha: 0.6)) }
        if look.outline > 0 {
            c.setLineJoin(.round)
            // Half of the stroke lies under the letter, so the seen edge is `outline` of the size.
            c.setLineWidth(size * look.outline * 2)
            c.setTextDrawingMode(.stroke)
            c.setStrokeColor(black)
            line(run.text, look.font, nil).map { at(p, $0, c) }
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }
        c.setTextDrawingMode(.fill)
        line(run.text, look.font, run.color).map { at(p, $0, c) }
        c.restoreGState()
    }

    private static func at(_ p: CGPoint, _ line: CTLine, _ c: CGContext) {
        c.textPosition = p
        CTLineDraw(line, c)
    }

    private static func line(_ text: String, _ font: CTFont, _ color: CGColor?) -> CTLine? {
        // Without a colour of its own the text takes the context's stroke: that is the outline pass.
        let attributes: [CFString: Any] = color.map { [kCTFontAttributeName: font, kCTForegroundColorAttributeName: $0] }
            ?? [kCTFontAttributeName: font, kCTForegroundColorFromContextAttributeName: true]
        return CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary).map(CTLineCreateWithAttributedString)
    }

    static func measure(_ text: String, _ font: CTFont) -> Double {
        line(text, font, white).map { CTLineGetTypographicBounds($0, nil, nil, nil) } ?? 0
    }

    private static func context(_ size: CGSize) -> CGContext? {
        guard size.width >= 1, size.height >= 1, size.width < 8192, size.height < 8192 else { return nil }
        return CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func mask(_ shape: CGPath, _ size: CGSize) -> CIImage? {
        guard let c = context(size) else { return nil }
        c.addPath(shape)
        c.setFillColor(white)
        c.fillPath()
        return c.makeImage().map { CIImage(cgImage: $0) }
    }
}
