import AVKit
import AppKit
import SwiftUI

/// One Telegram bubble, drawn like Telegram Desktop (owner 2026-11-26, with a screenshot to match): in groups the
/// person's picture beside the last bubble of a run and the colored name on the first; a quoted reply; the photos
/// or files of one album together; the text with @mentions and links marked; time and read ticks inside.
struct TelegramMessageRow: View {
    let chat: Int64
    let bubble: TelegramService.Bubble
    let group: Bool

    private var main: TelegramService.ChatMessage { bubble.main }
    private var mine: Bool { main.outgoing }

    var body: some View {
        HStack(alignment: .bottom, spacing: Tokens.Space.s) {
            if mine { Spacer(minLength: Tokens.Space.xl) }
            if group && !mine {
                if bubble.lastOfRun, let sender = main.sender {
                    SenderAvatar(sender: sender)
                } else {
                    Color.clear.frame(width: Tokens.AppSize.senderAvatar, height: 1)
                }
            }
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                if group, !mine, bubble.firstOfRun, let sender = main.sender {
                    Text(sender.name).font(Tokens.Text.headline).foregroundStyle(Self.color(sender))
                }
                if let reply = bubble.messages.first?.reply { ReplyQuote(reply: reply, mine: mine) }
                ForEach(bubble.messages) { m in
                    if let media = m.media { TelegramMediaView(message: m.id, media: media, mine: mine) }
                    if let spoken = m.media?.spoken { TelegramSTTView(chat: chat, message: m.id, file: spoken) }
                }
                if !main.text.isEmpty {
                    Text(TelegramService.marked(main.text)).font(Tokens.Text.message).textSelection(.enabled)
                        .foregroundStyle(mine ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary)
                        .tint(mine ? Tokens.AppColor.userText : Tokens.AppColor.highlight)
                }
                HStack(spacing: Tokens.Space.xxs) {
                    Spacer(minLength: 0)
                    Text(main.date, style: .time)
                    if mine { ReadTicks(read: main.read) }
                }
                .font(Tokens.Text.caption)
                .foregroundStyle(mine ? Tokens.AppColor.userTextSecondary : Tokens.AppColor.textSecondary)
            }
            .padding(.horizontal, Tokens.Space.m).padding(.vertical, Tokens.Space.s)
            .background(mine ? Tokens.AppColor.userBubble : Tokens.AppColor.assistantBubble,
                        in: RoundedRectangle(cornerRadius: Tokens.AppSize.bubbleRadius, style: .continuous))
            .frame(maxWidth: Tokens.AppSize.bubbleMaxWidth, alignment: mine ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            if !mine { Spacer(minLength: Tokens.Space.xl) }
        }
    }

    static func color(_ sender: TelegramService.Sender) -> Color {
        Tokens.AppColor.names[sender.color % Tokens.AppColor.names.count]
    }
}

/// The picture beside a group member's messages (initials on their own color until it loads).
private struct SenderAvatar: View {
    let sender: TelegramService.Sender
    @State private var photo: NSImage?

    var body: some View {
        ChatAvatar(title: sender.name, image: photo ?? sender.photoPreview.flatMap(NSImage.init(data:)),
                   size: Tokens.AppSize.senderAvatar)
            .task(id: sender.photo?.id) {
                guard let file = sender.photo, let path = await TelegramService.shared.localPath(file, priority: 1) else { return }
                photo = NSImage(contentsOfFile: path)
            }
    }
}

/// The answered message, above the reply: a bar, who wrote it, its first line.
private struct ReplyQuote: View {
    let reply: TelegramService.Reply
    let mine: Bool

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            Capsule().fill(mine ? Tokens.AppColor.userText : Tokens.AppColor.highlight).frame(width: Tokens.Space.xxs + 1)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                if !reply.sender.isEmpty {
                    Text(reply.sender).font(Tokens.Text.caption.weight(.semibold))
                }
                Text(reply.text).font(Tokens.Text.caption).lineLimit(1)
            }
            .foregroundStyle(mine ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary)
        }
        .padding(Tokens.Space.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((mine ? Tokens.AppColor.userText : Tokens.AppColor.highlight).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.notchTop, style: .continuous))
    }
}

/// One tick: sent; two: read by the other side.
private struct ReadTicks: View {
    let read: Bool

    var body: some View {
        HStack(spacing: -Tokens.Space.xs) {
            Image(systemName: "checkmark")
            if read { Image(systemName: "checkmark") }
        }
        .accessibilityLabel(read ? "Read" : "Sent")
    }
}

