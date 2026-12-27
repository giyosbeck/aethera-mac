// Generates the macOS app icon set and the menu-bar template icon from the official Aethera globe mark
// (scripts/aethera-mark.svg, a copy of output/brand/globus-v4/manba/belgi.svg in the company repo).
// Why not reuse the kit's full-bleed square: macOS icons are a rounded "squircle" on a 1024 canvas with a margin
// (Apple grid: 824 pt body at 100 pt inset), so the kit PNGs would look wrong in the Dock/Finder.
// Run: swift scripts/make-icons.swift
import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let assets = root.appendingPathComponent("Aethera/Assets.xcassets")
let brandBlue = NSColor(srgbRed: 0, green: 0, blue: 0xFE / 255, alpha: 1)  // #0000FE
let markSVG = try String(contentsOf: root.appendingPathComponent("scripts/aethera-mark.svg"), encoding: .utf8)

/// Draws the mark centred in `rect` at `widthFraction` of its width.
func drawMark(in rect: CGRect, widthFraction: CGFloat, hex: String) {
    let svg = markSVG.replacingOccurrences(of: "#fff", with: hex)
    guard let mark = NSImage(data: Data(svg.utf8)) else { fatalError("aethera-mark.svg cannot be read") }
    let side = rect.width * widthFraction
    mark.draw(in: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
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
        brandBlue.setFill(); shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        drawMark(in: body, widthFraction: px <= 32 ? 0.84 : 0.68, hex: "#fff")  // larger when tiny, or the lines blur
    }
}

func menuBarIcon(_ px: Int) -> Data {
    png(px) { canvas in
        drawMark(in: canvas, widthFraction: 0.92, hex: "#000")  // template image: only alpha matters, macOS tints it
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
