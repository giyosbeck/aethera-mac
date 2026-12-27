import CoreImage
import SwiftUI

/// What a style looks like, drawn by the renderer that makes the videos: the same letters, plates, colours and titles over
/// a drawn stand-in for footage. No sample videos to download, and never a picture that promises more than is made.
enum StyleSample {
    static let seconds = 7.0
    private static let words = String(localized: "This is how your own words will look on the screen while you talk")

    static func edit(_ card: StyleCard) -> (VideoEdit, EditContext) {
        let recipe = card.recipe
        var edit = VideoEdit(sources: [.init(id: 0, url: URL(fileURLWithPath: "/"), seconds: seconds, width: 1280, height: 720)])
        edit.ratio = recipe.ratio ?? .wide
        edit.fit = recipe.fit ?? .fill
        (edit.look, edit.accent, edit.progressBar) = (recipe.look, recipe.accent, recipe.bar)
        let spoken = words.split(separator: " ").enumerated().map { i, w in
            SpokenWord(text: String(w), start: 1.9 + Double(i) * 0.38, end: 1.9 + Double(i) * 0.38 + 0.34)
        }
        edit.captions = recipe.captions.map { .init(style: $0, words: recipe.words, key: ["0:3", "0:4", "0:9", "0:10"]) }
        if recipe.titles.contains(.hook) {
            edit.titles.append(.init(text: String(localized: "Your strongest line"), kind: .hook, anchor: .opening, seconds: 1.8))
        }
        let second = recipe.captions == nil || recipe.words == .key ? 2.6 : 4.6
        if recipe.titles.contains(.number) {
            edit.titles.append(.init(text: "3", detail: String(localized: "steps"), kind: .number, anchor: .source(0, second), seconds: 1.8))
        } else if recipe.titles.contains(.name) {
            edit.titles.append(.init(text: String(localized: "Your name"), detail: String(localized: "What you do"), kind: .name,
                                     anchor: .source(0, second), seconds: 2.2))
        } else if recipe.titles.contains(.chapter), recipe.draws == nil {
            edit.titles.append(.init(text: String(localized: "First chapter"), kind: .chapter, anchor: .source(0, second), seconds: 2.2))
        }
        if let draws = recipe.draws {
            edit.sources.append(.init(id: 1, url: URL(fileURLWithPath: "/"), seconds: seconds, width: 1080, height: 1080, hasSound: false))
            edit.inserts = [.init(source: 1, over: 0, from: 2.6, until: 5.6, place: draws.place, style: draws.style)]
        }
        return (edit, EditContext(speech: [0: SpeechMap(words: spoken)]))
    }

    /// The most telling moment of a style for its still picture.
    static func still(_ card: StyleCard) -> Double {
        if card.recipe.draws != nil { return 4 }
        if card.recipe.captions != nil { return 3.3 }
        return card.recipe.titles.isEmpty ? 2 : 3.4
    }

    static func plan(_ card: StyleCard) -> EditPlan {
        let (edit, context) = edit(card)
        return EditPlan(edit, context, inserts: edit.shownInserts)
    }

    static func image(_ plan: EditPlan, _ scene: Scene, drawing: CGImage? = nil, at time: Double, tall height: CGFloat = 400) -> CGImage? {
        let full = plan.edit.ratio.pixels
        let k = height / (full.height > full.width ? full.height : full.width)
        let frame = CGSize(width: (full.width * k / 2).rounded() * 2, height: (full.height * k / 2).rounded() * 2)
        guard let footage = scene.picture else { return nil }
        return EditCompositor.context.createCGImage(plan.picture(CIImage(cgImage: footage), drawing: drawing.map { CIImage(cgImage: $0) }, at: time, frame: frame),
                                                    from: CGRect(origin: .zero, size: frame))
    }

    /// Drawn footage: who or what such a video is usually of.
    enum Scene: CaseIterable, Sendable {
        case person, two, screen, product, nature

        init(_ card: StyleCard) {
            self = switch (card.group, card.recipe.fit) {
            case (_, .card), (_, .blur): .screen
            case (.podcast, _): .two
            case (.product, _): .product
            case (.life, _), (.film, _): .nature
            default: .person
            }
        }

