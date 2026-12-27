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
        case .needed: Tokens.Brand.needed
        case .info: Tokens.Brand.lapisOnBackground
        }
    }
}
