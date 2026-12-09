@preconcurrency import TDLibKit
import Foundation

/// What the Claude bridge (TelegramBridge) answers: chats, forum topics, a chat's or topic's history, a file on this
/// Mac, voice to text, and sending. History is read WITHOUT read marks — Claude reading a topic is not the owner
/// reading it (the Telegram page marks what he has on screen; this does not).
extension TelegramBridge {
    struct Failure: Swift.Error, Sendable {
        let status: Int
        let message: String
    }

    // Requests: camelCase JSON from scripts/mcp/aethera-telegram.mjs.
    struct ChatsQuery: Decodable { var query: String?; var limit: Int? }
    struct TopicsQuery: Decodable { let chatId: Int64; var query: String? }
    struct HistoryQuery: Decodable { let chatId: Int64; var topicId: Int?; var since: Int?; var limit: Int? }
    struct DownloadQuery: Decodable { let fileId: Int }
    struct TranscribeQuery: Decodable { let chatId: Int64; let messageId: Int64; var language: String? }
    struct SendQuery: Decodable { let chatId: Int64; var topicId: Int?; let text: String; var replyTo: Int64? }
    struct SendFileQuery: Decodable {
        let chatId: Int64
        var topicId: Int?
        let path: String
        var caption: String?
        var replyTo: Int64?
        var asDocument: Bool?
    }

    // Answers. A history row has the shape of the HQ's tg.mjs messages.json, plus the media's TDLib file id.
    struct ChatRow: Encodable, Sendable { let id: Int64; let title: String; let kind: String; let forum: Bool }
    struct TopicRow: Encodable, Sendable { let id: Int; let name: String; let lastDate: String; let unread: Int }
    struct History: Encodable, Sendable {
        let chatId: Int64
        let topicId: Int?
        let chat: String
        let topic: String?
        let count: Int
        let messages: [Row]
    }
    struct Row: Encodable, Equatable, Sendable {
        let id: Int64
        let date: String
        let edited: String?
        let from: String
        let replyTo: Int64?
        let forwardedFrom: String?
        let type: String
        let text: String
        let media: MediaRow?
    }
    struct MediaRow: Encodable, Equatable, Sendable {
        let kind: String
        let fileId: Int
        let duration: Int?
        let size: Int64
        let name: String?
        /// File extension with the dot, letters and digits only (safe in a file name).
        let ext: String
    }
    struct Downloaded: Encodable, Sendable { let path: String; let size: Int64 }
    struct Heard: Encodable, Sendable { let text: String; let uzbek: Bool; let seconds: Double }
    struct Sent: Encodable, Sendable { let messageId: Int64 }
    struct Status: Encodable, Sendable { let ready: Bool; let account: String }

