import SwiftUI
import UniformTypeIdentifiers

/// The two ways to a video.
enum VideoSide: CaseIterable, Identifiable {
    case edit, create
    var id: Self { self }

    var title: String {
        switch self {
        case .edit: String(localized: "Edit footage")
        case .create: String(localized: "Create from a topic")
        }
    }

    var symbol: String { self == .edit ? "scissors" : "sparkles" }
}

/// The Video page: what to make and from what, the videos being made, and every style; or the editor, once one is open.
struct VideoPage: View {
    @Bindable var state: AppWindowState
    @State private var group: StyleFilter = .all

    var body: some View {
        if let project = state.videos.opened {
            VideoEditorPage(project: project, videos: state.videos)
        } else {
            StudioPage(title: "Video", subtitle: state.videoSide == .edit ? "Give your footage, pick a style, and watch it being edited."
                                                                         : "Give a topic, pick a look, and Aethera writes, speaks and draws the video.",
                       width: Tokens.Video.pageWidth) {
                GlassTabs(tabs: VideoSide.allCases, selection: $state.videoSide, title: \.title, symbol: \.symbol)
                switch state.videoSide {
                case .edit:
                    VideoOrderCard(order: $state.order, start: start)
                    if !state.videos.projects.isEmpty { VideoList(videos: state.videos) }
                    styles
                case .create: FilmDesk(state: state)
                }
            }
            .task { state.videos.load() }
        }
    }

    private func start() {
        state.videos.start(state.order)
        state.order = VideoOrder()
    }

    @ViewBuilder private var styles: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Text("Styles").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary).accessibilityAddTraits(.isHeader)
                Text("Pick one or several. Point at a card to see it move.").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            ScrollView(.horizontal) { GlassTabs(tabs: StyleFilter.all_, selection: $group, title: \.title) }
                .scrollIndicators(.never).scrollClipDisabled()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Tokens.Video.card.width), spacing: Tokens.Space.l, alignment: .top)], spacing: Tokens.Space.l) {
            ForEach(StyleCard.all.filter { group.takes($0) }) { card in
                StyleCardView(card: card, chosen: state.order.styles.contains(card.id)) { state.order.toggle(card) }
            }
        }
    }
}

/// "All" and the groups of styles.
enum StyleFilter: Hashable, Identifiable {
    case all
    case group(StyleCard.Group)
    var id: Self { self }

    static let all_: [StyleFilter] = [.all] + StyleCard.Group.allCases.map { .group($0) }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .group(let group): group.title
        }
    }

    func takes(_ card: StyleCard) -> Bool {
        switch self {
        case .all: true
        case .group(let group): card.group == group
        }
    }
}

extension VideoOrder {
    mutating func toggle(_ card: StyleCard) {
        if styles.contains(card.id) { styles.removeAll { $0 == card.id } } else { styles.append(card.id) }
        if !canSplit { count = .one }
    }
}

/// Tier 3 — what the person gives and asks: files or links, styles, how many, a wish, music, and the button.
private struct VideoOrderCard: View {
    @Binding var order: VideoOrder
    let start: () -> Void
    @State private var link = ""

