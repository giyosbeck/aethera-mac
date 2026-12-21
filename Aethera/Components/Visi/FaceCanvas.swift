import AppKit
import Metal
import os
import QuartzCore

/// The character's own layer. It covers the notch panel (clicks fall through it), but only the square the character
/// stands in is ever drawn, and only when something moves (`FacePace`): outside a conversation there are no frames.
/// Moving or growing it needs no drawing by SwiftUI: the square is one Metal layer.
@MainActor
final class FaceCanvas: NSView {
    /// What it is told by SwiftUI on every change, and on every frame of the island's spring.
    struct Orders: Equatable {
        var scene = FaceScene()
        /// Where it stands now, and where it is going (the island may still be opening).
        var place: FacePlacement
        var goal: FacePlacement
        /// The island's top, below the panel's.
        var top: CGFloat = 0
        var open = false
        var around = FacePace.Around()
    }

    /// Pictures drawn since launch, for the cost self-tests.
    private(set) static var frames = 0

    /// The island it stands in, which cuts off what would reach past its round corners.
    private let room = CALayer()
    private let metal = CAMetalLayer()
    private var renderer: VisiRenderer?
    private var outline: VisiRenderer.Outline?
    private var link: CADisplayLink?
    /// Pictures the GPU still works on: a third would make the main thread wait.
    private let inFlight = OSAllocatedUnfairLock(initialState: 0)

    private var face: VisiEngine
    private var director = FaceDirector()
    private var orders: Orders?
    private let mic: @MainActor () -> Float
    private let voice: @MainActor () -> Double?

    private var lastStep: CFTimeInterval = 0
    private var changed: CFTimeInterval = 0
    private var pointer = CGPoint.zero
    private var pointerMoved: CFTimeInterval = -.infinity
    /// It looks this way by itself for a moment.
    private var glance: (at: VisiVec, until: CFTimeInterval)?
    private var stirs = 0
    private var nextStir: Timer?

    init(look: VisiCharacter, mic: @escaping @MainActor () -> Float, voice: @escaping @MainActor () -> Double?) {
        self.mic = mic
        self.voice = voice
        face = VisiEngine(look, resting: VisiPad(.calm))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(room)
        room.masksToBounds = true
        room.addSublayer(metal)
        metal.isOpaque = false
        metal.pixelFormat = VisiRenderer.format
        metal.colorspace = VisiRenderer.colours
        metal.framebufferOnly = true
        metal.contentsGravity = .resize
        Task { [weak self] in
            guard let renderer = await VisiRenderer.shared(), let self else { return }
            self.renderer = renderer
            self.outline = renderer.makeOutline()
            self.metal.device = renderer.device
            self.stir()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("made in code only") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else {
            nextStir?.invalidate()
            return
        }
        let link = displayLink(target: self, selector: #selector(tick))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        stir()
    }

    override func layout() {
        super.layout()
        lay()
    }

    // MARK: Orders

    func follow(_ next: Orders) {
        guard next != orders else { return }
        let changed = next.scene != orders?.scene || next.goal != orders?.goal || next.around != orders?.around
        orders = next
        director.follow(next.scene, &face)
        lay()
        if changed { stir() }
    }

    /// The pointer moved somewhere on screen. On the stage it always looks; from its corner only at what comes near.
    func noticePointer(_ at: CGPoint) {
        guard let orders, let head, orders.open || !(orders.around.fullScreen || orders.around.reduceMotion) else { return }
        let near = hypot(at.x - head.x, at.y - head.y) < Tokens.Face.notices
        guard near || orders.open else { return }
        pointer = at
        pointerMoved = CACurrentMediaTime()
        if !orders.scene.asleep { wake() }
    }

    private func lay() {
        guard let place = orders?.place, let goal = orders?.goal, let top = orders?.top else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Upwards: layer coordinates start at the foot.
        room.frame = CGRect(x: bounds.midX + place.roomX - place.roomWidth / 2, y: bounds.maxY - top - place.foot,
                            width: place.roomWidth, height: place.foot)
        room.cornerRadius = min(place.corner, place.foot / 2)
        room.maskedCorners = place.roundTop
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        metal.frame = CGRect(x: room.bounds.midX + place.x - place.roomX - place.side / 2, y: 0, width: place.side, height: place.side)
        // Drawn at the larger of the two sizes while it grows or shrinks: a new size for every frame would throw the
        // pictures under way out.
        let screen = window?.backingScaleFactor ?? 2
        let pixels = max(Self.pixels(goal.side, on: screen), Self.pixels(place.side, on: screen))
        if place == goal || pixels > metal.drawableSize.width { metal.drawableSize = CGSize(width: pixels, height: pixels) }
        CATransaction.commit()
    }

    /// How large it is drawn. Its edge is thinner than a pixel on a plain (1x) monitor and in the closed notch: drawn at
    /// twice the size and scaled down it is smooth there too.
    static func pixels(_ side: CGFloat, on screen: CGFloat) -> CGFloat {
        (side * screen * (screen < 2 || side <= Tokens.Face.small ? 2 : 1)).rounded()
    }

    /// The head's middle on screen.
    private var head: CGPoint? {
        guard let window, let place = orders?.goal, let top = orders?.top else { return nil }
        let above = place.side * place.shot.above / place.shot.tall
        let inWindow = convert(CGPoint(x: bounds.midX + place.x, y: bounds.maxY - top - place.foot + place.side - above), to: nil)
        return window.convertPoint(toScreen: inWindow)
    }

    // MARK: Pace

    /// Something happened: move until it has settled again.
    private func stir() {
        changed = CACurrentMediaTime()
        wake()
    }

    private func wake() {
        nextStir?.invalidate()
        nextStir = nil
        guard let link, link.isPaused, renderer != nil else { return }
        lastStep = 0
        link.isPaused = false
    }

    private func pace(_ now: CFTimeInterval) -> FacePace {
        guard let orders else { return .still }
        return FacePace.resolve(.init(scene: orders.scene, open: orders.open || voice() != nil,
                                      quietFor: now - changed, unnoticedFor: now - pointerMoved, blinking: face.blinking,
                                      around: orders.around))
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        switch pace(now) {
        case .still: link.isPaused = true
        case .resting:
            link.isPaused = true
            restUntilNextStir()
        case .moving(let fps):
            if link.preferredFrameRateRange.preferred != Float(fps) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(fps) / 2, maximum: Float(fps), preferred: Float(fps))
            }
            step(now)
            draw()
        }
    }

