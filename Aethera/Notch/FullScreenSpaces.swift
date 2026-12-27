import Foundation

/// Which screens show a full-screen Space now (an app's own, or two apps side by side). macOS has no public word for it:
/// `currentSystemPresentationOptions` stays empty in a background app, and on a Mac with a notch the menu bar's window is
/// listed as on screen under a full-screen app too (seen on macOS 27.3, 2026-12-27). So the window server is asked, the way
/// window managers do. If a macOS update takes the call away, the answer is "none" and the window list decides alone.
enum FullScreenSpaces {
    private typealias Connection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let calls: (connection: Connection, copy: CopySpaces)? = {
        guard let server = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let connection = dlsym(server, "SLSMainConnectionID"),
              let copy = dlsym(server, "SLSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: Connection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    /// A Space made for a full-screen app; an ordinary desktop is 0.
    private static let fullScreenType = 4
    /// The one entry there is when "Displays have separate Spaces" is off: it stands for every screen.
    static let everyScreen = "Main"

    /// UUIDs of the screens, or `everyScreen`.
    static func now() -> Set<String> {
        guard let calls else { return [] }
        let list = calls.copy(calls.connection())?.takeRetainedValue() as? [[String: Any]]
        return screens(in: list ?? [])
    }

    static func screens(in list: [[String: Any]]) -> Set<String> {
        Set(list.compactMap { screen in
            let space = screen["Current Space"] as? [String: Any]
            return space?["type"] as? Int == fullScreenType ? screen["Display Identifier"] as? String : nil
        })
    }
}
