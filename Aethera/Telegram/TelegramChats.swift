@preconcurrency import TDLibKit
import Foundation

/// The Telegram page of the Aethera window: chats, forum topics, messages with media, sending text and files
/// (owner 2026-11-13: "a simple UI for Telegram there"; 2026-11-26: every chat, media, group topics).
/// Shown to the owner only — message text never goes to the model (Telegram's API terms).
extension TelegramService {
    enum ChatKind: String, CaseIterable, Sendable {
        case all, personal, groups, channels
    }

    struct ChatItem: Identifiable, Equatable, Sendable {
        let id: Int64
        let title: String
        let preview: String
        let date: Foundation.Date
        let unread: Int
        let kind: ChatKind
        /// A supergroup with topics: the page lists the topics before any messages.
        let isForum: Bool
        let photo: FileRef?
        let photoPreview: Data?
    }

    struct TopicItem: Identifiable, Equatable, Sendable {
        let id: Int
        let name: String
        let preview: String
        let date: Foundation.Date
        let unread: Int
    }

    struct ChatMessage: Identifiable, Equatable, Sendable {
        let id: Int64
        let text: String
        let outgoing: Bool
        let date: Foundation.Date
        let media: Media?
        /// Who wrote it, in groups (nil in private chats and for the owner's own messages).
        let sender: Sender?
        /// The message it answers, as Telegram quotes it above the text.
        var reply: Reply? = nil
        /// Photos and files sent together share one id (0 = alone): one bubble, like Telegram.
        var albumId: Int64 = 0
        /// The owner's message was read by the other side (two ticks).
        var read = false
        /// Not read by the owner before this page opened: the "Unread messages" line goes above the first one.
        var unread = false
    }

    struct Reply: Equatable, Sendable {
        let sender: String
        let text: String
    }

    /// Private and secret chats are personal; supergroups that are channels are channels; the rest are groups.
    nonisolated static func kind(of type: ChatType) -> ChatKind {
        switch type {
        case .chatTypePrivate, .chatTypeSecret: .personal
        case .chatTypeBasicGroup: .groups
        case .chatTypeSupergroup(let s): s.isChannel ? .channels : .groups
        }
    }

    /// The newest chats of the main list, newest first. `limit` grows as the owner scrolls down.
    func chats(limit: Int = 60) async -> [ChatItem] {
        guard let client, isReady else { return [] }
        _ = try? await client.loadChats(chatList: .chatListMain, limit: limit)  // "no more chats" is fine
        guard let ids = try? await client.getChats(chatList: .chatListMain, limit: limit).chatIds else { return [] }
        var out: [ChatItem] = []
        for id in ids {
            // No channels (owner 2026-11-26: "we don't need channels — everything else").
            guard let chat = try? await client.getChat(chatId: id), Self.kind(of: chat.type) != .channels else { continue }
            out.append(ChatItem(id: id, title: chat.title.isEmpty ? "Chat" : chat.title,
                                preview: chat.lastMessage.map { Self.text(of: $0.content) } ?? "",
                                date: Foundation.Date(timeIntervalSince1970: TimeInterval(chat.lastMessage?.date ?? 0)),
                                unread: chat.unreadCount, kind: Self.kind(of: chat.type),
                                isForum: await isForum(chat), photo: chat.photo.map { FileRef($0.small) },
                                photoPreview: chat.photo?.minithumbnail?.data))
        }
        chatsShown = out
        return out
    }

    func isForum(_ chat: Chat) async -> Bool {
        guard case .chatTypeSupergroup(let s) = chat.type, !s.isChannel else { return false }
        if let known = forumCache[s.supergroupId] { return known }
        let forum = (try? await client?.getSupergroup(supergroupId: s.supergroupId))?.isForum ?? false
        forumCache[s.supergroupId] = forum
        return forum
    }

    /// A forum's topics, the newest activity first.
    func topics(in chat: Int64, limit: Int = 100) async -> [TopicItem] {
        guard let client, isReady,
              let found = try? await client.getForumTopics(chatId: chat, limit: limit, offsetDate: 0, offsetForumTopicId: 0,
                                                           offsetMessageId: 0, query: "") else { return [] }
        let topics = found.topics.map { t in
            TopicItem(id: t.info.forumTopicId, name: t.info.name, preview: t.lastMessage.map { Self.text(of: $0.content) } ?? "",
                      date: Foundation.Date(timeIntervalSince1970: TimeInterval(t.lastMessage?.date ?? t.info.creationDate)),
                      unread: t.unreadCount)
        }
        topicsShown[chat] = topics
        return topics
    }

