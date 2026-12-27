import SwiftUI

/// Tier 1 — the one button look of every Aethera window: Liquid Glass on macOS 26+, the system's bordered buttons below.
/// On a pane the quiet ones are a light fill (glass can't see through glass); the main action stays lapis everywhere.
struct GlassButtonStyle: PrimitiveButtonStyle {
    enum Variant { case primary, secondary }
    var variant: Variant = .secondary

    func makeBody(configuration: Configuration) -> some View { GlassButtonBody(variant: variant, configuration: configuration) }
}

extension PrimitiveButtonStyle where Self == GlassButtonStyle {
    static var glassPrimary: GlassButtonStyle { .init(variant: .primary) }
    static var glassSecondary: GlassButtonStyle { .init(variant: .secondary) }
}

private struct GlassButtonBody: View {
    let variant: GlassButtonStyle.Variant
    let configuration: PrimitiveButtonStyleConfiguration
    @Environment(\.onGlass) private var onGlass

    var body: some View {
        styled.buttonBorderShape(.capsule).font(Tokens.Text.body.weight(.medium))
    }

    @ViewBuilder private var styled: some View {
        let button = Button(configuration)
        if #available(macOS 26.0, *), !GlassRendering.flat {
            switch variant {
            case .primary: button.buttonStyle(.glassProminent).tint(Tokens.Glass.tint)
            // No tint: a tinted `.glass` becomes a second main action.
            case .secondary: if onGlass { button.buttonStyle(.bordered).tint(nil) } else { button.buttonStyle(.glass).tint(nil) }
            }
        } else {
            switch variant {
            case .primary: button.buttonStyle(.borderedProminent).tint(Tokens.Glass.tint)
            case .secondary: button.buttonStyle(.bordered).tint(nil)
            }
        }
    }
}

/// Tier 1 — a symbol alone in a row (copy, delete, show in Finder): quiet until the pointer is over it.
struct RowButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(Tokens.Text.body)
                .foregroundStyle(hovering ? Tokens.AppColor.textPrimary : Tokens.AppColor.textSecondary)
                .frame(width: Tokens.Size.button, height: Tokens.Size.button)
                .background(hovering ? Tokens.Glass.insetHover : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text(label))
        .accessibilityLabel(Text(label))
    }
}
