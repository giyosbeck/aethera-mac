@preconcurrency import TDLibKit
import Foundation

/// What a Telegram message carries besides text, as the Telegram page shows it (owner 2026-11-26: "work with media
/// too", "an STT button in front of every audio like Telegram Premium"). Files stay in TDLib's own folder and are
/// downloaded when a row needs them (photos and stickers at once, video, audio and documents on a click).
extension TelegramService {
    /// A TDLib file: its id, and its path once it is on this Mac.
    struct FileRef: Equatable, Sendable {
        let id: Int
        let path: String?
        let size: Int64

        init(_ file: File) {
            id = file.id
            path = file.local.isDownloadingCompleted && !file.local.path.isEmpty ? file.local.path : nil
            size = file.size > 0 ? file.size : file.expectedSize
        }
    }

    enum Media: Equatable, Sendable {
        /// Photo: the size to show (about 1280 px), and the blurred 40 px preview inside the message.
        case photo(FileRef, width: Int, height: Int, preview: Data?)
        case video(FileRef, thumbnail: FileRef?, width: Int, height: Int, duration: Int, preview: Data?)
        case videoNote(FileRef, thumbnail: FileRef?, duration: Int, preview: Data?)
        case voice(FileRef, duration: Int, waveform: Data)
        case audio(FileRef, title: String, performer: String, duration: Int)
        case document(FileRef, name: String)
        /// Animated (TGS) and video stickers show their still thumbnail.
        case sticker(FileRef?, emoji: String)
        case animation(FileRef, thumbnail: FileRef?, width: Int, height: Int, preview: Data?)

        /// Voice, round video and audio can be turned into text.
        var spoken: FileRef? {
            switch self {
            case .voice(let f, _, _), .videoNote(let f, _, _, _), .audio(let f, _, _, _): f
            default: nil
            }
        }
    }

    /// The media part of a message, nil for plain text and kinds the page does not draw (polls, locations…).
    nonisolated static func media(of content: MessageContent) -> Media? {
        switch content {
        case .messagePhoto(let p):
            guard let size = bestSize(p.photo.sizes) else { return nil }
            return .photo(FileRef(size.photo), width: size.width, height: size.height, preview: p.photo.minithumbnail?.data)
        case .messageVideo(let v):
            let x = v.video
            return .video(FileRef(x.video), thumbnail: x.thumbnail.map { FileRef($0.file) }, width: x.width, height: x.height,
                          duration: x.duration, preview: x.minithumbnail?.data)
        case .messageVideoNote(let v):
            let x = v.videoNote
            return .videoNote(FileRef(x.video), thumbnail: x.thumbnail.map { FileRef($0.file) }, duration: x.duration,
                              preview: x.minithumbnail?.data)
        case .messageVoiceNote(let v):
            return .voice(FileRef(v.voiceNote.voice), duration: v.voiceNote.duration, waveform: v.voiceNote.waveform)
        case .messageAudio(let a):
            let x = a.audio
            return .audio(FileRef(x.audio), title: x.title.isEmpty ? x.fileName : x.title, performer: x.performer,
                          duration: x.duration)
        case .messageDocument(let d):
            return .document(FileRef(d.document.document), name: d.document.fileName)
        case .messageSticker(let s):
            let still = s.sticker.format == .stickerFormatWebp ? FileRef(s.sticker.sticker) : s.sticker.thumbnail.map { FileRef($0.file) }
            return .sticker(still, emoji: s.sticker.emoji)
        case .messageAnimation(let a):
            let x = a.animation
            return .animation(FileRef(x.animation), thumbnail: x.thumbnail.map { FileRef($0.file) }, width: x.width,
                              height: x.height, preview: x.minithumbnail?.data)
        default:
            return nil
        }
    }

    /// The caption under media, or the text of a text message.
    nonisolated static func caption(of content: MessageContent) -> String {
        switch content {
        case .messageText(let t): t.text.text
        case .messagePhoto(let p): p.caption.text
        case .messageVideo(let v): v.caption.text
        case .messageVoiceNote(let v): v.caption.text
        case .messageAudio(let a): a.caption.text
        case .messageDocument(let d): d.caption.text
        case .messageAnimation(let a): a.caption.text
        case .messageVideoNote, .messageSticker: ""
        default: text(of: content)
        }
    }

    /// The size closest to 1280 px on the long side without going far past it: sharp in a bubble, small to fetch.
    nonisolated static func bestSize(_ sizes: [PhotoSize]) -> PhotoSize? {
        let fitting = sizes.filter { max($0.width, $0.height) <= 1280 }
        return fitting.max { max($0.width, $0.height) < max($1.width, $1.height) }
            ?? sizes.min { max($0.width, $0.height) < max($1.width, $1.height) }
    }

    /// The file on this Mac, downloading it first if needed; nil when Telegram can't give it.
    func localPath(_ file: FileRef, priority: Int = 16) async -> String? {
        if let path = file.path, FileManager.default.fileExists(atPath: path) { return path }
        guard let client, isReady,
              let done = try? await client.downloadFile(fileId: file.id, limit: 0, offset: 0, priority: priority, synchronous: true),
              done.local.isDownloadingCompleted, !done.local.path.isEmpty else { return nil }
        return done.local.path
    }

    /// Telegram keeps downloaded media under its own folder: kept to 2 GB, oldest first, so the disk does not fill
    /// up (a full disk made macOS empty Aethera's speech-model cache, 2026-11-22).
    nonisolated static let mediaCacheLimit: Int64 = 2_000_000_000

    func trimMediaCache() async {
        guard let client, isReady else { return }
        _ = try? await client.optimizeStorage(chatIds: nil, chatLimit: 0, count: -1, excludeChatIds: nil, fileTypes: nil,
                                              immunityDelay: 3600, returnDeletedFileStatistics: false,
                                              size: Self.mediaCacheLimit, ttl: -1)
    }

    /// Telegram's voice waveform: 5-bit loudness values (0…31) packed little-endian, reduced to `count` bars
    /// (the loudest value of each stretch).
    nonisolated static func waveform(_ data: Data, count: Int) -> [Int] {
        let bytes = [UInt8](data)
        let total = bytes.count * 8 / 5
        guard total > 0, count > 0 else { return [] }
        let values = (0..<total).map { i -> Int in
            let bit = i * 5
            let byte = bit / 8
            let pair = Int(bytes[byte]) | (byte + 1 < bytes.count ? Int(bytes[byte + 1]) << 8 : 0)
            return (pair >> (bit % 8)) & 31
        }
        return (0..<count).map { b in
            let from = b * total / count
            let to = max(from + 1, (b + 1) * total / count)
            return values[from..<min(to, total)].max() ?? 0
        }
    }

    /// A picture's size inside `box`, keeping its shape and never growing past its own size.
    nonisolated static func fit(width: Int, height: Int, in box: CGSize) -> CGSize {
        guard width > 0, height > 0 else { return box }
        let scale = min(1, box.width / CGFloat(width), box.height / CGFloat(height))
        return CGSize(width: (CGFloat(width) * scale).rounded(), height: (CGFloat(height) * scale).rounded())
    }

    /// Duration as m:ss.
    nonisolated static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}
