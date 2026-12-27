import SwiftUI
import WebKit

/// Tier 3 — one look for a created video. Under the pointer it plays.
struct FilmStyleCard: View {
    let style: FilmStyle
    let chosen: Bool
    let action: () -> Void
    @State private var still: CGImage?

    var body: some View {
        PictureCard(title: Text(verbatim: style.name), detail: Text(verbatim: style.about), chosen: chosen, action: action) { pointed in
            ZStack {
                if let still { Color.clear.overlay { Image(decorative: still, scale: 1).resizable().scaledToFill() }.clipped() }
                if pointed { FilmMotion(style: style).allowsHitTesting(false) }
            }
        }
        .task(id: style.id) { still = await FilmPictures.shared.still(style) }
    }
}

/// The style's sample, moving: a web view that lives only while the pointer is on the card.
struct FilmMotion: NSViewRepresentable {
    let style: FilmStyle

    final class Screen: NSView, WKNavigationDelegate {
        private var web: WKWebView?
        private var start: Task<Void, Never>?

        /// The pointer may only be passing over.
        func play(_ style: FilmStyle) {
            start = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let self else { return }
                let settings = WKWebViewConfiguration()
                settings.websiteDataStore = .nonPersistent()
                let web = WKWebView(frame: .zero, configuration: settings)
                web.navigationDelegate = self
                web.alphaValue = 0
                self.web = web
                self.addSubview(web)
                self.needsLayout = true
                web.loadHTMLString(FilmSample.page(style, FilmSample.language).html, baseURL: nil)
            }
        }

        func stop() {
            start?.cancel()
            web?.navigationDelegate = nil
            web?.stopLoading()
            web?.removeFromSuperview()
            web = nil
        }

        /// The wheel scrolls the page under the pointer, not the card.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            let scale = max(bounds.width / FilmSample.size.width, bounds.height / FilmSample.size.height)
            let size = CGSize(width: FilmSample.size.width * scale, height: FilmSample.size.height * scale)
            web?.pageZoom = scale
            web?.frame = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            web.evaluateJavaScript("play()") { _, _ in web.animator().alphaValue = 1 }
        }
    }

    func makeNSView(context: Context) -> Screen {
        let screen = Screen()
        screen.clipsToBounds = true
        screen.play(style)
        return screen
    }

    func updateNSView(_ screen: Screen, context: Context) {}
    static func dismantleNSView(_ screen: Screen, coordinator: ()) { screen.stop() }
}
