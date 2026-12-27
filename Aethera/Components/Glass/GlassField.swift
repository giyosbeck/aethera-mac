import SwiftUI

/// Tier 1 — one line to type in: a glass capsule on the window, a light one on a pane.
struct GlassField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var symbol: String?
    /// A key or password: shown as dots.
    var secret = false

    init(_ prompt: LocalizedStringKey, text: Binding<String>, symbol: String? = nil, secret: Bool = false) {
        self.prompt = prompt
        _text = text
        self.symbol = symbol
        self.secret = secret
    }

    /// A search over the page's list.
    static func search(_ prompt: LocalizedStringKey, text: Binding<String>) -> GlassField {
        GlassField(prompt, text: text, symbol: "magnifyingglass")
    }

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            if let symbol { Image(systemName: symbol).foregroundStyle(Tokens.AppColor.textSecondary).accessibilityHidden(true) }
            Group {
                if secret { SecureField(prompt, text: $text) } else { TextField(prompt, text: $text) }
            }
            .textFieldStyle(.plain).labelsHidden()
            if symbol != nil, !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Tokens.AppColor.textSecondary)
                    .accessibilityLabel("Clear")
            }
        }
        .font(Tokens.Text.body)
        .padding(.horizontal, Tokens.Space.m)
        .frame(minHeight: Tokens.Glass.field)
        .glassSurface(.control, in: Capsule())
    }
}

/// Tier 1 — a longer text to write: grows with it, then scrolls.
struct GlassEditor: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var lines = 3...10

    init(_ prompt: LocalizedStringKey, text: Binding<String>, lines: ClosedRange<Int> = 3...10) {
        self.prompt = prompt
        _text = text
        self.lines = lines
    }

    var body: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .textFieldStyle(.plain).font(Tokens.Text.message).lineLimit(lines)
            .padding(Tokens.Space.m)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .glassSurface(.control, in: RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous))
    }
}

/// Tier 2 — write to Aethera: a glass bar with a send button, on the Studio's first page and under a conversation.
struct GlassComposer: View {
    let prompt: LocalizedStringKey
    var busy = false
    let send: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(alignment: .bottom, spacing: Tokens.Space.s) {
            TextField(prompt, text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(Tokens.Text.message).lineLimit(1...5)
                .onSubmit(submit)
                .padding(.vertical, Tokens.Space.xs + 1)
            Button(action: submit) {
                Image(systemName: "arrow.up").font(Tokens.Text.headline).foregroundStyle(.white)
                    .frame(width: Tokens.Size.button, height: Tokens.Size.button)
                    .background(Tokens.Glass.tint, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!ready).opacity(ready ? 1 : 0.4)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel("Send")
        }
        .padding(.leading, Tokens.Space.l).padding(.trailing, Tokens.Space.s).padding(.vertical, Tokens.Space.s)
        .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous))
    }

    private var ready: Bool { !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard ready else { return }
        let said = text
        text = ""
        send(said)
    }
}
