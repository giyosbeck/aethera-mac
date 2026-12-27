import SwiftUI

/// Every talk with Aethera as text: sessions on the left, the chosen one on the right, and a box to type to Aethera.
struct ConversationsPage: View {
    @Bindable var store: ConversationStore

    var body: some View {
        HStack(spacing: Tokens.Space.l) {
            sessionList.frame(width: Tokens.AppSize.sessionList)
            talk.safeAreaInset(edge: .bottom, spacing: 0) {
                if store.canType {
                    GlassComposer(prompt: "Message Aethera — the answer comes as text", busy: store.pending != nil) { text in
                        Task { await store.type(text) }
                    }
                    .padding(.top, Tokens.Space.s)
                }
            }
        }
        .padding([.horizontal, .bottom], Tokens.Space.l)
    }

    @ViewBuilder private var talk: some View {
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
    }

    private var sessionList: some View {
        VStack(spacing: Tokens.Space.s) {
            GlassField.search("Search conversations", text: $store.query)
            ScrollView {
                LazyVStack(spacing: Tokens.Space.xxs) {
                    ForEach(store.visible) { s in
                        SessionRow(session: s, chosen: s.id == store.selection) { store.selection = s.id }
                    }
                }
            }
            .scrollIndicators(.never)
            .focusable()
            .onMoveCommand(perform: store.move)
        }
        .padding(Tokens.Space.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.onGlass, true)
        .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous))
    }
}

/// One talk in the list: what it was about, when, and how long.
private struct SessionRow: View {
    let session: ConversationStore.Session
    let chosen: Bool
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(session.title).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                    .lineLimit(2).multilineTextAlignment(.leading)
                HStack {
                    Text(session.start, format: .dateTime.day().month(.abbreviated).hour().minute())
                    Spacer()
                    Text("\(session.messages.count)")
                }
                .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            .padding(Tokens.Space.s + Tokens.Space.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(chosen ? Tokens.Glass.selected : hovering ? Tokens.Glass.inset : .clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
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
                    .padding(.vertical, Tokens.Space.l)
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
                RowButton(symbol: "trash", label: "Delete") { confirming = true }
            }
        }
        .padding(.bottom, Tokens.Space.s)
        .confirmationDialog("Delete this conversation?", isPresented: $confirming) {
            Button("Delete", role: .destructive) { onDelete?() }
        } message: {
            Text("Aethera forgets these \(s.messages.count) exchanges. This can't be undone; summaries made earlier may still mention them.")
        }
    }
}
