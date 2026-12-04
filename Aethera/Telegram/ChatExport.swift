@preconcurrency import TDLibKit
import Foundation

/// Owner 2026-12-01: go through one private chat and list what was asked for and never done (mostly voice
/// messages). One private chat goes to a folder on this Mac: `messages.jsonl` (oldest first) and every voice,
/// round video and audio file, so they can be transcribed locally. Nothing is sent anywhere and nothing is marked read.
enum ChatExport {
    struct Line: Codable, Sendable {
        let id: Int64
        let date: String
        let outgoing: Bool
        let kind: String
        let text: String
        /// Seconds, for voice, round video and audio.
        let duration: Int
        /// The saved file's name (sound, photo, video, document) in the export folder ("" when there is none or it could not be downloaded).
        let file: String
        let replyTo: Int64
    }

    /// What of a message is worth exporting: its kind, its text or caption, and its sound file if it has one.
    nonisolated static func parts(of content: MessageContent) -> (kind: String, text: String, fileId: Int?, duration: Int, ext: String) {
        switch content {
        case .messageText(let t): ("text", t.text.text, nil, 0, "")
        case .messageVoiceNote(let v): ("voice", v.caption.text, v.voiceNote.voice.id, v.voiceNote.duration, "oga")
        case .messageVideoNote(let v): ("round", "", v.videoNote.video.id, v.videoNote.duration, "mp4")
        case .messageAudio(let a): ("audio", a.caption.text, a.audio.audio.id, a.audio.duration, "m4a")
        // Owner, same day: "take the pictures and the files too — everything". The largest size of a photo.
        case .messagePhoto(let p): ("photo", p.caption.text, p.photo.sizes.last?.photo.id, 0, "jpg")
        case .messageVideo(let v): ("video", v.caption.text, v.video.video.id, v.video.duration, "mp4")
        case .messageDocument(let d):
            ("file", [d.document.fileName, d.caption.text].filter { !$0.isEmpty }.joined(separator: " · "), d.document.document.id, 0,
             URL(fileURLWithPath: d.document.fileName).pathExtension.isEmpty ? "bin" : URL(fileURLWithPath: d.document.fileName).pathExtension)
        default: ("other", TelegramService.text(of: content), nil, 0, "")
        }
    }

    /// `Aethera --selftest-export-chat <dir> --name <part of the chat's title> [--days 60]` — run with the app quit
    /// (TDLib allows one process). Without `--name` it only lists the private chats' titles.
    @MainActor
    static func run(directory: URL, name: String?, days: Double) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let telegram = TelegramService.shared
        guard await telegram.ensureConnected(timeout: 60) else {
            print(#"{"error":"telegram not connected"}"#)
            return
        }
        let chats = await telegram.privateChats()
        guard let name, !name.isEmpty else {
            for chat in chats { print("chat: \(chat.title)") }
            return
        }
        let wanted = name.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let found = chats.filter { chat in wanted.contains { chat.title.lowercased().contains($0) } }
        guard found.count == 1, let chat = found.first else {
            print("matches: \(found.count) — \(found.map(\.title).joined(separator: " | "))")
            return
        }
        do {
            let summary = try await telegram.exportChat(chat.id, to: directory, since: Foundation.Date().addingTimeInterval(-days * 86_400)) { print($0) }
            print("done: \(chat.title) — \(summary.messages) messages, \(summary.files) files, \(summary.failed) not downloaded")
        } catch {
            print("failed: \(error.localizedDescription)")
        }
    }
}

extension TelegramService {
    /// Every private (one-to-one) chat in the main list, newest first.
    func privateChats() async -> [(id: Int64, title: String)] {
        guard let client, isReady else { return [] }
        while (try? await client.loadChats(chatList: .chatListMain, limit: 100)) != nil {}  // until "no more chats"
        guard let ids = try? await client.getChats(chatList: .chatListMain, limit: 5000).chatIds else { return [] }
        var out: [(id: Int64, title: String)] = []
        for id in ids {
            guard let chat = try? await client.getChat(chatId: id) else { continue }
            if case .chatTypePrivate = chat.type { out.append((id, chat.title)) }
        }
        return out
    }

    /// The chat's messages since `since`, oldest first, into `directory`; sound files beside `messages.jsonl`.
    func exportChat(_ chat: Int64, to directory: URL, since: Foundation.Date,
                    progress: (String) -> Void) async throws -> (messages: Int, files: Int, failed: Int) {
        guard let client, isReady else { return (0, 0, 0) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var all: [Message] = []
        var from: Int64 = 0
        var empty = 0
        paging: while empty < 3 {
            guard let page = try? await client.getChatHistory(chatId: chat, fromMessageId: from, limit: 100, offset: 0, onlyLocal: false),
                  let messages = page.messages, !messages.isEmpty else { break }
            let fresh = messages.filter { m in !all.contains { $0.id == m.id } }
            empty = fresh.isEmpty ? empty + 1 : 0
            for m in fresh {
                if Foundation.Date(timeIntervalSince1970: TimeInterval(m.date)) < since { break paging }
                all.append(m)
            }
            from = all.last?.id ?? from
            progress("read \(all.count) messages")
        }
        let iso = ISO8601DateFormatter()
        let encoder = JSONEncoder()
        var lines: [String] = []
        var files = 0
        var failed = 0
        for m in all.reversed() {
            let p = ChatExport.parts(of: m.content)
            var name = ""
            if let fileId = p.fileId {
                let kept = directory.appendingPathComponent("\(m.id).\(p.ext)")
                if FileManager.default.fileExists(atPath: kept.path) {
                    // A second run adds what the first one left out; a file already here may be in use (transcription).
                    name = kept.lastPathComponent
                    files += 1
                } else if let file = try? await client.downloadFile(fileId: fileId, limit: 0, offset: 0, priority: 1, synchronous: true),
                   !file.local.path.isEmpty {
                    name = "\(m.id).\(p.ext)"
                    let target = directory.appendingPathComponent(name)
                    do {
                        try FileManager.default.copyItem(at: URL(fileURLWithPath: file.local.path), to: target)
                        files += 1
                    } catch {
                        name = ""
                        failed += 1
                    }
                } else {
                    failed += 1
                }
            }
            var replyTo: Int64 = 0
            if case .messageReplyToMessage(let r) = m.replyTo { replyTo = r.messageId }
            let line = ChatExport.Line(id: m.id, date: iso.string(from: Foundation.Date(timeIntervalSince1970: TimeInterval(m.date))),
                                       outgoing: m.isOutgoing, kind: p.kind, text: p.text, duration: p.duration, file: name, replyTo: replyTo)
            if let data = try? encoder.encode(line), let text = String(data: data, encoding: .utf8) { lines.append(text) }
        }
        try lines.joined(separator: "\n").write(to: directory.appendingPathComponent("messages.jsonl"), atomically: true, encoding: .utf8)
        return (all.count, files, failed)
    }
}