    /// One request, on the main actor (TelegramService lives there). Errors come back as {"error": "…"}.
    @MainActor static func handle(path: String, body: Data) async -> (Int, Data) {
        let telegram = TelegramService.shared
        let input = body.isEmpty ? Data("{}".utf8) : body
        do {
            guard await telegram.ensureConnected(timeout: 20) else {
                throw Failure(status: 503, message: "Telegram isn't connected in Aethera (Settings → Telegram)")
            }
            let decoder = JSONDecoder()
            let answer: any Encodable
            switch path {
            case "/status":
                guard case .ready(let name) = telegram.state else { throw Failure(status: 503, message: "not ready") }
                answer = Status(ready: true, account: name)
            case "/chats":
                let q = try decoder.decode(ChatsQuery.self, from: input)
                answer = try await telegram.bridgeChats(query: q.query ?? "", limit: min(max(q.limit ?? 300, 1), 1000))
            case "/topics":
                let q = try decoder.decode(TopicsQuery.self, from: input)
                answer = try await telegram.bridgeTopics(chat: q.chatId, query: q.query ?? "")
            case "/history":
                let q = try decoder.decode(HistoryQuery.self, from: input)
                answer = try await telegram.bridgeHistory(chat: q.chatId, topic: q.topicId, since: q.since ?? 0,
                                                          limit: min(max(q.limit ?? 5000, 1), 50_000))
            case "/download":
                answer = try await telegram.bridgeDownload(fileId: try decoder.decode(DownloadQuery.self, from: input).fileId)
            case "/transcribe":
                let q = try decoder.decode(TranscribeQuery.self, from: input)
                answer = try await telegram.bridgeTranscribe(chat: q.chatId, message: q.messageId, language: q.language ?? "auto")
            case "/send":
                let q = try decoder.decode(SendQuery.self, from: input)
                let text = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw Failure(status: 400, message: "empty text") }
                let content = InputMessageContent.inputMessageText(
                    InputMessageText(clearDraft: true, linkPreviewOptions: nil, text: FormattedText(entities: [], text: text)))
                answer = try await telegram.bridgeSend(content, chat: q.chatId, topic: q.topicId, replyTo: q.replyTo)
            case "/send_file":
                let q = try decoder.decode(SendFileQuery.self, from: input)
                let url = try sendableFile(q.path)
                let content = TelegramService.fileContent(url, caption: q.caption, asDocument: q.asDocument ?? false)
                answer = try await telegram.bridgeSend(content, chat: q.chatId, topic: q.topicId, replyTo: q.replyTo)
            default:
                throw Failure(status: 404, message: "no such route")
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return (200, try encoder.encode(answer))
        } catch let f as Failure {
            return (f.status, errorBody(f.message))
        } catch is DecodingError {
            return (400, errorBody("bad request body"))
        } catch let e as TDLibKit.Error {
            return (400, errorBody("Telegram: \(e.message)"))
        } catch {
            return (500, errorBody(error.localizedDescription))
        }
    }

    nonisolated static func errorBody(_ message: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()
    }

    nonisolated static func iso(_ unix: Int) -> String {
        ISO8601DateFormatter().string(from: Foundation.Date(timeIntervalSince1970: TimeInterval(unix)))
    }

    /// Only an existing regular file, by absolute path: no folders, nothing relative to the app's own directory.
    nonisolated static func sendableFile(_ path: String) throws -> URL {
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue
        else { throw Failure(status: 400, message: "no such file: \(path)") }
        return URL(fileURLWithPath: path)
    }

    /// Walks a history newest → oldest, page by page, until `since` (unix seconds) or `limit` messages are reached.
    /// TDLib often answers the first request with one cached message and repeats the boundary message on the next
    /// page, so a page with nothing new ends the walk.
    struct HistoryWalk: Sendable {
        let since: Int
        let limit: Int
        nonisolated static let maxPages = 500
        /// The next page starts here (0 = the newest message).
        private(set) var from: Int64 = 0
        private(set) var finished = false
        private(set) var kept = 0
        private var seen: Set<Int64> = []
        private var pages = 0

        init(since: Int, limit: Int) {
            self.since = since
            self.limit = limit
        }

        /// One page, newest first, as TDLib returns it; answers the ids to keep.
        mutating func take(_ page: [(id: Int64, date: Int)]) -> Set<Int64> {
            pages += 1
            let fresh = page.filter { !seen.contains($0.id) }
            seen.formUnion(fresh.map(\.id))
            guard !fresh.isEmpty else { finished = true; return [] }
            var keep: Set<Int64> = []
            for m in fresh where m.date >= since && kept < limit {
                keep.insert(m.id)
                kept += 1
            }
            if fresh.contains(where: { $0.date < since }) || kept >= limit || pages >= Self.maxPages { finished = true }
            from = page.map(\.id).min() ?? from
            return keep
        }
    }

    /// TDLib's name for a message kind ("messageText", "messageVoiceNote"…), as tg.mjs reports it.
    nonisolated static func typeName(_ content: MessageContent) -> String {
        Mirror(reflecting: content).children.first?.label ?? String(describing: content)
    }

