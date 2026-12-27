import AppKit
import SwiftUI

/// Tier 3 — one finished work: open it, show it in Finder, or drag it straight into another app (a video editor).
struct WorkRow: View {
    let work: StudioWork

    var body: some View {
        ContentRow {
            HStack(spacing: Tokens.Space.m) {
                Image(systemName: work.kind.symbol).font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.highlight)
                    .frame(width: Tokens.AppSize.workIcon).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(work.name).font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    Text(caption).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: Tokens.Space.s)
                Button("Open") { NSWorkspace.shared.open(work.url) }.buttonStyle(.glassSecondary)
                RowButton(symbol: "folder", label: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([work.url])
                }
            }
        }
        .onDrag { NSItemProvider(contentsOf: work.url) ?? NSItemProvider() }
    }

    private var caption: String {
        let when = work.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        let folder = FileManager.default.displayName(atPath: work.url.deletingLastPathComponent().path)
        return [when, folder].joined(separator: " · ")
    }
}

/// Why the last file became nothing.
struct MakerProblem: View {
    let maker: StudioMaker

    var body: some View {
        if let problem = maker.problem {
            ContentRow {
                Label(problem, systemImage: "exclamationmark.circle").font(Tokens.Text.body)
                    .foregroundStyle(Tokens.AppColor.textPrimary)
            }
        }
    }
}

/// How many files wait behind the one being worked on.
private struct WaitingFiles: View {
    let count: Int

    var body: some View {
        if count > 0 { StatusPill(text: String(localized: "\(count) more waiting"), kind: .info) }
    }
}

/// The work made last, on top of the page that made it.
private struct JustMade: View {
    let maker: StudioMaker
    let kinds: Set<StudioWork.Kind>

    var body: some View {
        if let url = maker.made, let work = StudioWork(url), kinds.contains(work.kind) {
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                StatusPill(text: String(localized: "Ready"), kind: .ok)
                WorkRow(work: work)
            }
        }
    }
}

/// Subtitles or text from a video or audio file, and the ones made before.
struct SubtitlesPage: View {
    @Bindable var state: AppWindowState

    var body: some View {
        StudioPage(title: "Subtitles", subtitle: "Speech becomes text here on this Mac. The file is saved beside the video.") {
            if let job = state.maker.media {
                MediaJobCard(job: job, maker: state.maker, editVideo: state.editVideo)
            } else {
                DropZone(symbol: "film", title: "Drop a video or audio file here",
                         detail: "Subtitles with times (.srt), or the text only (.txt).",
                         choose: { state.make(from: StudioMaker.choose([.media])) }, take: state.make)
            }
            WaitingFiles(count: state.maker.waiting.count)
            MakerProblem(maker: state.maker)
            JustMade(maker: state.maker, kinds: [.subtitles, .text])
            let earlier = state.works.filter { [.subtitles, .text].contains($0.kind) && $0.url != state.maker.made?.standardizedFileURL }
            if !earlier.isEmpty {
                Text("Made before").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                ForEach(earlier) { WorkRow(work: $0) }
            }
        }
    }
}

/// The question about a video or audio file, then its progress, or what went wrong (the notch shelf's job, in the Studio).
private struct MediaJobCard: View {
    let job: ShelfMediaJob
    let maker: StudioMaker
    let editVideo: (URL) -> Void

