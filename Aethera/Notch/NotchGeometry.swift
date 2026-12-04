import AppKit

/// Where the notch is on a screen, and where the panel goes for a given visible size.
/// Pure value type so the maths is unit-tested without a real screen.
struct NotchGeometry: Equatable, Sendable {
    /// Full screen frame in global (bottom-left origin) coordinates.
    let screenFrame: CGRect
    /// Hardware notch size; `.zero` when the screen has no notch.
    let notchSize: CGSize

    var hasNotch: Bool { notchSize.width > 0 && notchSize.height > 0 }

    /// Size the panel shows when collapsed: the real notch, or a small virtual pill on notch-less screens.
    func collapsedSize(virtual: CGSize) -> CGSize { hasNotch ? notchSize : virtual }

    /// A rect of `size` centred horizontally and glued to the top edge of the screen.
    func topCentredRect(size: CGSize) -> CGRect {
        CGRect(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    /// The pointer is on the visible notch: inside its shape (a few points of slack), or pushed against the top edge
    /// right above it — the usual way to "hit" the notch.
    static func hovers(_ p: CGPoint, shape: CGRect) -> Bool {
        if shape.insetBy(dx: -4, dy: -4).contains(p) { return true }
        return p.y >= shape.maxY - 2 && p.x >= shape.minX - 4 && p.x <= shape.maxX + 4
    }

    /// Reads the notch from a real screen. The notch width is what remains between the two auxiliary top areas.
    @MainActor
    static func detect(on screen: NSScreen) -> NotchGeometry {
        let top = screen.safeAreaInsets.top
        guard top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea
        else {
            return NotchGeometry(screenFrame: screen.frame, notchSize: .zero)
        }
        let width = screen.frame.width - left.width - right.width
        return NotchGeometry(screenFrame: screen.frame, notchSize: CGSize(width: max(0, width), height: top))
    }

}
