// Adapted from dsh-notch-pet (https://github.com/hyzmm/dsh-notch-pet), MIT License, Copyright (c) 2026 WengXiang —
// native/Sources/PetView.swift (procedural face: radial glow behind a gradient body with a thin rim and a sheen,
// capsule eyes squashed to blink, a small smile). See THIRD_PARTY_NOTICES.md.
import SwiftUI

/// Draws Aethera's character for one pose: a small lapis glass being shaped like a softened "A" (the AE mark's
/// rounded apex over a flat, square-cornered base), paper eyes, a redline mouth and cheeks, a soft glow.
enum AvatarPainter {
    /// Frames drawn since launch — the idle-cost self-test counts redraws with it.
    nonisolated(unsafe) static var draws = 0

    static func draw(_ p: AvatarPose, in g: GraphicsContext, side s: CGFloat) {
        draws &+= 1
        let bw = s * 0.8, bh = s * 0.7
        let floorY = s * 0.94
        // Glow first, unmoved by the body's tilt. Its radius stops at the nearest edge of the frame, so it has faded
        // out there instead of being cut off in a line under the base.
        glow(p, in: g, side: s, center: CGPoint(x: s / 2 + p.offsetX * s, y: floorY - bh * 0.48 + p.offsetY * s))

        var c = g
        c.translateBy(x: s / 2 + p.offsetX * s, y: floorY + p.offsetY * s)
        c.rotate(by: .degrees(p.tilt))
        c.scaleBy(x: p.scaleX, y: p.scaleY)
        c.translateBy(x: -bw / 2, y: -bh)
        let box = CGRect(x: 0, y: 0, width: bw, height: bh)
        fillBody(bodyPath(box, lean: p.lean), p, in: c, box: box)
        face(p, in: c, box: box)
        decorations(p, in: g, side: s)
    }

    // MARK: - Body

