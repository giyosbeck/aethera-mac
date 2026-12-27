import Foundation

/// Something made in the Studio: a file on this Mac. The Studio keeps no copies — only where each file is.
struct StudioWork: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Identifiable, Sendable {
        case video, subtitles, text, dashboard
        var id: Self { self }

        /// By the file's extension; nil: not something the Studio makes.
        init?(_ url: URL) {
            switch url.pathExtension.lowercased() {
            case "mp4": self = .video
            case "srt", "vtt": self = .subtitles
            case "txt": self = .text
            case "html": self = .dashboard
            default: return nil
            }
        }

        var symbol: String {
            switch self {
            case .video: "film"
            case .subtitles: "captions.bubble"
            case .text: "doc.text"
            case .dashboard: "chart.bar.doc.horizontal"
            }
        }
    }

    let url: URL
    let kind: Kind
    let date: Date
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    /// nil: the file is gone (moved, deleted, on a disk that isn't connected), or isn't a work.
    init?(_ url: URL) {
        guard let kind = Kind(url), let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]) else { return nil }
        self.url = url.standardizedFileURL
        self.kind = kind
        date = values.contentModificationDate ?? .distantPast
    }

    /// Every work once, newest first.
    static func collect(_ urls: [URL]) -> [StudioWork] {
        Dictionary(urls.compactMap(StudioWork.init).map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
            .values.sorted { ($0.date, $1.name) > ($1.date, $0.name) }
    }
}

/// Where the Studio's subtitles and texts are: each is saved beside its own video, so the paths are remembered in
/// works.json (paths only — never what is in the file). Dashboards have a folder of their own and need no list.
enum WorksLog {
    nonisolated static let limit = 500
    nonisolated static var file: URL { AppPaths.support.appendingPathComponent("Aethera/works.json") }

    nonisolated static func load(from file: URL = file) -> [URL] {
        guard let data = try? Data(contentsOf: file), let paths = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return paths.map { URL(fileURLWithPath: $0) }
    }

    /// Newest first, each once. The app and Claude's `--mcp` process both add here, so one waits for the other.
    nonisolated static func add(_ url: URL, to file: URL = file) {
        let path = url.standardizedFileURL.path
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lock = Darwin.open(file.path + ".lock", O_CREAT | O_RDWR, 0o600)
        if lock >= 0 { flock(lock, LOCK_EX) }
        defer { if lock >= 0 { close(lock) } }  // closing unlocks
        let old = load(from: file)
        // A list that can't be read is put aside, not written over.
        if old.isEmpty, let data = try? Data(contentsOf: file), (try? JSONDecoder().decode([String].self, from: data)) == nil {
            try? data.write(to: file.appendingPathExtension("damaged"))
        }
        let paths = [path] + old.map(\.path).filter { $0 != path }
        do {
            try JSONEncoder().encode(Array(paths.prefix(limit))).write(to: file, options: .atomic)
        } catch {
            Log.app.error("works list not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
