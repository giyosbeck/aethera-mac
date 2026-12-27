import SwiftUI

/// Tier 1 — pick one of a few: a glass capsule with lapis glass on the chosen one (pages' tabs, filters, settings).
struct GlassTabs<Tab: Hashable & Identifiable>: View {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    var symbol: ((Tab) -> String)?
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var chosen

    var body: some View {
        HStack(spacing: Tokens.Space.xxs) {
            ForEach(tabs) { tab in
                Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { selection = tab } } label: { label(tab) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == selection ? .isSelected : [])
            }
        }
        .padding(Tokens.Space.xs)
        .environment(\.onGlass, true)
        .glassSurface(.pane, in: Capsule())
        .accessibilityElement(children: .contain)
    }

    private func label(_ tab: Tab) -> some View {
        let on = tab == selection
        return HStack(spacing: Tokens.Space.xs) {
            if let symbol { Image(systemName: symbol(tab)) }
            Text(title(tab)).lineLimit(1).fixedSize()
        }
        .font(Tokens.Text.body.weight(.medium))
        .foregroundStyle(on ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary)
        .padding(.horizontal, Tokens.Space.m)
        .frame(height: Tokens.Size.button)
        .background { if on { Capsule().fill(Tokens.Glass.tint).matchedGeometryEffect(id: "chosen", in: chosen) } }
        .contentShape(Capsule())
    }
}