    var body: some View {
        if order.inputs.isEmpty {
            DropZone(symbol: "film.stack", title: "Drop your videos here", detail: "One or many. They stay where they are; Aethera only reads them.",
                     choose: choose) { order.add($0) }
        }
        GlassCard(spacing: Tokens.Space.m) {
            if !order.inputs.isEmpty { inputs }
            GlassField("Or paste a YouTube link", text: $link, symbol: "link")
                .onChange(of: link) { _, text in take(text) }
            if link.count > 12, VideoLink(link) == nil { SettingNote("This isn't a link to a YouTube video.") }
            if !order.cards.isEmpty { chosen }
            questions
            GlassField("Anything special? For example: only the part about prices", text: $order.wanted, symbol: "text.bubble")
            HStack(spacing: Tokens.Space.m) {
                MusicButton(music: $order.music)
                Spacer()
                Button(button, action: start).buttonStyle(.glassPrimary).controlSize(.extraLarge).disabled(!order.ready)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            SettingNote(order.inputs.contains { if case .link = $0 { true } else { false } }
                ? "Use your own videos, or ones you have permission for. The first link also fetches a small downloader."
                : "Picture and sound stay on this Mac. The AI you connected gets only the words that were said.")
        }
        .dropDestination(for: URL.self) { urls, _ in
            order.add(urls)
            return true
        }
    }

    private var inputs: some View {
        FlowRow {
            ForEach(order.inputs) { input in
                Chip(text: input.name, symbol: { if case .link = input { "play.rectangle" } else { "film" } }()) {
                    order.inputs.removeAll { $0 == input }
                }
            }
            Button("Add more…", action: choose).buttonStyle(.glassSecondary)
        }
    }

    private var chosen: some View {
        FlowRow {
            ForEach(order.cards) { card in Chip(text: String(localized: card.title), symbol: "wand.and.stars") { order.toggle(card) } }
        }
    }

    @ViewBuilder private var questions: some View {
        if order.canSplit {
            SettingRow("How many videos from each?") {
                GlassTabs(tabs: CountChoice.allCases, selection: Binding(get: { CountChoice(order.count) }, set: { order.count = $0.count }), title: \.title)
            }
        }
        if order.inputs.count > 1 { SettingToggle("Join all files into one video", isOn: $order.together) }
    }

    private var button: String {
        switch order.total {
        case nil: String(localized: "Make the videos")
        case 0, 1: String(localized: "Make the video")
        case .some(let n): String(localized: "Make \(n) videos")
        }
    }

    private func choose() { order.add(VideoPanels.videos()) }

    private func take(_ text: String) {
        guard let found = VideoLink(text) else { return }
        order.add([found.url])
        link = ""
    }

    private enum CountChoice: Int, CaseIterable, Identifiable {
        case one = 1, three = 3, five = 5, ten = 10, all = 0
        var id: Self { self }

        init(_ count: VideoOrder.Count) {
            switch count {
            case .one: self = .one
            case .some(let n): self = CountChoice(rawValue: n) ?? .three
            case .all: self = .all
            }
        }

        var count: VideoOrder.Count { self == .one ? .one : self == .all ? .all : .some(rawValue) }
        var title: String { self == .all ? String(localized: "Every good moment") : rawValue.formatted() }
    }
}

/// Tier 1 — music for the video: choose it, or take it away.
struct MusicButton: View {
    @Binding var music: URL?

    var body: some View {
        HStack(spacing: Tokens.Space.xs) {
            Button(music.map { $0.deletingPathExtension().lastPathComponent } ?? String(localized: "Add music…"), systemImage: "music.note") {
                music = VideoPanels.music() ?? music
            }
            .buttonStyle(.glassSecondary)
            if music != nil { RowButton(symbol: "xmark", label: "Remove the music") { music = nil } }
        }
    }
}

/// The Mac's own file choosers of the video desk.
@MainActor
enum VideoPanels {
    static func videos() -> [URL] {
        choose([.movie, .video] + MediaAudio.otherMediaExtensions.compactMap { UTType(filenameExtension: $0) }, many: true)
    }

    static func music() -> URL? { choose([.audio], many: false).first }

    private static func choose(_ types: [UTType], many: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = many
        return panel.runModal() == .OK ? panel.urls : []
    }
}

/// The videos asked for: what is being made now, what waits, what is ready.
struct VideoList: View {
    let videos: VideoQueue
    @State private var all = false
    private static let few = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                Text("Your videos").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary).accessibilityAddTraits(.isHeader)
                Spacer()
                if videos.projects.count > Self.few {
                    Button(all ? "Show fewer" : "Show all") { all.toggle() }.buttonStyle(.glassSecondary)
                }
            }
            ForEach(all ? videos.projects : Array(videos.projects.prefix(max(Self.few, videos.projects.filter { $0.stage.isWorking || $0.stage == .waiting }.count)))) {
                VideoRow(project: $0, videos: videos)
            }
        }
    }
}

private struct VideoRow: View {
    let project: VideoProject
    let videos: VideoQueue

