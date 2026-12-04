import AppKit
import SwiftUI
import WebKit

/// Aethera's browser inside the Dynamic Island: the page, a slim bar (back, where it is, what the agent is doing, full
/// screen, close) and the agent's Yes/No when a step needs it. Clicks and typing work — the owner signs in to Gmail
/// right here.
struct BrowserIslandView: View {
    let model: NotchModel

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            Spacer(minLength: model.collapsedSize.height - Tokens.Space.s)
            bar
            WebViewHost()
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous))
            if let card = model.card, card.kind == .confirm {
                HStack(spacing: Tokens.Space.s) {
                    Image(systemName: card.symbol).foregroundStyle(Tokens.Color.accent)
                    Text(card.title).font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary).lineLimit(2)
                    Spacer()
                    NotchButton(title: String(localized: "No")) { model.onConfirm?(false) }
                    NotchButton(title: String(localized: "Yes"), role: .primary) { model.onConfirm?(true) }
                }
            }
        }
        .padding(.horizontal, Tokens.Space.l + Tokens.Space.s)
        .padding(.bottom, Tokens.Space.l)
    }

    private var bar: some View {
        HStack(spacing: Tokens.Space.s) {
            NotchButton(symbol: "chevron.left") { AgentBrowser.shared.goBack() }
            VStack(alignment: .leading, spacing: 0) {
                Text(AgentBrowser.shared.currentURL?.host ?? String(localized: "Aethera Browser"))
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                if let card = model.card, card.kind != .confirm, card.symbol == "globe" {
                    Text(card.title).font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1)
                }
            }
            Spacer()
            NotchButton(symbol: "arrow.up.left.and.arrow.down.right") { AgentBrowser.shared.toggleFullScreen() }
            NotchButton(symbol: "xmark") { AgentBrowser.shared.close() }
        }
    }
}

/// Hosts the one shared WKWebView; whichever host appears last takes it (island or pop-out window).
struct WebViewHost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if AgentBrowser.shared.webView?.superview !== container { attach(to: container) }
    }

    @MainActor private func attach(to container: NSView) {
        let web = AgentBrowser.shared.ensureWebView()
        web.removeFromSuperview()
        web.frame = container.bounds
        web.autoresizingMask = [.width, .height]
        container.addSubview(web)
    }
}
