import Foundation
import Testing
@preconcurrency import TDLibKit
@testable import Aethera

// The CRM (crm.aethera.uz) speaks the Bot API's numbering; TDLib's differs. A wrong id would file a reply under the
// wrong conversation or make the server treat every page as new messages.
@Suite("CRMSync")
struct CRMSyncTests {
    let shift: Int64 = 1 << 20

    @Test("TDLib message ids are server ids shifted 20 bits; replies are shifted back too, topic ids are not")
    func numbering() {
        let p = CRMSync.payload(chatId: -1001234567890, tdMessageId: 812 * shift, forumTopicId: 430,
                                replyToTdMessageId: 700 * shift, fromId: 42, isBot: false,
                                parts: .init(text: "Narxi 5 mln", entities: [], voice: nil), date: 1_794_960_000)
        #expect(p.messageId == 812)
        #expect(p.replyToMessageId == 700)
        #expect(p.threadId == 430)
        #expect(p.isTopicMessage)
        #expect(p.sentAt == "2026-11-18T00:00:00.000Z")
    }

    @Test("A message outside any forum topic is not a topic message, so the CRM files it under General")
    func general() {
        let p = CRMSync.payload(chatId: -1, tdMessageId: shift, forumTopicId: nil, replyToTdMessageId: nil, fromId: 1,
                                isBot: false, parts: .init(text: "Salom", entities: [], voice: nil), date: 0)
        #expect(p.threadId == nil)
        #expect(!p.isTopicMessage)
    }

    @Test("Only mentions reach the CRM — they decide who a task is for")
    func mentions() {
        let list = [TextEntity(length: 8, offset: 0, type: .textEntityTypeMention),
                    TextEntity(length: 3, offset: 9, type: .textEntityTypeMentionName(.init(userId: 77))),
                    TextEntity(length: 4, offset: 13, type: .textEntityTypeBold)]
        #expect(CRMSync.entities(list) == [.init(type: "mention", offset: 0, length: 8, user: nil),
                                           .init(type: "text_mention", offset: 9, length: 3, user: .init(id: 77))])
    }

    @Test("Absent thread, reply and voice go as JSON null: the server requires the keys")
    func nullsAreSent() throws {
        let p = CRMSync.payload(chatId: -1, tdMessageId: shift, forumTopicId: nil, replyToTdMessageId: nil, fromId: 1,
                                isBot: false, parts: .init(text: "x", entities: [], voice: nil), date: 0)
        let json = try #require(String(data: try JSONEncoder().encode(p), encoding: .utf8))
        #expect(json.contains("\"threadId\":null"))
        #expect(json.contains("\"replyToMessageId\":null"))
        #expect(json.contains("\"voice\":null"))
    }
}
