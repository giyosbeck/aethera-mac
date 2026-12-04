import SwiftUI
import UniformTypeIdentifiers

/// One chat (or one topic of a forum group): its messages with media, older ones on request, live updates from
/// TDLib, and a composer that sends text, picked files and dropped files (owner 2026-11-26).
struct TelegramChatView: View {
    let telegram: TelegramService
    let chat: TelegramService.ChatItem
    var topic: TelegramService.TopicItem?
    @State private var messages: [TelegramService.ChatMessage] = []
    @State private var limit = 50
    @State private var text = ""
    @State private var sending = false
    @State private var failed = false
    @State private var picking = false
    @State private var dropping = false

    private var reloadKey: String { "\(limit)-\(telegram.chatRevision[chat.id] ?? 0)" }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Tokens.Space.xs) {
                        if messages.count >= limit {
                            Button("Load earlier messages") { limit += 50 }.buttonStyle(.borderless)
                        }
                        let bubbles = TelegramService.bubbles(messages)
                        let firstUnread = bubbles.first { $0.main.unread }?.id
                        ForEach(bubbles) { b in
                            if b.id == firstUnread { UnreadLine() }
                            TelegramMessageRow(chat: chat.id, bubble: b, group: chat.kind == .groups)
                                .padding(.top, b.firstOfRun ? Tokens.Space.s : 0)
                        }
                        if failed {
                            MessageBubble(text: String(localized: "Not sent — check the connection and try again."), mine: false)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(Tokens.Space.l)
                }
                .onChange(of: messages.last?.id) { proxy.scrollTo("end", anchor: .bottom) }
            }
            composer
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous)
                    .strokeBorder(Tokens.AppColor.highlight, lineWidth: Tokens.Space.xxs)
                    .padding(Tokens.Space.s)
            }
        }
        .task(id: reloadKey) {
            if messages.isEmpty, let shown = telegram.messagesShown[TelegramService.shownKey(chat: chat.id, topic: topic?.id)] {
                messages = shown  // opened before: show it at once, then refresh
            } else if messages.isEmpty, topic == nil {
                messages = await telegram.messages(in: chat.id, limit: limit, localOnly: true)  // what this Mac has
            }
            let fresh = await telegram.messages(in: chat.id, topic: topic?.id, limit: limit)
            if !Task.isCancelled { messages = fresh }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { sendFiles(urls) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
            let chatId = chat.id
            let topicId = topic?.id
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in _ = await TelegramService.shared.sendFile(url, chat: chatId, topic: topicId) }
                }
            }
            return true
        }
    }

    private var header: some View {
        HStack(spacing: Tokens.Space.s) {
            Text(chat.title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
            if let topic {
                Text("· \(topic.name)").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, Tokens.Space.l).padding(.vertical, Tokens.Space.m)
    }

    private var composer: some View {
        HStack(spacing: Tokens.Space.s) {
            Button { picking = true } label: { Image(systemName: "paperclip") }
                .buttonStyle(.borderless)
                .help("Send a photo or a file")
            TextField("Message \(chat.title)", text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(Tokens.Text.message).lineLimit(1...5)
                .onSubmit(send)
            Button(action: send) { Image(systemName: "paperplane.fill") }
                .buttonStyle(.borderless)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || sending)
        }
        .padding(Tokens.Space.m)
        .background(Tokens.AppColor.card, in: RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous).strokeBorder(Tokens.AppColor.border))
        .padding(Tokens.Space.l)
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespaces).isEmpty, !sending else { return }
        sending = true
        Task {
            let ok = await telegram.send(t, chat: chat.id, topic: topic?.id)
            failed = !ok
            if ok { text = "" }
            sending = false
        }
    }

    /// Files the owner picked himself: his choice is the go-ahead.
    private func sendFiles(_ urls: [URL]) {
        Task {
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                let ok = await telegram.sendFile(url, chat: chat.id, topic: topic?.id)
                if scoped { url.stopAccessingSecurityScopedResource() }
                if !ok { failed = true }
            }
        }
    }
}

/// "Unread messages" above the first message the owner had not read, as Telegram shows it.
private struct UnreadLine: View {
    var body: some View {
        Text("Unread messages").font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Tokens.Space.xs)
            .background(Tokens.AppColor.assistantBubble)
            .padding(.vertical, Tokens.Space.s)
    }
}
