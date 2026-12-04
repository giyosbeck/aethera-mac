import SwiftUI

/// A Aethera card: icon + title, the detail line, a short list, and Yes/No for a question.
struct NotchCardView: View {
    let card: NotchCard
    /// Microphone levels while Aethera listens on — a thin live strip so the user sees it still hears them.
    let levels: [Float]
    let listening: Bool
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.xs) {
            HStack(alignment: .top, spacing: Tokens.Space.s) {
                Image(systemName: card.symbol)
                    .font(Tokens.Font.title)
                    .foregroundStyle(tint)
                    .frame(width: Tokens.Size.icon + 4)
                Text(card.title)
                    .font(Tokens.Font.body)
                    .foregroundStyle(Tokens.Color.textPrimary)
                    .lineLimit(card.kind == .answer ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if listening { MiniLevel(levels: levels) }
            }
            if let detail = card.detail {
                Text("“\(detail)”")
                    .font(Tokens.Font.caption)
                    .foregroundStyle(Tokens.Color.textSecondary)
                    .lineLimit(card.detailLines)
                    .padding(.leading, Tokens.Size.icon + 4 + Tokens.Space.s)
            }
            ForEach(Array(card.items.enumerated()), id: \.offset) { _, item in
                Text("·  \(item)")
                    .font(Tokens.Font.caption)
                    .foregroundStyle(Tokens.Color.textSecondary)
                    .lineLimit(1)
                    .padding(.leading, Tokens.Size.icon + 4 + Tokens.Space.s)
            }
            if card.kind == .confirm {
                HStack(spacing: Tokens.Space.s) {
                    Spacer()
                    Text("Say yes or no").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                    NotchButton(title: String(localized: "No")) { onAnswer(false) }
                    NotchButton(title: String(localized: "Yes"), role: .primary) { onAnswer(true) }
                }
                .padding(.top, Tokens.Space.xs)
            }
            if card.kind == .copy {
                HStack(spacing: Tokens.Space.s) {
                    Spacer()
                    NotchButton(title: String(localized: "Copy"), role: .primary) { onAnswer(true) }
                }
                .padding(.top, Tokens.Space.xs)
            }
            if card.kind == .note {
                HStack(spacing: Tokens.Space.s) {
                    Spacer()
                    NotchButton(symbol: "doc.on.doc", title: String(localized: "Copy transcript")) { onAnswer(true) }
                    NotchButton(symbol: "arrow.up.forward.app", title: String(localized: "Open"), role: .primary) { onAnswer(false) }
                }
                .padding(.top, Tokens.Space.xs)
            }
        }
        .frame(width: Tokens.Size.cardWidth - 2 * Tokens.Space.islandSide, alignment: .leading)
    }

    private var tint: Color {
        switch card.kind {
        case .confirm, .copy, .note: Tokens.Color.accent
        case .problem: Tokens.Color.danger
        case .result, .answer: Tokens.Color.good
        }
    }
}

/// Five bars of the current mic level.
private struct MiniLevel: View {
    let levels: [Float]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(levels.suffix(5).enumerated()), id: \.offset) { _, l in
                Capsule().fill(Tokens.Color.waveform)
                    .frame(width: 2, height: max(2, CGFloat(l) * Tokens.Size.icon))
            }
        }
        .frame(height: Tokens.Size.icon)
    }
}
