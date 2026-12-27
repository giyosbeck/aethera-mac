import SwiftUI

/// The one button style inside the notch: symbol and/or label on a capsule of Liquid Glass (a translucent fill below
/// macOS 26 and in snapshots).
struct NotchButton: View {
    enum Role { case plain, primary, danger }

    var symbol: String?
    /// Aethera's own globe mark as the icon (Talk to Aethera, the Aethera window).
    var mark = false
    var title: String?
    var role: Role = .plain
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.xs) {
                if mark {
                    AetheraMark().fill(foreground)
                        .frame(width: Tokens.Size.markInline, height: Tokens.Size.markInline)
                }
                if let symbol { Image(systemName: symbol).font(Tokens.Font.body) }
                if let title { Text(title).font(Tokens.Font.body) }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, title == nil ? 0 : Tokens.Space.m)
            .frame(minWidth: Tokens.Size.button, minHeight: Tokens.Size.button)
            .modifier(NotchControlGlass(tint: glassTint, fill: background))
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

    /// Glass of its own colour for the main action and a dangerous one; the rest is clear.
    private var glassTint: Color? {
        switch role {
        case .plain: nil
        case .primary: Tokens.Color.textPrimary
        case .danger: Tokens.Color.danger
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

private struct NotchControlGlass: ViewModifier {
    let tint: Color?
    let fill: Color

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), !GlassRendering.flat {
            content.glassEffect(.regular.tint(tint).interactive(), in: Capsule())
        } else {
            content.background(fill, in: Capsule())
        }
    }
}
