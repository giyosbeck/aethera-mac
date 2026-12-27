import SwiftUI
import UniformTypeIdentifiers

/// Hover (or swipe down on) the idle notch: Aethera's character walks onto the stage at the left (AetheraFace), and beside
/// it are two tabs — Now (what plays, timers, Talk to Aethera) and Shelf (files kept on the notch).
struct NotchHomeView: View {
    let model: NotchModel
    let home: NotchHome
    @State private var targeted = false

    var body: some View {
        HStack(spacing: 0) {
            FaceStage(model: model).frame(width: Tokens.Size.stage)
            VStack(spacing: Tokens.Space.s) {
                ear
                Group {
                    switch model.tab {
                    case .now: NotchNowTab(model: model, home: home)
                    case .shelf: NotchShelfView(model: model, targeted: targeted)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.trailing, Tokens.Space.islandSide)
            .padding(.top, Tokens.Space.xs)
            .padding(.bottom, Tokens.Space.islandBottom)
        }
        .contentShape(Rectangle())
        .modifier(TakesFiles(model: model, targeted: $targeted))
        .task { await home.poll() }
    }

    /// Right of the camera: the tabs, the language and the battery (its number only where the notch leaves room).
    private var ear: some View {
        ViewThatFits(in: .horizontal) {
            earRow(level: true)
            earRow(level: false)
        }
        .frame(width: (Tokens.Size.home.width - model.collapsedSize.width) / 2 - Tokens.Space.islandSide - Tokens.Space.xs)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: model.collapsedSize.height)
    }

    private func earRow(level: Bool) -> some View {
        HStack(spacing: Tokens.Space.xs) {
            NotchButton(symbol: "face.smiling", role: model.tab == .now ? .primary : .plain) { model.tab = .now }
                .help("Now").accessibilityLabel("Now").accessibilityAddTraits(model.tab == .now ? .isSelected : [])
            NotchButton(symbol: "tray.full", role: model.tab == .shelf ? .primary : .plain) { model.tab = .shelf }
                .help("Shelf").accessibilityLabel("Shelf").accessibilityAddTraits(model.tab == .shelf ? .isSelected : [])
            NotchButton(title: model.languageCode) { model.onLanguage?() }
                .fixedSize()  // "MIX" on one line
            Spacer(minLength: 0)
            if let b = home.battery {
                HStack(spacing: Tokens.Space.xs) {
                    Image(systemName: b.charging ? "battery.100.bolt" : PowerWatcher.symbol(b.level))
                    if level { Text(verbatim: "\(b.level)%") }
                }
                .font(Tokens.Font.caption)
                .foregroundStyle(b.level <= NotchContext.lowBattery && !b.charging ? Tokens.Color.danger : Tokens.Color.textSecondary)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(b.level)%"))
            }
        }
    }
}

/// Where the character stands while the notch is open (it is drawn over this by AetheraFace). A click talks to Aethera;
/// stroking it with the pointer pets it.
struct FaceStage: View {
    let model: NotchModel
    @State private var strokes: [(at: Date, length: CGFloat)] = []
    @State private var last: CGPoint?

    var body: some View {
        Button { model.onTalk?() } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help("Talk to Aethera")
            .accessibilityLabel("Talk to Aethera")
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): stroke(to: p)
                case .ended: last = nil
                }
            }
    }

    private func stroke(to p: CGPoint) {
        defer { last = p }
        guard let last else { return }
        let now = Date.now
        strokes = strokes.filter { now.timeIntervalSince($0.at) < Tokens.Face.petWithin } + [(now, hypot(p.x - last.x, p.y - last.y))]
        if strokes.reduce(0, { $0 + $1.length }) > Tokens.Face.petStroke {
            strokes = []
            model.pets += 1
        }
    }
}

/// What plays (or a greeting), the timers, and the way into a conversation.
struct NotchNowTab: View {
    let model: NotchModel
    let home: NotchHome

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            if model.track != nil || home.playerNeedsPermission != nil {
                NotchPlayer(model: model, home: home)
            } else if model.timerEnds.count < 2 {
                NotchGreeting()
            }
            timers
            Spacer(minLength: 0)
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: Tokens.Space.s) {
            NotchButton(mark: true, title: String(localized: "Talk to Aethera"), role: .primary) { model.onTalk?() }.fixedSize()
            Spacer(minLength: 0)
            if model.track == nil {
                NotchButton(symbol: "play.fill") { home.media("play") }.help("Play music").accessibilityLabel("Play music")
            }
            NotchButton(symbol: "theatermasks.fill") { model.onLook?() }.help("Change its look").accessibilityLabel("Change its look")
            NotchButton(symbol: "macwindow") { model.onOpenApp?() }.help("Open Aethera Studio").accessibilityLabel("Open Aethera Studio")
        }
    }

    @ViewBuilder
    private var timers: some View {
        let running = model.timerEnds.filter { $0 > .now }.sorted().prefix(2)
        if !running.isEmpty {
            HStack(spacing: Tokens.Space.s) {
                ForEach(running, id: \.self) { end in
                    NotchWidget {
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
}

/// Nothing plays: a word from the character instead.
struct NotchGreeting: View {
    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            Text(Self.hello(hour: calendar.component(.hour, from: .now))).font(Tokens.Text.title)
                .foregroundStyle(Tokens.Color.textPrimary)
            Text("Click me and say what you need.").font(Tokens.Font.body)
                .foregroundStyle(Tokens.Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Tokens.Space.s)
    }

    static func hello(hour: Int) -> LocalizedStringResource {
        switch hour {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        case 18..<23: "Good evening"
        default: "Still up?"
        }
    }
}

/// Artwork, title and controls in one row, and a progress bar you can drag to seek — straight to Spotify/Music.
struct NotchPlayer: View {
    let model: NotchModel
    let home: NotchHome

    var body: some View {
        NotchWidget {
            if let t = model.track {
                HStack(spacing: Tokens.Space.m) {
                    artwork
                    VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        Text(t.title).font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1)
                        Text(t.artist.isEmpty ? t.app : t.artist)
                            .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: Tokens.Space.xs) {
                        NotchButton(symbol: "backward.fill") { home.media("previous") }
                        NotchButton(symbol: t.playing ? "pause.fill" : "play.fill") { home.media("toggle") }
                        NotchButton(symbol: "forward.fill") { home.media("next") }
                    }
                }
                if t.duration > 0 { NotchProgress(track: t) { model.onSeek?($0) } }
            } else if let app = home.playerNeedsPermission {
                HStack {
                    VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        Label(app, systemImage: "music.note").font(Tokens.Font.body).foregroundStyle(Tokens.Color.textPrimary)
                        Text("Show what's playing?").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                    }
                    Spacer(minLength: 0)
                    NotchButton(title: String(localized: "Allow")) { home.allowPlayer() }
                }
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

/// A rounded panel inside the notch home view: a light fill with a thin edge, for the island under it is the glass.
struct NotchWidget<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) { content() }
            .padding(.horizontal, Tokens.Space.m)
            .padding(.vertical, Tokens.Space.s + 2)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Tokens.Color.surface, in: shape)
            .overlay(shape.strokeBorder(Tokens.Color.surfaceHover, lineWidth: Tokens.Glass.hairline))
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous) }
}
