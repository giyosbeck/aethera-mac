import SwiftUI

/// Tier 2 — one big number with its label and a quieter line under it (the Dictations page's statistics).
struct StatTile: View {
    let value: String
    let label: LocalizedStringKey
    var detail: LocalizedStringKey?

    var body: some View {
        GlassCard(fill: true) {
            Text(value).font(Tokens.Text.largeTitle).foregroundStyle(Tokens.AppColor.textPrimary)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
            if let detail {
                Text(detail).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
        }
    }
}
