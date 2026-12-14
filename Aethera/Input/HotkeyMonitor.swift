import AppKit

/// What the fn key asks the dictation to do.
enum DictationKeyEvent: Equatable, Sendable {
    /// fn went down: start capturing audio at once so the first word is not clipped.
    case begin
    /// Two quick taps: keep listening after fn is released (hands-free).
    case lock
    /// Released after a hold, or fn pressed again while hands-free: transcribe and type.
    case commit
    /// Too short, Esc, or a shortcut such as fn+F: discard the audio.
    case cancel
}

/// Watches the dictation key system-wide (rules in DictationKeyLogic): fn (Globe), or the user's own key since
/// 2026-12-14 — a right-hand modifier alone (seen like fn, in flagsChanged) or a shortcut (a Carbon hot key, which
/// reports its press and release). Needs Accessibility permission for the global monitors. Tip for the owner:
/// System Settings → Keyboard → "Press 🌐 key to" = "Do Nothing", otherwise macOS also opens the emoji picker / its
/// own dictation on fn.
/// Idle cost: one flagsChanged monitor; the keyDown monitor (Esc / other keys) exists only while dictating.
@MainActor
final class HotkeyMonitor {
    /// Dictation stops on its own after this, so a forgotten double tap (or a missed fn release) never leaves the
    /// microphone open.
    static let handsFreeLimit: Duration = .seconds(600)

    private var logic = DictationKeyLogic()
    private var keyDown = false
    /// The user's own key while `DictationKeyMode.custom` has one; nil = fn.
    private var shortcut: DictationShortcut?
    private var shortcutHotKey: GlobalHotKey?
    private var monitors: [Any] = []
    private var keyMonitors: [Any] = []
    private var tickTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?
    private let key: @MainActor () -> (mode: DictationKeyMode, shortcut: DictationShortcut?)
    private let onEvent: @MainActor (DictationKeyEvent) -> Void

    init(key: @escaping @MainActor () -> (mode: DictationKeyMode, shortcut: DictationShortcut?) = { (.fnDoubleTap, nil) },
         onEvent: @escaping @MainActor (DictationKeyEvent) -> Void) {
        self.key = key
        self.onEvent = onEvent
    }

    func start() {
        guard monitors.isEmpty else { return }  // never register twice
        func handler(_ source: String) -> (NSEvent) -> Void {
            { [weak self] event in
                let isFnDown = event.modifierFlags.contains(.function)
                let flags = event.modifierFlags.rawValue
                let time = event.timestamp
                let code = event.keyCode
                MainActor.assumeIsolated {
                    Log.input.notice("flags \(source, privacy: .public) key=\(code) fn=\(isFnDown) t=\(time)")
                    guard let self else { return }
                    if let shortcut = self.shortcut {
                        // The user's own key: only its own modifier's edges (a shortcut key comes as a hot key).
                        if let down = shortcut.isDown(eventKeyCode: Int(code), flags: UInt(flags)) {
                            self.feed(isDown: down, at: time)
                        }
                    } else {
                        self.feed(isDown: isFnDown, at: time)
                    }
                }
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handler("global")) {
            monitors.append(global)
        }
        let localHandler = handler("local")
        if let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { localHandler($0); return $0 }) {
            monitors.append(local)
        }
        Log.input.notice("hotkey monitor started (\(self.monitors.count) monitors)")
        reload()
    }

    /// The dictation key changed in Settings: a dictation under way is dropped, and the new key takes over.
    func reload() {
        let k = key()
        let next = k.mode == .custom ? k.shortcut : nil
        guard next != shortcut else { return }
        if logic.isActive { apply(logic.escape()) }
        keyDown = false
        shortcutHotKey?.invalidate()
        shortcutHotKey = nil
        shortcut = next
        if let s = next, !s.modifierOnly {
            shortcutHotKey = GlobalHotKey(keyCode: s.keyCode, modifiers: s.modifiers, action: { [weak self] in
                self?.feed(isDown: true, at: ProcessInfo.processInfo.systemUptime)
            }, release: { [weak self] in
                self?.feed(isDown: false, at: ProcessInfo.processInfo.systemUptime)
            })
            // Another app holds that shortcut: fn keeps dictating rather than nothing.
            if shortcutHotKey == nil { shortcut = nil }
        }
        Log.input.notice("dictation key: \(next?.label ?? "fn", privacy: .public)")
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        removeKeyMonitors()
        shortcutHotKey?.invalidate()
        shortcutHotKey = nil
        tickTask?.cancel()
        limitTask?.cancel()
    }

    private func feed(isDown: Bool, at time: TimeInterval) {
        guard isDown != keyDown else { return }  // other modifiers while the key is held: not its edge
        keyDown = isDown
        if isDown, !logic.isActive { logic.handsFree = key().mode.handsFree }
        let action = isDown ? logic.keyDown(at: time) : logic.keyUp(at: time)
        apply(action)
        if !isDown, case .tapWait(let until) = logic.phase { scheduleTick(after: until - time) }
    }

    private func apply(_ action: DictationKeyLogic.Action) {
        switch action {
        case .none: break
        case .start:
            onEvent(.begin)
            scheduleLimit()  // a missed fn release must not leave the microphone open either
        case .lock:
            onEvent(.lock)
            scheduleLimit()
        case .finish: onEvent(.commit)
        case .cancel: onEvent(.cancel)
        case .restart:
            onEvent(.cancel)
            onEvent(.begin)
            scheduleLimit()
        }
        if logic.isActive { installKeyMonitors() } else { removeKeyMonitors(); limitTask?.cancel() }
    }

    /// The double-tap window: if no second tap comes, the short press is dropped.
    private func scheduleTick(after seconds: TimeInterval) {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(max(0, seconds) * 1000) + 20))
            guard !Task.isCancelled, let self else { return }
            self.apply(self.logic.tick(at: ProcessInfo.processInfo.systemUptime))
        }
    }

    private func scheduleLimit() {
        limitTask?.cancel()
        limitTask = Task { [weak self] in
            try? await Task.sleep(for: Self.handsFreeLimit)
            guard !Task.isCancelled, let self else { return }
            Log.input.notice("dictation limit reached — finishing")
            self.apply(self.logic.timeOut())
        }
    }

    /// Esc cancels; any other typing key cancels a hold (it was a shortcut). Only while dictating.
    private func installKeyMonitors() {
        guard keyMonitors.isEmpty else { return }
        let handle: (NSEvent) -> Void = { [weak self] event in
            // Aethera's own ⌘V (pieces typed while fn is held) is not the user's shortcut.
            if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == TextInserter.syntheticMark { return }
            let code = event.keyCode
            MainActor.assumeIsolated {
                guard let self else { return }
                if let s = self.shortcut, !s.modifierOnly, Int(code) == s.keyCode { return }  // the dictation key itself
                self.apply(code == 53 ? self.logic.escape() : self.logic.otherKey())
            }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handle) {
            keyMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { handle($0); return $0 }) {
            keyMonitors.append(local)
        }
    }

    private func removeKeyMonitors() {
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
    }
}
