import SwiftUI
import UniformTypeIdentifiers

/// Hover (or swipe down on) the idle notch: two tabs in the notch's "ears" — Now (player, next event, timers,
/// Talk to Aethera) and Shelf (files kept on the notch). The battery sits in the right ear.
struct NotchHomeView: View {
    let model: NotchModel
    let home: NotchHome

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            ears
            Group {
                switch model.tab {
                case .now: nowTab
                case .shelf: NotchShelfView(model: model)
                case .research: NotchResearchView(model: model)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, Tokens.Space.islandSide)
        .padding(.top, Tokens.Space.xs)
        .padding(.bottom, Tokens.Space.islandBottom)
        .task { await home.poll() }
    }

    /// Tabs left of the camera; Aethera's character right beside it (where the closed notch keeps it) and the battery
    /// right of the camera — the strip beside the hardware notch. Fixed ears, so the mark sits next to the camera.
    private var ears: some View {
        let ear = (Tokens.Size.home.width - 2 * Tokens.Space.islandSide - model.collapsedSize.width) / 2
        return HStack(spacing: 0) {
            HStack(spacing: Tokens.Space.xs) {
                NotchButton(symbol: "music.note.house", role: model.tab == .now ? .primary : .plain) { model.tab = .now }
                NotchButton(symbol: "tray.full", role: model.tab == .shelf ? .primary : .plain) { model.tab = .shelf }
                NotchButton(symbol: model.research == nil ? "doc.text.magnifyingglass" : "magnifyingglass.circle.fill",
                            role: model.tab == .research ? .primary : .plain) { model.tab = .research }
                NotchButton(title: model.languageCode) { model.onLanguage?() }
                    .fixedSize()  // "MIX" on one line
            }
            .frame(width: ear, alignment: .leading)
            Color.clear.frame(width: model.collapsedSize.width)
            HStack {
                NotchButton(avatar: model.avatarMood) { model.onOpenApp?() }  // the character opens the Aethera window
                    .help("Open Aethera")
                Spacer(minLength: Tokens.Space.s)
                if let b = home.battery {
                    Label("\(b.level)%", systemImage: b.charging ? "battery.100.bolt" : PowerWatcher.symbol(b.level))
                        .font(Tokens.Font.caption)
                        .foregroundStyle(b.level <= 15 && !b.charging ? Tokens.Color.danger : Tokens.Color.textSecondary)
                }
            }
            .frame(width: ear)
        }
        .frame(height: model.collapsedSize.height)
    }