    /// The file a message carries, for a dump: the largest photo, the video itself (not its thumbnail).
    nonisolated static func dumpMedia(of content: MessageContent) -> MediaRow? {
        func row(_ kind: String, _ file: File, _ duration: Int?, _ name: String?, _ mime: String?, _ fallback: String) -> MediaRow {
            MediaRow(kind: kind, fileId: file.id, duration: duration, size: file.size > 0 ? file.size : file.expectedSize,
                     name: name.flatMap { $0.isEmpty ? nil : $0 }, ext: ext(name: name, mime: mime, fallback: fallback))
        }
        switch content {
        case .messageVoiceNote(let v): return row("voice", v.voiceNote.voice, v.voiceNote.duration, nil, nil, ".ogg")
        case .messageVideoNote(let v): return row("video_note", v.videoNote.video, v.videoNote.duration, nil, nil, ".mp4")
        case .messageVideo(let v): return row("video", v.video.video, v.video.duration, v.video.fileName, v.video.mimeType, ".mp4")
        case .messageAudio(let a): return row("audio", a.audio.audio, a.audio.duration, a.audio.fileName, a.audio.mimeType, ".mp3")
        case .messageDocument(let d):
            return row("document", d.document.document, nil, d.document.fileName, d.document.mimeType, ".bin")
        case .messagePhoto(let p):
            guard let largest = p.photo.sizes.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return nil }
            return row("photo", largest.photo, nil, nil, nil, ".jpg")
        default:
            return nil
        }
    }

    /// The file's own extension, else one from its MIME type, else `fallback`; only short alphanumeric ones count.
    nonisolated static func ext(name: String?, mime: String?, fallback: String) -> String {
        func clean(_ s: String) -> String? {
            let lower = s.lowercased()
            return !lower.isEmpty && lower.count <= 5 && lower.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) ? "." + lower : nil
        }
        if let name, let e = clean((name as NSString).pathExtension) { return e }
        if let sub = mime?.split(separator: "/").last.map(String.init) {
            let mapped = ["mpeg": "mp3", "quicktime": "mov", "x-matroska": "mkv", "x-m4a": "m4a", "jpeg": "jpg"][sub] ?? sub
            if let e = clean(mapped) { return e }
        }
        return fallback
    }

    /// The voice, round video, audio or video in a message — what can be turned into text.
    nonisolated static func spokenFile(_ content: MessageContent) -> File? {
        switch content {
        case .messageVoiceNote(let v): v.voiceNote.voice
        case .messageVideoNote(let v): v.videoNote.video
        case .messageAudio(let a): a.audio.audio
        case .messageVideo(let v): v.video.video
        default: nil
        }
    }
}

extension TelegramService {
    func bridgeChats(query: String, limit: Int) async throws -> [TelegramBridge.ChatRow] {
        guard let client else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        _ = try? await client.loadChats(chatList: .chatListMain, limit: limit)  // "no more chats" is fine
        let ids = try await client.getChats(chatList: .chatListMain, limit: limit).chatIds
        let wanted = query.lowercased()
        var out: [TelegramBridge.ChatRow] = []
        for id in ids {
            guard let chat = try? await client.getChat(chatId: id),
                  wanted.isEmpty || chat.title.lowercased().contains(wanted) else { continue }
            out.append(.init(id: id, title: chat.title, kind: Self.kind(of: chat.type).rawValue, forum: await isForum(chat)))
        }
        return out
    }

    /// Every topic, page by page (a lead group has hundreds; the Telegram page shows the newest 100).
    func bridgeTopics(chat: Int64, query: String) async throws -> [TelegramBridge.TopicRow] {
        guard let client else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        var rows: [TelegramBridge.TopicRow] = []
        var seen: Set<Int> = []
        var offset = (date: 0, topic: 0, message: Int64(0))
        for _ in 0..<50 {
            let page = try await client.getForumTopics(chatId: chat, limit: 100, offsetDate: offset.date,
                                                       offsetForumTopicId: offset.topic, offsetMessageId: offset.message,
                                                       query: query)
            let fresh = page.topics.filter { !seen.contains($0.info.forumTopicId) }
            for t in fresh {
                seen.insert(t.info.forumTopicId)
                rows.append(.init(id: t.info.forumTopicId, name: t.info.name,
                                  lastDate: TelegramBridge.iso(t.lastMessage?.date ?? t.info.creationDate), unread: t.unreadCount))
            }
            if fresh.isEmpty || rows.count >= page.totalCount || page.nextOffsetForumTopicId == 0 { break }
            offset = (page.nextOffsetDate, page.nextOffsetForumTopicId, page.nextOffsetMessageId)
        }
        return rows
    }

