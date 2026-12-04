import SwiftUI

/// Small coloured status capsule: allowed / needed / info.
struct StatusPill: View {
    enum Kind { case ok, needed, info }

    let text: String
    let kind: Kind

    var body: some View {
        Label(text, systemImage: icon)
            .font(Tokens.Text.caption.weight(.semibold))
            .padding(.horizontal, Tokens.Space.s)
            .padding(.vertical, Tokens.Space.xs)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private var icon: String {
        switch kind {
        case .ok: "checkmark.circle.fill"
        case .needed: "exclamationmark.circle.fill"
        case .info: "info.circle.fill"
        }
    }

    private var color: Color {
        switch kind {
        case .ok: Tokens.Brand.good
        case .needed: Tokens.Brand.redline
        case .info: Tokens.Brand.lapisOnBackground
        }
    }
}

/// The two button looks used across onboarding and settings.
struct BrandButtonStyle: ButtonStyle {
    enum Variant { case primary, secondary }
    var variant: Variant = .primary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Tokens.Text.body.weight(.semibold))
            .padding(.horizontal, Tokens.Space.l)
            .padding(.vertical, Tokens.Space.s)
            .foregroundStyle(variant == .primary ? Color.white : Tokens.Brand.lapisOnBackground)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Space.s, style: .continuous)
                    .fill(variant == .primary ? Tokens.Brand.lapis : Tokens.Brand.lapisOnBackground.opacity(0.16))
            )
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}
