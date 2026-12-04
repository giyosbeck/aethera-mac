import Foundation
@preconcurrency import TDLibKit

/// Aethera CRM (owner 2026-11-18: "guruhda bot anchadan beri bor — eski xabarlar bilan ham ishlay olsin"): the CRM's
/// bot sees only messages sent after it joined, so the AETHERA group's older history is read here, with the owner's
/// own Telegram, and sent to his own CRM server (crm.aethera.uz). Only on his click; nothing is sent to a model here.
enum CRMSync {
    struct Config: Sendable {
        let url: URL
        let token: String
        let groupId: Int64
    }

    /// Built in from `credentials` by scripts/build.sh (CRM_URL, CRM_MAC_TOKEN, CRM_GROUP_ID); nil in builds without them.
    nonisolated static var builtIn: Config? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let url = (info["AetheraCRMURL"] as? String).flatMap(URL.init(string:)),
              let token = info["AetheraCRMToken"] as? String, !token.isEmpty,
              let group = (info["AetheraCRMGroupID"] as? String).flatMap(Int64.init) else { return nil }
        return Config(url: url, token: token, groupId: group)
    }

    /// One group message as the CRM's /v1/group/backfill takes it (the Bot API's numbering and names).
    struct Payload: Encodable, Equatable, Sendable {
        let chatId: Int64
        let messageId: Int64
        let threadId: Int64?
        let isTopicMessage: Bool
        let fromId: Int64
        let isBot: Bool
        let text: String
        let entities: [Entity]
        let replyToMessageId: Int64?
        let voice: Voice?
        let sentAt: String

        private enum CodingKeys: String, CodingKey {
            case chatId, messageId, threadId, isTopicMessage, fromId, isBot, text, entities, replyToMessageId, voice, sentAt
        }

        /// The server requires threadId, replyToMessageId and voice as keys, null when absent (the synthesized
        /// encoder would leave them out).
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(chatId, forKey: .chatId)
            try c.encode(messageId, forKey: .messageId)
            try c.encode(threadId, forKey: .threadId)
            try c.encode(isTopicMessage, forKey: .isTopicMessage)
            try c.encode(fromId, forKey: .fromId)
            try c.encode(isBot, forKey: .isBot)
            try c.encode(text, forKey: .text)
            try c.encode(entities, forKey: .entities)
            try c.encode(replyToMessageId, forKey: .replyToMessageId)
            try c.encode(voice, forKey: .voice)
            try c.encode(sentAt, forKey: .sentAt)
        }
    }

    struct Entity: Encodable, Equatable, Sendable {
        struct User: Encodable, Equatable, Sendable { let id: Int64 }
        let type: String
        let offset: Int
        let length: Int
        let user: User?
    }

    struct Voice: Encodable, Equatable, Sendable {
        let fileUniqueId: String
        let durationS: Int?
        let fileSize: Int64?
    }

    /// What a message says: its text or caption, and its voice/audio/video note by reference.
    struct Parts: Equatable, Sendable {
        let text: String
        let entities: [TextEntity]
        let voice: Voice?
    }

    /// TDLib numbers a supergroup's messages as the server's id shifted left by 20 bits; the Bot API — and the CRM —
    /// use the server's id. Forum topic ids are already server ids.
    nonisolated static func serverId(_ tdMessageId: Int64) -> Int64 { tdMessageId >> 20 }

    /// Only @mentions matter to the CRM (who a task is for); other formatting is dropped.
    nonisolated static func entities(_ list: [TextEntity]) -> [Entity] {
        list.compactMap { e in
            switch e.type {
            case .textEntityTypeMention: Entity(type: "mention", offset: e.offset, length: e.length, user: nil)
            case .textEntityTypeMentionName(let m):
                Entity(type: "text_mention", offset: e.offset, length: e.length, user: .init(id: m.userId))
            default: nil
            }
        }
    }

    nonisolated static func parts(of content: MessageContent) -> Parts? {
        func voice(_ file: File, _ duration: Int) -> Voice {
            Voice(fileUniqueId: file.remote.uniqueId, durationS: duration, fileSize: file.size > 0 ? file.size : nil)
        }
        switch content {
        case .messageText(let t): return Parts(text: t.text.text, entities: t.text.entities, voice: nil)
        case .messageVoiceNote(let v):
            return Parts(text: v.caption.text, entities: v.caption.entities, voice: voice(v.voiceNote.voice, v.voiceNote.duration))
        case .messageAudio(let a):
            return Parts(text: a.caption.text, entities: a.caption.entities, voice: voice(a.audio.audio, a.audio.duration))
        case .messageVideoNote(let v):
            return Parts(text: "", entities: [], voice: voice(v.videoNote.video, v.videoNote.duration))
        case .messagePhoto(let p): return Parts(text: p.caption.text, entities: p.caption.entities, voice: nil)
        case .messageVideo(let v): return Parts(text: v.caption.text, entities: v.caption.entities, voice: nil)
        case .messageDocument(let d): return Parts(text: d.caption.text, entities: d.caption.entities, voice: nil)
        default: return nil  // service messages (topic created, joins), stickers, polls: nothing for the CRM
        }
    }

    nonisolated static func payload(chatId: Int64, tdMessageId: Int64, forumTopicId: Int?, replyToTdMessageId: Int64?,
                                    fromId: Int64, isBot: Bool, parts: Parts, date: Int) -> Payload {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return Payload(chatId: chatId, messageId: serverId(tdMessageId), threadId: forumTopicId.map(Int64.init),
                       isTopicMessage: forumTopicId != nil, fromId: fromId, isBot: isBot, text: parts.text,
                       entities: entities(parts.entities), replyToMessageId: replyToTdMessageId.map(serverId),
                       voice: parts.voice, sentAt: iso.string(from: Date(timeIntervalSince1970: TimeInterval(date))))
    }

    struct Outcome: Equatable, Sendable {
        var read = 0
        var added = 0
        var skipped = 0
        var error: String?
    }
}