    func bridgeHistory(chat: Int64, topic: Int?, since: Int, limit: Int) async throws -> TelegramBridge.History {
        guard let client else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        var walk = TelegramBridge.HistoryWalk(since: since, limit: limit)
        var kept: [Message] = []
        while !walk.finished {
            let page: Messages = if let topic {
                try await client.getForumTopicHistory(chatId: chat, forumTopicId: topic, fromMessageId: walk.from, limit: 100, offset: 0)
            } else {
                try await client.getChatHistory(chatId: chat, fromMessageId: walk.from, limit: 100, offset: 0, onlyLocal: false)
            }
            let messages = page.messages ?? []
            let keep = walk.take(messages.map { (id: $0.id, date: $0.date) })
            kept += messages.filter { keep.contains($0.id) }
        }
        var names: [Int64: String] = [:]
        var rows: [TelegramBridge.Row] = []
        for m in kept.sorted(by: { $0.id < $1.id }) {
            var replyTo: Int64?
            if case .messageReplyToMessage(let r)? = m.replyTo { replyTo = r.messageId }
            rows.append(.init(id: m.id, date: TelegramBridge.iso(m.date), edited: m.editDate > 0 ? TelegramBridge.iso(m.editDate) : nil,
                              from: await bridgeName(m.senderId, &names), replyTo: replyTo,
                              forwardedFrom: await forwardOrigin(m.forwardInfo, &names),
                              type: TelegramBridge.typeName(m.content), text: Self.caption(of: m.content),
                              media: TelegramBridge.dumpMedia(of: m.content)))
        }
        let title = (try? await client.getChat(chatId: chat))?.title ?? ""
        let topicName = if let topic { (try? await client.getForumTopic(chatId: chat, forumTopicId: topic))?.info.name } else { String?.none }
        return .init(chatId: chat, topicId: topic, chat: title, topic: topicName, count: rows.count, messages: rows)
    }

