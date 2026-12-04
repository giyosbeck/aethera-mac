import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files kept on the notch: drop them here (from Finder, the Desktop, a browser download), drag them out to any app
/// later, AirDrop them. The files stay where they are — the shelf only remembers them.
struct NotchShelfView: View {
    let model: NotchModel
    @State private var targeted = false

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.s) {
            if model.shelf.isEmpty {
                RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous)
                    .strokeBorder(targeted ? Tokens.Color.accent : Tokens.Color.textSecondary,
                                  style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .overlay(Label("Drop files here — audio and video become notes", systemImage: "tray.and.arrow.down")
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
                        // Audio or video: a note is written from it (owner 2026-11-17); anything else is shelved.
                        if NotesPipeline.isMedia(url), let transcribe = model.onTranscribeFile {
                            transcribe(url)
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
            Button("Remove from shelf") { model.shelf.removeAll { $0 == url } }
        }
    }
}
