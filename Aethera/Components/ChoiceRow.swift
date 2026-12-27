import SwiftUI

/// A selectable row with a title, a detail line and a checkmark — used for every "pick one" list.
struct ChoiceRow: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.m) {
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    Text(title).font(Tokens.Text.body.weight(.medium)).foregroundStyle(Tokens.AppColor.textPrimary)
                    Text(detail).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                }
                Spacer(minLength: Tokens.Space.l)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Tokens.AppColor.highlight : Tokens.AppColor.textSecondary)
            }
            .padding(.vertical, Tokens.Space.s)
            .padding(.horizontal, Tokens.Space.m)
            .background(isSelected ? Tokens.Glass.selected : hovering ? Tokens.Glass.inset : .clear, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius, style: .continuous) }
}

/// Tier 2 — the pane `ChoiceRow`s lie on: glass in a window, a light fill inside another pane.
struct ChoiceList<Rows: View>: View {
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        VStack(spacing: Tokens.Space.xxs) { rows() }
            .padding(Tokens.Space.xs)
            .environment(\.onGlass, true)
            .glassSurface(.pane, in: RoundedRectangle(cornerRadius: Tokens.Glass.insetRadius + Tokens.Space.xs, style: .continuous))
    }
}
