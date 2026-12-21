import SwiftUI

/// Aethera's character on the notch: one creature for the whole island. It covers the panel and stands wherever
/// `FacePlacement` puts it; the island's own animation carries it from one place to the next.
struct AetheraFace: View {
    let model: NotchModel
    @State private var asleep = false
    @Environment(\.faceIsStill) private var isStill
    @Environment(\.faceSleepAfter) private var sleepAfter

    /// Nothing going on: only then it falls asleep.
    private var quiet: Bool { model.presentation == .mark && !model.dragging }

    private var sleepsAfter: TimeInterval {
        if model.context.screenOff { return 0 }
        return model.context.saveEnergy ? min(sleepAfter, Tokens.Live.sleepAfterSaving) : sleepAfter
    }

    var body: some View {
        let place = model.facePlacement, scene = model.faceScene(asleep: asleep && quiet)
        let top = model.hasNotch ? 0 : Tokens.Radius.islandGap
        Group {
            if isStill {
                FaceStill(scene: scene, place: place, top: top)
            } else {
                FaceLayer(model: model, orders: .init(scene: scene, place: place, goal: place, top: top,
                                                      open: model.state != .idle || model.home || model.dragging, around: model.context.forFace))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: Nap(quiet: quiet, after: sleepsAfter)) {
            asleep = false
            guard quiet else { return }
            try? await Task.sleep(for: .seconds(sleepsAfter), tolerance: .seconds(1))
            if !Task.isCancelled { asleep = true }
        }
    }

    private struct Nap: Equatable { var quiet: Bool, after: TimeInterval }
}

extension EnvironmentValues {
    /// Pictures and tests: the character is drawn once, a moment after its scene began (`ImageRenderer` can't draw a layer).
    @Entry var faceIsStill = false
    /// The cost self-test makes it fall asleep sooner.
    @Entry var faceSleepAfter: TimeInterval = Tokens.Face.sleepAfter
}

/// Hands the canvas the scene, and its place on every frame of the island's spring.
private struct FaceLayer: View, @preconcurrency Animatable {
    let model: NotchModel
    var orders: FaceCanvas.Orders

    var animatableData: FacePlacement.AnimatableData {
        get { orders.place.animatableData }
        set { orders.place.animatableData = newValue }
    }

    var body: some View { Canvas(model: model, orders: orders) }

    private struct Canvas: NSViewRepresentable {
        let model: NotchModel
        let orders: FaceCanvas.Orders

        func makeNSView(context: Context) -> FaceCanvas {
            let canvas = FaceCanvas(look: model.look, mic: { [weak model] in model?.levels.last ?? 0 },
                                    voice: { [weak model] in model?.voice?.level() })
            model.onPointer = { [weak canvas] in canvas?.noticePointer($0) }
            return canvas
        }

        func updateNSView(_ canvas: FaceCanvas, context: Context) { canvas.follow(orders) }
    }
}

/// The character as a picture, a moment into its scene.
struct FaceStill: View {
    let scene: FaceScene
    let place: FacePlacement
    var top: CGFloat = 0
    @State private var drawn: CGImage?
    @Environment(\.faceIsStill) private var isStill

    var body: some View {
        let image = isStill ? Self.renderer.flatMap { Self.picture(scene, place, $0) } : drawn
        ZStack {
            if let image {
                Image(decorative: image, scale: 2)
                    .frame(width: place.side, height: place.side)
                    .offset(x: place.x - place.roomX, y: place.foot - place.side)
            }
        }
        .frame(width: place.roomWidth, height: place.foot, alignment: .top)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: place.roundTop ? place.corner : 0,
                                          bottomLeadingRadius: place.corner, bottomTrailingRadius: place.corner,
                                          topTrailingRadius: place.roundTop ? place.corner : 0))
        .offset(x: place.roomX, y: top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: Wanted(scene: scene, place: place)) {
            guard !isStill, let renderer = await VisiRenderer.shared() else { return }
            let (scene, place) = (scene, place)
            drawn = await Task.detached { Self.picture(scene, place, renderer) }.value
        }
    }

    private struct Wanted: Equatable { var scene: FaceScene, place: FacePlacement }

    /// Snapshots draw at once (`ImageRenderer` doesn't wait); on screen it is drawn off the main thread.
    private static let renderer = try? VisiRenderer()

    private nonisolated static func picture(_ scene: FaceScene, _ place: FacePlacement, _ renderer: VisiRenderer) -> CGImage? {
        var face = VisiEngine(scene.look, resting: VisiPad(scene.resting), random: VisiRandom(seed: 5))
        var director = FaceDirector()
        // The voice of a still: loud and quiet by turns, so a speaking face looks it.
        let speaks = [.speaking, .happy].contains(scene.mood)
        director.follow(scene, &face)
        // Thinking takes longest: it gathers into the ball.
        for i in 0..<(scene.mood == .thinking ? 240 : 96) {
            director.step(1.0 / 60, voice: speaks ? 0.5 + 0.4 * sin(Double(i) * 0.4) : nil, mic: 0.3, &face)
            face.step(1.0 / 60)
        }
        while face.blinking { face.step(1.0 / 60) }
        return renderer.image(face, size: CGSize(width: place.side, height: place.side), scale: 2,
                              framing: place.framing)
    }
}
