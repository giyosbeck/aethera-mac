import AppKit
import Observation
import UniformTypeIdentifiers

/// Making something from a file in the Studio: a video or audio file becomes subtitles or text (the same job as on the
/// notch shelf), an Excel or CSV table becomes a dashboard. One file at a time, the others wait their turn; everything runs
/// on this Mac.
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
    /// Files dropped while one is being asked about or worked on.
    private(set) var waiting: [URL] = []
    /// "With times" said once holds for the files that wait behind it.
    @ObservationIgnored private var format: Subtitles.Format?

    @ObservationIgnored private let makeDashboard: @Sendable (URL) async -> URL?
    /// Tells the window to load its lists again.
    @ObservationIgnored var onMade: (URL) -> Void = { _ in }

    init(makeDashboard: @escaping @Sendable (URL) async -> URL? = StudioMaker.dashboard) {
        self.makeDashboard = makeDashboard
    }

    var busy: Bool { charting || media?.isWorking == true }

    /// Something would be lost if the app restarted now.
    var unfinished: Bool { busy || !waiting.isEmpty }

    nonisolated static func input(_ url: URL) -> Input {
        if MediaAudio.isMedia(url) { return .media }
        return switch DocumentReader.extensions[url.pathExtension.lowercased()] {
        case .excel, .csv: .table
        default: .other
        }
    }

    /// Starts on `url`, or puts it in line, and says which page shows it; nil: `problem` says why it can't be used.
    func take(_ url: URL) -> AppSection? {
        let input = Self.input(url)
        guard input != .other else {
            problem = String(localized: "Aethera makes subtitles from video and audio files, and dashboards from Excel and CSV files.")
            return nil
        }
        if busy || media?.phase == .asking {
            waiting.append(url)
        } else {
            (problem, made, format) = (nil, nil, nil)
            begin(url)
        }
        return input == .media ? .subtitles : .dashboards
    }

    private func begin(_ url: URL) {
        guard Self.input(url) == .media else { return chart(url) }
        media = ShelfMediaJob(url: url)
        if let format { write(format) }
    }

    private func next() {
        guard !busy, media == nil, !waiting.isEmpty else { return }
        begin(waiting.removeFirst())
    }

    /// What went wrong was read, or belongs to a page that was left.
    func forgetProblem() { problem = nil }

    /// The answer to "with times or text only?".
    func write(_ format: Subtitles.Format) {
        guard let job = media else { return }
        self.format = format
        job.start(format) { [weak self] file in
            self?.media = nil
            self?.finish(file)
            self?.next()
        }
    }

    func cancelMedia() {
        media?.cancel()
        media = nil
        next()
    }

    private func chart(_ url: URL) {
        charting = true
        Task {
            let file = await makeDashboard(url)
            charting = false
            if let file { finish(file) } else {
                problem = String(localized: "\(url.lastPathComponent) has no table Aethera can read.")
            }
            next()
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
    static func choose(_ inputs: Set<Input>) -> [URL] {
        let panel = NSOpenPanel()
        var types: [UTType] = []
        if inputs.contains(.media) {
            types += [.audiovisualContent, .audio] + MediaAudio.otherMediaExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        if inputs.contains(.table) { types += ["xlsx", "csv"].compactMap { UTType(filenameExtension: $0) } }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }
}
