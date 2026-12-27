import Foundation
import SwiftUI

/// The language of Aethera's menus, windows and notch (Settings → General). Separate from what Aethera speaks
/// (`AppSettings.AssistantLanguage`). macOS reads it from this app's own `AppleLanguages` at launch, so a change
/// needs a restart; System removes the override and the Mac's own language order applies.
enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, english, russian, uzbek
    var id: Self { self }

    /// The localization this choice asks for; nil = follow the Mac.
    var code: String? {
        switch self {
        case .system: nil
        case .english: "en"
        case .russian: "ru"
        case .uzbek: "uz"
        }
    }

    /// Each language's own name — never translated, so it can be found whatever the interface shows now.
    var endonym: String {
        switch self {
        case .system: "System"
        case .english: "English"
        case .russian: "Русский"
        case .uzbek: "Oʻzbekcha"
        }
    }

    /// The choice an `AppleLanguages` override stands for: its first language ("uz-UZ" → Uzbek). No override, or a
    /// language Aethera has no translation for, means System.
    static func from(appleLanguages: [String]?) -> InterfaceLanguage {
        guard let first = appleLanguages?.first else { return .system }
        let prefix = first.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() }
        return allCases.first { $0.code != nil && $0.code == prefix } ?? .system
    }

    /// The language the windows are in now, whoever chose it.
    static var shown: InterfaceLanguage { from(appleLanguages: Bundle.main.preferredLocalizations) }

    /// What to store as this app's `AppleLanguages`; nil = remove the override.
    func appleLanguages() -> [String]? { code.map { [$0] } }

    private static let key = "AppleLanguages"

    /// The override in this app's own defaults — not `UserDefaults.standard.array`, which falls through to the
    /// Mac's global list and would read as a choice the owner never made.
    static var current: InterfaceLanguage {
        guard let id = Bundle.main.bundleIdentifier else { return .system }
        return from(appleLanguages: UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String])
    }

    /// The language this run of Aethera started with (the restart hint shows while the choice differs).
    static let atLaunch = current

    func apply() {
        if let list = appleLanguages() {
            UserDefaults.standard.set(list, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }
}

/// The interface language (Settings → General and the welcome tour). A change applies after a restart; the tour
/// carries on at the same step.
struct InterfaceLanguagePicker: View {
    @State private var interfaceLanguage = InterfaceLanguage.current

    var body: some View {
        SettingPicker("App language", selection: $interfaceLanguage) {
            InterfaceLanguageNames()
        }
        .onChange(of: interfaceLanguage) { _, language in language.apply() }
        if interfaceLanguage != InterfaceLanguage.atLaunch {
            HStack {
                SettingNote("Restart Aethera Studio to use the new language.")
                Spacer()
                Button("Restart Aethera Studio") { AppRelauncher.relaunch(to: AppSection.settings.rawValue) }.buttonStyle(.glassSecondary)
            }
        }
    }
}

private struct InterfaceLanguageNames: View {
    var body: some View {
        ForEach(InterfaceLanguage.allCases) { language in
            if language == .system {
                Text("System").tag(language)
            } else {
                Text(verbatim: language.endonym).tag(language)
            }
        }
    }
}

/// The same choice at the foot of the Studio's sidebar, named in the language that is shown now.
struct InterfaceLanguageMenu: View {
    let section: AppSection
    @State private var language = InterfaceLanguage.current
    @State private var asking = false

    var body: some View {
        Menu {
            Picker("App language", selection: $language) { InterfaceLanguageNames() }.pickerStyle(.inline).labelsHidden()
        } label: {
            Label { Text(verbatim: InterfaceLanguage.shown.endonym) } icon: { Image(systemName: "globe") }
        }
        .menuStyle(.button).buttonStyle(.glassSecondary).fixedSize()
        .help("App language")
        .accessibilityLabel(Text("App language"))
        .accessibilityValue(Text(verbatim: InterfaceLanguage.shown.endonym))
        .onChange(of: language) { _, language in
            language.apply()
            asking = language != .atLaunch
        }
        .alert("Restart Aethera Studio to use the new language.", isPresented: $asking) {
            Button("Restart now") { AppRelauncher.relaunch(to: section.rawValue) }
            Button("Later", role: .cancel) {}
        }
    }
}
