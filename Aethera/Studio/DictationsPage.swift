import AppKit
import SwiftUI

/// Everything dictated with the fn key (as far as the Data setting keeps text), newest first, with the statistics
/// on top and a search (idea from Coucou's dictation hub; own layout).
struct DictationsPage: View {
    @Bindable var state: AppWindowState

    var body: some View {
        StudioPage(title: "Dictations", subtitle: "Hold fn and speak in any app — tap it twice for hands-free.") {
            GlassTabs(tabs: DictationTab.allCases, selection: $state.dictationTab, title: \.title)
            switch state.dictationTab {
            case .history: history
            case .words: WordsEditor()
            case .styles: AppStylesEditor(settings: state.settings)
            }
        }
    }

    @ViewBuilder private var history: some View {
        if state.dictationStats.dictations == 0 {
            GlassCard {
                EmptyState(symbol: "mic", title: "No dictations yet",
                           detail: "Hold fn and speak in any app. The text appears here when Settings → Data keeps text.")
            }
        } else {
            stats
            apps
        }
        if !state.dictations.isEmpty { list }
    }

    private var stats: some View {
        let s = state.dictationStats
        return GlassGroup { Grid(horizontalSpacing: Tokens.Space.m, verticalSpacing: Tokens.Space.m) {
            GridRow {
                StatTile(value: s.words.formatted(), label: "Words", detail: "\(s.wordsToday.formatted()) today")
                StatTile(value: s.wordsPerMinute > 0 ? "\(s.wordsPerMinute)" : "—", label: "Words a minute",
                         detail: "Speaking speed")
                StatTile(value: Self.duration(minutes: s.minutesSaved), label: "Saved",
                         detail: "vs typing at \(Int(DictationStats.typingWPM)) wpm")
                StatTile(value: "\(s.streakDays)", label: s.streakDays == 1 ? "Day in a row" : "Days in a row",
                         detail: "\(s.dictations) dictations")
            }
        } }
    }

    @ViewBuilder private var apps: some View {
        let top = state.dictationStats.topApps
        if !top.isEmpty {
            GlassCard {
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

    @ViewBuilder private var list: some View {
        let shown = state.dictations.filter {
            DictationStats.matches($0, query: state.dictationQuery, appName: Self.appName($0.app))
        }
        GlassField.search("Search dictations", text: $state.dictationQuery)
        if shown.isEmpty {
            Text("Nothing matches “\(state.dictationQuery)”").font(Tokens.Text.body)
                .foregroundStyle(Tokens.AppColor.textSecondary)
        }
        ForEach(shown) { row($0) }
    }

    private func row(_ d: EventLog.Dictation) -> some View {
        ContentRow {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(d.text).font(Tokens.Text.message).foregroundStyle(Tokens.AppColor.textPrimary)
                    .textSelection(.enabled)
                Text(Self.caption(d)).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            RowButton(symbol: "doc.on.doc", label: "Copy") { Self.copy(d.text) }
            RowButton(symbol: "trash", label: "Delete") { Task { await state.deleteDictation(d) } }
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
