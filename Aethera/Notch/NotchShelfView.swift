import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files kept on the notch: drop them here (from Finder, the Desktop, a browser download), drag them out to any app
/// later, AirDrop them. The files stay where they are — the shelf only remembers them. A video or audio file is asked
/// about first (owner 2026-12-20): subtitles with times (.srt), the text only (.txt), or just keep it here.
struct NotchShelfView: View {
    let model: NotchModel
    @State private var targeted = false

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            if let job = model.mediaJob {
                ShelfMediaRow(job: job, model: model)
            } else if model.shelf.isEmpty {
                RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous)
                    .strokeBorder(targeted ? Tokens.Color.accent : Tokens.Color.textSecondary,
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .overlay(Label("Drop files here — a video or audio file can become subtitles",
                                   systemImage: "tray.and.arrow.down")
                        .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary))
            } else {
                if model.shelf.count <= 4 {
                    items
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { items }
                }
                VStack(spacing: Tokens.Space.xs) {
                    NotchButton(symbol: "airplayaudio", title: String(localized: "AirDrop")) { Self.airDrop(model.shelf) }
                    NotchButton(symbol: "xmark", title: String(localized: "Clear")) { model.shelf = [] }
                }
            }
        }
        .padding(Tokens.Space.xs)
        .background(targeted ? Tokens.Color.surfaceHover : .clear,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous))
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: NSURL.self) { item, _ in
                    guard let url = (item as? NSURL) as URL?, url.isFileURL else { return }
                    Task { @MainActor in
                        if MediaAudio.isMedia(url), model.mediaJob == nil {
                            model.mediaJob = ShelfMediaJob(url: url)
                        } else if !model.shelf.contains(url) {
                            model.shelf.append(url)
                        }
                    }
                }
            }
            return true
        }
    }

    private var items: some View {
        HStack(spacing: Tokens.Space.s) {
            ForEach(model.shelf, id: \.self) { url in ShelfItem(url: url, model: model) }
        }
    }

    static func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: urls)
    }

    /// Starts `format` for `url` — a drop's answer or a shelved file's menu. The saved file goes on the shelf too.
    static func transcribe(_ url: URL, _ format: Subtitles.Format, model: NotchModel) {
        let job = model.mediaJob?.url == url ? model.mediaJob! : ShelfMediaJob(url: url)
        model.mediaJob = job
        job.start(format) { [weak model] file in
            guard let model else { return }
            if model.mediaJob === job { model.mediaJob = nil }
            if !model.shelf.contains(file) { model.shelf.append(file) }
            model.showPeek(.init(symbol: format == .text ? "doc.text" : "captions.bubble",
                                 text: file.lastPathComponent,
                                 detail: String(localized: "Saved next to the video"), good: true, urgency: 2),
                           for: 5)
        }
    }
}

/// The dropped video or audio file: the question, then its progress, or what went wrong.
private struct ShelfMediaRow: View {
    let job: ShelfMediaJob
    let model: NotchModel

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Space.s) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: job.url.path))
                .resizable().frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(job.url.lastPathComponent).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textPrimary)
                    .lineLimit(1).truncationMode(.middle)
                status
            }
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, Tokens.Space.xs)
    }

    @ViewBuilder
    private var status: some View {
        switch job.phase {
        case .asking:
            Text("Subtitles with times, or the text only?")
                .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
        case .working(let done):
            ProgressView(value: done).tint(Tokens.Color.accent)
            Text("Turning speech into text… \(Int(done * 100))%")
                .font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
        case .failed(let message):
            Text(message).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary).lineLimit(3)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch job.phase {
        case .asking:
            NotchButton(symbol: "captions.bubble", title: String(localized: "With times"), role: .primary) {
                NotchShelfView.transcribe(job.url, .srt, model: model)
            }
            .fixedSize()
            NotchButton(symbol: "doc.text", title: String(localized: "Text only")) {
                NotchShelfView.transcribe(job.url, .text, model: model)
            }
            .fixedSize()
            // Only shelve it (AirDrop, drag out later): an icon, so the two answers keep their room in Uzbek too.
            NotchButton(symbol: "tray.and.arrow.down") {
                if !model.shelf.contains(job.url) { model.shelf.append(job.url) }
                model.mediaJob = nil
            }
            .help(Text("Just keep it"))
        case .working:
            NotchButton(symbol: "xmark", title: String(localized: "Cancel")) {
                job.cancel()
                model.mediaJob = nil
            }
            .fixedSize()
        case .failed:
            NotchButton(symbol: "xmark", title: String(localized: "Close")) {
                if !model.shelf.contains(job.url) { model.shelf.append(job.url) }
                model.mediaJob = nil
            }
        }
    }
}

private struct ShelfItem: View {
    let url: URL
    let model: NotchModel

    var body: some View {
        VStack(spacing: 2) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 40, height: 40)
            Text(url.lastPathComponent).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textPrimary)
                .lineLimit(2).multilineTextAlignment(.center)
        }
        .frame(width: Tokens.Size.shelfItem.width, height: Tokens.Size.shelfItem.height)
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("AirDrop") { NotchShelfView.airDrop([url]) }
            if MediaAudio.isMedia(url), model.mediaJob == nil {
                Button("Make subtitles (.srt)") { NotchShelfView.transcribe(url, .srt, model: model) }
                Button("Turn into text (.txt)") { NotchShelfView.transcribe(url, .text, model: model) }
            }
            Button("Remove from shelf") { model.shelf.removeAll { $0 == url } }
        }
    }
}
