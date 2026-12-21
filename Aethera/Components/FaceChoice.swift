import SwiftUI

/// Aethera's seven looks to choose from (Settings, the welcome tour).
struct FaceChoice: View {
    @Bindable var settings: AppSettings

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            ForEach(VisiCharacter.allCases) { look in
                Button { settings.look = look } label: { picture(look) }
                    .buttonStyle(.plain)
                    .help(Text(look.title))
                    .accessibilityLabel(Text(look.title))
                    .accessibilityAddTraits(settings.look == look ? .isSelected : [])
            }
        }
    }

    private func picture(_ look: VisiCharacter) -> some View {
        let side = Tokens.Face.choice, shape = RoundedRectangle(cornerRadius: Tokens.Radius.widget, style: .continuous)
        return FaceStill(scene: FaceScene(look: look), place: .picture(side: side))
            .frame(width: side, height: side)
            .background(Tokens.Color.notch, in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(settings.look == look ? Tokens.Brand.lapisOnBackground : .clear, lineWidth: Tokens.Space.xxs))
            .contentShape(shape)
    }
}

extension VisiCharacter {
    var title: LocalizedStringResource {
        switch self {
        case .sprout: "Sprout"
        case .lantern: "Lantern"
        case .warden: "Warden"
        case .visitor: "Visitor"
        case .flame: "Flame"
        case .keeper: "Keeper"
        case .sentinel: "Sentinel"
        }
    }
}
