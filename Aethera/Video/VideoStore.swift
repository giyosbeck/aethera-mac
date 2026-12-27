import Foundation

/// Where the video editor keeps its things. The person's own footage is never copied or changed; what is made goes to
/// Movies, and working copies are only ever in the Caches folder, which macOS may empty.
enum VideoPaths {
    /// Tests and self-tests work in a folder of their own, never among the owner's videos.
    private static let testing: URL? = TestHost.isActive ? AppPaths.support
        : CommandLine.arguments.contains { $0.hasPrefix("--selftest") }
        ? FileManager.default.temporaryDirectory.appendingPathComponent("aethera-video-\(UUID().uuidString)", isDirectory: true) : nil

    static let base: URL = (testing ?? AppPaths.support).appendingPathComponent("Aethera/video", isDirectory: true)
    static var projects: URL { base.appendingPathComponent("projects", isDirectory: true) }
    /// What was heard in each file (words, times, loudness — no sound), so it is heard once.
    static var speech: URL { base.appendingPathComponent("speech", isDirectory: true) }
    /// Videos fetched from links, kept while an edit uses them.
    static var links: URL { base.appendingPathComponent("links", isDirectory: true) }

    static let cache: URL = made((testing ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
        .appendingPathComponent("Aethera/video-cache", isDirectory: true))

    static let results: URL = (testing ?? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0])
        .appendingPathComponent("Aethera Studio", isDirectory: true)

    /// The drawn scenes of one film.
    static func scenes(_ project: UUID) -> URL { scenes.appendingPathComponent(project.uuidString, isDirectory: true) }
    static var scenes: URL { base.appendingPathComponent("scenes", isDirectory: true) }

    /// The downloader, fetched when the first link is used.
    static var tools: URL { (testing ?? AppPaths.support).appendingPathComponent("Aethera/tools", isDirectory: true) }

    @discardableResult
    static func made(_ folder: URL) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A self-test leaves nothing behind.
    static func sweep() { if let testing, !TestHost.isActive { try? FileManager.default.removeItem(at: testing) } }

    /// Room for a long video's working copies and the result.
    static func hasRoom(_ bytes: Int64 = 3_000_000_000, in folder: URL = cache) -> Bool {
        // The first counts what macOS would clear away for us, and is 0 on any disk but the Mac's own.
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        return max(free?.volumeAvailableCapacityForImportantUsage ?? 0, free?.volumeAvailableCapacity.map(Int64.init) ?? 0) > bytes
    }
}

/// One edit as it is kept on disk: opened tomorrow, it goes on where it stopped.
struct VideoRecord: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var card: String?
    var wanted = ""
    var made = Date.now
    var edit: VideoEdit
    /// Set for videos Aethera drew itself.
    var film: Film?
    /// The steps in words, oldest first.
    var lines: [String] = []
    /// The finished file saved last.
    var file: URL?
}

enum VideoStore {
    /// Everything written or removed goes through here, one after another: an older state never lands on a newer one, and
    /// a removed edit doesn't come back.
    static let line = DispatchQueue(label: "video.store", qos: .utility)

