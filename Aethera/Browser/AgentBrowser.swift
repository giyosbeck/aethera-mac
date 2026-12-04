import AppKit
import WebKit

/// Aethera's own browser (owner 2026-11-13: "its own browser, not mine; it must work INSIDE the island, not in a separate
/// window; I'll sign in to my Gmail there"). One WebKit view shown inside the Dynamic Island (BrowserIslandView); "pop
/// out" moves it into a normal window that can go full screen. Cookies and logins are Aethera's own
/// (~/Library/WebKit/uz.aethera.mac), never Safari's or Chrome's. The agent reads and works pages through
/// JavaScript (AgentPage) — exact and fast, no screenshots.
@MainActor
final class AgentBrowser: NSObject, WKNavigationDelegate, NSWindowDelegate {
    static let shared = AgentBrowser()

    /// Safari's own user agent: Google refuses sign-in in "embedded browsers" it doesn't recognise.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
        + "Version/26.0 Safari/605.1.15"
    static let size = CGSize(width: 760, height: 520)
    /// The owner signs in himself (Aethera never types passwords); the session then lives in this browser only.
    nonisolated static let googleSignIn = URL(string: "https://accounts.google.com/ServiceLogin?continue=https://mail.google.com/mail/")!

    private(set) var webView: WKWebView?
    private var window: NSWindow?
    private var address: NSTextField?
    private var loading = false
    /// The island: `browserOpen` shows the page inside it.
    weak var model: NotchModel?

    /// The Browser page of the Aethera window holds the page (the island and pop-out stay closed meanwhile).
    private(set) var inAppWindow = false

    var isOpen: Bool {
        webView != nil && (inAppWindow || model?.browserOpen == true || window?.isVisible == true)
    }
    var currentURL: URL? { webView?.url }

    /// Opens `url` inside the island (or in the popped-out window if that is open).
    func open(_ url: URL) {
        let web = ensureWebView()
        loading = true
        web.load(URLRequest(url: url))
        address?.stringValue = url.absoluteString
        show()
    }

    /// Back into view: the popped-out window if it is up, else the island.
    func show() {
        if inAppWindow { MainWindowController.shared?.present(.browser); return }
        if let window, window.isVisible { window.makeKeyAndOrderFront(nil); return }
        guard let model else { popOut(); return }  // self-tests have no island: a page must be on screen to lay out
        model.browserOpen = true
    }

    /// Until the page stops loading (at most `timeout`), plus a moment for scripts to draw the page.
    func waitUntilLoaded(timeout: Double = 8) async {
        let end = Date.now.addingTimeInterval(timeout)
        while (loading || webView?.isLoading == true), Date.now < end {
            try? await Task.sleep(for: .milliseconds(150))
        }
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// Runs the agent's script in its own JavaScript world: the page's scripts can't see or replace its functions.
    func evaluate(_ js: String) async -> String? {
        guard let webView else { return nil }
        return try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? String
    }

    /// A blank page: each new job starts clean — jobs started on the last job's page and clicked on it (eval #7, #30).
    func blank() async {
        let web = ensureWebView()
        loading = true
        web.loadHTMLString("<html><body></body></html>", baseURL: nil)
        defer { address?.stringValue = "" }
        show()
        // The old page must be gone before the first look (eval run 3: notes still described the last job's page).
        await waitUntilLoaded(timeout: 3)
    }

    /// Self-tests only: a local page (nothing leaves the Mac) shown as if it came from `base`.
    func loadTestPage(_ html: String, base: URL) async {
        let web = ensureWebView()
        loading = true
        web.loadHTMLString(html, baseURL: base)
        show()
        await waitUntilLoaded(timeout: 3)
    }

    func goBack() { webView?.goBack() }

    /// The island's "full screen" button: the page moves into a normal window, which goes full screen.
    func toggleFullScreen() {
        if window?.isVisible != true { popOut() }
        window?.toggleFullScreen(nil)
    }

    /// A Google session in Aethera's own browser (its cookie store, not Safari's or Chrome's).
    func isSignedInToGoogle() async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        return cookies.contains { $0.name == "SID" && $0.domain.hasSuffix("google.com") }
    }

    /// The window's Browser page appeared: it takes the page from the island and the pop-out window.
    func enterAppWindow() {
        inAppWindow = true
        model?.browserOpen = false
        window?.orderOut(nil)
    }

    /// The page left (another section, or the window closed): the island shows it next time.
    func leaveAppWindow() {
        inAppWindow = false
    }

    /// Hides the browser (the page stays loaded for the next time).
    func close() {
        model?.browserOpen = false
        window?.orderOut(nil)
        // The island held the keyboard while the browser was open — give it back to the owner's app.
        NSWorkspace.shared.frontmostApplication?.activate()
    }

    // MARK: - Web view and the pop-out window

    func ensureWebView() -> WKWebView {
        if let webView { return webView }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // Aethera's own store: separate from Safari and Chrome
        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = Self.userAgent
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = true
        webView = web
        return web
    }

    /// Moves the page out of the island into a resizable window (and back into the island when it closes).
    func popOut() {
        let web = ensureWebView()
        model?.browserOpen = false
        if let window {
            if web.superview == nil || web.window !== window { window.contentView = container(web) }
            place(window)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w = NSWindow(contentRect: CGRect(origin: .zero, size: Self.size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = String(localized: "Aethera Browser")
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        w.delegate = self
        w.contentView = container(web)
        place(w)
        window = w
        w.makeKeyAndOrderFront(nil)
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            webView?.removeFromSuperview()  // closing the window closes the browser; "open your browser" brings it back
        }
    }

    /// Just under the notch, centred on the screen with the pointer — where the owner is looking.
    private func place(_ w: NSWindow) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let f = screen?.visibleFrame else { return }
        w.setFrame(CGRect(x: f.midX - Self.size.width / 2, y: f.maxY - Self.size.height - 8,
                          width: Self.size.width, height: Self.size.height), display: true)
    }

    /// Toolbar (back, address, full screen) above the page.
    private func container(_ web: WKWebView) -> NSView {
        let back = NSButton(image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: String(localized: "Back"))!,
                            target: self, action: #selector(backPressed))
        let full = NSButton(image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right",
                                           accessibilityDescription: String(localized: "Full screen"))!,
                            target: self, action: #selector(fullPressed))
        for b in [back, full] { b.bezelStyle = .accessoryBarAction; b.isBordered = false }
        let field = NSTextField(string: "")
        field.placeholderString = String(localized: "Address or search")
        field.target = self
        field.action = #selector(addressEntered(_:))
        field.bezelStyle = .roundedBezel
        address = field
        let bar = NSStackView(views: [back, field, full])
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 76, bottom: 4, right: 8)  // room for the traffic lights
        let stack = NSStackView(views: [bar, web])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .width
        return stack
    }

    @objc private func backPressed() { goBack() }
    @objc private func fullPressed() { toggleFullScreen() }
    @objc private func addressEntered(_ sender: NSTextField) {
        let s = sender.stringValue.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        let url = s.contains(".") && !s.contains(" ")
            ? URL(string: s.hasPrefix("http") ? s : "https://" + s) : SiteResolver.search(s)
        if let url { open(url) }
    }

    // MARK: - WKNavigationDelegate

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            loading = false
            address?.stringValue = webView.url?.absoluteString ?? ""
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { loading = false }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        MainActor.assumeIsolated { loading = false }
    }

    /// Links that want a new window open in this one (the agent has one page).
    nonisolated func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                             decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        MainActor.assumeIsolated {
            if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
            decisionHandler(.allow)
        }
    }
}
