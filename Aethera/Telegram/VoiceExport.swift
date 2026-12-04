@preconcurrency import TDLibKit
import AVFoundation
import Foundation

/// Owner 2026-11-26: up to 10 hours of voice messages from his own Telegram, as one-hour files, to transcribe and
/// train an Uzbek speech model on the result (Kotib then; removed 2026-12-04).
///
/// Voice and round-video messages are joined into one-hour parts with a short silence between clips. The manifest
/// says where each clip sits in its part, so timestamped text (SRT/VTT) coming back can be cut into training pairs.
enum VoiceExport {
    struct Ref: Sendable {
        let chatId: Int64
        let chat: String
        let messageId: Int64
        let fileId: Int
        let sender: MessageSender
        let date: Int
        let duration: Int
    }

    struct Clip: Codable, Equatable, Sendable {
        let part: Int
        let index: Int
        /// Seconds from the start of its part.
        let start: Double
        let end: Double
        let chat: String
        let chatId: Int64
        let messageId: Int64
        let sender: String
        let date: String
    }

    struct Summary: Sendable {
        var parts = 0
        var clips = 0
        var seconds = 0.0
        var failed = 0
    }

    nonisolated static let sampleRate = 16_000.0
    /// Silence between clips: clear for a transcription model, easy to find when cutting back.
    nonisolated static let gap = 1.5
    nonisolated static let partSeconds = 3600.0
    /// Shorter clips are clicks or "ok", not speech worth a label.
    nonisolated static let shortest = 1.0

    /// Where a clip of `duration` seconds goes, given the current part and how full it is: the same part while it fits,
    /// else the next one. A clip longer than a whole part gets a part of its own.
    nonisolated static func place(duration: Double, part: Int, filled: Double,
                                  partSeconds: Double = partSeconds, gap: Double = gap) -> (part: Int, start: Double) {
        if filled == 0 { return (part, 0) }
        let start = filled + gap
        return start + duration <= partSeconds ? (part, start) : (part + 1, 0)
    }

    /// The AETHERA group first, then private chats, then groups; channels never (owner: "mainly the AETHERA group and
    /// my private chats", "we don't need channels").
    nonisolated static func rank(_ type: ChatType, isGroup: Bool) -> Int? {
        if isGroup { return 0 }
        switch type {
        case .chatTypePrivate, .chatTypeSecret: return 1
        case .chatTypeBasicGroup: return 2
        case .chatTypeSupergroup(let s): return s.isChannel ? nil : 2
        }
    }

    nonisolated static func fileName(part: Int) -> String { String(format: "part-%02d.m4a", part) }

    nonisolated static func key(chat: Int64, message: Int64) -> String { "\(chat):\(message)" }

    /// Every voice already exported: the manifest.json of each round folder under `root` (1-tur, 2-tur, …).
    nonisolated static func used(in root: URL) -> Set<String> {
        let rounds = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var keys: Set<String> = []
        for round in rounds {
            guard let data = try? Data(contentsOf: round.appendingPathComponent("manifest.json")),
                  let clips = try? JSONDecoder().decode([Clip].self, from: data) else { continue }
            keys.formUnion(clips.map { key(chat: $0.chatId, message: $0.messageId) })
        }
        return keys
    }

    /// One part being written: 16 kHz mono AAC.
    final class PartWriter {
        let file: AVAudioFile
        let format: AVAudioFormat
        private(set) var seconds = 0.0

        init(url: URL) throws {
            format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: VoiceExport.sampleRate, channels: 1,
                                   interleaved: false)!
            file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: VoiceExport.sampleRate,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
            ], commonFormat: .pcmFormatFloat32, interleaved: false)
        }

        func append(_ samples: [Float]) throws {
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
            else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            try file.write(from: buffer)
            seconds += Double(samples.count) / VoiceExport.sampleRate
        }

        func silence(_ seconds: Double) throws { try append([Float](repeating: 0, count: Int(seconds * VoiceExport.sampleRate))) }
    }
}

extension TelegramService {
    /// Every chat's voice and round-video messages, best-ranked chats first, until `hours` are collected.
    /// `skip`: "chat:message" keys of voices an earlier round already exported (owner 2026-11-26: "when I ask for
    /// more audio, don't give me the used ones again").
    func voiceRefs(hours: Double, groupId: Int64?, skip: Set<String> = [],
                   progress: (String) -> Void) async -> [VoiceExport.Ref] {
        guard let client, isReady else { return [] }
        while (try? await client.loadChats(chatList: .chatListMain, limit: 100)) != nil {}  // until "no more chats"
        guard let ids = try? await client.getChats(chatList: .chatListMain, limit: 5000).chatIds else { return [] }
        var chats: [(chat: Chat, rank: Int)] = []
        for id in ids {
            if let chat = try? await client.getChat(chatId: id), let rank = VoiceExport.rank(chat.type, isGroup: id == groupId) {
                chats.append((chat, rank))
            }
        }
        chats.sort { $0.rank < $1.rank }
        var refs: [VoiceExport.Ref] = []
        var total = 0
        for (n, entry) in chats.enumerated() where Double(total) < hours * 3600 {
            var from: Int64 = 0
            while Double(total) < hours * 3600 {
                guard let page = try? await client.searchChatMessages(
                    chatId: entry.chat.id, filter: .searchMessagesFilterVoiceAndVideoNote, fromMessageId: from, limit: 100,
                    offset: 0, query: "", senderId: nil, topicId: nil), !page.messages.isEmpty else { break }
                for m in page.messages {
                    let file: (id: Int, duration: Int)? = switch m.content {
                    case .messageVoiceNote(let v): (v.voiceNote.voice.id, v.voiceNote.duration)
                    case .messageVideoNote(let v): (v.videoNote.video.id, v.videoNote.duration)
                    default: nil
                    }
                    guard let file, Double(file.duration) >= VoiceExport.shortest,
                          !skip.contains(VoiceExport.key(chat: entry.chat.id, message: m.id)) else { continue }
                    refs.append(.init(chatId: entry.chat.id, chat: entry.chat.title, messageId: m.id, fileId: file.id,
                                      sender: m.senderId, date: m.date, duration: file.duration))
                    total += file.duration
                }
                if page.nextFromMessageId == 0 { break }
                from = page.nextFromMessageId
            }
            progress("chats \(n + 1)/\(chats.count), voices \(refs.count), \(total / 60) min")
        }
        return refs
    }