    /// "First Last (@handle)" for people, the title for chats; asked once per request.
    private func bridgeName(_ who: MessageSender, _ cache: inout [Int64: String]) async -> String {
        switch who {
        case .messageSenderUser(let u):
            if let known = cache[u.userId] { return known }
            let user = try? await client?.getUser(userId: u.userId)
            let name = [user?.firstName, user?.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            let handle = user?.usernames?.activeUsernames.first.map { " (@\($0))" } ?? ""
            let found = (name.isEmpty ? "user \(u.userId)" : name) + handle
            cache[u.userId] = found
            return found
        case .messageSenderChat(let c):
            if let known = cache[c.chatId] { return known }
            let found = (try? await client?.getChat(chatId: c.chatId))?.title ?? "chat \(c.chatId)"
            cache[c.chatId] = found
            return found
        }
    }

    private func forwardOrigin(_ info: MessageForwardInfo?, _ cache: inout [Int64: String]) async -> String? {
        guard let origin = info?.origin else { return nil }
        switch origin {
        case .messageOriginUser(let u): return await bridgeName(.messageSenderUser(.init(userId: u.senderUserId)), &cache)
        case .messageOriginHiddenUser(let h): return h.senderName
        case .messageOriginChat(let c): return await bridgeName(.messageSenderChat(.init(chatId: c.senderChatId)), &cache)
        case .messageOriginChannel(let c): return await bridgeName(.messageSenderChat(.init(chatId: c.chatId)), &cache)
        }
    }

    func bridgeDownload(fileId: Int) async throws -> TelegramBridge.Downloaded {
        guard let client else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        let file = try await client.downloadFile(fileId: fileId, limit: 0, offset: 0, priority: 16, synchronous: true)
        guard file.local.isDownloadingCompleted, !file.local.path.isEmpty else {
            throw TelegramBridge.Failure(status: 500, message: "Telegram didn't finish the download")
        }
        return .init(path: file.local.path, size: file.size)
    }

    func bridgeTranscribe(chat: Int64, message: Int64, language: String) async throws -> TelegramBridge.Heard {
        guard let client else { throw TelegramBridge.Failure(status: 503, message: "Telegram isn't connected") }
        guard let lang = TelegramSTT.Language(rawValue: language) else {
            throw TelegramBridge.Failure(status: 400, message: "language must be auto, uz, ru or en")
        }
        let m = try await client.getMessage(chatId: chat, messageId: message)
        guard let file = TelegramBridge.spokenFile(m.content) else {
            throw TelegramBridge.Failure(status: 400, message: "that message has no voice, round video, audio or video")
        }
        guard let heard = await TelegramSTT.shared.hear(FileRef(file), language: lang) else {
            throw TelegramBridge.Failure(status: 500, message: "couldn't download or hear the audio")
        }
        return .init(text: heard.text.trimmingCharacters(in: .whitespacesAndNewlines), uzbek: heard.uzbek, seconds: heard.seconds)
    }

    /// Sends and waits (up to a minute) for Telegram to confirm, so the answer carries the real message id.
    func bridgeSend(_ content: InputMessageContent, chat: Int64, topic: Int?, replyTo: Int64?) async throws -> TelegramBridge.Sent {
        let pending = try await post(content, chat: chat, topic: topic, replyTo: replyTo)
        guard pending.sendingState != nil else { return .init(messageId: pending.id) }
        switch await SendWatch.shared.wait(old: pending.id, timeout: .seconds(60)) {
        case .sent(let id): return .init(messageId: id)
        case .failed(let why): throw TelegramBridge.Failure(status: 400, message: "Telegram didn't send it: \(why)")
        case nil: throw TelegramBridge.Failure(status: 500, message: "no confirmation from Telegram within 60 s (it may still go)")
        }
    }
}

/// Telegram confirms a sent message later, under a new id (updateMessageSendSucceeded / Failed); TelegramService's
/// update handler passes those here. An outcome that arrives before anyone waits is kept briefly.
@MainActor
final class SendWatch {
    static let shared = SendWatch()

    enum Outcome: Equatable, Sendable {
        case sent(Int64)
        case failed(String)
    }

    private var waiters: [Int64: CheckedContinuation<Outcome?, Never>] = [:]
    private var early: [Int64: Outcome] = [:]
    private var earlyOrder: [Int64] = []

    /// The outcome an update carries, keyed by the message's temporary id.
    nonisolated static func outcome(of update: Update) -> (old: Int64, outcome: Outcome)? {
        switch update {
        case .updateMessageSendSucceeded(let u): (u.oldMessageId, .sent(u.message.id))
        case .updateMessageSendFailed(let u): (u.oldMessageId, .failed(u.error.message))
        default: nil
        }
    }

    func finish(old: Int64, _ outcome: Outcome) {
        if let waiter = waiters.removeValue(forKey: old) {
            waiter.resume(returning: outcome)
            return
        }
        early[old] = outcome
        earlyOrder.append(old)
        if earlyOrder.count > 50 { early[earlyOrder.removeFirst()] = nil }  // the page's own sends land here too
    }

    func wait(old: Int64, timeout: Duration) async -> Outcome? {
        if let known = early.removeValue(forKey: old) { return known }
        return await withCheckedContinuation { c in
            waiters[old] = c
            Task {
                try? await Task.sleep(for: timeout)
                waiters.removeValue(forKey: old)?.resume(returning: nil)
            }
        }
    }
}