    /// A chat's (or a topic's) newest `limit` messages, oldest first; marked read (the owner has them on screen).
    /// `localOnly`: only what TDLib already has on this Mac — instant, for the first paint of a chat.
    func messages(in chat: Int64, topic: Int? = nil, limit: Int = 50, localOnly: Bool = false) async -> [ChatMessage] {
        guard let client, isReady else { return [] }
        var found: [Message] = []
        // TDLib often answers the first history request with one cached message — ask again.
        for _ in 0..<(localOnly ? 1 : limit / 30 + 3) where found.count < limit {
            let from = found.last?.id ?? 0
            let page: Messages? = if let topic {
                try? await client.getForumTopicHistory(chatId: chat, forumTopicId: topic, fromMessageId: from,
                                                       limit: min(100, limit - found.count), offset: 0)
            } else {
                try? await client.getChatHistory(chatId: chat, fromMessageId: from, limit: min(100, limit - found.count),
                                                 offset: 0, onlyLocal: localOnly)
            }
            guard let more = page?.messages, !more.isEmpty else { break }
            let fresh = more.filter { m in !found.contains { $0.id == m.id } }
            if fresh.isEmpty { break }
            found += fresh
        }
        let info = try? await client.getChat(chatId: chat)  // read marks before this page marks them read
        _ = try? await client.viewMessages(chatId: chat, forceRead: true, messageIds: found.map(\.id),
                                           source: .messageSourceChatHistory)
        let group = info.map { Self.kind(of: $0.type) == .groups } ?? false
        var out: [ChatMessage] = []
        for m in found.reversed() {
            var item = ChatMessage(id: m.id, text: Self.caption(of: m.content), outgoing: m.isOutgoing,
                                   date: Foundation.Date(timeIntervalSince1970: TimeInterval(m.date)), media: Self.media(of: m.content),
                                   sender: group && !m.isOutgoing ? await sender(m.senderId) : nil)
            item.reply = await reply(to: m)
            item.albumId = m.mediaAlbumId.rawValue
            item.read = m.isOutgoing && m.id <= (info?.lastReadOutboxMessageId ?? 0)
            item.unread = !m.isOutgoing && m.id > (info?.lastReadInboxMessageId ?? .max)
            out.append(item)
        }
        if !localOnly { messagesShown[Self.shownKey(chat: chat, topic: topic)] = out }
        return out
    }

    /// Typed and sent by the owner himself in the window — his click is the confirmation.
    func send(_ text: String, chat: Int64, topic: Int? = nil) async -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return await send(.inputMessageText(InputMessageText(clearDraft: true, linkPreviewOptions: nil,
                                                             text: FormattedText(entities: [], text: t))), chat: chat, topic: topic)
    }

    /// A file the owner picked or dropped: pictures go as photos, everything else as a document.
    func sendFile(_ url: URL, chat: Int64, topic: Int? = nil) async -> Bool {
        await send(Self.fileContent(url, caption: nil, asDocument: false), chat: chat, topic: topic)
    }

    /// A picture as a photo (unless `asDocument`), anything else as a document; an empty caption is none.
    nonisolated static func fileContent(_ url: URL, caption: String?, asDocument: Bool) -> InputMessageContent {
        let file = InputFile.inputFileLocal(InputFileLocal(path: url.path))
        let text = caption.flatMap { $0.isEmpty ? nil : FormattedText(entities: [], text: $0) }
        return !asDocument && isPicture(url)
            ? .inputMessagePhoto(InputMessagePhoto(caption: text, hasSpoiler: false,
                                                   photo: InputPhoto(addedStickerFileIds: [], height: 0, photo: file,
                                                                     thumbnail: nil, video: nil, width: 0),
                                                   selfDestructType: nil, showCaptionAboveMedia: false))
            : .inputMessageDocument(InputMessageDocument(caption: text,
                                                         document: InputDocument(disableContentTypeDetection: false,
                                                                                 document: file, thumbnail: nil)))
    }

    nonisolated static func isPicture(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "heic", "webp"].contains(url.pathExtension.lowercased())
    }

    private func send(_ content: InputMessageContent, chat: Int64, topic: Int?) async -> Bool {
        (try? await post(content, chat: chat, topic: topic)) != nil
    }

    /// Sends `content` (in a forum topic, as a reply). The message comes back pending: its id is temporary until
    /// Telegram confirms it (SendWatch).
    func post(_ content: InputMessageContent, chat: Int64, topic: Int?, replyTo: Int64? = nil) async throws -> Message {
        guard let client, isReady else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        // MessageTopic is not marked Sendable (indirect enum); it is built here and only read by TDLib.
        nonisolated(unsafe) let where_ = topic.map { MessageTopic.messageTopicForum(MessageTopicForum(forumTopicId: $0)) }
        nonisolated(unsafe) let reply = replyTo.map {
            InputMessageReplyTo.inputMessageReplyToMessage(
                InputMessageReplyToMessage(checklistTaskId: 0, messageId: $0, pollOptionId: "", quote: nil))
        }
        return try await client.sendMessage(chatId: chat, inputMessageContent: content, options: nil,
                                            replyMarkup: nil, replyTo: reply, topicId: where_)
    }

    nonisolated static func text(of content: MessageContent) -> String {
        switch content {
        case .messageText(let t): t.text.text
        case .messagePhoto(let p): p.caption.text.isEmpty ? "Photo" : "Photo · \(p.caption.text)"
        case .messageVideo(let v): v.caption.text.isEmpty ? "Video" : "Video · \(v.caption.text)"
        case .messageVoiceNote: "Voice message"
        case .messageVideoNote: "Video message"
        case .messageAudio: "Audio"
        case .messageDocument(let d): "File · \(d.document.fileName)"
        case .messageSticker(let s): "Sticker \(s.sticker.emoji)"
        case .messageAnimation: "GIF"
        default: "Message"
        }
    }
}