    var body: some View {
        ContentRow {
            HStack(spacing: Tokens.Space.m) {
                Poster(id: project.id, ready: project.file != nil)
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(project.name).font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    Text(caption).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(2)
                    if let done = project.stage.progress { ProgressView(value: done).tint(Tokens.AppColor.highlight) }
                }
                Spacer(minLength: Tokens.Space.s)
                if project.edit != nil { Button("Open") { videos.open = project.id }.buttonStyle(.glassSecondary) }
                if let file = project.file {
                    RowButton(symbol: "folder", label: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
                if project.stage.isWorking || project.stage == .waiting {
                    RowButton(symbol: "stop.circle", label: "Stop") { videos.cancel(project) }
                } else {
                    RowButton(symbol: "trash", label: "Remove from the list") { videos.remove(project) }
                }
            }
        }
        .onDrag { project.file.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
    }

    private var caption: String {
        let length = project.edit.map { EditOp.time($0.seconds) }
        return [project.stage.title, project.stage == .ready ? length : nil, project.style].compactMap(\.self).joined(separator: " · ")
    }
}

/// A frame of the finished video.
private struct Poster: View {
    let id: UUID
    let ready: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Tokens.Glass.inset
            if let image { Image(nsImage: image).resizable().scaledToFill() } else {
                Image(systemName: "film").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.highlight)
            }
        }
        .frame(width: Tokens.Video.poster.width, height: Tokens.Video.poster.height)
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous))
        .accessibilityHidden(true)
        .task(id: ready) { image = NSImage(contentsOf: VideoStore.poster(id)) }
    }
}

extension VideoProject.Stage {
    /// What is happening, in a few words.
    var title: String {
        switch self {
        case .waiting: String(localized: "In line")
        case .fetching(let p): String(localized: "Downloading… \(Int(p * 100))%")
        case .opening: String(localized: "Opening…")
        case .hearing(let p): String(localized: "Listening… \(Int(p * 100))%")
        case .looking: String(localized: "Looking for faces…")
        case .writing: String(localized: "Writing the script…")
        case .voicing(let p): String(localized: "Recording the voice… \(Int(p * 100))%")
        case .drawing(let p): String(localized: "Drawing the scenes… \(Int(p * 100))%")
        case .thinking: String(localized: "The AI is choosing…")
        case .editing: String(localized: "Editing…")
        case .ready: String(localized: "Ready")
        case .saving(let p): String(localized: "Saving… \(Int(p * 100))%")
        case .failed(let why): why
        case .stopped: String(localized: "Stopped.")
        }
    }

    var progress: Double? {
        switch self {
        case .fetching(let p), .opening(let p), .hearing(let p), .voicing(let p), .drawing(let p), .saving(let p): p
        default: nil
        }
    }
}

/// Tier 1 — something chosen, with a cross to take it back (none: it can't be).
struct Chip: View {
    let text: String
    let symbol: String
    var remove: (() -> Void)?

    var body: some View {
        HStack(spacing: Tokens.Space.xs) {
            Image(systemName: symbol).foregroundStyle(Tokens.AppColor.highlight).accessibilityHidden(true)
            Text(text).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
            if let remove {
                Button(action: remove) { Image(systemName: "xmark.circle.fill").foregroundStyle(Tokens.AppColor.textSecondary) }
                    .buttonStyle(.plain).accessibilityLabel("Remove \(text)")
            }
        }
        .fixedSize()
        .font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
        .padding(.horizontal, Tokens.Space.m).frame(height: Tokens.Size.button)
        .background(Tokens.Glass.selected, in: Capsule())
    }
}

/// Tier 0 — chips side by side, going on in the next line when a line is full.
struct FlowRow: Layout {
    var spacing = Tokens.Space.s

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(subviews, proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .unspecified)
        }
    }

    private func place(_ views: Subviews, _ width: CGFloat) -> [CGRect] {
        var at = CGPoint.zero, line: CGFloat = 0
        return views.map { view in
            let size = view.sizeThatFits(.unspecified)
            if at.x > 0, at.x + size.width > width { at = CGPoint(x: 0, y: at.y + line + spacing); line = 0 }
            defer { at.x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: at, size: size)
        }
    }
}
