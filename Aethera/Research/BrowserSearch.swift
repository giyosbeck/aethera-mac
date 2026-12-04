import Foundation
import WebKit

/// Research searches in Aethera's own browser (owner 2026-11-14: "the app has a browser — let research use it"):
/// a real WebKit page with the browser's cookies (his Google sign-in), Google first, DuckDuckGo if Google gives
/// nothing. A hidden page of its own, so the browser he looks at is never navigated away. Bot checks are never
/// solved by code: a CAPTCHA page opens in the notch browser for HIM to answer (`onCaptcha`), and the search goes on
/// once it's gone — or is skipped after 3 minutes.
@MainActor
enum BrowserSearch {
    /// Shows the bot-check page to the owner and tells him (set by the app; nil in self-tests = skip at once).
    static var onCaptcha: ((URL) async -> Void)?

    private static var web: WKWebView?

    private static func page() -> WKWebView {
        if let web { return web }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // the browser's own store: his Google session, nobody else's
        let w = WKWebView(frame: CGRect(origin: .zero, size: CGSize(width: 1024, height: 900)), configuration: config)
        w.customUserAgent = AgentBrowser.userAgent
        web = w
        return w
    }

    static func search(_ query: String, count: Int) async -> WebSearch.Results {
        var q = URLComponents(string: "https://www.google.com/search")
        q?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "num", value: "10")]
        if let url = q?.url {
            let r = await run(url, parse: googleScript)
            if !r.hits.isEmpty || r.limited { return WebSearch.Results(hits: Array(r.hits.prefix(count)), limited: r.limited) }
        }
        var d = URLComponents(string: "https://html.duckduckgo.com/html/")
        d?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = d?.url else { return WebSearch.Results(hits: []) }
        let r = await run(url, parse: nil)
        return WebSearch.Results(hits: Array(r.hits.prefix(count)), limited: r.limited)
    }

    /// Loads `url`, hands a bot check to the owner, reads the results (Google: script; DuckDuckGo: its HTML parser).
    private static func run(_ url: URL, parse script: String?) async -> WebSearch.Results {
        let w = page()
        w.load(URLRequest(url: url, timeoutInterval: 15))
        await waitLoaded(w)
        if await isBotCheck(w) {
            guard let onCaptcha, let shown = w.url else { return WebSearch.Results(hits: [], limited: true) }
            Log.assistant.notice("research: search asks for a human check — shown to the owner")
            await onCaptcha(shown)
            let end = Date.now.addingTimeInterval(180)
            while Date.now < end {
                try? await Task.sleep(for: .seconds(3))
                w.load(URLRequest(url: url, timeoutInterval: 15))
                await waitLoaded(w)
                if await !isBotCheck(w) { break }
            }
            if await isBotCheck(w) { return WebSearch.Results(hits: [], limited: true) }
        }
        if let script {
            let json = (try? await w.evaluateJavaScript(script, in: nil, contentWorld: .defaultClient) as? String) ?? "[]"
            return WebSearch.Results(hits: parseGoogle(Data(json.utf8)))
        }
        let html = (try? await w.evaluateJavaScript("document.documentElement.outerHTML", in: nil,
                                                    contentWorld: .defaultClient) as? String) ?? ""
        return WebSearch.Results(hits: WebSearch.parseDuckDuckGo(html))
    }

    private static func waitLoaded(_ w: WKWebView, timeout: Double = 15) async {
        let end = Date.now.addingTimeInterval(timeout)
        try? await Task.sleep(for: .milliseconds(300))
        while w.isLoading, Date.now < end { try? await Task.sleep(for: .milliseconds(150)) }
        try? await Task.sleep(for: .milliseconds(400))  // results drawn by the page's scripts
    }

    private static func isBotCheck(_ w: WKWebView) async -> Bool {
        if w.url?.path.contains("/sorry") == true { return true }
        let found = try? await w.evaluateJavaScript(
            "String(!!document.querySelector('#captcha-form, .g-recaptcha, iframe[src*=\"recaptcha\"], .anomaly-modal__modal'))",
            in: nil, contentWorld: .defaultClient) as? String
        return found == "true"
    }

    // MARK: - Google results (pure parser, tested)

    /// Each result title (h3) inside its link, with the snippet next to it; Google's own links left out.
    static let googleScript = """
    (() => {
      const out = [];
      document.querySelectorAll('#search a h3, #rso a h3').forEach(h => {
        const a = h.closest('a');
        if (!a || !a.href.startsWith('http') || a.href.includes('google.com/')) return;
        const box = a.closest('[data-hveid], .g, .MjjYud');
        const sn = box ? (box.querySelector('.VwiC3b, [data-sncf], [style*="-webkit-line-clamp"]') || {}).textContent || '' : '';
        out.push({ title: h.textContent || '', url: a.href, snippet: sn });
      });
      return JSON.stringify(out.slice(0, 12));
    })()
    """

    nonisolated static func parseGoogle(_ data: Data) -> [WebSearch.Hit] {
        struct Item: Decodable { let title: String; let url: String; let snippet: String }
        guard let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        var seen = Set<String>()
        return items.compactMap { i in
            guard let url = URL(string: i.url), url.scheme?.hasPrefix("http") == true,
                  seen.insert(url.absoluteString).inserted else { return nil }
            return WebSearch.Hit(title: PageText.plain(i.title), url: url, snippet: PageText.plain(i.snippet))
        }
    }
}
