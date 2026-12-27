import AppKit
import Observation
import UniformTypeIdentifiers

/// Making something from a file in the Studio: a video or audio file becomes subtitles or text (the same job as on the
/// notch shelf), an Excel or CSV table becomes a dashboard. One file at a time; everything runs on this Mac.
@MainActor
@Observable
final class StudioMaker {
    /// What a file can become.
    enum Input: Equatable { case media, table, other }

    /// The video or audio file being asked about, worked on, or failed.
    private(set) var media: ShelfMediaJob?
    /// A dashboard is being made.
    private(set) var charting = false
    /// Why the last file became nothing (in the interface language).
    private(set) var problem: String?
    /// The file made last — the page shows it on top until the next one.
    private(set) var made: URL?

    @ObservationIgnored private let makeDashboard: @Sendable (URL) async -> URL?
    /// Tells the window to load its lists again.
    @ObservationIgnored var onMade: (URL) -> Void = { _ in }

    init(makeDashboard: @escaping @Sendable (URL) async -> URL? = StudioMaker.dashboard) {
        self.makeDashboard = makeDashboard
    }

    var busy: Bool {
        if charting { return true }
        if case .working = media?.phase { return true }
        return false
    }

    nonisolated static func input(_ url: URL) -> Input {
        if MediaAudio.isMedia(url) { return .media }
        return switch DocumentReader.extensions[url.pathExtension.lowercased()] {
        case .excel, .csv: .table
        default: .other
        }
    }

    /// Starts on `url` and says which page shows it; nil: nothing started (busy, or `problem` says why).
    func take(_ url: URL) -> AppSection? {
        guard !busy else { return nil }
        (problem, made) = (nil, nil)
        switch Self.input(url) {
        case .media:
            media = ShelfMediaJob(url: url)
            return .subtitles
        case .table:
            media = nil
            chart(url)
            return .dashboards
        case .other:
            problem = String(localized: "Aethera makes subtitles from video and audio files, and dashboards from Excel and CSV files.")
            return nil
        }
    }

    /// The answer to "with times or text only?".
    func write(_ format: Subtitles.Format) {
        guard let job = media else { return }
        job.start(format) { [weak self] file in
            self?.media = nil
            self?.finish(file)
        }
    }

    func cancelMedia() {
        media?.cancel()
        media = nil
    }

    private func chart(_ url: URL) {
        charting = true
        Task {
            let file = await makeDashboard(url)
            charting = false
            if let file { finish(file) } else {
                problem = String(localized: "\(url.lastPathComponent) has no table Aethera can read.")
            }
        }
    }

    private func finish(_ file: URL) {
        made = file
        onMade(file)
    }

    nonisolated static func dashboard(_ url: URL) async -> URL? {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return DocumentReader.read(url)
            .flatMap { DashboardMaker.make($0, language: DashboardMaker.Language(rawValue: String(code.prefix(2))) ?? .english) }?.url
    }

    /// The Mac's own file chooser. `inputs`: what the page can use.
    static func choose(_ inputs: Set<Input>) -> URL? {
        let panel = NSOpenPanel()
        var types: [UTType] = []
        if inputs.contains(.media) {
            types += [.audiovisualContent, .audio] + MediaAudio.otherMediaExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        if inputs.contains(.table) { types += ["xlsx", "csv"].compactMap { UTType(filenameExtension: $0) } }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}
