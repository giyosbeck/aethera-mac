import SwiftUI

/// Tier 2 — a group of settings: its name, then a glass pane with the rows.
struct GlassSection<Content: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder let content: () -> Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            if let title {
                Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                    .padding(.leading, Tokens.Space.l).accessibilityAddTraits(.isHeader)
            }
            GlassCard(spacing: Tokens.Space.m, content: content)
        }
    }
}

/// Tier 1 — a setting's name at the left, its control at the right.
struct SettingRow<Control: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let control: () -> Control

    init(_ title: LocalizedStringKey, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.control = control
    }

    var body: some View {
        HStack(spacing: Tokens.Space.m) {
            Text(title).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Spacer(minLength: Tokens.Space.s)
            control()
        }
        .accessibilityElement(children: .contain)
    }
}

/// Tier 1 — on or off (the switch itself is Liquid Glass on macOS 26+).
struct SettingToggle: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title) {
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(Tokens.Brand.lapisLight)
        }
    }
}

/// Tier 1 — one of several, from a menu.
struct SettingPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    @ViewBuilder let options: () -> Options

    init(_ title: LocalizedStringKey, selection: Binding<Value>, @ViewBuilder options: @escaping () -> Options) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        SettingRow(title) {
            // Its own width when there is room; a long choice is cut short, never the setting's name.
            ViewThatFits(in: .horizontal) {
                Picker(title, selection: $selection, content: options).labelsHidden().fixedSize()
                Picker(title, selection: $selection, content: options).labelsHidden()
            }
        }
    }
}

/// Tier 1 — a quiet explanation under a setting.
struct SettingNote: View {
    let text: Text

    init(_ key: LocalizedStringKey) { text = Text(key) }
    /// Already in the interface language.
    init(verbatim: String) { text = Text(verbatim: verbatim) }

    var body: some View {
        text.font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
