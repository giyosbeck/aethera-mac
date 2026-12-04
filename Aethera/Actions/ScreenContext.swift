import AppKit
import ScreenCaptureKit
import Vision

/// "What's on my screen?", "summarise this page", "переведи это": the front window as text for the answer.
/// Text first — the selection, else the window's Accessibility text (fast, no extra permission). Only when an app
/// exposes no text (images, games, some Electron apps, scanned PDFs) a screenshot of that one window is read with
/// Apple's on-device text recognition; it needs Screen Recording permission, and only the recognised words go on.
/// Screen text is never stored — it lives for one answer.
@MainActor
enum ScreenContext {
    struct Snapshot: Sendable, Equatable {
        let app: String
        let window: String
        let text: String
        let source: String
    }

    /// ~500 tokens: room for the question and the reply in the speaking model's 2048-token window.
    static let budget = 1800
    /// Less Accessibility text than this means the app doesn't really expose its content — the Claude app gave 118
    /// characters and "summarize my screen" got "You're looking at Claude Code" (owner 2026-11-13 10:03). Then the
    /// pixels are read too, and the longer text wins.
    static let minimumText = 400

    enum Failure: Error, Equatable { case nothing, needsScreenRecording }

    static func read() async -> Result<Snapshot, Failure> {
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app in front"
        if let selected = UIControl.selectedText() {
            return .success(Snapshot(app: app, window: "", text: String(selected.prefix(budget)), source: "selected text"))
        }
        let ax = await UIControl.windowText(budget: budget)
        if ax.text.count >= minimumText {
            return .success(Snapshot(app: app, window: ax.window, text: ax.text, source: "window text"))
        }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()  // the macOS prompt; the owner allows it in System Settings
            return ax.text.isEmpty ? .failure(.needsScreenRecording)
                : .success(Snapshot(app: app, window: ax.window, text: ax.text, source: "window text"))
        }
        // At most 3 s: the screenshot path once waited 68 s on macOS (owner 2026-11-13 11:11) — then the window's own
        // text is used.
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let text = await Self.within(3, { await recognise(pid: pid) }), text.count > ax.text.count else {
            return ax.text.isEmpty ? .failure(.nothing)
                : .success(Snapshot(app: app, window: ax.window, text: ax.text, source: "window text"))
        }
        return .success(Snapshot(app: app, window: ax.window, text: String(text.prefix(budget)), source: "screenshot text"))
    }

    /// The result of `op`, or nil once `seconds` pass — without waiting for `op` to notice (a hung system call never
    /// does; a task group would wait for it).
    static func within<T: Sendable>(_ seconds: Double, _ op: @escaping @MainActor () async -> T?) async -> T? {
        await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
            let once = ResumeOnce(done)
            Task { @MainActor in once.resume(await op()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                once.resume(nil)
            }
        }
    }

    /// The front app's largest on-screen window → image → recognised lines (English and Russian).
    private static func recognise(pid: pid_t) async -> String? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let window = content.windows
                .filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
        else { return nil }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * 2)
        config.height = Int(window.frame.height * 2)
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config) else { return nil }
        return await Task.detached(priority: .userInitiated) { ocr(image) }.value
    }

    nonisolated static func ocr(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "ru-RU"]
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// The line the answer model gets.
    static func contextLine(_ s: Snapshot) -> String {
        let place = s.window.isEmpty ? s.app : "\(s.app), window “\(s.window)”"
        return "On the user's screen (\(place), \(s.source)) — answer from this, don't invent what isn't there: \(s.text)"
    }
}

/// Resumes a continuation exactly once (a result and a time limit race).
final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T?, Never>?
    init(_ c: CheckedContinuation<T?, Never>) { cont = c }
    func resume(_ value: T?) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}