    /// The silhouette: flat base with rounded square corners, sides leaning in to a rounded apex — the AE mark's
    /// "A" made soft. `lean` sways the apex.
    static func bodyPath(_ r: CGRect, lean: Double) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let ax = 0.5 + CGFloat(lean) * 0.07
        var path = Path()
        path.move(to: p(0.22, 1))
        path.addLine(to: p(0.78, 1))
        path.addQuadCurve(to: p(0.99, 0.79), control: p(0.99, 1))
        path.addCurve(to: p(ax, 0), control1: p(0.93, 0.4), control2: p(ax + 0.15, 0))
        path.addCurve(to: p(0.01, 0.79), control1: p(ax - 0.15, 0), control2: p(0.07, 0.4))
        path.addQuadCurve(to: p(0.22, 1), control: p(0.01, 1))
        path.closeSubpath()
        return path
    }

    private static func fillBody(_ path: Path, _ p: AvatarPose, in c: GraphicsContext, box: CGRect) {
        let fill = Gradient(stops: [.init(color: Tokens.Color.accent, location: 0),
                                    .init(color: Tokens.Brand.lapisLight, location: 0.55),
                                    .init(color: Tokens.Brand.lapis, location: 1)])
        c.fill(path, with: .linearGradient(fill, startPoint: CGPoint(x: box.midX, y: 0),
                                           endPoint: CGPoint(x: box.midX, y: box.maxY)))
        if p.danger > 0 {
            c.fill(path, with: .color(Tokens.Color.danger.opacity(0.75 * min(p.danger, 1))))
        }
        // Glass: a sheen high on the left, a lighter floor reflection, a thin paper rim.
        var sheen = c
        sheen.clip(to: path)
        let sheenRect = CGRect(x: box.width * 0.14, y: box.height * 0.2, width: box.width * 0.34,
                               height: box.height * 0.2)
        sheen.fill(Path(ellipseIn: sheenRect),
                   with: .radialGradient(Gradient(colors: [Tokens.Brand.paper.opacity(0.55),
                                                           Tokens.Brand.paper.opacity(0)]),
                                         center: CGPoint(x: sheenRect.midX, y: sheenRect.midY), startRadius: 0,
                                         endRadius: sheenRect.width * 0.55))
        let floor = CGRect(x: box.width * 0.18, y: box.height * 0.84, width: box.width * 0.64,
                           height: box.height * 0.26)
        sheen.fill(Path(ellipseIn: floor),
                   with: .radialGradient(Gradient(colors: [Tokens.Color.accent.opacity(0.55),
                                                           Tokens.Color.accent.opacity(0)]),
                                         center: CGPoint(x: floor.midX, y: floor.minY), startRadius: 0,
                                         endRadius: floor.width * 0.5))
        // Rim light: bright where the light falls (the apex), gone by the base — glass, not a cartoon outline.
        c.stroke(path, with: .linearGradient(Gradient(colors: [Tokens.Brand.paper.opacity(0.75),
                                                               Tokens.Brand.paper.opacity(0.12)]),
                                             startPoint: CGPoint(x: box.midX, y: 0),
                                             endPoint: CGPoint(x: box.midX, y: box.maxY)),
                 lineWidth: max(0.6, box.width * 0.03))
    }

    private static func glow(_ p: AvatarPose, in g: GraphicsContext, side s: CGFloat, center: CGPoint) {
        let strength = min(max(p.glow, 0), 1)
        let calm = 1 - min(max(p.danger, 0), 1)
        let radius = max(s * 0.2, min(s * 0.5, center.x, s - center.x, center.y, s - center.y))
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        for (color, share) in [(Tokens.Color.accent, calm), (Tokens.Color.danger, 1 - calm)] where share > 0 {
            g.fill(Path(ellipseIn: rect),
                   with: .radialGradient(Gradient(colors: [color.opacity(0.75 * strength * share), color.opacity(0)]),
                                         center: center, startRadius: s * 0.12, endRadius: radius))
        }
    }

    // MARK: - Face

    private static func face(_ p: AvatarPose, in c: GraphicsContext, box: CGRect) {
        let w = box.width
        let eyeW = w * 0.13 * p.eyeScale, eyeH = w * 0.19 * p.eyeScale
        let spread = w * 0.17
        let cy = box.height * 0.6 + CGFloat(p.lookY) * box.height * 0.07
        let cx = box.midX + CGFloat(p.lookX) * w * 0.06
        let line = max(0.9, w * 0.055)
        let stroke = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        let paper = Tokens.Brand.paper
        for side in [-1.0, 1.0] {
            let ex = cx + CGFloat(side) * spread
            let open = 1 - p.happyEyes - p.errorEyes - p.sleepEyes
            if open > 0.01 {
                let h = max(eyeH * CGFloat(min(max(p.eyeOpen, 0), 1)), line * 0.9)
                let r = CGRect(x: ex - eyeW / 2, y: cy - h / 2, width: eyeW, height: h)
                c.fill(Path(roundedRect: r, cornerRadius: min(eyeW, h) * 0.45, style: .continuous),
                       with: .color(paper.opacity(min(open, 1))))
            }
            if p.happyEyes > 0.01 {  // ^
                var a = Path()
                a.move(to: CGPoint(x: ex - eyeW * 0.75, y: cy + eyeH * 0.18))
                a.addQuadCurve(to: CGPoint(x: ex + eyeW * 0.75, y: cy + eyeH * 0.18),
                               control: CGPoint(x: ex, y: cy - eyeH * 0.6))
                c.stroke(a, with: .color(paper.opacity(min(p.happyEyes, 1))), style: stroke)
            }
            if p.errorEyes > 0.01 {  // > on the left, < on the right
                var a = Path()
                let tip = ex - CGFloat(side) * eyeW * 0.5
                let back = ex + CGFloat(side) * eyeW * 0.6
                a.move(to: CGPoint(x: back, y: cy - eyeH * 0.4))
                a.addLine(to: CGPoint(x: tip, y: cy))
                a.addLine(to: CGPoint(x: back, y: cy + eyeH * 0.4))
                c.stroke(a, with: .color(paper.opacity(min(p.errorEyes, 1))), style: stroke)
            }
            if p.sleepEyes > 0.01 {  // ‿
                var a = Path()
                a.move(to: CGPoint(x: ex - eyeW * 0.75, y: cy))
                a.addQuadCurve(to: CGPoint(x: ex + eyeW * 0.75, y: cy), control: CGPoint(x: ex, y: cy + eyeH * 0.45))
                c.stroke(a, with: .color(paper.opacity(min(p.sleepEyes, 1) * 0.85)), style: stroke)
            }
            // Cheeks: a touch of redline under each eye.
            if p.cheeks > 0.01 {
                let ck = CGRect(x: ex + CGFloat(side) * w * 0.08 - w * 0.065, y: cy + eyeH * 0.55,
                                width: w * 0.13, height: w * 0.065)
                c.fill(Path(ellipseIn: ck), with: .color(Tokens.Brand.redline.opacity(0.55 * min(p.cheeks, 1))))
            }
        }
        mouth(p, in: c, center: CGPoint(x: cx, y: cy + eyeH * 0.95), width: w * 0.16, line: line)
    }

    /// One short redline stroke — the E's bar — that smiles, frowns, or opens while it speaks.
    private static func mouth(_ p: AvatarPose, in c: GraphicsContext, center m: CGPoint, width mw: CGFloat,
                              line: CGFloat) {
        if p.mouthOpen > 0.05 {
            let h = line + mw * 0.8 * CGFloat(min(p.mouthOpen, 1))
            let r = CGRect(x: m.x - mw * 0.45, y: m.y - line / 2, width: mw * 0.9, height: h)
            let shape = Path(roundedRect: r, cornerRadius: min(r.width, r.height) / 2, style: .continuous)
            c.fill(shape, with: .color(Tokens.Brand.ink))
            c.stroke(shape, with: .color(Tokens.Brand.redline), lineWidth: line * 0.7)
            return
        }
        var a = Path()
        let bend = CGFloat(p.smile) * mw * 0.45
        a.move(to: CGPoint(x: m.x - mw / 2, y: m.y))
        a.addQuadCurve(to: CGPoint(x: m.x + mw / 2, y: m.y), control: CGPoint(x: m.x, y: m.y + bend))
        c.stroke(a, with: .color(Tokens.Brand.redline), style: StrokeStyle(lineWidth: line * 0.85, lineCap: .round))
    }

    // MARK: - Around it

    private static func decorations(_ p: AvatarPose, in g: GraphicsContext, side s: CGFloat) {
        if p.recordDot > 0.01 {
            // The recording light: the notch's red dot, on its shoulder, at least as big as it was beside the notch.
            let d = max(Tokens.Size.recordDot, s * 0.24)
            let r = CGRect(x: s * 0.97 - d, y: s * 0.2, width: d, height: d)
            g.fill(Path(ellipseIn: r.insetBy(dx: -d * 0.2, dy: -d * 0.2)), with: .color(Tokens.Color.notch))
            g.fill(Path(ellipseIn: r), with: .color(Tokens.Color.danger.opacity(min(p.recordDot, 1))))
        }
        // Thought dots and "z" only where they can be seen (not in the closed notch's ear).
        guard s >= Tokens.Avatar.inline - 1 else { return }
        if p.thoughts > 0.01 {
            for i in 0..<3 {
                let wave = 0.5 + 0.5 * sin(p.thoughtPhase * 3.2 - Double(i) * 0.9)
                let d = s * (0.06 + 0.02 * CGFloat(i))
                let r = CGRect(x: s * (0.72 + 0.09 * CGFloat(i)) - d / 2,
                               y: s * (0.24 - 0.08 * CGFloat(i)) - d / 2 + CGFloat(wave) * s * 0.02, width: d, height: d)
                g.fill(Path(ellipseIn: r),
                       with: .color(Tokens.Brand.paper.opacity((0.35 + 0.6 * wave) * min(p.thoughts, 1))))
            }
        }
        if p.zzz > 0.01 {
            for (i, size) in [0.13, 0.09].enumerated() {
                let z = s * size
                let o = CGPoint(x: s * (0.74 + 0.12 * CGFloat(i)), y: s * (0.2 - 0.12 * CGFloat(i)))
                var a = Path()
                a.move(to: o)
                a.addLine(to: CGPoint(x: o.x + z, y: o.y))
                a.addLine(to: CGPoint(x: o.x, y: o.y + z))
                a.addLine(to: CGPoint(x: o.x + z, y: o.y + z))
                g.stroke(a, with: .color(Tokens.Brand.paper.opacity(0.55 * min(p.zzz, 1))),
                         style: StrokeStyle(lineWidth: max(0.8, s * 0.025), lineCap: .round, lineJoin: .round))
            }
        }
    }
}
