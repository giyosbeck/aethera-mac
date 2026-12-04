@preconcurrency import TDLibKit
import Foundation

/// Who wrote a message in a group, as Telegram draws it: the name in the person's color and the round picture
/// beside the last message of a run (owner 2026-11-26, with a Telegram Desktop screenshot to match).
extension TelegramService {
    struct Sender: Equatable, Sendable {
        let id: Int64
        let name: String
        /// Telegram's own name color for this person (0…6 are the built-in seven; others fall back by id).
        let color: Int
        let photo: FileRef?
        let photoPreview: Data?
    }

    func sender(_ who: MessageSender) async -> Sender? {
        guard let client else { return nil }
        switch who {
        case .messageSenderUser(let u):
            if let known = senderCache[u.userId] { return known }
            guard let user = try? await client.getUser(userId: u.userId) else { return nil }
            let name = [user.firstName, user.lastName].filter { !$0.isEmpty }.joined(separator: " ")
            let found = Sender(id: u.userId, name: name, color: Self.nameColor(accent: user.accentColorId, id: u.userId),
                               photo: user.profilePhoto.map { FileRef($0.small) }, photoPreview: user.profilePhoto?.minithumbnail?.data)
            senderCache[u.userId] = found
            return found
        case .messageSenderChat(let c):
            if let known = senderCache[c.chatId] { return known }
            guard let chat = try? await client.getChat(chatId: c.chatId) else { return nil }
            let found = Sender(id: c.chatId, name: chat.title, color: Self.nameColor(accent: chat.accentColorId, id: c.chatId),
                               photo: chat.photo.map { FileRef($0.small) }, photoPreview: chat.photo?.minithumbnail?.data)
            senderCache[c.chatId] = found
            return found
        }
    }

    /// Telegram's seven name colors by accent id; an accent past them (a paid color) falls back to the id, as
    /// Telegram's own apps do for colors they don't know.
    nonisolated static func nameColor(accent: Int, id: Int64) -> Int {
        (0..<7).contains(accent) ? accent : Int(abs(id) % 7)
    }

    /// The quoted message above a reply: who wrote it and its first line (photos and files by their label).
    func reply(to message: Message) async -> Reply? {
        guard case .messageReplyToMessage(let r)? = message.replyTo, let client else { return nil }
        let original = try? await client.getMessage(chatId: r.chatId == 0 ? message.chatId : r.chatId, messageId: r.messageId)
        let content = original?.content ?? r.content
        guard let content else { return nil }
        let who = original.map { $0.isOutgoing ? String(localized: "You") : "" } ?? ""
        let name = if !who.isEmpty { who } else if let original { await sender(original.senderId)?.name ?? "" } else { "" }
        let line = Self.text(of: content).split(separator: "\n").first.map(String.init) ?? ""
        return Reply(sender: name, text: line)
    }

    /// Messages drawn as Telegram draws them: photos and files of one album in one bubble; each run of messages
    /// from one person has the name on its first bubble and the picture beside its last.
    struct Bubble: Identifiable, Equatable, Sendable {
        let messages: [ChatMessage]
        var firstOfRun: Bool
        var lastOfRun: Bool
        var id: Int64 { messages.first?.id ?? 0 }
        var main: ChatMessage { messages.last ?? messages[0] }
    }

    nonisolated static func bubbles(_ messages: [ChatMessage]) -> [Bubble] {
        var out: [Bubble] = []
        for m in messages {
            if m.albumId != 0, let last = out.last, last.main.albumId == m.albumId {
                out[out.count - 1] = Bubble(messages: last.messages + [m], firstOfRun: last.firstOfRun, lastOfRun: true)
            } else {
                out.append(Bubble(messages: [m], firstOfRun: true, lastOfRun: true))
            }
        }
        for i in out.indices.dropFirst() where sameAuthor(out[i - 1].main, out[i].main) {
            out[i].firstOfRun = false
            out[i - 1].lastOfRun = false
        }
        return out
    }

    nonisolated static func sameAuthor(_ a: ChatMessage, _ b: ChatMessage) -> Bool {
        a.outgoing == b.outgoing && a.sender?.id == b.sender?.id
    }

    /// Message text with links and @mentions clickable (mentions open the person's t.me page), as Telegram marks them.
    nonisolated static func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text), let a = Range(r, in: out), let url = m.url else { continue }
                out[a].link = url
            }
        }
        for m in text.matches(of: /@[A-Za-z0-9_]{4,32}/) {
            guard let a = Range(m.range, in: out), out[a].link == nil else { continue }
            out[a].link = URL(string: "https://t.me/" + m.output.dropFirst())
        }
        return out
    }
}
