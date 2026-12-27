import AppKit
import SwiftUI

/// Borderless, non-activating panel sitting over the notch. It never takes focus, so the text cursor stays in the
/// user's app (needed for pasting dictation). Mouse events pass through, except while the pointer is over the
/// visible notch and it has something to click (home view, a copy card) — the rest of the big transparent
/// panel never blocks the menu bar or browser tabs under it.
/// Which display it lives on comes from `ScreenPlacement` + the owner's saved choice, and is re-evaluated whenever
/// displays are connected, disconnected or rearranged.
@MainActor
final class NotchPanelController {
    private let panel: NSPanel
    private let model: NotchModel
    private let store: PlacementStore
    private let onNeedsChoice: @MainActor () -> Void
    private(set) var currentDisplayID: String?
    private let home = NotchHome()
    private let nowPlaying: NowPlaying
    private let power: PowerWatcher
    private var context: NotchContextWatcher?
    private var geometry: NotchGeometry?
    private var monitors: [Any] = []
    private var hoverTask: Task<Void, Never>?
    private var dragCount = NSPasteboard(name: .drag).changeCount
    private var swipe: CGFloat = 0

    init(model: NotchModel, store: PlacementStore, onNeedsChoice: @escaping @MainActor () -> Void) {
        self.model = model
        self.store = store
        self.onNeedsChoice = onNeedsChoice
        nowPlaying = NowPlaying(model: model)
        power = PowerWatcher(model: model)
        panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Tokens.Size.panelMax),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Every notch token is white-on-dark: keep the island's glass dark in a light system appearance too.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        // Above the menu bar so the shape can cover the notch area.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.contentView = FirstClickHostingView(rootView: NotchView(model: model, home: home))
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    func show() {
        reposition()
        // "The screen I'm working on" follows app switches too — before, only the fn key moved it, so a voice wake
        // after plugging in a monitor stayed on the MacBook (owner 2026-11-13).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareForInteraction() }
        }
        model.onAway = { [weak self] in self?.setAway($0) }
        trackPointer()
        model.onSeek = { [weak nowPlaying] in nowPlaying?.seek(to: $0) }
        nowPlaying.start()
        power.start()
        // Smart notch: the app in front, full screen, screen off, energy — read on system events only.
        let watcher = NotchContextWatcher(model: model) { [weak self] in
            self?.currentDisplayID.flatMap(DisplayInfo.screen(for:))
        }
        context = watcher
        watcher.start()
        if !model.isAway { panel.orderFrontRegardless() }
    }

    /// Off the screen while an app fills it, and back the moment that ends or Aethera is called.
    private func setAway(_ away: Bool) {
        hoverTask?.cancel()
        if away { panel.ignoresMouseEvents = true } else { panel.orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { step in
            step.duration = away ? Tokens.Motion.away : 0  // through the animator both ways: it stops a fade half done
            panel.animator().alphaValue = away ? 0 : 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.model.isAway else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    /// Pointer moves (anywhere — global monitor; over the panel — local monitor). Event-driven: nothing runs while
    /// the mouse is still.
    private func trackPointer() {
        guard monitors.isEmpty else { return }
        let moved: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: moved) {
            monitors.append(g)
        }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { moved($0); return $0 }) {
            monitors.append(l)
        }
        // A file being dragged anywhere: the drag pasteboard changes when a drag starts (Finder, browsers, Desktop).
        if let d = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp], handler: { [weak self] e in
            MainActor.assumeIsolated { self?.dragEvent(e) }
        }) { monitors.append(d) }
        // Two-finger swipe down on the notch opens it, up closes it.
        let scrolled: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.scrolled(e) } }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel], handler: scrolled) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: { scrolled($0); return $0 }) {
            monitors.append(l)
        }
    }

    private func dragEvent(_ e: NSEvent) {
        if e.type == .leftMouseUp {
            context?.lookSoon()
            guard model.dragging else { return }
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))  // the drop lands first
                self?.model.dragging = false
            }
            return
        }
        let pb = NSPasteboard(name: .drag)
        if pb.changeCount != dragCount {
            dragCount = pb.changeCount
            model.dragging = pb.types?.contains(.fileURL) == true
        }
        if model.dragging { pointerMoved() }
    }

    private func scrolled(_ e: NSEvent) {
        guard e.hasPreciseScrollingDeltas, !model.isAway, let geometry,
              NotchGeometry.hovers(NSEvent.mouseLocation, shape: geometry.topCentredRect(size: model.visibleSize).offsetBy(dx: model.shapeOffsetX, dy: 0))
        else { swipe = 0; return }
        if e.phase == .began { swipe = 0 }
        // Fingers moving down: positive with natural scrolling (the macOS default), negative without.
        swipe += e.isDirectionInvertedFromDevice ? e.scrollingDeltaY : -e.scrollingDeltaY
        if swipe > 18, model.state == .idle, !model.home {
            swipe = 0
            openHome()
        } else if swipe < -18, model.home {
            swipe = 0
            model.home = false
            panel.ignoresMouseEvents = true
        }
    }

    /// Opens the home view with a light trackpad tick (only on Force Touch trackpads).
    private func openHome(tab: NotchModel.Tab? = nil) {
        if let tab { model.tab = tab }
        guard !model.home else { return }
        model.home = true
        model.onHomeOpened?()
        panel.ignoresMouseEvents = false
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func pointerMoved() {
        context?.lookSoon()
        guard !model.isAway, let geometry else { return }
        let p = NSEvent.mouseLocation
        model.onPointer?(p)
        let shape = geometry.topCentredRect(size: model.visibleSize).offsetBy(dx: model.shapeOffsetX, dy: 0)
        // Carrying a file: the notch reaches further down so it is easy to hit, and opens on the shelf.
        let inside = model.dragging
            ? shape.insetBy(dx: -40, dy: -60).contains(p) || NotchGeometry.hovers(p, shape: shape)
            : NotchGeometry.hovers(p, shape: shape)
        // Every mouse move anywhere lands here: touch the window only when the answer changes.
        let ignores = !(inside && (model.isInteractive || model.dragging))
        if panel.ignoresMouseEvents != ignores { panel.ignoresMouseEvents = ignores }
        hoverTask?.cancel()
        if inside, model.dragging, model.state == .idle {
            openHome(tab: .shelf)
        } else if inside, model.state == .idle, !model.home {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Tokens.Motion.hoverOpen)
                guard let self, !Task.isCancelled, self.model.state == .idle else { return }
                self.openHome()
            }
        } else if !inside, model.home, !model.dragging {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Tokens.Motion.hoverClose)
                guard let self, !Task.isCancelled else { return }
                self.model.home = false
                self.panel.ignoresMouseEvents = true
            }
        }
    }

    /// Called at key-down: in "screen I'm working on" mode the UI jumps to the display under the pointer.
    /// Resolving only here (not by tracking the mouse) keeps idle cost at zero.
    func prepareForInteraction() {
        if store.mode == .active { reposition() }
    }

    func reposition() {
        let displays = DisplayInfo.current()
        let decision = ScreenPlacement.resolve(displays: displays, mode: store.mode,
                                               askedConfigurations: store.askedConfigurations)
        if decision.shouldAsk { onNeedsChoice() }
        guard let id = decision.displayID, let screen = DisplayInfo.screen(for: id) else { return }
        let movedScreen = currentDisplayID != id
        currentDisplayID = id
        let geo = NotchGeometry.detect(on: screen)
        geometry = geo
        // This runs on every app switch ("the screen I'm working on"): change — and redraw — only what moved.
        let collapsed = geo.collapsedSize(virtual: Tokens.Size.virtualNotch)
        if model.hasNotch != geo.hasNotch { model.hasNotch = geo.hasNotch }
        if model.collapsedSize != collapsed { model.collapsedSize = collapsed }
        let frame = geo.topCentredRect(size: Tokens.Size.panelMax)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if movedScreen { context?.refresh() }  // full screen and sleep are read for the notch's own screen
    }
}

/// Buttons in the notch work on the first click: the panel never becomes key (that would steal the text cursor).
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
