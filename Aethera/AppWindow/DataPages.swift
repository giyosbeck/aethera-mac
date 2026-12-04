import AppKit
import SwiftUI

/// Everything dictated with the fn key (as far as the Data setting keeps text), newest first, with the statistics
/// on top and a search (idea from Coucou's dictation hub; own layout).
struct DictationsPage: View {
    @Bindable var state: AppWindowState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                PageHeader(title: "Dictations", subtitle: "Hold fn and speak in any app — tap it twice for hands-free.")
                Picker("", selection: $state.dictationTab) {
                    ForEach(DictationTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                switch state.dictationTab {
                case .history: history
                case .words: WordsEditor()
                case .snippets: SnippetsEditor()
                case .styles: AppStylesEditor(settings: state.settings)
                }
            }
            .padding(Tokens.Space.xl)
            .frame(maxWidth: Tokens.AppSize.pageMaxWidth, alignment: .leading)
        }
    }

    @ViewBuilder private var history: some View {
                if state.dictationStats.dictations == 0 {
                    AppCard {
                        Text("No dictations yet").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        Text("Hold fn and speak in any app. The text appears here when Settings → Data keeps text.")
                            .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    }
                } else {
                    stats
                    apps
                }
                if !state.dictations.isEmpty { list }
    }

    private var stats: some View {
        let s = state.dictationStats
        return Grid(horizontalSpacing: Tokens.Space.m, verticalSpacing: Tokens.Space.m) {
            GridRow {
                StatTile(value: s.words.formatted(), label: "Words", detail: "\(s.wordsToday.formatted()) today")
                StatTile(value: s.wordsPerMinute > 0 ? "\(s.wordsPerMinute)" : "—", label: "Words a minute",
                         detail: "Speaking speed")
                StatTile(value: Self.duration(minutes: s.minutesSaved), label: "Saved",
                         detail: "vs typing at \(Int(DictationStats.typingWPM)) wpm")
                StatTile(value: "\(s.streakDays)", label: s.streakDays == 1 ? "Day in a row" : "Days in a row",
                         detail: "\(s.dictations) dictations")
            }
        }
    }

    @ViewBuilder private var apps: some View {
        let top = state.dictationStats.topApps
        if !top.isEmpty {
            AppCard {
                Text("Where you dictate").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                let most = Double(top.first?.count ?? 1)
                ForEach(top, id: \.app) { a in
                    HStack(spacing: Tokens.Space.m) {
                        Text(Self.appName(a.app) ?? a.app).font(Tokens.Text.body)
                            .foregroundStyle(Tokens.AppColor.textPrimary)
                            .frame(width: Tokens.AppSize.statLabel, alignment: .leading)
                        ProgressView(value: Double(a.count), total: most).tint(Tokens.AppColor.highlight)
                        Text("\(a.count)").font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private var list: some View {
        let shown = state.dictations.filter {
            DictationStats.matches($0, query: state.dictationQuery, appName: Self.appName($0.app))
        }
        return VStack(alignment: .leading, spacing: Tokens.Space.s) {
            TextField("Search dictations", text: $state.dictationQuery)
                .textFieldStyle(.roundedBorder)
            if shown.isEmpty {
                Text("Nothing matches “\(state.dictationQuery)”").font(Tokens.Text.body)
                    .foregroundStyle(Tokens.AppColor.textSecondary)
            }
            ForEach(shown) { d in
                AppCard {
                    HStack(alignment: .top, spacing: Tokens.Space.m) {
                        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                            Text(d.text).font(Tokens.Text.message).foregroundStyle(Tokens.AppColor.textPrimary)
                                .textSelection(.enabled)
                            Text(Self.caption(d)).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                        }
                        Spacer()
                        Button { Self.copy(d.text) } label: { Image(systemName: "doc.on.doc") }.help("Copy")
                        Button { Task { await state.deleteDictation(d) } } label: { Image(systemName: "trash") }
                            .help("Delete")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    nonisolated static func duration(minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(minutes) min") : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    private static func caption(_ d: EventLog.Dictation) -> String {
        let when = d.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return [when, appName(d.app)].compactMap { $0 }.joined(separator: " · ")
    }

    private static func appName(_ bundleID: String?) -> String? {
        bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Research reports and dashboards Aethera made, newest first.
struct FilesPage: View {
    let state: AppWindowState

    private func row(_ url: URL, symbol: String) -> some View {
        AppCard {
            HStack {
                Label(url.deletingPathExtension().lastPathComponent, systemImage: symbol)
                    .font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                Spacer()
                Button("Open") { NSWorkspace.shared.open(url) }
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless).help("Show in Finder")
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                PageHeader(title: "Files",
                           subtitle: "Ask about any Word, Excel, PDF or CSV file — “what's the total in the sales Excel?”") {
                    Button("Show folder") { NSWorkspace.shared.open(DashboardMaker.folder) }
                }
                ForEach(state.reports, id: \.self) { row($0, symbol: "doc.text.magnifyingglass") }
                if state.dashboards.isEmpty && state.reports.isEmpty {
                    AppCard {
                        Text("No reports or dashboards yet").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        Text("Say “Aethera, research the company Bridge II” or “make a dashboard from sales”.")
                            .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                    }
                }
                ForEach(state.dashboards, id: \.self) { row($0, symbol: "chart.bar.doc.horizontal") }
            }
            .padding(Tokens.Space.xl)
            .frame(maxWidth: Tokens.AppSize.pageMaxWidth, alignment: .leading)
        }
    }
}

/// What Aethera remembers about the owner — each can be forgotten (asked first).
struct MemoryPage: View {
    let state: AppWindowState
    @State private var forgetting: MemoryStore.Memory?

    private func row(_ m: MemoryStore.Memory) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(m.text).font(Tokens.Text.message).foregroundStyle(Tokens.AppColor.textPrimary)
                    .textSelection(.enabled)
                Text("\(Self.source(of: m)) · \(m.created.formatted(.dateTime.day().month(.abbreviated).year()))")
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            Button("Forget") { forgetting = m }.buttonStyle(.borderless)
        }
        .padding(.vertical, Tokens.Space.xs)
    }

    /// Where a memory came from: his own "remember", learned from a conversation, or a research report.
    nonisolated static func source(of m: MemoryStore.Memory) -> String {
        m.isLearned ? String(localized: "Learned") : m.kind == "research" ? String(localized: "Research")
            : String(localized: "You told me")
    }

    var body: some View {
        if state.memories.isEmpty {
            EmptyState(symbol: "brain", title: "Nothing remembered yet",
                       detail: "Aethera keeps what matters from your conversations — or say “Aethera, remember that…”.")
        } else {
            List {
                // Grouped like the profile Aethera keeps in mind (M3): people, work, places, preferences, plans.
                ForEach(MemoryProfile.Topic.allCases, id: \.self) { topic in
                    let items = state.memories.filter { MemoryProfile.topic(of: $0) == topic }
                    if !items.isEmpty {
                        Section {
                            ForEach(items, id: \.id) { m in row(m) }
                        } header: {
                            Label(topic.title, systemImage: topic.symbol).font(Tokens.Text.headline)
                        }
                    }
                }
            }
            .confirmationDialog("Forget this?", isPresented: Binding(get: { forgetting != nil },
                                                                    set: { if !$0 { forgetting = nil } })) {
                Button("Forget", role: .destructive) {
                    if let m = forgetting { Task { await state.forget(m) } }
                }
            } message: {
                Text(forgetting?.text ?? "")
            }
        }
    }
}
