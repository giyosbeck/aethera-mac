import SwiftUI

/// Aethera Studio: a floating glass sidebar of pages and the chosen one beside it, on one backdrop.
struct MainWindowView: View {
    @Bindable var state: AppWindowState

    var body: some View {
        HStack(spacing: 0) {
            StudioSidebar(section: $state.section)
                .frame(width: Tokens.AppSize.sidebar)
                .padding([.leading, .vertical], Tokens.Space.s)
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, Tokens.AppSize.titleBar)
        }
        .frame(minWidth: Tokens.Window.mainMin.width, minHeight: Tokens.Window.mainMin.height)
        .background { StudioBackdrop() }
        .ignoresSafeArea()
    }

    @ViewBuilder private var page: some View {
        switch state.section {
        case .home: HomePage(state: state)
        case .conversations: ConversationsPage(store: state.conversations)
        case .dictations: DictationsPage(state: state)
        case .video: VideoPage(state: state)
        case .subtitles: SubtitlesPage(state: state)
        case .dashboards: DashboardsPage(state: state)
        case .works: WorksPage(state: state)
        case .memory: MemoryPage(state: state)
        case .skills: SkillsPage()
        case .settings: SettingsPage(state: state)
        }
    }
}

/// The pages, grouped, on one pane of glass. A system list inside, so the arrow keys and VoiceOver work as everywhere.
private struct StudioSidebar: View {
    @Binding var section: AppSection

    var body: some View {
        List(selection: Binding(get: { section }, set: { if let s = $0 { section = s } })) {
            ForEach(AppSection.Group.allCases) { group in
                Section {
                    ForEach(group.sections) { row($0).tag($0) }
                } header: {
                    if let title = group.title { Text(title).foregroundStyle(Tokens.AppColor.textSecondary) }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 0) {
            InterfaceLanguageMenu(section: section).padding(Tokens.Space.m)
        }
        .padding(.top, Tokens.AppSize.titleBar)
        .environment(\.onGlass, true)
        .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.paneRadius, style: .continuous))
    }

    private func row(_ s: AppSection) -> some View {
        Label {
            Text(s.title).font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
        } icon: {
            Image(systemName: s.symbol).foregroundStyle(Tokens.AppColor.highlight)
        }
    }
}
