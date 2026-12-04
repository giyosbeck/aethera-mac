import SwiftUI

/// The notch silhouette: square top flush with the screen edge, small outward flare at the top corners,
/// rounded bottom corners. Drawn black so growing it reads as the hardware notch expanding. The bottom radius grows
/// with the shape (`NotchShape.islandRadius`) so it reads as a Dynamic Island, not a box (owner 2026-11-13).
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    /// Dynamic Island: short shapes get a fully round bottom, big ones a generous continuous curve.
    static func islandRadius(height: CGFloat, collapsed: Bool) -> CGFloat {
        collapsed ? Tokens.Radius.notchTop : min(height / 2, Tokens.Radius.island)
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let t = min(topRadius, rect.width / 4)
        let b = min(bottomRadius, rect.height / 2, (rect.width - 2 * t) / 2)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                       control: CGPoint(x: rect.minX + t, y: rect.minY))
        // Bottom corners are true circular arcs: with b = height / 2 the bottom is a capsule, like Dynamic Island.
        p.addArc(tangent1End: CGPoint(x: rect.minX + t, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.maxX - t, y: rect.maxY), radius: b)
        p.addArc(tangent1End: CGPoint(x: rect.maxX - t, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.maxX - t, y: rect.minY), radius: b)
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}
