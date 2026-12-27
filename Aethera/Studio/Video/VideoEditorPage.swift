import AVFoundation
import SwiftUI

/// The editor: the video playing, the timeline under it, and beside it the steps as they happen, the text and the look.
struct VideoEditorPage: View {
    @Bindable var project: VideoProject
    let videos: VideoQueue
    @State private var tab: EditorTab

    init(project: VideoProject, videos: VideoQueue) {
        (self.project, self.videos) = (project, videos)
        _tab = State(initialValue: project.film == nil ? .steps : .scenes)
    }

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            header
            HStack(alignment: .top, spacing: Tokens.Space.m) {
                VStack(spacing: Tokens.Space.m) {
                    stage
                    transport
                }
                panel.frame(width: Tokens.Video.panel)
            }
            VideoTimeline(project: project)
        }
        .padding(.horizontal, Tokens.Space.l).padding(.bottom, Tokens.Space.l)
        .onAppear { project.show() }
        .onDisappear { project.hide() }
    }

    private var working: Bool { project.stage.isWorking || project.asking }

    private var header: some View {
        HStack(spacing: Tokens.Space.m) {
            Button("All videos", systemImage: "chevron.left") { videos.open = nil }.buttonStyle(.glassSecondary)
            VStack(alignment: .leading, spacing: 0) {
                Text(project.name).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Text(caption).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary).lineLimit(1)
            }
            Spacer(minLength: Tokens.Space.s)
            if let done = project.stage.progress { ProgressView(value: done).frame(width: 120).tint(Tokens.AppColor.highlight) }
            else if working { ProgressView().controlSize(.small) }
            if project.stage.isWorking {
                Button("Stop") { videos.cancel(project) }.buttonStyle(.glassSecondary)
            } else if videos.canRetry(project) {
                Button("Try again", systemImage: "arrow.clockwise") { videos.retry(project) }.buttonStyle(.glassPrimary)
            } else {
                if let file = project.file {
                    Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }.buttonStyle(.glassSecondary)
                }
                Button("Save the video", systemImage: "square.and.arrow.down") { videos.saveAgain(project) }
                    .buttonStyle(.glassPrimary).keyboardShortcut("s").disabled(project.asking || !project.isOpen)
            }
        }
    }

    private var caption: String {
        return [project.stage.title, project.style].compactMap(\.self).joined(separator: " · ")
    }

    // MARK: Picture

    private var stage: some View {
        ZStack {
            PlayerSurface(player: project.player)
            if !project.isOpen {
                VStack(spacing: Tokens.Space.m) {
                    if let symbol = project.stage.symbol { Image(systemName: symbol).font(Tokens.Text.largeTitle) } else { ProgressView().controlSize(.large) }
                    Text(project.stage.title).font(Tokens.Text.body)
                }
                .foregroundStyle(Tokens.Video.onPicture).environment(\.colorScheme, .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Tokens.Video.player, in: shape)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture { project.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The video")
        .accessibilityValue(project.playing ? "Playing" : "Paused")
        .accessibilityAction { project.toggle() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous) }

    private var transport: some View {
        HStack(spacing: Tokens.Space.s) {
            RowButton(symbol: "arrow.uturn.backward", label: "Undo", action: project.undo)
                .keyboardShortcut("z").disabled(project.history?.canUndo != true || working)
            RowButton(symbol: "arrow.uturn.forward", label: "Redo", action: project.redo)
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(project.history?.canRedo != true || working)
            Spacer()
            Clock(project: project)
            Button(action: project.toggle) {
                Image(systemName: project.playing ? "pause.fill" : "play.fill").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.userText)
                    .frame(width: Tokens.Glass.field, height: Tokens.Glass.field).background(Tokens.Glass.tint, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(project.playing ? "Pause" : "Play")
            Text(EditOp.time(project.edit?.seconds ?? 0)).font(Tokens.Text.body.monospacedDigit()).foregroundStyle(Tokens.AppColor.textSecondary)
                .frame(minWidth: 44, alignment: .leading)
            Spacer()
            RowButton(symbol: "scissors", label: "Split here (B)") { project.apply([.split(at: project.time)]) }
                .keyboardShortcut("b", modifiers: []).disabled(working)
            RowButton(symbol: "trash", label: "Remove the chosen piece") { if let id = project.selected { project.apply([.removeClip(id)]) } }
                // `.delete` is another code than the one the ⌫ key sends.
                .keyboardShortcut("\u{7F}", modifiers: []).disabled(project.selected == nil || working)
        }
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: Tokens.Space.s) {
            GlassTabs(tabs: EditorTab.allCases.filter { $0 != .scenes || project.film != nil }, selection: $tab, title: \.title)
            Group {
                switch tab {
                case .scenes: VideoScenes(project: project, videos: videos)
                case .steps: VideoSteps(project: project)
                case .text: VideoWords(project: project)
                case .look: VideoLookPanel(project: project)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.onGlass, true)
            .glassSurface(.pane, in: shape)
        }
    }
}

private enum EditorTab: CaseIterable, Identifiable {
    case scenes, steps, text, look
    var id: Self { self }

    var title: String {
        switch self {
        case .scenes: String(localized: "Scenes")
        case .steps: String(localized: "Steps")
        case .text: String(localized: "Text")
        case .look: String(localized: "Look")
        }
    }
}

/// The moment on screen; a view of its own, so the page isn't drawn anew twenty times a second.
private struct Clock: View {
    let project: VideoProject

    var body: some View {
        Text(EditOp.time(project.time)).font(Tokens.Text.body.monospacedDigit()).foregroundStyle(Tokens.AppColor.textPrimary)
            .frame(minWidth: 44, alignment: .trailing)
    }
}

/// AVPlayer's picture alone: the buttons are ours.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    final class Surface: NSView {
        let layerOfPlayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerOfPlayer.videoGravity = .resizeAspect
            layer?.addSublayer(layerOfPlayer)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layerOfPlayer.frame = bounds
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.layerOfPlayer.player = player
        return view
    }

    func updateNSView(_ view: Surface, context: Context) { if view.layerOfPlayer.player !== player { view.layerOfPlayer.player = player } }
}

/// Every step, whoever made it, and a line to ask for the next one.
private struct VideoSteps: View {
    let project: VideoProject
    @State private var wish = ""

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                        ForEach(Array((project.history?.steps ?? []).enumerated()).dropFirst(), id: \.element.id) { i, step in
                            row(step, done: i <= project.history?.at ?? 0)
                        }
                        if let note = project.note { said(note) }
                        if project.asking || project.stage == .thinking {
                            Label("The AI is thinking…", systemImage: "sparkles").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                                .padding(Tokens.Space.s)
                        }
                        Color.clear.frame(height: 1).id(Self.end)
                    }
                    .padding(Tokens.Space.s)
                }
                .onChange(of: project.history?.steps.count) { scroll.scrollTo(Self.end) }
            }
            GlassField("What should change?", text: $wish, symbol: "sparkles").onSubmit(ask)
                .disabled(project.asking || project.stage.isWorking || !project.isOpen)
                .padding([.horizontal, .bottom], Tokens.Space.s)
        }
    }

    private static let end = "end"

    private func ask() {
        let words = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        wish = ""
        project.ask(words)
    }

    private func said(_ note: String) -> some View {
        Text(note).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).fixedSize(horizontal: false, vertical: true)
            .padding(Tokens.Space.m).frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Glass.selected, in: RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous))
            .textSelection(.enabled)
    }

    private func row(_ step: EditHistory.Step, done: Bool) -> some View {
        Button { project.go(to: step.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s) {
                Image(systemName: step.byAI ? "sparkles" : "hand.point.up.left").font(Tokens.Text.caption)
                    .foregroundStyle(step.byAI ? Tokens.AppColor.highlight : Tokens.AppColor.textSecondary).accessibilityHidden(true)
                Text(step.line).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.s).padding(.vertical, Tokens.Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(done ? 1 : 0.4)
        .disabled(project.asking || project.stage.isWorking)
        .accessibilityHint("Go back to this step")
    }
}

/// The video as text: a phrase that is crossed out is out of the video.
private struct VideoWords: View {
    let project: VideoProject
    @State private var phrases: [Phrase] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                if phrases.isEmpty {
                    Text("No speech was heard in this video.").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary).padding(Tokens.Space.s)
                }
                ForEach(phrases, id: \.id) { row($0) }
            }
            .padding(Tokens.Space.s)
        }
        .task(id: project.isOpen) { phrases = Phrases.split(project.context, sources: project.edit?.sources.map(\.id) ?? []) }
    }

    private func row(_ p: Phrase) -> some View {
        let at = project.edit?.timeline(of: (p.start + p.end) / 2, in: p.source)
        return HStack(alignment: .top, spacing: Tokens.Space.xs) {
            Button { if at != nil, let start = project.edit?.timeline(of: p.start + 0.02, in: p.source) ?? at { project.seek(start) } } label: {
                Text(p.text).font(Tokens.Text.body).strikethrough(at == nil).foregroundStyle(at == nil ? Tokens.AppColor.textSecondary : Tokens.AppColor.textPrimary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let at, project.film == nil {
                let drawn = project.edit?.shownInserts.first { $0.range.contains(at) }
                RowButton(symbol: drawn == nil ? "paintbrush.pointed" : "paintbrush.pointed.fill", label: drawn == nil ? "Draw a picture here" : "Remove the drawing") {
                    if let drawn { project.apply([.removeInsert(drawn.insert.id)]) } else { project.draw(p) }
                }
                .disabled(project.asking || project.stage.isWorking)
            }
            RowButton(symbol: at == nil ? "arrow.uturn.backward" : "scissors", label: at == nil ? "Put it back" : "Cut it out") {
                project.apply([at == nil ? .restoreWords(source: p.source, from: p.from, to: p.to) : .cutWords(source: p.source, from: p.from, to: p.to)])
            }
            .disabled(project.asking || project.stage.isWorking)
        }
        .padding(.leading, Tokens.Space.s)
    }
}
