import SwiftUI

/// The island's surface: native Liquid Glass on macOS 26+ (owner 2026-11-29: "native liquid glass kerak"), the old
/// solid black below that. A light dark scrim sits on the glass so the white notch text stays readable over a bright
/// page (glass alone turns mid-grey there — measured with a panel set up like `NotchPanelController`'s).
/// The hardware camera cutout stays physically black inside the glass; that is the accepted trade-off.
struct NotchBackground<S: Shape>: View {
    let shape: S

    var body: some View {
        if #available(macOS 26.0, *), !NotchSurface.solid {
            shape.fill(Tokens.Color.glassScrim)
                .glassEffect(.regular, in: shape)
        } else {
            shape.fill(Tokens.Color.notch)
        }
    }
}

/// `--selftest-notch` snapshots set `solid`: `ImageRenderer` has no live backdrop, so the glass draws nothing there
/// and the island would vanish from the layout check.
enum NotchSurface {
    nonisolated(unsafe) static var solid = false
}
