import AppKit

/// The sections of the Aethera window, in sidebar order.
enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case conversations, browser, dictations, files, memory, skills

    var id: Self { self }

    var title: String {
        switch self {
        case .conversations: String(localized: "Conversations")
        case .browser: String(localized: "Browser")
        case .dictations: String(localized: "Dictations")
        case .files: String(localized: "Files")
        case .memory: String(localized: "Memory")
        case .skills: String(localized: "Skills")
        }
    }

    var symbol: String {
        switch self {
        case .conversations: "bubble.left.and.bubble.right"
        case .browser: "globe"
        case .dictations: "mic"
        case .files: "chart.bar.doc.horizontal"
        case .memory: "brain"
        case .skills: "sparkles"
        }
    }
}

/// What the window shows: one place that loads the stores and answers the buttons.
@Observable
@MainActor
final class AppWindowState {
    var section: AppSection = .conversations
    let conversations: ConversationStore
    private(set) var dictations: [EventLog.Dictation] = []
    private(set) var dictationStats = DictationStats()
    /// The Dictations page's search field.
    var dictationQuery = ""
    var dictationTab: DictationTab = .history
    private(set) var memories: [MemoryStore.Memory] = []
    private(set) var dashboards: [URL] = []
    private(set) var reports: [URL] = []

    @ObservationIgnored private let log: EventLog?
    @ObservationIgnored private let memory: MemoryStore?
    /// The app's settings (the Dictations page edits per-app levels).
    @ObservationIgnored let settings: AppSettings

    init(log: EventLog?, memory: MemoryStore?, settings: AppSettings, send: ((String) async -> String?)?) {
        self.log = log
        self.memory = memory
        self.settings = settings
        conversations = ConversationStore(memory: memory, send: send)
    }

    func refresh() async {
        await conversations.load()
        await loadDictations()
        memories = await memory?.recent(limit: 300) ?? []
        dashboards = Self.files(in: DashboardMaker.folder)
        reports = Self.files(in: ResearchReport.folder)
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

    /// The window closed: the browser page is gone, the page goes back to the island next time.
    func windowClosed() {
        AgentBrowser.shared.leaveAppWindow()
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