extension CRMSync {
    nonisolated static let remoteTrigger = Notification.Name("uz.aethera.mac.crm-sync")

    /// The owner works from his phone over Remote Control (2026-11-18: "aethera macda ham manual qila olmayman — sen
    /// qilib ketaverasan"), so the same sync can be started by a distributed notification from this Mac's own user
    /// session. The outcome (counts and error only, never message text) goes to crm-sync.log.
    @MainActor static func listenForRemoteTrigger() {
        DistributedNotificationCenter.default().addObserver(forName: CRMVoice.remoteTrigger, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let telegram = TelegramService.shared
                _ = await telegram.ensureConnected()
                let outcome = await telegram.transcribeCRMVoice { _ in }
                appendLog("voice done=\(outcome.done) failed=\(outcome.failed) error=\(outcome.error ?? "-")")
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: remoteTrigger, object: nil, queue: .main) { _ in
            Task { @MainActor in
                let telegram = TelegramService.shared
                _ = await telegram.ensureConnected()
                let outcome = await telegram.syncCRMHistory { _ in }
                appendLog("history read=\(outcome.read) added=\(outcome.added) skipped=\(outcome.skipped) error=\(outcome.error ?? "-")")
            }
        }
    }

    /// Owner 2026-11-18: "kompyuterdagi ilova o'zi tekshirib tursa" — Aethera Mac keeps the CRM fed without a click:
    /// the group's voice messages every 10 minutes (the bot's 10-minute answers need their text soon), the group's
    /// history and members every hour (fills gaps while the bot was down). Only while Telegram is connected.
    @MainActor static func startSchedule() {
        guard builtIn != nil else { return }
        Task { @MainActor in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(tick == 0 ? 120 : 600))  // let the app finish starting first
                let telegram = TelegramService.shared
                // Telegram connects on first use, not at launch: waiting for it to be ready skipped every tick after a
                // restart (2026-11-18: five voice messages waited six hours). Connect here, and say so when it can't.
                guard await telegram.ensureConnected() else {
                    if tick % 6 == 0 { appendLog("auto skipped: Telegram not connected") }
                    tick += 1
                    continue
                }
                if tick % 6 == 0 {
                    let history = await telegram.syncCRMHistory { _ in }
                    appendLog("auto history read=\(history.read) added=\(history.added) error=\(history.error ?? "-")")
                }
                let voice = await telegram.transcribeCRMVoice { _ in }
                if voice.done + voice.failed > 0 || voice.error != nil {
                    appendLog("auto voice done=\(voice.done) failed=\(voice.failed) error=\(voice.error ?? "-")")
                }
                tick += 1
            }
        }
    }

    /// Counts and errors only — never message text or transcripts.
    @MainActor static func appendLog(_ entry: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(entry)\n"
        let log = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Aethera/crm-sync.log")
        if let handle = try? FileHandle(forWritingTo: log) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: log)
        }
    }
}

