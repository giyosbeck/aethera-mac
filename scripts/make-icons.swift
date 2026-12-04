// Generates the macOS app icon set and the menu-bar template icon from the official Aethera AE symbol geometry
// (output/brand/geometric-complete-v3/brand-kit/logos/symbol-white.svg in the company repo — same path data).
// Why not reuse the kit's full-bleed square: macOS icons are a rounded "squircle" on a 1024 canvas with a margin
// (Apple grid: 824 pt body at 100 pt inset), so the kit PNGs would look wrong in the Dock/Finder.
// Run: swift scripts/make-icons.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("Aethera/Assets.xcassets")
let lapis = NSColor(srgbRed: 0x14 / 255, green: 0x31 / 255, blue: 0x9F / 255, alpha: 1)      // brand lapis #14319F
let lapisTop = NSColor(srgbRed: 0x1E / 255, green: 0x42 / 255, blue: 0xC2 / 255, alpha: 1)   // lighter top for depth
let lapisDeep = NSColor(srgbRed: 0x0D / 255, green: 0x22 / 255, blue: 0x70 / 255, alpha: 1)  // brand accent-strong

/// The AE mark in its own 190×100 unit space (y down, as in the SVG).
func aePath() -> NSBezierPath {
    let p = NSBezierPath()
    // A: M0 100 L51 10 Q56 0 66 0 H74 Q84 0 89 10 L140 100 H111 L71 28 Q70 26 69 28 L29 100 Z
    p.move(to: .init(x: 0, y: 100)); p.line(to: .init(x: 51, y: 10))
    p.curve(to: .init(x: 66, y: 0), controlPoint1: .init(x: 54.3, y: 3.3), controlPoint2: .init(x: 59.3, y: 0))
    p.line(to: .init(x: 74, y: 0))
    p.curve(to: .init(x: 89, y: 10), controlPoint1: .init(x: 80.7, y: 0), controlPoint2: .init(x: 85.7, y: 3.3))
    p.line(to: .init(x: 140, y: 100)); p.line(to: .init(x: 111, y: 100)); p.line(to: .init(x: 71, y: 28))
    p.curve(to: .init(x: 69, y: 28), controlPoint1: .init(x: 70.3, y: 26.7), controlPoint2: .init(x: 69.7, y: 26.7))
    p.line(to: .init(x: 29, y: 100)); p.close()
    // E: three bars
    p.appendRect(.init(x: 110, y: 0, width: 80, height: 23))
    p.move(to: .init(x: 124, y: 39)); p.line(to: .init(x: 184, y: 39)); p.line(to: .init(x: 184, y: 62))
    p.line(to: .init(x: 137, y: 62)); p.close()
    p.move(to: .init(x: 143, y: 77)); p.line(to: .init(x: 190, y: 77)); p.line(to: .init(x: 190, y: 100))
    p.line(to: .init(x: 156, y: 100)); p.close()
    return p
}

/// Places the mark centred in `rect` at `widthFraction` of its width, flipping SVG y-down to AppKit y-up.
func placedMark(in rect: CGRect, widthFraction: CGFloat) -> NSBezierPath {
    let p = aePath()
    let s = rect.width * widthFraction / 190
    var t = AffineTransform.identity
    t.translate(x: rect.midX - 95 * s, y: rect.midY + 50 * s)
    t.scale(x: s, y: -s)
    p.transform(using: t)
    return p
}

func png(_ size: Int, _ draw: (CGRect) -> Void) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw(CGRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func appIcon(_ px: Int) -> Data {
    png(px) { canvas in
        let k = canvas.width / 1024
        let body = CGRect(x: 100 * k, y: 100 * k, width: 824 * k, height: 824 * k)
        let shape = NSBezierPath(roundedRect: body, xRadius: 185 * k, yRadius: 185 * k)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowOffset = .init(width: 0, height: -10 * k)
        shadow.shadowBlurRadius = 24 * k
        shadow.set()
        lapis.setFill(); shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [lapisTop, lapis, lapisDeep], atLocations: [0, 0.55, 1], colorSpace: .sRGB)!
            .draw(in: shape, angle: -90)
        NSColor.white.setFill()
        placedMark(in: body, widthFraction: 0.62).fill()
    }
}

func menuBarIcon(_ px: Int) -> Data {
    png(px) { canvas in
        NSColor.black.setFill()  // template image: only alpha matters, macOS tints it
        placedMark(in: canvas, widthFraction: 0.92).fill()
    }
}

func write(_ data: Data, _ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

let iconDir = assets.appendingPathComponent("AppIcon.appiconset")
var images: [[String: String]] = []
for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for s in scales {
        let name = "icon_\(pt)x\(pt)\(s == 2 ? "@2x" : "").png"
        try write(appIcon(pt * s), iconDir.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(s)x", "filename": name])
    }
}
let info = ["author": "xcode", "version": 1] as [String: Any]
try JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: [.prettyPrinted, .sortedKeys])
    .write(to: iconDir.appendingPathComponent("Contents.json"))

let mbDir = assets.appendingPathComponent("MenuBarIcon.imageset")
try write(menuBarIcon(18), mbDir.appendingPathComponent("menubar.png"))
try write(menuBarIcon(36), mbDir.appendingPathComponent("menubar@2x.png"))
let mbJSON: [String: Any] = [
    "images": [["idiom": "universal", "filename": "menubar.png", "scale": "1x"],
               ["idiom": "universal", "filename": "menubar@2x.png", "scale": "2x"]],
    "info": info, "properties": ["template-rendering-intent": "template"],
]
try JSONSerialization.data(withJSONObject: mbJSON, options: [.prettyPrinted, .sortedKeys])
    .write(to: mbDir.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": info], options: .prettyPrinted)
    .write(to: assets.appendingPathComponent("Contents.json"))
try write(appIcon(1024), root.appendingPathComponent("docs/icon-preview-1024.png"))
print("icons written to \(assets.path)")