    /// It blinks by itself now and then, and sometimes looks around.
    private func restUntilNextStir() {
        var wait = TimeInterval.random(in: Tokens.Face.restBetween)
        if orders?.around.saveEnergy == true { wait *= 2 }
        let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.stirByItself() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        nextStir = timer
    }

    private func stirByItself() {
        stirs += 1
        let now = CACurrentMediaTime()
        let looks = stirs.isMultiple(of: Tokens.Face.glanceEvery) && orders?.around.saveEnergy != true
        if looks { glance = (VisiVec(x: .random(in: -0.9...0.9), y: .random(in: -0.7...0.1)), now + Tokens.Face.glances * 0.6) }
        face.blink()
        changed = now - Tokens.Face.settles + (looks ? Tokens.Face.glances : Tokens.Face.stirs)
        wake()
    }

    // MARK: Drawing

    private func step(_ now: CFTimeInterval) {
        // Paused for a while: carry on from where it stopped, never jump.
        let dt = lastStep == 0 ? 1.0 / 60 : min(0.1, now - lastStep)
        lastStep = now
        director.step(dt, voice: voice(), mic: mic(), &face)
        face.step(dt, seen: looks(now), still: orders?.around.reduceMotion == true)
    }

    /// Where it looks: at the pointer while that moves, else at you.
    private func looks(_ now: CFTimeInterval) -> VisiVec? {
        guard let orders, let head else { return nil }
        if let glance {
            if now < glance.until { return glance.at }
            self.glance = nil
        }
        guard now - pointerMoved < Tokens.Face.bored || orders.scene.carrying else { return nil }
        let reach = Tokens.Face.reach
        return VisiVec(x: min(1, max(-1, (pointer.x - head.x) / reach.width)), y: min(1, max(-1, (pointer.y - head.y) / reach.height)))
    }

    private func draw() {
        guard let renderer, let outline, let place = orders?.place, place.side > 0, metal.drawableSize.width > 0,
              inFlight.withLock({ $0 }) < 2, let drawable = metal.nextDrawable() else { return }
        guard let buffer = renderer.draw(face, size: CGSize(width: place.side, height: place.side),
                                         scale: metal.drawableSize.width / place.side,
                                         framing: place.framing,
                                         outline: outline, to: drawable.texture) else { return }
        inFlight.withLock { $0 += 1 }
        buffer.addCompletedHandler { [inFlight] _ in inFlight.withLock { $0 -= 1 } }
        buffer.present(drawable)
        buffer.commit()
        Self.frames += 1
    }
}
