import SwiftUI

/// Tier 2 — a style to pick: its picture, its name, what it does. The picture is told when the pointer is on the card.
struct PictureCard<Picture: View>: View {
    let title: Text
    let detail: Text
    let chosen: Bool
    let action: () -> Void
    @ViewBuilder let picture: (_ pointed: Bool) -> Picture
    @State private var pointed = false
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                picture(pointed)
                    .frame(maxWidth: .infinity).frame(height: Tokens.Video.card.height)
                    .background(Tokens.Video.player)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(chosen ? Tokens.AppColor.highlight : Tokens.Glass.edge, lineWidth: chosen ? 3 : Tokens.Glass.hairline))
                    .overlay(alignment: .topTrailing) { if chosen { tick } }
                VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                    title.font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary).lineLimit(1)
                    detail.font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                        .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, Tokens.Space.xs)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { pointed = $0 && !calm }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }

    private var tick: some View {
        Image(systemName: "checkmark.circle.fill").font(Tokens.Text.title).symbolRenderingMode(.palette)
            .foregroundStyle(Tokens.Video.onPicture, Tokens.Glass.tint).padding(Tokens.Space.s).accessibilityHidden(true)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Tokens.Video.cardRadius, style: .continuous) }
}
