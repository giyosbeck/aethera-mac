import SwiftUI

/// Sidebar of sections, the chosen page beside it.
struct MainWindowView: View {
    @Bindable var state: AppWindowState

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: Binding(get: { state.section }, set: { if let s = $0 { state.section = s } })) { s in
                Label(s.title, systemImage: s.symbol).tag(s)
            }
            .navigationSplitViewColumnWidth(min: Tokens.AppSize.sidebar.min, ideal: Tokens.AppSize.sidebar.ideal,
                                            max: Tokens.AppSize.sidebar.max)
        } detail: {
            page.frame(maxWidth: .infinity, maxHeight: .infinity).background(Tokens.AppColor.background)
        }
        .frame(minWidth: Tokens.Window.mainMin.width, minHeight: Tokens.Window.mainMin.height)
    }

    @ViewBuilder private var page: some View {
        switch state.section {
        case .conversations: ConversationsPage(store: state.conversations)
        case .browser: BrowserPage()
        case .telegram: TelegramPage()
        case .mail: MailPage()
        case .dictations: DictationsPage(state: state)
        case .notes: NotesPage(state: state, notes: NotesController.shared)
        case .files: FilesPage(state: state)
        case .memory: MemoryPage(state: state)
        case .skills: SkillsPage()
        }
    }
}
