import SwiftUI

/// One line of text inside the notch. `role` picks the token style so views never pick fonts/colours themselves.
struct NotchLabel: View {
    enum Role { case primary, secondary, danger }

    let text: String
    var role: Role = .primary

    var body: some View {
        Text(text)
            .font(role == .secondary ? Tokens.Font.caption : Tokens.Font.body)
            .foregroundStyle(color)
            .lineLimit(2)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
    }

    private var color: Color {
        switch role {
        case .primary: Tokens.Color.textPrimary
        case .secondary: Tokens.Color.textSecondary
        case .danger: Tokens.Color.danger
        }
    }
}