    /// Downloads and joins `refs` into one-hour parts in `directory`, with manifest.json and manifest.csv.
    func exportVoices(_ refs: [VoiceExport.Ref], to directory: URL, progress: (String) -> Void) async throws -> VoiceExport.Summary {
        guard let client, isReady else { return .init() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var summary = VoiceExport.Summary()
        var clips: [VoiceExport.Clip] = []
        var names: [Int64: String] = [:]
        var part = 1
        var writer: VoiceExport.PartWriter?
        let iso = ISO8601DateFormatter()
        for ref in refs {
            guard let file = try? await client.downloadFile(fileId: ref.fileId, limit: 0, offset: 0, priority: 1, synchronous: true),
                  file.local.isDownloadingCompleted, !file.local.path.isEmpty,
                  let samples = try? await CRMVoice.samples(URL(fileURLWithPath: file.local.path)),
                  Double(samples.count) / VoiceExport.sampleRate >= VoiceExport.shortest else {
                summary.failed += 1
                continue
            }
            let duration = Double(samples.count) / VoiceExport.sampleRate
            let spot = VoiceExport.place(duration: duration, part: part, filled: writer?.seconds ?? 0)
            if writer == nil || spot.part != part {
                part = writer == nil ? part : spot.part
                writer = try VoiceExport.PartWriter(url: directory.appendingPathComponent(VoiceExport.fileName(part: part)))
                summary.parts += 1
            } else {
                try writer?.silence(VoiceExport.gap)
            }
            guard let writer else { continue }
            let start = writer.seconds
            try writer.append(samples)
            clips.append(.init(part: part, index: clips.count + 1, start: start, end: writer.seconds, chat: ref.chat,
                               chatId: ref.chatId, messageId: ref.messageId, sender: await name(of: ref.sender, client, &names),
                               date: iso.string(from: Date(timeIntervalSince1970: TimeInterval(ref.date)))))
            summary.clips += 1
            summary.seconds += duration
            if summary.clips % 25 == 0 { progress("clips \(summary.clips)/\(refs.count), \(Int(summary.seconds / 60)) min, part \(part)") }
        }
        writer = nil  // closes the last part
        try VoiceExport.writeManifest(clips, to: directory)
        return summary
    }

    private func name(of sender: MessageSender, _ client: TDLibClient, _ cache: inout [Int64: String]) async -> String {
        switch sender {
        case .messageSenderUser(let u):
            if let known = cache[u.userId] { return known }
            let user = try? await client.getUser(userId: u.userId)
            let name = [user?.firstName, user?.lastName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            cache[u.userId] = name.isEmpty ? "user \(u.userId)" : name
            return cache[u.userId] ?? ""
        case .messageSenderChat(let c):
            return "chat \(c.chatId)"
        }
    }
}

extension VoiceExport {
    nonisolated static func writeManifest(_ clips: [Clip], to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(clips).write(to: directory.appendingPathComponent("manifest.json"))
        try csv(clips).write(to: directory.appendingPathComponent("manifest.csv"), atomically: true, encoding: .utf8)
    }

    /// part, index, start and end as h:mm:ss.s (what a timestamped transcript shows), chat, sender, date.
    nonisolated static func csv(_ clips: [Clip]) -> String {
        func cell(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = clips.map { c in
            [fileName(part: c.part), String(c.index), clock(c.start), clock(c.end), cell(c.chat), cell(c.sender), c.date,
             String(c.chatId), String(c.messageId)].joined(separator: ",")
        }
        return (["file,index,start,end,chat,sender,date,chat_id,message_id"] + rows).joined(separator: "\n") + "\n"
    }

    nonisolated static func clock(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return String(format: "%d:%02d:%02d.%d", tenths / 36_000, tenths / 600 % 60, tenths / 10 % 60, tenths % 10)
    }
}

extension VoiceExport {
    /// `Aethera --selftest-export-voices <dir> [--hours 10]` — run with the app quit (TDLib allows one process).
    @MainActor
    static func run(directory: URL, hours: Double) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let telegram = TelegramService.shared
        guard await telegram.ensureConnected(timeout: 60) else {
            print(#"{"error":"telegram not connected"}"#)
            return
        }
        let used = VoiceExport.used(in: directory.deletingLastPathComponent())
        print("already exported in earlier rounds: \(used.count) voices")
        let refs = await telegram.voiceRefs(hours: hours, groupId: CRMSync.builtIn?.groupId, skip: used) { print($0) }
        print("found \(refs.count) voices, \(refs.reduce(0) { $0 + $1.duration } / 60) min")
        do {
            let s = try await telegram.exportVoices(refs, to: directory) { print($0) }
            print(#"{"parts":\#(s.parts),"clips":\#(s.clips),"hours":\#(String(format: "%.2f", s.seconds / 3600)),"failed":\#(s.failed)}"#)
        } catch {
            print(#"{"error":"\#(error.localizedDescription)"}"#)
        }
    }
}