        private static let drawn = Dictionary(uniqueKeysWithValues: allCases.map { ($0, SceneArt.draw($0)) })
        var picture: CGImage? { Self.drawn[self] ?? nil }
    }
}

/// The stand-ins for footage, in plain shapes and light.
private enum SceneArt {
    static let size = CGSize(width: 1280, height: 720)

    static func draw(_ scene: StyleSample.Scene) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        switch scene {
        case .person: room(c); person(c, x: 640, scale: 1, shirt: (0.93, 0.92, 0.89))
        case .two: room(c); person(c, x: 420, scale: 0.86, shirt: (0.22, 0.30, 0.48)); person(c, x: 880, scale: 0.86, shirt: (0.72, 0.44, 0.32))
        case .screen: screen(c)
        case .product: product(c)
        case .nature: nature(c)
        }
        return c.makeImage()
    }

    private static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    private static func fade(_ c: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil) else { return }
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func glow(_ c: CGContext, _ at: CGPoint, _ radius: CGFloat, _ color: CGColor) {
        guard let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color, color.copy(alpha: 0)!] as CFArray, locations: nil) else { return }
        c.drawRadialGradient(g, startCenter: at, startRadius: 0, endCenter: at, endRadius: radius, options: [])
    }

    private static func box(_ c: CGContext, _ r: CGRect, _ radius: CGFloat, _ color: CGColor) {
        c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.setFillColor(color)
        c.fillPath()
    }

    private static func room(_ c: CGContext) {
        fade(c, [color(0.86, 0.80, 0.72), color(0.62, 0.55, 0.50)], from: CGPoint(x: 200, y: 720), to: CGPoint(x: 1100, y: 0))
        glow(c, CGPoint(x: 220, y: 600), 520, color(1, 0.95, 0.84, 0.75))
        box(c, CGRect(x: 960, y: 380, width: 190, height: 230), 6, color(0.95, 0.93, 0.89))
        box(c, CGRect(x: 978, y: 398, width: 154, height: 194), 3, color(0.36, 0.47, 0.60))
        box(c, CGRect(x: 90, y: 0, width: 120, height: 150), 14, color(0.80, 0.52, 0.38))
        c.setFillColor(color(0.30, 0.46, 0.34))
        for (x, y, turn) in [(150.0, 270.0, 0.0), (100, 250, 0.5), (200, 250, -0.5), (70, 190, 0.9), (230, 190, -0.9)] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            c.rotate(by: turn)
            c.fillEllipse(in: CGRect(x: -26, y: -90, width: 52, height: 180))
            c.restoreGState()
        }
    }

    private static func person(_ c: CGContext, x: CGFloat, scale: CGFloat, shirt: (Double, Double, Double)) {
        c.saveGState()
        c.translateBy(x: x, y: 0)
        c.scaleBy(x: scale, y: scale)
        box(c, CGRect(x: -210, y: -160, width: 420, height: 410), 150, color(shirt.0, shirt.1, shirt.2))
        box(c, CGRect(x: -46, y: 200, width: 92, height: 120), 40, color(0.76, 0.56, 0.44))
        c.setFillColor(color(0.17, 0.13, 0.12))
        c.fillEllipse(in: CGRect(x: -118, y: 300, width: 236, height: 290))
        c.setFillColor(color(0.87, 0.67, 0.54))
        c.fillEllipse(in: CGRect(x: -98, y: 268, width: 196, height: 262))
        c.setFillColor(color(0.17, 0.13, 0.12))
        c.fill(CGRect(x: -64, y: 424, width: 46, height: 7))
        c.fill(CGRect(x: 18, y: 424, width: 46, height: 7))
        c.fillEllipse(in: CGRect(x: -50, y: 392, width: 18, height: 18))
        c.fillEllipse(in: CGRect(x: 32, y: 392, width: 18, height: 18))
        c.setFillColor(color(0.66, 0.34, 0.31))
        c.fillEllipse(in: CGRect(x: -26, y: 316, width: 52, height: 20))
        c.restoreGState()
    }

    private static func screen(_ c: CGContext) {
        fade(c, [color(0.13, 0.22, 0.55), color(0.42, 0.30, 0.62)], from: CGPoint(x: 0, y: 720), to: CGPoint(x: 1280, y: 0))
        box(c, CGRect(x: 110, y: 70, width: 1060, height: 580), 22, color(0.98, 0.98, 0.99))
        box(c, CGRect(x: 110, y: 70, width: 260, height: 580), 22, color(0.91, 0.93, 0.97))
        for (i, dot) in [color(1, 0.37, 0.34), color(1, 0.74, 0.18), color(0.16, 0.79, 0.25)].enumerated() {
            c.setFillColor(dot)
            c.fillEllipse(in: CGRect(x: 138 + CGFloat(i) * 28, y: 610, width: 16, height: 16))
        }
        for i in 0..<6 { box(c, CGRect(x: 140, y: 530 - CGFloat(i) * 52, width: i == 1 ? 190 : 150, height: 18), 9, i == 1 ? color(0.12, 0.26, 0.76) : color(0.72, 0.76, 0.84)) }
        for (i, h) in [120.0, 190, 150, 260, 220, 330].enumerated() {
            box(c, CGRect(x: 440 + CGFloat(i) * 112, y: 130, width: 70, height: h), 10, i == 5 ? color(0.91, 0.27, 0.18) : color(0.24, 0.40, 0.86))
        }
        box(c, CGRect(x: 440, y: 540, width: 420, height: 34), 10, color(0.16, 0.19, 0.28))
    }

    private static func product(_ c: CGContext) {
        fade(c, [color(0.95, 0.86, 0.76), color(0.84, 0.62, 0.48)], from: CGPoint(x: 0, y: 720), to: CGPoint(x: 900, y: 0))
        c.setFillColor(color(0.74, 0.50, 0.38))
        c.fill(CGRect(x: 0, y: 0, width: 1280, height: 210))
        glow(c, CGPoint(x: 640, y: 420), 460, color(1, 0.98, 0.92, 0.8))
        c.setFillColor(color(0.30, 0.18, 0.13, 0.35))
        c.fillEllipse(in: CGRect(x: 470, y: 150, width: 340, height: 56))
        box(c, CGRect(x: 530, y: 176, width: 220, height: 330), 34, color(0.11, 0.25, 0.44))
        box(c, CGRect(x: 575, y: 500, width: 130, height: 70), 14, color(0.93, 0.90, 0.84))
        box(c, CGRect(x: 552, y: 250, width: 176, height: 130), 12, color(0.96, 0.94, 0.89))
        box(c, CGRect(x: 580, y: 322, width: 120, height: 16), 8, color(0.91, 0.27, 0.18))
        box(c, CGRect(x: 596, y: 290, width: 88, height: 10), 5, color(0.55, 0.52, 0.48))
    }

    private static func nature(_ c: CGContext) {
        fade(c, [color(0.32, 0.50, 0.76), color(0.98, 0.76, 0.56)], from: CGPoint(x: 0, y: 720), to: CGPoint(x: 0, y: 250))
        glow(c, CGPoint(x: 820, y: 330), 330, color(1, 0.92, 0.72, 0.95))
        for (points, tone) in [([(0.0, 330.0), (210, 500), (380, 380), (620, 590), (860, 390), (1050, 480), (1280, 340)], color(0.43, 0.46, 0.62)),
                               ([(0, 230), (260, 370), (520, 260), (800, 400), (1100, 270), (1280, 330)], color(0.25, 0.33, 0.44)),
                               ([(0, 120), (330, 220), (700, 130), (1000, 210), (1280, 140)], color(0.13, 0.21, 0.24))] {
            c.move(to: CGPoint(x: 0, y: 0))
            for p in points { c.addLine(to: CGPoint(x: p.0, y: p.1)) }
            c.addLine(to: CGPoint(x: 1280, y: 0))
            c.closePath()
            c.setFillColor(tone)
            c.fillPath()
        }
    }
}
