import SwiftUI

/// A selectable row with a title, a detail line and a checkmark — used for every "pick one" list in settings.
struct ChoiceRow: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.m) {
                VStack(alignment: .leading, spacing: Tokens.Space.xs / 2) {
                    Text(title).font(Tokens.Font.body)
                    Text(detail).font(Tokens.Font.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: Tokens.Space.l)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Tokens.Color.accent : .secondary)
            }
            .padding(.vertical, Tokens.Space.s)
            .padding(.horizontal, Tokens.Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
