import SwiftUI

/// Aethera's own browser, full size: the same page the island shows (one web view), its own sign-ins (Google once),
/// and the agent's steps and Yes/No questions when it works here.
struct BrowserPage: View {
    @State private var address = ""
    @State private var signedIn = true  // assumed until checked, so the button doesn't flash
    @FocusState private var editing: Bool

    private var browser: AgentBrowser { AgentBrowser.shared }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if let card = browser.model?.card, card.kind == .confirm { confirmBar(card) }
            WebViewHost()
        }
        .onAppear { browser.enterAppWindow() }
        .task {
            // The address follows the page (it kept "youtube.com" on Gmail), and "Sign in to Google" shows only when
            // there is no Google session (owner 2026-11-13: "it asks me to sign in — wasn't I signed in?").
            while !Task.isCancelled {
                if !editing { address = browser.currentURL?.absoluteString ?? "" }
                signedIn = await browser.isSignedInToGoogle()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { browser.leaveAppWindow() }
    }

    private var toolbar: some View {
        HStack(spacing: Tokens.Space.s) {
            Button { browser.goBack() } label: { Image(systemName: "chevron.left") }
            Button { browser.webView?.goForward() } label: { Image(systemName: "chevron.right") }
            Button { browser.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }
            TextField("Address or search", text: $address)
                .textFieldStyle(.roundedBorder)
                .focused($editing)
                .onSubmit(go)
            if !signedIn { Button("Sign in to Google") { browser.open(AgentBrowser.googleSignIn) } }
            Button { browser.popOut() } label: { Image(systemName: "macwindow.on.rectangle") }
                .help("Open in its own window")
        }
        .buttonStyle(.borderless)
        .padding(Tokens.Space.m)
    }

    private func confirmBar(_ card: NotchCard) -> some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: card.symbol).foregroundStyle(Tokens.AppColor.highlight)
            Text(card.title).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(2)
            Spacer()
            Button("No") { browser.model?.onConfirm?(false) }
            Button("Yes") { browser.model?.onConfirm?(true) }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, Tokens.Space.m).padding(.bottom, Tokens.Space.s)
    }

    /// A web address goes there; anything else is a search.
    private func go() {
        let t = address.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let url = t.contains(".") && !t.contains(" ")
            ? URL(string: t.hasPrefix("http") ? t : "https://" + t)
            : SiteResolver.search(t)
        if let url { browser.open(url) }
    }
}