/// Photo, video, round video, voice, audio, file, sticker or GIF.
struct TelegramMediaView: View {
    let message: Int64
    let media: TelegramService.Media
    var mine = false
    @State private var playingVideo: AVPlayer?

    var body: some View {
        switch media {
        case .photo(let file, let w, let h, let preview):
            TelegramImage(file: file, preview: preview)
                .frame(width: fit(w, h).width, height: fit(w, h).height)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous))
                .onTapGesture { open(file) }
        case .video(let file, let thumb, let w, let h, let duration, let preview):
            video(file, thumb: thumb, preview: preview, size: fit(w, h), label: TelegramService.clock(duration), round: false)
        case .animation(let file, let thumb, let w, let h, let preview):
            video(file, thumb: thumb, preview: preview, size: fit(w, h), label: "GIF", round: false)
        case .videoNote(let file, let thumb, let duration, let preview):
            let side = Tokens.AppSize.videoNote
            video(file, thumb: thumb, preview: preview, size: CGSize(width: side, height: side),
                  label: TelegramService.clock(duration), round: true)
        case .voice(let file, let duration, let waveform):
            TelegramAudioRow(message: message, file: file, duration: duration,
                             bars: TelegramService.waveform(waveform, count: 40), title: nil, onLapis: mine)
        case .audio(let file, let title, let performer, let duration):
            TelegramAudioRow(message: message, file: file, duration: duration, bars: [],
                             title: performer.isEmpty ? title : "\(performer) — \(title)", onLapis: mine)
        case .document(let file, let name):
            TelegramFileRow(file: file, name: name, onLapis: mine)
        case .sticker(let file, let emoji):
            if let file {
                TelegramImage(file: file, preview: nil, fill: false)
                    .frame(width: Tokens.AppSize.sticker, height: Tokens.AppSize.sticker)
            } else {
                Text(emoji).font(Tokens.Text.largeTitle)
            }
        }
    }

    private func fit(_ w: Int, _ h: Int) -> CGSize { TelegramService.fit(width: w, height: h, in: Tokens.AppSize.media) }

    /// The still first; a click downloads the video and plays it in place.
    @ViewBuilder
    private func video(_ file: TelegramService.FileRef, thumb: TelegramService.FileRef?, preview: Data?, size: CGSize,
                       label: String, round: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: round ? size.width / 2 : Tokens.AppSize.radius, style: .continuous)
        ZStack(alignment: .bottomLeading) {
            if let playingVideo {
                VideoPlayer(player: playingVideo)
            } else {
                TelegramImage(file: thumb, preview: preview)
                Image(systemName: "play.circle.fill").font(Tokens.Text.largeTitle).foregroundStyle(Tokens.AppColor.userText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(label).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.userText)
                    .padding(Tokens.Space.xs).background(Tokens.AppColor.mediaLabel, in: Capsule()).padding(Tokens.Space.s)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture {
            guard playingVideo == nil else { return }
            Task {
                guard let path = await TelegramService.shared.localPath(file, priority: 32) else { return }
                let player = AVPlayer(url: URL(fileURLWithPath: path))
                playingVideo = player
                player.play()
            }
        }
    }

    private func open(_ file: TelegramService.FileRef) {
        Task {
            if let path = await TelegramService.shared.localPath(file) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
    }
}

/// A picture from Telegram: the blurred preview inside the message until the real one is on this Mac.
struct TelegramImage: View {
    let file: TelegramService.FileRef?
    let preview: Data?
    var fill = true
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            } else if let preview, let small = NSImage(data: preview) {
                Image(nsImage: small).resizable().aspectRatio(contentMode: .fill).blur(radius: Tokens.Space.s)
            } else {
                Tokens.AppColor.assistantBubble
            }
        }
        .task(id: file?.id) {
            guard let file, let path = await TelegramService.shared.localPath(file) else { return }
            image = NSImage(contentsOfFile: path)
        }
    }
}

/// Voice or music: play/pause, the voice's bars (or the track name), the time.
struct TelegramAudioRow: View {
    let message: Int64
    let file: TelegramService.FileRef
    let duration: Int
    let bars: [Int]
    let title: String?
    /// Inside the owner's own (lapis) bubble: white on blue.
    var onLapis = false
    var player = TelegramPlayer.shared

