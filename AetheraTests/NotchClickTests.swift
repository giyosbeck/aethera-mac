import AppKit
import SwiftUI
import Testing
@testable import Aethera

/// WHY: the character covers the whole panel. One view that takes the mouse there would leave every button dead.
@MainActor
@Suite("Notch clicks", .serialized)
struct NotchClickTests {
    private final class Heard { var said: [String] = [] }

    /// The real view with the live character in a panel; clicks go in as AppKit events, never through the real pointer.
    private func open(_ set: (NotchModel) -> Void) async throws -> (NotchModel, NSPanel, NSView, Heard) {
        let m = NotchModel(), heard = Heard()
        m.collapsedSize = CGSize(width: 185, height: 32)
        m.onTalk = { heard.said.append("talk") }
        m.onOpenApp = { heard.said.append("window") }
        m.onLook = { heard.said.append("look") }
        m.onLanguage = { heard.said.append("language") }
        m.onCopy = { _ in heard.said.append("copy") }
        set(m)
        let panel = NSPanel(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: Tokens.Size.panelMax),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: NotchView(model: m, home: NotchHome()))
        panel.contentView = host
        panel.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        return (m, panel, host, heard)
    }

    /// `x` from the notch's middle, `y` from the panel's top.
    private func click(_ panel: NSPanel, _ x: CGFloat, _ y: CGFloat) async throws {
        let at = CGPoint(x: Tokens.Size.panelMax.width / 2 + x, y: Tokens.Size.panelMax.height - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private var home: CGSize { Tokens.Size.home }
    /// The action row's middle.
    private var actions: CGFloat { home.height - Tokens.Space.islandBottom - Tokens.Size.button / 2 }

    @Test("Open, the buttons beside the character work and the character itself is one")
    func openNotch() async throws {
        let (m, panel, host, heard) = try await open { $0.home = true }
        defer { panel.orderOut(nil) }
        #expect(!(host.hitTest(CGPoint(x: Tokens.Size.panelMax.width / 2, y: 20)) is FaceCanvas))
        let left = Tokens.Size.stage - home.width / 2, right = home.width / 2 - Tokens.Space.islandSide
        try await click(panel, left + 50, actions)
        #expect(heard.said == ["talk"])
        try await click(panel, right - Tokens.Size.button / 2, actions)
        #expect(heard.said.last == "window")
        try await click(panel, right - Tokens.Size.button * 1.5 - Tokens.Space.s, actions)
        #expect(heard.said.last == "look")
        try await click(panel, m.facePlacement.x, home.height / 2)
        #expect(heard.said.last == "talk" && heard.said.count == 4)
        let ear = (home.width - 185) / 2 - Tokens.Space.islandSide - Tokens.Space.xs
        try await click(panel, right - ear + Tokens.Size.button * 1.5 + Tokens.Space.xs, m.collapsedSize.height / 2 + Tokens.Space.xs)
        #expect(m.tab == .shelf)
    }

    @Test("Over a card the Copy button works too")
    func copyCard() async throws {
        let (_, panel, _, heard) = try await open { m in
            m.state = .result("x")
            m.card = .copy("Send the contract to Lola by Friday and ask her to sign the second page as well.")
        }
        defer { panel.orderOut(nil) }
        // Copy sits at the card's lower right.
        try await click(panel, Tokens.Size.cardWidth / 2 - Tokens.Space.islandSide - 25, 121)
        #expect(heard.said == ["copy"])
    }
}
