import AppKit
import SwiftUI

/// Telegram in the window: log in (QR or phone) until connected, then a simple client — chats, messages, send
/// (owner 2026-11-13: "a simple UI for Telegram there").
struct TelegramPage: View {
    @Bindable var telegram = TelegramService.shared

    var body: some View {
        if telegram.isReady {
            TelegramChatsView(telegram: telegram)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.l) {
                    PageHeader(title: "Telegram", subtitle: "Connect once with a QR code or your phone number — like the Telegram app.")
                    AppCard { TelegramSection(telegram: telegram) }
                }
                .padding(Tokens.Space.xl)
                .frame(maxWidth: Tokens.AppSize.pageMaxWidth, alignment: .leading)
            }
        }
    }
}

private struct TelegramChatsView: View {
    let telegram: TelegramService
    @State private var chats: [TelegramService.ChatItem] = []
    @State private var limit = 60
    @State private var kind: TelegramService.ChatKind = .all
    @State private var selection: Int64?
    @State private var topic: TelegramService.TopicItem?
    @State private var query = ""
    @State private var loggingOut = false
    @State private var crmStatus: String?
    @State private var crmResult: String?

    private var visible: [TelegramService.ChatItem] {
        chats.filter { c in
            (kind == .all || c.kind == kind) && (query.isEmpty || c.title.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: Tokens.Space.s) {
                    TextField("Search chats", text: $query).textFieldStyle(.roundedBorder)
                    Menu {
                        if CRMSync.builtIn != nil {
                            Button("Send AETHERA group history to the CRM") { syncCRM() }.disabled(crmStatus != nil)
                            Button("Transcribe the CRM's voice messages") { transcribeCRM() }.disabled(crmStatus != nil)
                        }
                        Button("Log out of Telegram…", role: .destructive) { loggingOut = true }
                    } label: { Image(systemName: "person.crop.circle") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
                .padding([.horizontal, .top], Tokens.Space.m)
                Picker("Chats", selection: $kind) {
                    Text("All").tag(TelegramService.ChatKind.all)
                    Text("Personal").tag(TelegramService.ChatKind.personal)
                    Text("Groups").tag(TelegramService.ChatKind.groups)
                }
                .pickerStyle(.segmented).labelsHidden()
                .padding(Tokens.Space.m)
                if let crmStatus {
                    Text(crmStatus).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                        .padding(.horizontal, Tokens.Space.m)
                }
                List(visible, selection: $selection) { c in
                    ChatRow(chat: c).tag(c.id)
                        .onAppear { if c.id == chats.last?.id { limit += 60 } }  // more as he scrolls down
                }
                .listStyle(.sidebar)
            }
            .frame(width: Tokens.AppSize.sessionList)
            Divider()
            if let id = selection, let chat = chats.first(where: { $0.id == id }) {
                if chat.isForum {
                    TopicList(telegram: telegram, chat: chat, selection: $topic).id(id)
                    Divider()
                    if let topic {
                        TelegramChatView(telegram: telegram, chat: chat, topic: topic).id("\(id)-\(topic.id)")
                    } else {
                        EmptyState(symbol: "number", title: "Choose a topic", detail: "This group keeps its messages in topics.")
                    }
                } else {
                    TelegramChatView(telegram: telegram, chat: chat).id(id)
                }
            } else {
                EmptyState(symbol: "paperplane", title: "Choose a chat",
                           detail: "Messages show here. Aethera can also read and send them when you ask by voice.")
            }
        }
        .onChange(of: selection) { topic = nil }
        .task(id: "\(limit)-\(telegram.listRevision)") {
            if chats.isEmpty { chats = telegram.chatsShown }  // the page opened before: at once, then refresh
            let fresh = await telegram.chats(limit: limit)
            if !Task.isCancelled { chats = fresh }
        }
        .alert("Aethera CRM", isPresented: Binding(get: { crmResult != nil }, set: { if !$0 { crmResult = nil } })) {
            Button("OK") { crmResult = nil }
        } message: {
            Text(crmResult ?? "")
        }
        .confirmationDialog("Log out of Telegram on this Mac?", isPresented: $loggingOut) {
            Button("Log out", role: .destructive) { telegram.logOut() }
        } message: {
            Text("Aethera can't read or send Telegram messages until you connect again.")
        }
    }
}

/// A forum group's topics (owner 2026-11-26: "topics in Telegram groups too").
private struct TopicList: View {
    let telegram: TelegramService
    let chat: TelegramService.ChatItem
    @Binding var selection: TelegramService.TopicItem?
    @State private var topics: [TelegramService.TopicItem] = []

    var body: some View {
        List(topics, selection: Binding(get: { selection?.id }, set: { id in selection = topics.first { $0.id == id } })) { t in
            HStack(alignment: .top, spacing: Tokens.Space.s) {
                VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                    Text(t.name).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
                    Text(t.preview).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                if t.unread > 0 { UnreadBadge(count: t.unread) }
            }
            .padding(.vertical, Tokens.Space.xs)
            .tag(t.id)
        }
        .listStyle(.sidebar)
        .frame(width: Tokens.AppSize.topicList)
        .task(id: telegram.chatRevision[chat.id] ?? 0) {
            if topics.isEmpty { topics = telegram.topicsShown[chat.id] ?? [] }
            let fresh = await telegram.topics(in: chat.id)
            if !Task.isCancelled { topics = fresh }
        }
    }
}

extension TelegramChatsView {
    /// The owner's click is the go-ahead: the group's history goes to his own CRM server, nowhere else.
    /// Downloads the group's voice messages here, the speech models turn them into text, only the text goes to the CRM.
    fileprivate func transcribeCRM() {
        crmStatus = "Voice messages…"
        Task {
            let outcome = await telegram.transcribeCRMVoice { crmStatus = $0 }
            crmStatus = nil
            crmResult = outcome.error.map { "\($0) Done so far: \(outcome.done)." }
                ?? "Done: \(outcome.done) voice messages in text, \(outcome.failed) could not be heard."
        }
    }

    fileprivate func syncCRM() {
        crmStatus = "Reading the group…"
        Task {
            let outcome = await telegram.syncCRMHistory { crmStatus = $0 }
            crmStatus = nil
            crmResult = outcome.error.map { "\($0) Sent so far: \(outcome.added) new." }
                ?? "Done: \(outcome.read) messages read, \(outcome.added) new in the CRM, \(outcome.skipped) were already there."
        }
    }
}

private struct ChatRow: View {
    let chat: TelegramService.ChatItem
    @State private var photo: NSImage?

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            ChatAvatar(title: chat.title, image: photo ?? chat.photoPreview.flatMap(NSImage.init(data:)))
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(chat.title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
                Text(chat.preview).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: Tokens.Space.xs) {
                Text(chat.date, format: .dateTime.hour().minute())
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                if chat.unread > 0 { UnreadBadge(count: chat.unread) }
            }
        }
        .padding(.vertical, Tokens.Space.xs)
        .task(id: chat.photo?.id) {
            guard let file = chat.photo, let path = await TelegramService.shared.localPath(file, priority: 1) else { return }
            photo = NSImage(contentsOfFile: path)
        }
    }
}

private struct UnreadBadge: View {
    let count: Int

    var body: some View {
        Text("\(count)").font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.userText)
            .padding(.horizontal, Tokens.Space.s).padding(.vertical, Tokens.Space.xs / 2)
            .background(Tokens.AppColor.userBubble, in: Capsule())
    }
}
