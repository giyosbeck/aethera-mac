import AppKit
import CoreGraphics

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// Stable UUID string for this display, or nil for virtual/odd screens.
    var displayUUID: String? {
        guard let id = displayID, let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

extension DisplayInfo {
    /// Snapshot of all connected displays. `NSScreen.screens[0]` is the one with the menu bar.
    @MainActor
    static func current() -> [DisplayInfo] {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.enumerated().compactMap { index, screen in
            guard let uuid = screen.displayUUID, let id = screen.displayID else { return nil }
            return DisplayInfo(
                id: uuid,
                name: screen.localizedName,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                hasNotch: screen.safeAreaInsets.top > 0,
                isPrimary: index == 0,
                containsPointer: screen.frame.contains(pointer)
            )
        }
    }

    @MainActor
    static func screen(for id: String) -> NSScreen? {
        NSScreen.screens.first { $0.displayUUID == id }
    }
}
