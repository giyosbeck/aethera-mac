import SwiftUI

/// Every talk with Aethera as text: sessions on the left, the chosen one on the right, and a box to type to Aethera.
struct ConversationsPage: View {
    @Bindable var store: ConversationStore

    var body: some View {
        HStack(spacing: 0) {
            sessionList.frame(width: Tokens.AppSize.sessionList)
            Divider()
            VStack(spacing: 0) {
                if let s = store.selected {
                    SessionTranscript(session: s, pending: store.pending, failed: store.failed) {
                        Task { await store.delete(s) }
                    }
                } else if store.pending != nil {
                    SessionTranscript(session: nil, pending: store.pending, failed: false, onDelete: nil)
                } else {
                    EmptyState(symbol: "bubble.left.and.bubble.right", title: "No conversations yet",
                               detail: "Press Talk to Aethera in the notch, or type below — every exchange shows up here.")
                }
                if store.canType { Composer(store: store) }
            }
        }
    }

    private var sessionList: some View {
        VStack(spacing: 0) {
            TextField("Search conversations", text: $store.query)
                .textFieldStyle(.roundedBorder)
                .padding(Tokens.Space.m)
            List(store.visible, selection: $store.selection) { s in
                VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                    Text(s.title).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(2)
                    HStack {
                        Text(s.start, format: .dateTime.day().month(.abbreviated).hour().minute())
                        Spacer()
                        Text("\(s.messages.count)")
                    }
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                }
                .padding(.vertical, Tokens.Space.xs)
                .tag(s.id)
            }
            .listStyle(.sidebar)
        }
    }
}

/// One session: the owner on the right, Aethera on the left, newest at the bottom.
private struct SessionTranscript: View {
    let session: ConversationStore.Session?
    let pending: String?
    let failed: Bool
    let onDelete: (() -> Void)?
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            if let session { header(session) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Tokens.Space.m) {
                        ForEach(session?.messages ?? []) { m in
                            if !m.user.isEmpty { MessageBubble(text: m.user, mine: true, time: m.date) }
                            if !m.reply.isEmpty { MessageBubble(text: m.reply, mine: false) }
                        }
                        if let pending {
                            MessageBubble(text: pending, mine: true)
                            MessageBubble(text: "…", mine: false)
                        }
                        if failed { MessageBubble(text: String(localized: "No answer — Aethera may still be loading. Try again."),
                                                    mine: false) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(Tokens.Space.l)
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: session?.messages.count) { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: pending) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func header(_ s: ConversationStore.Session) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(s.title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
                Text(s.start, format: .dateTime.weekday(.wide).day().month().hour().minute())
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            if onDelete != nil {
                Button(role: .destructive) { confirming = true } label: { Label("Delete", systemImage: "trash") }
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, Tokens.Space.l).padding(.vertical, Tokens.Space.m)
        .confirmationDialog("Delete this conversation?", isPresented: $confirming) {
            Button("Delete", role: .destructive) { onDelete?() }
        } message: {
            Text("Aethera forgets these \(s.messages.count) exchanges. This can't be undone; summaries made earlier may still mention them.")
        }
    }
}

/// Type to Aethera: the same assistant as by voice, answered in text.
private struct Composer: View {
    @Bindable var store: ConversationStore
    @State private var text = ""

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            TextField("Message Aethera — the answer comes as text", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(Tokens.Text.message).lineLimit(1...5)
                .onSubmit(send)
            Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(Tokens.Text.title) }
                .buttonStyle(.borderless)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || store.pending != nil)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(Tokens.Space.m)
        .background(Tokens.AppColor.card, in: RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous).strokeBorder(Tokens.AppColor.border))
        .padding(Tokens.Space.l)
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty, store.pending == nil else { return }
        text = ""
        Task { await store.type(t) }
    }
}
