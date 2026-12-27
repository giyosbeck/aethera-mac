import AppKit

/// The pages of Aethera Studio, in sidebar order. Raw values are spoken commands' arguments ("open my dictations") — never
/// rename one.
enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case home, conversations, dictations, video, subtitles, dashboards, works, memory, skills, settings

    var id: Self { self }

    /// How the sidebar groups the pages: what you do by voice, what you make from files, what is kept.
    enum Group: CaseIterable, Identifiable {
        case start, voice, make, library, app
        var id: Self { self }

        var sections: [AppSection] {
            switch self {
            case .start: [.home]
            case .voice: [.conversations, .dictations]
            case .make: [.video, .subtitles, .dashboards]
            case .library: [.works, .memory]
            case .app: [.skills, .settings]
            }
        }

        var title: String? {
            switch self {
            case .start, .app: nil
            case .voice: String(localized: "Voice")
            case .make: String(localized: "Make")
            case .library: String(localized: "Library")
            }
        }
    }

    var title: String {
        switch self {
        case .home: String(localized: "Studio")
        case .conversations: String(localized: "Conversations")
        case .dictations: String(localized: "Dictations")
        case .video: String(localized: "Video")
        case .subtitles: String(localized: "Subtitles")
        case .dashboards: String(localized: "Dashboards")
        case .works: String(localized: "Works")
        case .memory: String(localized: "Memory")
        case .skills: String(localized: "Skills")
        case .settings: String(localized: "Settings")
        }
    }

    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .conversations: "bubble.left.and.bubble.right"
        case .dictations: "mic"
        case .video: "film.stack"
        case .subtitles: "captions.bubble"
        case .dashboards: "chart.bar.doc.horizontal"
        case .works: "tray.full"
        case .memory: "brain"
        case .skills: "sparkles"
        case .settings: "gearshape"
        }
    }
}

/// What the window asks the rest of the app to do.
@MainActor
struct StudioActions {
    var talk: () -> Void = {}
    var placementChanged: () -> Void = {}
    var showTour: () -> Void = {}
}

/// What the window shows: one place that loads the stores and answers the buttons.
@Observable
@MainActor
final class AppWindowState {
    var section: AppSection = .home {
        didSet { if section != oldValue { maker.forgetProblem() } }
    }
    let conversations: ConversationStore
    let maker: StudioMaker
    let videos: VideoQueue
    /// What is being put together on the Video page: from footage, or from a topic.
    var videoSide = VideoSide.edit
    var order = VideoOrder()
    var film = FilmOrder()
    private(set) var dictations: [EventLog.Dictation] = []
    private(set) var dictationStats = DictationStats()
    /// The Dictations page's search field.
    var dictationQuery = ""
    var dictationTab: DictationTab = .history
    private(set) var memories: [MemoryStore.Memory] = []
    /// Everything made from files, newest first.
    private(set) var works: [StudioWork] = []
    /// The Works page's filter (nil: all) and search.
    var workKind: StudioWork.Kind?
    var workQuery = ""
    /// The Settings page's tab.
    var settingsTab: SettingsTab = .general

    @ObservationIgnored private let log: EventLog?
    @ObservationIgnored private let memory: MemoryStore?
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let placement: PlacementStore
    @ObservationIgnored let actions: StudioActions
    /// Where the works are; snapshots and tests pass their own.
    @ObservationIgnored private let workFiles: @Sendable () -> [URL]

    init(log: EventLog?, memory: MemoryStore?, settings: AppSettings, placement: PlacementStore,
         actions: StudioActions = .init(), maker: StudioMaker = .init(), videos: VideoQueue = .init(),
         workFiles: @escaping @Sendable () -> [URL] = AppWindowState.savedWorks, send: ((String) async -> String?)?) {
        self.log = log
        self.memory = memory
        self.settings = settings
        self.placement = placement
        self.actions = actions
        self.maker = maker
        self.videos = videos
        self.workFiles = workFiles
        conversations = ConversationStore(memory: memory, send: send)
        maker.onMade = { [weak self] _ in Task { await self?.loadWorks() } }
        videos.onScript = { [weak self] topic in if self?.film.words == topic { self?.film.topic = "" } }
        videos.onMade = { [weak self] file in
            WorksLog.add(file)
            Task { await self?.loadWorks() }
        }
    }

    func refresh() async {
        await conversations.load()
        await loadDictations()
        memories = await memory?.recent(limit: 300) ?? []
        await loadWorks()
    }

    /// The works of one kind (nil: all) whose name has the words searched for.
    func works(_ kind: StudioWork.Kind?, matching query: String = "") -> [StudioWork] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return works.filter { (kind == nil || $0.kind == kind) && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }
    }

    /// Files dropped or chosen anywhere in the Studio: the page that works on the first one opens, the others wait.
    func make(from urls: [URL]) {
        let pages = urls.map(maker.take)
        if let page = pages.compactMap(\.self).first { section = page }
    }

    /// A video dropped for subtitles, edited instead.
    func editVideo(_ url: URL) {
        maker.cancelMedia()
        order.add([url])
        videoSide = .edit
        section = .video
    }

    /// Words typed on the first page: the conversation opens with the answer.
    func ask(_ text: String) {
        section = .conversations
        Task { await conversations.type(text) }
    }

    func forget(_ m: MemoryStore.Memory) async {
        _ = await memory?.delete(ids: [m.id])
        memories = await memory?.recent(limit: 300) ?? []
    }

    func deleteDictation(_ d: EventLog.Dictation) async {
        await log?.deleteEvent(id: d.id)
        await loadDictations()
    }

    private func loadDictations() async {
        dictations = await log?.dictations(limit: 1000) ?? []
        dictationStats = DictationStats.compute(await log?.dictationRows() ?? [])
    }

    func loadWorks() async {
        let files = workFiles
        works = await Task.detached { StudioWork.collect(files()) }.value
    }

    /// Dashboards from their folder, subtitles and texts from the list of where each was saved.
    nonisolated static func savedWorks() -> [URL] {
        files(in: DashboardMaker.folder).filter { StudioWork.Kind($0) == .dashboard } + WorksLog.load()
    }

    /// Newest first.
    nonisolated static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let dated = urls.map { ($0, (try? $0.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast) }
        return dated.sorted { $0.1 > $1.1 }.map(\.0)
    }
}
