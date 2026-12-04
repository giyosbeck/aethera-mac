import SwiftUI

/// The official Aethera AE symbol (same path data as brand-kit/logos/symbol-*.svg, 190×100 units).
struct AEMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / 190, rect.height / 100)
        let ox = rect.midX - 95 * s
        let oy = rect.midY - 50 * s
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
        var path = Path()
        path.move(to: p(0, 100)); path.addLine(to: p(51, 10))
        path.addQuadCurve(to: p(66, 0), control: p(56, 0)); path.addLine(to: p(74, 0))
        path.addQuadCurve(to: p(89, 10), control: p(84, 0)); path.addLine(to: p(140, 100))
        path.addLine(to: p(111, 100)); path.addLine(to: p(71, 28))
        path.addQuadCurve(to: p(69, 28), control: p(70, 26)); path.addLine(to: p(29, 100)); path.closeSubpath()
        path.addRect(CGRect(origin: p(110, 0), size: CGSize(width: 80 * s, height: 23 * s)))
        path.move(to: p(124, 39)); path.addLine(to: p(184, 39)); path.addLine(to: p(184, 62))
        path.addLine(to: p(137, 62)); path.closeSubpath()
        path.move(to: p(143, 77)); path.addLine(to: p(190, 77)); path.addLine(to: p(190, 100))
        path.addLine(to: p(156, 100)); path.closeSubpath()
        return path
    }
}

/// The app-icon look (lapis squircle + white AE) for onboarding and About.
struct AppIconBadge: View {
    var size: CGFloat = 88

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Tokens.Brand.lapisLight, Tokens.Brand.lapis, Tokens.Brand.lapisDeep],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(AEMark().fill(.white).padding(size * 0.19))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: size * 0.08, y: size * 0.04)
    }
}