extension TelegramService {
    /// Reads the whole AETHERA group history and sends it to the CRM, oldest first, in pages of 100. The server
    /// skips messages it already has, so pressing it again is safe.
    func syncCRMHistory(progress: @escaping @MainActor (String) -> Void) async -> CRMSync.Outcome {
        guard let config = CRMSync.builtIn else { return .init(error: "This build has no CRM settings.") }
        guard let client, isReady else { return .init(error: "Connect Telegram first.") }
        _ = try? await client.loadChats(chatList: .chatListMain, limit: 200)
        guard (try? await client.getChat(chatId: config.groupId)) != nil else {
            return .init(error: "The AETHERA group was not found in this Telegram account.")
        }
        var messages: [Message] = []
        var from: Int64 = 0
        var emptyPages = 0
        while emptyPages < 3, messages.count < 50_000 {
            let page = (try? await client.getChatHistory(chatId: config.groupId, fromMessageId: from, limit: 100,
                                                          offset: 0, onlyLocal: false))?.messages ?? []
            let fresh = page.filter { m in m.id != from }
            if fresh.isEmpty { emptyPages += 1; continue }
            emptyPages = 0
            messages += fresh
            from = fresh.map(\.id).min() ?? from
            progress("Reading the group… \(messages.count)")
        }
        var bots: [Int64: Bool] = [:]
        var payloads: [CRMSync.Payload] = []
        for m in messages.sorted(by: { $0.id < $1.id }) {
            guard case .messageSenderUser(let sender) = m.senderId, let parts = CRMSync.parts(of: m.content) else { continue }
            if bots[sender.userId] == nil {
                let user = try? await client.getUser(userId: sender.userId)
                bots[sender.userId] = { if case .userTypeBot = user?.type { true } else { false } }()
            }
            let topic: Int? = { if case .messageTopicForum(let f) = m.topicId { f.forumTopicId } else { nil } }()
            let reply: Int64? = { if case .messageReplyToMessage(let r) = m.replyTo, r.chatId == 0 || r.chatId == m.chatId, r.messageId != 0 { r.messageId } else { nil } }()
            payloads.append(CRMSync.payload(chatId: m.chatId, tdMessageId: m.id, forumTopicId: topic, replyToTdMessageId: reply,
                                            fromId: sender.userId, isBot: bots[sender.userId] ?? false, parts: parts, date: m.date))
        }
        await sendCRMMembers(client: client, config: config)
        var outcome = CRMSync.Outcome(read: payloads.count)
        for start in stride(from: 0, to: payloads.count, by: 100) {
            let page = Array(payloads[start..<min(start + 100, payloads.count)])
            do {
                let (added, skipped) = try await Self.post(page, to: config)
                outcome.added += added
                outcome.skipped += skipped
                progress("Sending to the CRM… \(start + page.count) / \(payloads.count)")
            } catch {
                outcome.error = "The CRM did not accept page \(start / 100 + 1): \(error.localizedDescription)"
                return outcome
            }
        }
        return outcome
    }

    /// The group's members, for the CRM to invite (owner 2026-11-18: everyone in the group gets the app). The Bot API
    /// cannot list members; the owner's own Telegram can. Names and usernames only — never phone numbers.
    private func sendCRMMembers(client: TDLibClient, config: CRMSync.Config) async {
        guard let chat = try? await client.getChat(chatId: config.groupId),
              case .chatTypeSupergroup(let group) = chat.type,
              let page = try? await client.getSupergroupMembers(filter: .supergroupMembersFilterRecent, limit: 200, offset: 0,
                                                                 supergroupId: group.supergroupId) else { return }
        var members: [[String: Any]] = []
        for member in page.members {
            guard case .messageSenderUser(let sender) = member.memberId,
                  let user = try? await client.getUser(userId: sender.userId) else { continue }
            let isBot: Bool = { if case .userTypeBot = user.type { true } else { false } }()
            members.append(["telegramId": user.id, "firstName": user.firstName, "lastName": user.lastName,
                            "username": user.usernames?.activeUsernames.first ?? NSNull(), "isBot": isBot])
        }
        guard let body = try? JSONSerialization.data(withJSONObject: ["members": members]) else { return }
        _ = try? await URLSession.shared.data(for: CRMVoice.request(config, "POST", "v1/group/members", body: body))
    }

    private struct BackfillReply: Decodable { let added: Int; let skipped: Int }

    private nonisolated static func post(_ page: [CRMSync.Payload], to config: CRMSync.Config) async throws -> (Int, Int) {
        var request = URLRequest(url: config.url.appending(path: "v1/group/backfill"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["messages": page])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
        }
        let reply = try JSONDecoder().decode(BackfillReply.self, from: data)
        return (reply.added, reply.skipped)
    }
}
