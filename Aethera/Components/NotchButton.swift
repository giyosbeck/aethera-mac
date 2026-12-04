import SwiftUI

/// The one button style inside the notch: symbol and/or label on a translucent rounded surface.
struct NotchButton: View {
    enum Role { case plain, primary, danger }

    var symbol: String?
    /// Aethera's own AE mark as the icon (Talk to Aethera, the Aethera window).
    var mark = false
    /// Aethera's character as the icon, in this mood (the home view's ear, where the closed notch keeps it).
    var avatar: AvatarMood?
    var title: String?
    var role: Role = .plain
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.xs) {
                if mark {
                    AEMark().fill(foreground)
                        .frame(width: Tokens.Size.markInline * 1.9, height: Tokens.Size.markInline)
                }
                if let avatar { AetheraAvatar(mood: avatar, height: Tokens.Avatar.ear) }
                if let symbol { Image(systemName: symbol).font(Tokens.Font.body) }
                if let title { Text(title).font(Tokens.Font.body) }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, title == nil ? 0 : Tokens.Space.m)
            .frame(minWidth: Tokens.Size.button, minHeight: Tokens.Size.button)
            .background(background, in: RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        switch role {
        case .plain: Tokens.Color.textPrimary
        case .primary: Tokens.Color.notch
        case .danger: Tokens.Color.textPrimary
        }
    }

    private var background: Color {
        switch role {
        case .plain: hovering ? Tokens.Color.surfaceHover : Tokens.Color.surface
        case .primary: Tokens.Color.textPrimary.opacity(hovering ? 0.85 : 1)
        case .danger: Tokens.Color.danger.opacity(hovering ? 0.75 : 0.55)
        }
    }
}
