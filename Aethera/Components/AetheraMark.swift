import SwiftUI

/// The official Aethera globe mark (same outline as scripts/aethera-mark.svg, 245.7×246 units).
struct AetheraMark: Shape {
    private static let unit = CGSize(width: 245.7, height: 246)
    private static let outline = Path(svgOutline: outlineData)

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width / Self.unit.width, rect.height / Self.unit.height)
        let fit = CGAffineTransform(translationX: rect.midX - Self.unit.width / 2 * s, y: rect.midY - Self.unit.height / 2 * s)
            .scaledBy(x: s, y: s)
        return Self.outline.applying(fit)
    }

    private static let outlineData = """
    M209.808 36.0393C198.755 25.0169 185.845 16.2651 171.245 9.99027L170.667 9.70129 \
    C170.667 9.70129 170.337 9.57744 170.255 9.57744C124.021 -9.70129 71.3108 0.660512 35.9235 36.0393 \
    C12.7856 59.2398 0 90.1601 0 123.062C0 155.964 12.7856 186.843 35.9235 210.043 \
    C59.1438 233.203 89.9943 246 122.824 246C155.655 246 186.588 233.203 209.808 210.043 \
    C232.946 186.843 245.69 155.964 245.69 123.062C245.69 90.1601 232.946 59.2398 209.808 36.0393Z \
    M126.124 41.9013C137.177 31.9111 148.024 26.4205 156.686 26.4205 \
    C158.83 26.4205 160.851 26.7921 162.749 27.4939C162.955 27.5764 163.243 27.7003 163.615 27.8654 \
    C172.565 31.9936 178.133 45.2039 178.875 64.1937C179.37 76.7021 177.761 90.5729 174.214 105.352 \
    C172.647 111.874 168.275 117.406 162.254 120.42C156.108 123.516 148.973 123.805 142.704 121.08 \
    L116.597 110.017C108.595 106.632 102.656 99.9439 100.223 91.605 \
    C97.7894 83.4311 99.1917 74.7206 103.935 67.7852C110.946 57.5885 118.411 48.9193 126.124 41.9013Z \
    M54.112 131.029C47.8017 154.932 46.0282 177.389 48.9566 195.595 \
    C22.3955 168.39 12.8269 128.222 24.1689 91.9765L37.5732 97.6321 \
    C50.6063 103.164 57.7003 117.53 54.112 131.029ZM45.0384 79.7157L31.6753 74.0601 \
    C36.5009 65.1019 42.5225 56.928 49.6577 49.7862C69.1661 30.2598 95.1498 19.4851 122.824 19.4851H122.989 \
    C119.731 21.8382 116.39 24.5216 113.091 27.4526C101.625 37.8144 90.4479 51.809 80.7556 67.9503 \
    C73.4554 80.1698 58.0715 85.2062 45.0384 79.7157ZM196.032 196.296 \
    C176.524 215.823 150.375 226.556 123.031 226.597C126.33 224.203 129.588 221.561 132.847 218.63 \
    C146.333 206.452 159.119 189.609 169.801 169.917C170.131 169.38 170.214 168.802 170.214 168.266 \
    C170.214 166.903 169.43 165.624 168.069 165.046L156.644 160.175 \
    C154.995 159.473 153.056 160.175 152.19 161.743C147.447 170.33 142.292 178.339 136.806 185.48 \
    C131.403 192.664 125.712 198.938 119.855 204.223C105.461 217.144 91.974 222.345 82.7766 218.465 \
    C68.135 212.272 63.062 184.201 70.0734 148.533C71.7232 140.194 77.0024 133.093 84.5501 129.13 \
    C92.2627 125.043 101.213 124.631 109.255 128.016L213.85 172.394 \
    C209.066 181.228 203.085 189.237 196.032 196.296ZM203.869 147.047 \
    C193.104 142.506 187.454 130.451 190.671 119.058C196.321 99.366 198.919 80.1285 198.26 63.4093 \
    C198.095 59.0747 197.682 54.8226 197.105 50.8595C223.501 78.1057 232.863 118.273 221.439 154.478 \
    L203.869 147.047Z
    """
}

private extension Path {
    /// Reads the absolute M, L, H, C and Z commands, all that the mark uses.
    init(svgOutline data: String) {
        self.init()
        let scanner = Scanner(string: data)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        func point() -> CGPoint? {
            guard let x = scanner.scanDouble(), let y = scanner.scanDouble() else { return nil }
            return CGPoint(x: x, y: y)
        }
        while let command = scanner.scanCharacter() {
            switch command {
            case "M": if let p = point() { move(to: p) }
            case "L": while let p = point() { addLine(to: p) }
            case "H": if let x = scanner.scanDouble() { addLine(to: CGPoint(x: x, y: currentPoint?.y ?? 0)) }
            case "C": while let a = point(), let b = point(), let end = point() { addCurve(to: end, control1: a, control2: b) }
            case "Z": closeSubpath()
            default: assertionFailure("AetheraMark: unknown path command \(command)")
            }
        }
    }
}

/// The app-icon look (brand blue squircle + white globe) for onboarding and About.
struct AppIconBadge: View {
    var size: CGFloat = 88

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(Tokens.Brand.blue)
            .overlay(AetheraMark().fill(.white).padding(size * 0.16))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: size * 0.08, y: size * 0.04)
    }
}
