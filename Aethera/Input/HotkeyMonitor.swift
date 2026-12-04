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

/// Watches the fn (Globe) key system-wide for dictation (rules in DictationKeyLogic). Needs Accessibility permission
/// for the global monitors. Tip for the owner: System Settings → Keyboard → "Press 🌐 key to" = "Do Nothing",
/// otherwise macOS also opens the emoji picker / its own dictation on fn.
/// Idle cost: one flagsChanged monitor; the keyDown monitor (Esc / other keys) exists only while dictating.
@MainActor
final class HotkeyMonitor {
    /// Dictation stops on its own after this, so a forgotten double tap (or a missed fn release) never leaves the
    /// microphone open.
    static let handsFreeLimit: Duration = .seconds(600)

    private var logic = DictationKeyLogic()
    private var fnDown = false
    private var monitors: [Any] = []
    private var keyMonitors: [Any] = []
    private var tickTask: Task<Void, Never>?
    private var limitTask: Task<Void, Never>?
    private let handsFree: @MainActor () -> Bool
    private let onEvent: @MainActor (DictationKeyEvent) -> Void

    init(handsFree: @escaping @MainActor () -> Bool = { true },
         onEvent: @escaping @MainActor (DictationKeyEvent) -> Void) {
        self.handsFree = handsFree
        self.onEvent = onEvent
    }

    func start() {
        guard monitors.isEmpty else { return }  // never register twice
        func handler(_ source: String) -> (NSEvent) -> Void {
            { [weak self] event in
                let isFnDown = event.modifierFlags.contains(.function)
                let time = event.timestamp
                let code = event.keyCode
                MainActor.assumeIsolated {
                    Log.input.notice("flags \(source, privacy: .public) key=\(code) fn=\(isFnDown) t=\(time)")
                    self?.feed(isDown: isFnDown, at: time)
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
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        removeKeyMonitors()
        tickTask?.cancel()
        limitTask?.cancel()
    }

    private func feed(isDown: Bool, at time: TimeInterval) {
        guard isDown != fnDown else { return }  // other modifiers while fn is held: not an fn edge
        fnDown = isDown
        if isDown, !logic.isActive { logic.handsFree = handsFree() }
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