    var body: some View {
        GlassCard(spacing: Tokens.Space.m) {
            HStack(spacing: Tokens.Space.m) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: job.url.path)).resizable()
                    .frame(width: Tokens.AppSize.workIcon, height: Tokens.AppSize.workIcon).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(job.url.lastPathComponent).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    Text(status).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                }
            }
            if case .working(let done) = job.phase { ProgressView(value: done).tint(Tokens.AppColor.highlight) }
            HStack(spacing: Tokens.Space.s) { actions }.controlSize(.large)
        }
    }

    private var status: String {
        switch job.phase {
        case .asking: String(localized: "Subtitles with times, or the text only?")
        case .working(let done): String(localized: "Turning speech into text… \(Int(done * 100))%")
        case .failed(let why): why
        }
    }

    @ViewBuilder private var actions: some View {
        switch job.phase {
        case .asking:
            Button("With times") { maker.write(.srt) }.buttonStyle(.glassPrimary)
            Button("Text only") { maker.write(.text) }.buttonStyle(.glassSecondary)
            Button("Edit the video") { editVideo(job.url) }.buttonStyle(.glassSecondary)
            Button("Cancel", action: maker.cancelMedia).buttonStyle(.glassSecondary)
        case .working: Button("Cancel", action: maker.cancelMedia).buttonStyle(.glassSecondary)
        case .failed: Button("Close", action: maker.cancelMedia).buttonStyle(.glassSecondary)
        }
    }
}

/// Dashboards from tables, and the ones made before.
struct DashboardsPage: View {
    @Bindable var state: AppWindowState

    var body: some View {
        StudioPage(title: "Dashboards", subtitle: "Key numbers, a chart and the table, on one page you can open in any browser.") {
            Button("Show folder") { NSWorkspace.shared.open(DashboardMaker.folder) }.buttonStyle(.glassSecondary)
                .disabled(state.works(.dashboard).isEmpty)
        } content: {
            if state.maker.charting {
                GlassCard { ProgressView { Text("Making the dashboard…").font(Tokens.Text.body) }.progressViewStyle(.linear) }
            } else {
                DropZone(symbol: "tablecells", title: "Drop an Excel or CSV file here",
                         detail: "Or say it: “make a dashboard from sales”.",
                         choose: { state.make(from: StudioMaker.choose([.table])) }, take: state.make)
            }
            WaitingFiles(count: state.maker.waiting.count)
            MakerProblem(maker: state.maker)
            JustMade(maker: state.maker, kinds: [.dashboard])
            let earlier = state.works.filter { $0.kind == .dashboard && $0.url != state.maker.made?.standardizedFileURL }
            if !earlier.isEmpty {
                Text("Made before").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                ForEach(earlier) { WorkRow(work: $0) }
            }
        }
    }
}

/// Everything made here, in one list.
struct WorksPage: View {
    @Bindable var state: AppWindowState

    private enum Filter: String, CaseIterable, Identifiable {
        case all, video, subtitles, text, dashboard
        var id: Self { self }
        var kind: StudioWork.Kind? { StudioWork.Kind(rawValue: rawValue) }
        var title: String {
            switch self {
            case .all: String(localized: "All")
            case .video: String(localized: "Videos")
            case .subtitles: String(localized: "Subtitles")
            case .text: String(localized: "Texts")
            case .dashboard: String(localized: "Dashboards")
            }
        }
    }

    var body: some View {
        StudioPage(title: "Works", subtitle: "Everything made here. Drag a file straight into another app.") {
            if state.works.isEmpty {
                GlassCard {
                    EmptyState(symbol: "tray", title: "Nothing made yet",
                               detail: "Videos, subtitles, texts and dashboards you make show up here.")
                    HStack {
                        Spacer()
                        Button("Go to the Studio") { state.section = .home }.buttonStyle(.glassPrimary).controlSize(.large)
                        Spacer()
                    }
                }
            } else {
                let shown = state.works(state.workKind, matching: state.workQuery)
                HStack(spacing: Tokens.Space.m) {
                    GlassTabs(tabs: Filter.allCases, selection: filter, title: \.title)
                    GlassField.search("Search works", text: $state.workQuery)
                }
                if shown.isEmpty {
                    Text("Nothing found").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                }
                ForEach(shown) { WorkRow(work: $0) }
            }
        }
    }

    private var filter: Binding<Filter> {
        Binding(get: { state.workKind.flatMap { Filter(rawValue: $0.rawValue) } ?? .all }, set: { state.workKind = $0.kind })
    }
}
