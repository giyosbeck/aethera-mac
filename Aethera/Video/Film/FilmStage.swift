import AppKit
import WebKit

/// A web view nobody sees, showing one scene at any moment asked for. macOS draws the letters, lines and blurs; no
/// Chromium, no server, no network.
@MainActor
final class FilmStage: NSObject, WKNavigationDelegate {
    enum Failure: Error, Equatable { case stuck, page(String) }

    /// `check()`'s word for an empty picture.
    static let empty = "nothing is drawn"

    let size: CGSize
    private var web: WKWebView?
    private var window: NSWindow?
    private var loading: Once<Void>?
    /// A page that doesn't answer (a drawing with an endless loop) is given up, not waited for.
    private let patience: Double

    init(size: CGSize, patience: Double = 12) {
        (self.size, self.patience) = (size, patience)
        super.init()
    }

    func load(_ page: FilmPage) async throws {
        close()
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.isExcludedFromWindowsMenu = true
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let scale = window.backingScaleFactor
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.suppressesIncrementalRendering = true
        settings.preferences.javaScriptCanOpenWindowsAutomatically = false
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale), configuration: settings)
        web.pageZoom = 1 / scale
        web.navigationDelegate = self
        window.setContentSize(web.frame.size)
        window.contentView = web
        // Not hidden: macOS doesn't draw hidden windows. Off every screen and as good as clear.
        window.alphaValue = 0.01
        window.orderBack(nil)
        (self.web, self.window) = (web, window)
        try await waiting { once in
            loading = once
            web.loadHTMLString(page.html, baseURL: nil)
        }
        loading = nil
        if let first = try await problems().first { throw Failure.page(first) }
    }

    /// Shows the moment `t`; how much moves then: 0 nothing, 1 only what is behind the words, 2 the words.
    @discardableResult
    func seek(_ t: Double) async throws -> Int {
        (try await run("return seek(t)", ["t": t]) as? NSNumber)?.intValue ?? 2
    }

    /// What is wrong with the picture as it stands, in words the AI can act on.
    func check() async throws -> [String] { try await problems() + (run("return check()") as? [String] ?? []) }

    private func problems() async throws -> [String] { try await run("return window.problems") as? [String] ?? [] }

    func picture() async throws -> CGImage {
        guard let web else { throw Failure.stuck }
        let settings = WKSnapshotConfiguration()
        settings.afterScreenUpdates = true
        let image: NSImage = try await waiting { once in
            web.takeSnapshot(with: settings) { image, error in
                once.end(image.map(Result.success) ?? .failure(Failure.page(error?.localizedDescription ?? "no picture")))
            }
        }
        guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Failure.page("no picture") }
        return picture
    }

    func close() {
        web?.navigationDelegate = nil
        web?.stopLoading()
        window?.contentView = nil
        window?.orderOut(nil)
        window?.close()
        (web, window) = (nil, nil)
    }

    private func run(_ script: String, _ values: [String: Any] = [:]) async throws -> Any? {
        guard let web else { throw Failure.stuck }
        let box: Box = try await waiting { once in
            web.callAsyncJavaScript(script, arguments: values, in: nil, in: .page) { result in
                once.end(result.map { Box(value: $0) }.mapError { error in
                    Failure.page((error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription)
                })
            }
        }
        return box.value
    }

    private struct Box: @unchecked Sendable { let value: Any? }

    // MARK: Waiting, but not for ever

    @MainActor
    private final class Once<Value: Sendable> {
        private var going: CheckedContinuation<Value, Error>?
        init(_ going: CheckedContinuation<Value, Error>) { self.going = going }

        func end(_ result: Result<Value, Error>) {
            going?.resume(with: result)
            going = nil
        }
    }

    private func waiting<Value: Sendable>(_ start: (Once<Value>) -> Void) async throws -> Value {
        var clock: Task<Void, Never>?
        defer { clock?.cancel() }
        return try await withCheckedThrowingContinuation { going in
            let once = Once(going)
            clock = Task { [patience] in
                // The Mac's sleep doesn't count: the page slept as well.
                try? await Task.sleep(for: .seconds(patience), clock: .suspending)
                if !Task.isCancelled { once.end(.failure(Failure.stuck)) }
            }
            start(once)
        }
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loading?.end(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loading?.end(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loading?.end(.failure(error)) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { loading?.end(.failure(Failure.stuck)) }

    /// The page itself and nothing else: a drawing can't go anywhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.navigationType == .other && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }
}
