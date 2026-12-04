import AppKit
import SwiftUI

/// `Aethera --selftest-telegram-page DIR`: the Telegram page on the owner's real account, as PNGs, to check the
/// chat list, media, topics and voice-to-text on screen (2026-11-26). Run with the app quit (TDLib allows one
/// process). The pictures stay in DIR on this Mac.
@MainActor
enum TelegramSnapshots {
    static func render(to dir: URL) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let telegram = TelegramService.shared
        let uzbek = UzbekTranscriber()  // a self-test has no app launch to set these up
        let russianEnglish = Transcriber()
        TelegramSTT.shared.uzbek = uzbek
        TelegramSTT.shared.russianEnglish = russianEnglish
        TelegramSTT.shared.auto = AutoDictationEngine(russianEnglish: russianEnglish, uzbek: uzbek)
        guard await telegram.ensureConnected(timeout: 60) else { print(#"{"error":"telegram not connected"}"#); return }
        await snapshot(TelegramPage(), to: dir.appendingPathComponent("1-list.png"))
        let chats = await telegram.chats(limit: 100)
        print("chats \(chats.count): personal \(chats.filter { $0.kind == .personal }.count), groups \(chats.filter { $0.kind == .groups }.count), channels \(chats.filter { $0.kind == .channels }.count), forums \(chats.filter(\.isForum).count)")
        // A chat with a voice message: its page, then the same after "To text".
        let group = CRMSync.builtIn?.groupId
        if let chat = chats.first(where: { $0.id == group }) ?? chats.first {
            await snapshot(TelegramChatView(telegram: telegram, chat: chat), to: dir.appendingPathComponent("2-chat.png"))
            let messages = await telegram.messages(in: chat.id, limit: 50)
            print("messages \(messages.count), media \(messages.filter { $0.media != nil }.count)")
            if let voice = messages.last(where: { $0.media?.spoken != nil }), let file = voice.media?.spoken {
                let start = ContinuousClock.now
                TelegramSTT.shared.transcribe(chat: chat.id, message: voice.id, file: file, language: .auto)
                while TelegramSTT.shared.state(chat: chat.id, message: voice.id) == .working {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                print("stt \(start.duration(to: .now)): \(String(describing: TelegramSTT.shared.state(chat: chat.id, message: voice.id)).prefix(160))")
                await snapshot(TelegramChatView(telegram: telegram, chat: chat), to: dir.appendingPathComponent("3-chat-stt.png"))
            }
        }
        if let forum = chats.first(where: \.isForum) {
            let topics = await telegram.topics(in: forum.id)
            print("forum \(forum.title): \(topics.count) topics")
            if let topic = topics.first {
                await snapshot(TelegramChatView(telegram: telegram, chat: forum, topic: topic),
                               to: dir.appendingPathComponent("4-topic.png"))
            }
        }
        print(#"{"telegram_snapshots":"\#(dir.path)"}"#)
    }

    private static func snapshot(_ view: some View, to url: URL) async {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: Tokens.Window.main),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingView(rootView: view)
        window.contentView = host
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(4))  // chats, pictures and history load from TDLib
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
