import Foundation
import Testing
@preconcurrency import TDLibKit
@testable import Aethera

/// The Telegram page (owner 2026-11-26): every chat with a Personal / Groups / Channels filter, group topics, media,
/// and a voice-to-text button in three languages. These checks guard the parts that decide what he sees.
@Suite("Telegram page")
struct TelegramPageTests {
    @Test("Chats land in the right filter: private personal, channels apart from groups")
    func chatKinds() {
        #expect(TelegramService.kind(of: .chatTypePrivate(.init(userId: 1))) == .personal)
        #expect(TelegramService.kind(of: .chatTypeBasicGroup(.init(basicGroupId: 2))) == .groups)
        #expect(TelegramService.kind(of: .chatTypeSupergroup(.init(isChannel: false, supergroupId: 3))) == .groups)
        #expect(TelegramService.kind(of: .chatTypeSupergroup(.init(isChannel: true, supergroupId: 4))) == .channels)
    }

    @Test("Voice bars come from Telegram's 5-bit waveform, loudest per stretch")
    func waveform() {
        // Five values 31, 0, 31, 0, 31 packed 5 bits each, little-endian → 25 bits in 4 bytes.
        var bits = 0
        for (i, v) in [31, 0, 31, 0, 31].enumerated() { bits |= v << (i * 5) }
        let data = Data((0..<4).map { UInt8((bits >> ($0 * 8)) & 0xFF) })
        let bars = TelegramService.waveform(data, count: 5)
        #expect(Array(bars.prefix(5)) == [31, 0, 31, 0, 31])
        #expect(TelegramService.waveform(Data(), count: 10).isEmpty)  // no waveform: no bars, no crash
    }

    @Test("Pictures shrink into the bubble keeping their shape, and small ones are not blown up")
    func fit() {
        let box = CGSize(width: 320, height: 360)
        #expect(TelegramService.fit(width: 1280, height: 720, in: box) == CGSize(width: 320, height: 180))
        #expect(TelegramService.fit(width: 720, height: 1280, in: box) == CGSize(width: 203, height: 360))
        #expect(TelegramService.fit(width: 100, height: 50, in: box) == CGSize(width: 100, height: 50))
    }

    @Test("Uzbek goes to the Uzbek model, Russian and English to the Russian/English one, Auto lets the dictation rule decide")
    func sttEngines() {
        #expect(TelegramSTT.engine(for: .uz) == .uzbek)
        #expect(TelegramSTT.engine(for: .ru) == .russianEnglish)
        #expect(TelegramSTT.engine(for: .en) == .russianEnglish)
        #expect(TelegramSTT.engine(for: .auto) == .auto)
    }

    @Test("Pictures are sent as photos, everything else as files")
    func sendKinds() {
        #expect(TelegramService.isPicture(URL(fileURLWithPath: "/tmp/a.JPG")))
        #expect(!TelegramService.isPicture(URL(fileURLWithPath: "/tmp/price.xlsx")))
    }

    @Test("A chat without a picture shows the first letters of its first two words")
    func initials() {
        #expect(ChatAvatar.initials("Aethera team") == "AT")
        #expect(ChatAvatar.initials("Sherzod") == "S")
        #expect(ChatAvatar.initials("🔥 Sotuv bo'limi") == "SB")
    }

    @Test("An album is one bubble; a run of one person's messages has the name first and the picture last")
    func bubbles() {
        let ann = TelegramService.Sender(id: 1, name: "Ann", color: 0, photo: nil, photoPreview: nil)
        let bob = TelegramService.Sender(id: 2, name: "Bob", color: 1, photo: nil, photoPreview: nil)
        func m(_ id: Int64, _ s: TelegramService.Sender?, album: Int64 = 0) -> TelegramService.ChatMessage {
            var x = TelegramService.ChatMessage(id: id, text: "", outgoing: s == nil, date: .now, media: nil, sender: s)
            x.albumId = album
            return x
        }
        let b = TelegramService.bubbles([m(1, ann, album: 9), m(2, ann, album: 9), m(3, ann), m(4, bob), m(5, nil)])
        #expect(b.map { $0.messages.count } == [2, 1, 1, 1])  // the two files of album 9 share a bubble
        #expect(b.map(\.firstOfRun) == [true, false, true, true])
        #expect(b.map(\.lastOfRun) == [false, true, true, true])
    }

    @Test("Links and @mentions become clickable (mentions open the person's t.me page)")
    func marked() {
        let text = TelegramService.marked("@Botir_Karimov qarang https://aethera.uz")
        let links = text.runs.compactMap(\.link).map(\.absoluteString)
        #expect(links.contains("https://t.me/Botir_Karimov"))
        #expect(links.contains("https://aethera.uz"))
    }

    @Test("Only the updates the page shows make it reload, and cache deletions do not")
    func liveUpdates() {
        let read = Update.updateChatReadInbox(.init(chatId: 7, lastReadInboxMessageId: 1, unreadCount: 0))
        #expect(TelegramService.changedChat(read) == 7)
        let cache = Update.updateDeleteMessages(.init(chatId: 7, fromCache: true, isPermanent: false, messageIds: [1]))
        #expect(TelegramService.changedChat(cache) == nil)
    }
}
