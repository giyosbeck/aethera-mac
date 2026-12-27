import SwiftUI

/// The Studio's first page: Aethera itself, a line to write to it, the tools, a place to drop a file, and what was made last.
struct HomePage: View {
    @Bindable var state: AppWindowState
    private let columns = [GridItem(.adaptive(minimum: Tokens.AppSize.toolTile), spacing: Tokens.Space.m, alignment: .top)]
    private static let latest = 4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.xl) {
                StudioHero(look: state.settings.look)
                if state.conversations.canType {
                    GlassComposer(prompt: "Message Aethera — the answer comes as text",
                                  busy: state.conversations.pending != nil, send: state.ask)
                }
                tools
                DropZone(symbol: "square.and.arrow.down", title: "Drop a file here",
                         detail: "A video or audio file becomes subtitles, an Excel or CSV table becomes a dashboard.",
                         choose: { state.make(from: StudioMaker.choose([.media, .table])) },
                         take: state.make)
                MakerProblem(maker: state.maker)
                if !state.works.isEmpty { latestWorks }
            }
            .padding(.horizontal, Tokens.Space.xl).padding(.bottom, Tokens.Space.xl)
            .frame(maxWidth: Tokens.AppSize.pageMaxWidth)
            .frame(maxWidth: .infinity)
        }
    }

    private var tools: some View {
        GlassGroup {
            LazyVGrid(columns: columns, spacing: Tokens.Space.m) {
                ToolTile(symbol: "waveform", title: "Talk to Aethera", detail: "Ask out loud, hear the answer",
                         action: state.actions.talk)
                ToolTile(symbol: "mic", title: "Dictate", detail: "Speak, and the text appears in any app") {
                    state.section = .dictations
                }
                ToolTile(symbol: "film.stack", title: "Video", detail: "Your footage or a topic becomes a finished video") {
                    state.section = .video
                }
                ToolTile(symbol: "captions.bubble", title: "Subtitles", detail: "From a video or audio file") {
                    state.section = .subtitles
                }
                ToolTile(symbol: "chart.bar.doc.horizontal", title: "Dashboard", detail: "From an Excel or CSV table") {
                    state.section = .dashboards
                }
            }
        }
    }

    private var latestWorks: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            HStack {
                Text("Latest works").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("All works") { state.section = .works }.buttonStyle(.glassSecondary)
            }
            ForEach(state.works.prefix(Self.latest)) { WorkRow(work: $0) }
        }
    }
}

/// Aethera's character beside a greeting.
private struct StudioHero: View {
    let look: VisiCharacter
    @Environment(\.calendar) private var calendar

    var body: some View {
        let side = Tokens.AppSize.hero
        HStack(spacing: Tokens.Space.l) {
            FaceStill(scene: FaceScene(look: look), place: .picture(side: side))
                .frame(width: side, height: side)
                .clipShape(Circle())
                .glassSurface(.pane, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(NotchGreeting.hello(hour: calendar.component(.hour, from: .now)))
                    .font(Tokens.Text.largeTitle).foregroundStyle(Tokens.AppColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("What shall we make?").font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textSecondary)
            }
        }
    }
}