    private var nowTab: some View {
        HStack(alignment: .top, spacing: Tokens.Space.m) {
            NotchPlayer(model: model, home: home)
                .frame(width: 310)
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                event
                timers
                Spacer(minLength: 0)
                HStack(spacing: Tokens.Space.xs) {
                    NotchButton(mark: true, title: String(localized: "Talk to Aethera")) { model.onTalk?() }.fixedSize()
                    notesButton.fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Notes: record this call or meeting (Stop while it records; the note's progress while it is written).
    @ViewBuilder
    private var notesButton: some View {
        if let n = model.notes, n.recording {
            NotchButton(symbol: "stop.fill", title: String(localized: "Stop"), role: .danger) { model.onNotes?() }
                .help("Stop recording and write the note")
        } else if let n = model.notes {
            Label("\(Int(n.progress * 100))%", systemImage: "doc.text")
                .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                .help(NotesPhase.shown(n.step))
        } else {
            NotchButton(symbol: "waveform.badge.mic") { model.onNotes?() }
                .help("Record this call or meeting into notes — tell the others they are recorded")
        }
    }

    private var event: some View {
        NotchWidget {
            if let e = home.nextEvent {
                HStack {
                    Label(e.time, systemImage: "calendar").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.accent)
                    Spacer(minLength: 0)
                    if let join = e.joinURL {
                        NotchButton(title: String(localized: "Join"), role: .primary) { NSWorkspace.shared.open(join) }
                    }
                }
                Text(e.title).font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1)
            } else {
                Label("No more events today", systemImage: "calendar")
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var timers: some View {
        if !model.timerEnds.isEmpty {
            NotchWidget {
                ForEach(model.timerEnds.filter { $0 > .now }.prefix(2), id: \.self) { end in
                    HStack(spacing: Tokens.Space.xs) {
                        Image(systemName: "timer").foregroundStyle(Tokens.Color.accent)
                        Text(timerInterval: Date.now...end, countsDown: true).font(Tokens.Font.mono)
                            .foregroundStyle(Tokens.Color.textPrimary)
                        Spacer(minLength: 0)
                        NotchButton(symbol: "xmark") { model.onCancelTimer?(end) }
                    }
                }
            }
        }
    }
}

/// Artwork, title, a progress bar you can drag to seek, and the controls — straight to Spotify/Music.
struct NotchPlayer: View {
    let model: NotchModel
    let home: NotchHome

    var body: some View {
        NotchWidget(fill: true) {
            if let t = model.track {
                HStack(alignment: .top, spacing: Tokens.Space.m) {
                    artwork
                    VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                        Text(t.title).font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1)
                        Text(t.artist.isEmpty ? t.app : t.artist)
                            .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                        HStack(spacing: Tokens.Space.xs) {
                            NotchButton(symbol: "backward.fill") { home.media("previous") }
                            NotchButton(symbol: t.playing ? "pause.fill" : "play.fill") { home.media("toggle") }
                            NotchButton(symbol: "forward.fill") { home.media("next") }
                        }
                    }
                }
                Spacer(minLength: 0)
                if t.duration > 0 { NotchProgress(track: t) { model.onSeek?($0) } }
            } else if let app = home.playerNeedsPermission {
                Label(app, systemImage: "music.note").font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary)
                Text("Show what's playing?").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                NotchButton(title: String(localized: "Allow")) { home.allowPlayer() }
            } else {
                Label("Nothing playing", systemImage: "music.note")
                    .font(Tokens.Font.body).foregroundStyle(Tokens.Color.textSecondary)
                NotchButton(symbol: "play.fill") { home.media("play") }
            }
        }
    }

    @ViewBuilder
    private var artwork: some View {
        if let image = model.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: Tokens.Size.artwork, height: Tokens.Size.artwork)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.artwork, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: Tokens.Radius.artwork, style: .continuous)
                .fill(Tokens.Color.surfaceHover)
                .frame(width: Tokens.Size.artwork, height: Tokens.Size.artwork)
                .overlay(Image(systemName: "music.note").font(Tokens.Font.title).foregroundStyle(Tokens.Color.textSecondary))
        }
    }
}

/// Elapsed / remaining with a bar that follows the song (redrawn once a second) and seeks when dragged.
struct NotchProgress: View {
    let track: NotchModel.Track
    let onSeek: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let pos = dragging ?? track.position(at: context.date)
            VStack(spacing: 2) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Tokens.Color.surfaceHover)
                        Capsule().fill(Tokens.Color.textPrimary)
                            .frame(width: geo.size.width * CGFloat(pos / max(track.duration, 1)))
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragging = Double($0.location.x / geo.size.width).clamped * track.duration }
                        .onEnded { _ in
                            if let d = dragging { onSeek(d) }
                            dragging = nil
                        })
                }
                .frame(height: 4)
                HStack {
                    Text(Self.clock(pos))
                    Spacer()
                    Text("-" + Self.clock(max(0, track.duration - pos)))
                }
                .font(Tokens.Font.caption.monospacedDigit())
                .foregroundStyle(Tokens.Color.textSecondary)
            }
        }
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

private extension Double {
    var clamped: Double { Swift.min(1, Swift.max(0, self)) }
}

/// A rounded panel inside the notch home view.
struct NotchWidget<Content: View>: View {
    /// Stretch to the column's height (the player beside the right-hand column).
    var fill = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) { content() }
            .padding(.horizontal, Tokens.Space.m)
            .padding(.vertical, Tokens.Space.s + 2)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .background(Tokens.Color.surface, in: RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous))
    }
}