    static func load(from folder: URL = VideoPaths.projects) -> [VideoRecord] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { file in
            guard let data = try? Data(contentsOf: file) else { return nil }
            do { return try JSONDecoder().decode(VideoRecord.self, from: data) } catch {
                Log.app.error("video edit not read: \(error.localizedDescription, privacy: .private)")
                return nil
            }
        }
        .sorted { $0.made > $1.made }
    }

    static func save(_ record: VideoRecord, to folder: URL = VideoPaths.projects) {
        do { try JSONEncoder().encode(record).write(to: VideoPaths.made(folder).appendingPathComponent("\(record.id).json"), options: .atomic) } catch {
            Log.app.error("video edit not saved: \(error.localizedDescription, privacy: .private)")
        }
    }

    /// The edit only: footage and finished files stay where they are.
    static func remove(_ id: UUID, from folder: URL = VideoPaths.projects) {
        for ext in ["json", "jpg"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(id).\(ext)")) }
        try? FileManager.default.removeItem(at: VideoPaths.scenes(id))
    }

    static func poster(_ id: UUID) -> URL { VideoPaths.projects.appendingPathComponent("\(id).jpg") }

    /// Working copies nobody opened for days, and fetched videos and transcripts no edit uses any more.
    static func clean(keeping records: [VideoRecord]) {
        MediaCache.clean(VideoPaths.cache)
        // What an app that was closed in the middle of saving left behind.
        let results = (try? FileManager.default.contentsOfDirectory(at: VideoPaths.results, includingPropertiesForKeys: nil)) ?? []
        MediaCache.clean(VideoPaths.results, days: 1, except: Set(results.map(\.lastPathComponent).filter { !EditSaver.isPart($0) }))
        // An edit that can't be read (made by a newer version) still needs its files.
        let kept = (try? FileManager.default.contentsOfDirectory(at: VideoPaths.projects, includingPropertiesForKeys: nil)) ?? []
        guard kept.count(where: { $0.pathExtension == "json" }) <= records.count else { return }
        let sources = records.flatMap(\.edit.sources), used = Set(sources.map(\.url))
        MediaCache.clean(VideoPaths.links, days: 1, except: Set(used.map { $0.deletingLastPathComponent().lastPathComponent }))
        MediaCache.clean(VideoPaths.speech, days: 5, except: Set(sources.map { SpeechReader.file($0).lastPathComponent }))
        // Films taken off the list, and drawings replaced by later ones.
        let films = (try? FileManager.default.contentsOfDirectory(at: VideoPaths.scenes, includingPropertiesForKeys: nil)) ?? []
        let mine = Set(records.map(\.id.uuidString)), names = Set(used.map(\.lastPathComponent))
        for folder in films { MediaCache.clean(folder, days: 1, except: mine.contains(folder.lastPathComponent) ? names : []) }
    }
}

/// Hears a source once: words with their times, how loud it is, which language.
enum SpeechReader {
    static func hear(_ media: SourceMedia, _ source: VideoEdit.Source, language: MediaTranscriber.Language, folder: URL = VideoPaths.speech,
                     stop: StopFlag? = nil, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> SpeechMap {
        guard source.hasSound else { return SpeechMap(words: []) }
        let language = source.heard.flatMap(MediaTranscriber.Language.init(rawValue:)) ?? language, file = Self.file(source, folder)
        if let data = try? Data(contentsOf: file), let ready = try? PropertyListDecoder().decode(SpeechMap.self, from: data) { return ready }
        guard TinyASR.isInstalled() else { throw MediaTranscriber.Failure.modelMissing }
        let stopped: @Sendable () -> Bool = { stop?.isSet == true }
        let samples = try await MediaAudio.samples(media.url, progress: { progress($0 * 0.1) }, stop: stopped)
        guard samples.count > 1_600 else { return SpeechMap(words: []) }
        let (model, langs) = await MediaTranscriber.choose(language, samples)
        let heard = try await MediaTranscriber.engine.transcribeLong(samples, model: model, langs: langs, progress: { progress(0.1 + $0 * 0.9) }, stop: stopped)
        let words = heard.words.map {
            SpokenWord(text: model == .uzbek ? Subtitles.uzbekLetters($0.word) : $0.word, start: $0.startTime, end: $0.endTime)
        }
        let map = SpeechMap(words: words, levels: SpeechMap.levels(samples), language: model == .uzbek ? "uz" : heard.language).tightened()
        keep(map, for: source, folder: folder)
        return map
    }

    /// Heard in another language, a recording has other words.
    static func file(_ source: VideoEdit.Source, _ folder: URL = VideoPaths.speech) -> URL {
        folder.appendingPathComponent(([MediaCache.name(source.url)] + (source.heard.map { [$0] } ?? [])).joined(separator: "-") + ".plist")
    }

    static func keep(_ map: SpeechMap, for source: VideoEdit.Source, folder: URL = VideoPaths.speech) {
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        guard let data = try? coder.encode(map) else { return }
        VideoPaths.made(folder)
        try? data.write(to: file(source, folder), options: .atomic)
    }
}