    var body: some View {
        let mine = player.playing == message
        HStack(spacing: Tokens.Space.s) {
            Button { player.toggle(message, file: file) } label: {
                Image(systemName: mine && player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(Tokens.Text.largeTitle).foregroundStyle(onLapis ? Tokens.AppColor.userText : Tokens.AppColor.highlight)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(mine && player.isPlaying ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                if let title {
                    Text(title).font(Tokens.Text.body).foregroundStyle(onLapis ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary).lineLimit(1)
                } else {
                    VoiceBars(bars: bars, played: mine ? player.progress : 0, onLapis: onLapis)
                }
                Text(mine ? "\(TelegramService.clock(player.elapsed)) / \(TelegramService.clock(duration))" : TelegramService.clock(duration))
                    .font(Tokens.Text.caption).foregroundStyle(onLapis ? Tokens.AppColor.userTextSecondary : Tokens.AppColor.textSecondary)
            }
        }
        .frame(width: Tokens.AppSize.voiceWidth, alignment: .leading)
    }
}

/// A voice message's loudness bars (Telegram's own waveform); the played part is darker.
private struct VoiceBars: View {
    let bars: [Int]
    let played: Double
    var onLapis = false

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Space.xxs / 2) {
            ForEach(Array(bars.enumerated()), id: \.offset) { i, v in
                Capsule()
                    .fill(Double(i) / Double(max(bars.count, 1)) < played
                          ? (onLapis ? Tokens.AppColor.userText : Tokens.AppColor.highlight)
                          : (onLapis ? Tokens.AppColor.userTextSecondary : Tokens.AppColor.textSecondary))
                    .frame(width: Tokens.Space.xxs, height: max(Tokens.Space.xxs, Tokens.AppSize.voiceBars * CGFloat(v) / 31))
            }
        }
        .frame(height: Tokens.AppSize.voiceBars)
    }
}

/// A file: its name and size; a click downloads and opens it, the menu shows it in Finder.
struct TelegramFileRow: View {
    let file: TelegramService.FileRef
    let name: String
    var onLapis = false
    @State private var loading = false

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: loading ? "arrow.down.circle" : (file.path == nil ? "arrow.down.circle.fill" : "doc.fill"))
                .font(Tokens.Text.title)
                .foregroundStyle(onLapis ? Tokens.AppColor.userText : Tokens.AppColor.highlight)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(name).font(Tokens.Text.body).foregroundStyle(onLapis ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary)
                    .lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                    .font(Tokens.Text.caption).foregroundStyle(onLapis ? Tokens.AppColor.userTextSecondary : Tokens.AppColor.textSecondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { fetch { NSWorkspace.shared.open($0) } }
        .contextMenu {
            Button("Show in Finder") { fetch { NSWorkspace.shared.activateFileViewerSelecting([$0]) } }
        }
    }

    private func fetch(_ then: @escaping (URL) -> Void) {
        loading = true
        Task {
            let path = await TelegramService.shared.localPath(file, priority: 32)
            loading = false
            if let path { then(URL(fileURLWithPath: path)) }
        }
    }
}

/// Plays one voice or audio at a time, like Telegram.
@MainActor
@Observable
final class TelegramPlayer {
    static let shared = TelegramPlayer()
    private(set) var playing: Int64?
    private(set) var isPlaying = false
    private(set) var progress = 0.0
    private(set) var elapsed = 0
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var ticks: Task<Void, Never>?

    func toggle(_ message: Int64, file: TelegramService.FileRef) {
        if playing == message, let player {
            if isPlaying { player.pause() } else { player.play() }
            isPlaying.toggle()
            return
        }
        stop()
        playing = message
        Task {
            guard let path = await TelegramService.shared.localPath(file, priority: 32), playing == message else { return }
            let player = AVPlayer(url: URL(fileURLWithPath: path))
            self.player = player
            player.play()
            isPlaying = true
            ticks = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    self?.tick()
                }
            }
        }
    }

    private func tick() {
        guard let player, let item = player.currentItem else { return }
        let now = CMTimeGetSeconds(player.currentTime())
        let total = CMTimeGetSeconds(item.duration)
        elapsed = Int(now.isFinite ? now : 0)
        progress = total.isFinite && total > 0 ? min(1, now / total) : 0
        if progress >= 1 { stop() }
    }

    func stop() {
        ticks?.cancel()
        player?.pause()
        player = nil
        playing = nil
        isPlaying = false
        progress = 0
        elapsed = 0
    }
}
