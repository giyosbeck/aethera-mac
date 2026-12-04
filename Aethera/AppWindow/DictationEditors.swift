import AppKit
import SwiftUI

/// The Dictations page's tabs: what was dictated, and what shapes the next dictation.
enum DictationTab: String, CaseIterable, Identifiable {
    case history, words, snippets, styles
    var id: Self { self }
    var title: String {
        switch self {
        case .history: String(localized: "History")
        case .words: String(localized: "Words")
        case .snippets: String(localized: "Snippets")
        case .styles: String(localized: "App styles")
        }
    }
}

/// Words the speech model gets wrong, written the way they are meant (vocabulary.json).
struct WordsEditor: View {
    private struct Row: Identifiable, Equatable {
        let id = UUID()
        var heard: String
        var meant: String
    }

    @State private var rows: [Row] = Vocabulary.table().sorted { $0.key < $1.key }.map { Row(heard: $0.key, meant: $0.value) }

    var body: some View {
        EditorCard(title: "Words",
                   detail: "When the speech model writes the left side, Aethera types the right side — names, brands, terms.",
                   add: "Add word", onAdd: { rows.append(Row(heard: "", meant: "")) }) {
            ForEach($rows) { $row in
                HStack(spacing: Tokens.Space.s) {
                    TextField("Heard (e.g. aetera)", text: $row.heard).textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").foregroundStyle(Tokens.AppColor.textSecondary)
                    TextField("Meant (e.g. Aethera)", text: $row.meant).textFieldStyle(.roundedBorder)
                    RemoveButton { rows.removeAll { $0.id == row.id } }
                }
            }
        }
        .onChange(of: rows) { _, new in
            let pairs = new.compactMap { r -> (String, String)? in
                let h = r.heard.trimmingCharacters(in: .whitespaces), m = r.meant.trimmingCharacters(in: .whitespaces)
                return h.isEmpty || m.isEmpty ? nil : (h, m)
            }
            Vocabulary.save(Dictionary(pairs, uniquingKeysWith: { a, _ in a }))
        }
    }
}

/// Say a trigger, get a whole text (snippets.json).
struct SnippetsEditor: View {
    @State private var snippets = Snippets.load()

    var body: some View {
        EditorCard(title: "Snippets",
                   detail: "Say the trigger while dictating — “my address” — and the whole text is typed in its place.",
                   add: "Add snippet", onAdd: { snippets.append(Snippet(trigger: "", text: "")) }) {
            ForEach($snippets) { $s in
                HStack(alignment: .top, spacing: Tokens.Space.s) {
                    TextField("Trigger (e.g. my signature)", text: $s.trigger).textFieldStyle(.roundedBorder)
                        .frame(width: Tokens.AppSize.triggerField)
                    TextField("Text to type", text: $s.text, axis: .vertical).textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                    RemoveButton { snippets.removeAll { $0.id == s.id } }
                }
            }
        }
        .onChange(of: snippets) { _, new in
            Snippets.save(new.filter { !$0.trigger.trimmingCharacters(in: .whitespaces).isEmpty && !$0.text.isEmpty })
        }
    }
}

/// The dictation level per app: mail polished, terminals and code exactly as said.
struct AppStylesEditor: View {
    @Bindable var settings: AppSettings

    var body: some View {
        EditorCard(title: "App styles",
                   detail: "Other apps use the level in Settings — now “\(settings.dictationPolish.short)”.",
                   add: "Add app…", onAdd: pickApp) {
            ForEach(settings.dictationAppStyles.keys.sorted(by: { Self.name($0) < Self.name($1) }), id: \.self) { id in
                HStack(spacing: Tokens.Space.s) {
                    Text(Self.name(id)).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                    Spacer()
                    Picker("", selection: Binding(get: { settings.dictationAppStyles[id] ?? .light },
                                                  set: { settings.dictationAppStyles[id] = $0 })) {
                        ForEach(AppSettings.DictationPolish.allCases) { Text($0.short).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    RemoveButton { settings.dictationAppStyles[id] = nil }
                }
            }
        }
    }

    private func pickApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              settings.dictationAppStyles[id] == nil else { return }
        settings.dictationAppStyles[id] = .light
    }

    /// The app's name on this Mac, else its bundle id (an app not installed here).
    static func name(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
            ?? known[bundleID] ?? bundleID
    }

    /// Default apps that may not be installed here (their bundle ids say nothing).
    private static let known = ["com.todesktop.230313mzl4w4u92": "Cursor", "dev.warp.Warp-Stable": "Warp",
                                "com.googlecode.iterm2": "iTerm"]
}

/// Tier 2 — a card with a title, a line about it, its rows and an Add button.
private struct EditorCard<Rows: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let add: LocalizedStringKey
    let onAdd: () -> Void
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        AppCard {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                Spacer()
                Button(add, action: onAdd)
            }
            Text(detail).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
            rows()
        }
    }
}

private struct RemoveButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove")
    }
}
