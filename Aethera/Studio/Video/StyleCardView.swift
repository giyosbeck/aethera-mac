import SwiftUI

/// Tier 3 — one way of editing. Under the pointer its picture plays.
struct StyleCardView: View {
    let card: StyleCard
    let chosen: Bool
    let action: () -> Void
    @State private var still: CGImage?

    var body: some View {
        PictureCard(title: Text(card.title), detail: Text(card.detail), chosen: chosen, action: action) { pointed in
            StylePicture(card: card, still: still, playing: pointed)
        }
        .task(id: card.id) { still = await StylePictures.shared.still(card) }
    }
}

private struct StylePicture: View {
    let card: StyleCard
    let still: CGImage?
    let playing: Bool
    @State private var start = Date.now

    var body: some View {
        if playing {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { now in
                frame(StylePictures.shared.moving(card, at: now.date.timeIntervalSince(start).truncatingRemainder(dividingBy: StyleSample.seconds)) ?? still)
            }
            .onAppear { start = .now }
        } else {
            frame(still)
        }
    }

    /// Tall pictures fill the card; wide ones lie whole on a dark blur of themselves.
    @ViewBuilder private func frame(_ image: CGImage?) -> some View {
        if let image {
            let wide = image.width > image.height
            ZStack {
                if wide {
                    Color.clear.overlay { Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: 18).opacity(0.55) }
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else {
                    Color.clear.overlay(alignment: .bottom) { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                }
            }
            .clipped()
        } else {
            Color.clear
        }
    }
}

/// The cards' pictures, each drawn once.
@MainActor
final class StylePictures {
    static let shared = StylePictures()
    private var stills: [String: CGImage] = [:]
    private var plans: [String: EditPlan] = [:]
    private var drawings: [String: CGImage] = [:]

    func still(_ card: StyleCard) async -> CGImage? {
        if let ready = stills[card.id] { return ready }
        let plan = plan(card), drawing = await drawing(card)
        let image = await Task.detached(priority: .userInitiated) { StyleSample.image(plan, .init(card), drawing: drawing, at: StyleSample.still(card)) }.value
        // Scrolled away before its drawing was made: next time.
        if card.recipe.draws == nil || drawing != nil { stills[card.id] = image }
        return image
    }

    func moving(_ card: StyleCard, at time: Double) -> CGImage? { StyleSample.image(plan(card), .init(card), drawing: drawings[card.id], at: time) }

    private func drawing(_ card: StyleCard) async -> CGImage? {
        guard let draws = card.recipe.draws, let style = FilmStyle.named(draws.style) else { return nil }
        let image = await FilmPictures.shared.still(style, draws.place, in: card.recipe.ratio ?? .wide)
        drawings[card.id] = image
        return image
    }

    private func plan(_ card: StyleCard) -> EditPlan {
        if let ready = plans[card.id] { return ready }
        let new = StyleSample.plan(card)
        plans[card.id] = new
        return new
    }
}
