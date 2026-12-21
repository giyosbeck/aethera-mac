import AVFoundation
import Foundation
import Testing
@testable import Aethera

/// Aethera's character (owner 2026-11-17: "a living character in the notch"). Its moods must say what Aethera is
/// really doing, and it must cost nothing at rest — the notch is on screen all day.
@Suite("Face moods")
struct FaceMoodTests {
    typealias I = FaceMood.Input

    @Test("Each working state shows its own mood: it listens, it thinks while loading/transcribing/routing, it answers")
    func working() {
        #expect(FaceMood.resolve(I(state: .listening)) == .listening)
        #expect(FaceMood.resolve(I(state: .preparing)) == .thinking)
        #expect(FaceMood.resolve(I(state: .transcribing)) == .thinking)
        #expect(FaceMood.resolve(I(state: .thinking)) == .thinking)
        #expect(FaceMood.resolve(I(state: .result("Timer set."))) == .speaking)
    }

    @Test("Something went wrong — an error, or a problem card — always looks like a problem, never like success")
    func problems() {
        #expect(FaceMood.resolve(I(state: .error("No microphone"))) == .error)
        #expect(FaceMood.resolve(I(state: .result("x"), card: .problem)) == .error)
        #expect(FaceMood.resolve(I(state: .listening, card: .problem)) == .error)
    }

    @Test("A finished action is happy; a spoken answer keeps it speaking")
    func cards() {
        #expect(FaceMood.resolve(I(state: .result("x"), card: .result)) == .happy)
        #expect(FaceMood.resolve(I(state: .result("x"), card: .copy)) == .happy)
        #expect(FaceMood.resolve(I(state: .result("x"), card: .answer)) == .speaking)
    }

    @Test("In the closed notch its own news is happy; nothing going on is idle")
    func idle() {
        #expect(FaceMood.resolve(I()) == .idle)
        #expect(FaceMood.resolve(I(peekMark: true)) == .happy)
    }

    @MainActor @Test("The notch model feeds the rule: Aethera's own work")
    func fromModel() {
        let m = NotchModel()
        #expect(m.faceMood == .idle)
        m.state = .thinking
        #expect(m.faceMood == .thinking)
    }
}

/// Where the character stands. WHY: it is one creature the island carries around, and it must never cover the menu bar,
/// hide behind the camera or stand in the words.
@MainActor
@Suite("Face placement")
struct FacePlacementTests {
    private func model(_ set: (NotchModel) -> Void = { _ in }) -> NotchModel {
        let m = NotchModel()
        m.collapsedSize = CGSize(width: 185, height: 32)
        set(m)
        return m
    }

    /// Half the widest head (sprout) in points.
    private func halfHead(_ p: FacePlacement) -> CGFloat { p.side * VisiHead.big.wide / p.shot.tall }

    @Test("Closed, it stands right of the camera and no taller than the notch — alone, beside a timer and beside music")
    func closed() {
        let track = NotchModel.Track(title: "t", artist: "a", app: "Spotify", playing: true, duration: 9, position: 0, positionAt: .now, id: "1")
        for m in [model(), model { $0.timerEnds = [.now.addingTimeInterval(60)] }, model { $0.track = track }] {
            let p = m.facePlacement
            #expect(p.foot == 32 && p.side <= 32)
            #expect(p.x - halfHead(p) >= 185 / 2)
            #expect(p.x + halfHead(p) <= 185 / 2 + m.rightEar)
        }
        let pill = model { $0.hasNotch = false; $0.collapsedSize = Tokens.Size.virtualNotch }
        #expect(pill.facePlacement.x == 0)
        #expect(pill.facePlacement.corner == Tokens.Size.virtualNotch.height / 2 && pill.facePlacement.roundTop)
    }

    @Test("Open, it grows many times over and stands on the island's lower edge, left of the camera")
    func open() {
        let closed = model().facePlacement
        let states: [(NotchModel) -> Void] = [
            { $0.home = true }, { $0.home = true; $0.tab = .shelf }, { $0.state = .listening }, { $0.state = .thinking },
            { $0.state = .result("Timer set.") }, { $0.state = .result("x"); $0.card = .result(for: .answer, spoken: "x", facts: "") },
            { $0.dictating = true; $0.state = .listening },
        ]
        for set in states {
            let m = model(set), p = m.facePlacement
            #expect(halfHead(p) > 1.8 * halfHead(closed))
            #expect(p.foot == m.visibleSize.height)
            #expect(p.x + halfHead(p) <= -185 / 2)                     // not behind the camera
            #expect(p.x - halfHead(p) >= -m.visibleSize.width / 2)     // not over the island's edge
            // Broad shoulders end where the island does: its sides, its round corners.
            #expect(p.roomWidth == m.visibleSize.width - 2 * Tokens.Radius.notchTop && p.roomX == 0)
            #expect(p.corner == NotchShape.islandRadius(height: m.visibleSize.height, collapsed: false) && !p.roundTop)
        }
        let home = model { $0.home = true }, talk = model { $0.state = .listening }
        #expect(halfHead(home.facePlacement) > halfHead(talk.facePlacement))
    }

    @Test("It comes closer to speak (owner 2026-12-21), and dictation keeps it small")
    func closer() {
        let listens = model { $0.state = .listening }.facePlacement, speaks = model { $0.state = .result("Yes.") }.facePlacement
        #expect(halfHead(speaks) > halfHead(listens))
        let dictates = model { $0.dictating = true; $0.state = .listening }.facePlacement
        #expect(halfHead(dictates) < halfHead(listens))
    }
}

/// WHY: the closed notch is on screen all day. At rest the character must not be drawn at all.
@Suite("Face pace")
struct FacePaceTests {
    private func pace(_ set: (inout FacePace.Input) -> Void) -> FacePace {
        var i = FacePace.Input(quietFor: 60)
        set(&i)
        return FacePace.resolve(i)
    }

    @Test("Quiet: no frames, only a stir now and then; asleep, not even that")
    func rest() {
        #expect(pace { _ in } == .resting)
        #expect(pace { $0.scene.asleep = true } == .still)
        #expect(pace { $0.quietFor = 0.5 } == .moving(fps: Tokens.Face.quietFps))  // settling after a change
        #expect(pace { $0.scene.asleep = true; $0.quietFor = 0.5 } == .moving(fps: Tokens.Face.quietFps))  // eyes closing
    }

    @Test("It never comes to rest in the middle of a blink, eyes shut for seconds")
    func finishesTheBlink() {
        #expect(pace { $0.blinking = true } == .moving(fps: Tokens.Face.quietFps))
        #expect(pace { $0.blinking = true; $0.scene.asleep = true } == .still)
        #expect(pace { $0.blinking = true; $0.around.screenOff = true } == .still)
    }

    @Test("It watches the pointer only for a moment, and under a full-screen app it holds still")
    func pointerAndFullScreen() {
        #expect(pace { $0.unnoticedFor = 0.1 } == .moving(fps: Tokens.Face.quietFps))
        #expect(pace { $0.unnoticedFor = Tokens.Face.follows } == .resting)
        #expect(pace { $0.around.fullScreen = true } == .still)
        #expect(pace { $0.around.fullScreen = true; $0.scene.music = true } == .still)
        #expect(pace { $0.around.fullScreen = true; $0.open = true } == .moving(fps: Tokens.Face.fps))
    }

    @Test("Another app coming to the front is no reason to move")
    func appSwitch() {
        #expect(NotchContext(frontmost: "a").forFace == NotchContext(frontmost: "b").forFace)
        #expect(NotchContext().forFace != NotchContext(screenOff: true).forFace)
    }

    @Test("A conversation and the stage are smooth, slower while saving energy; music is danced to")
    func moving() {
        #expect(pace { $0.open = true } == .moving(fps: Tokens.Face.fps))
        #expect(pace { $0.open = true; $0.around.saveEnergy = true } == .moving(fps: Tokens.Face.quietFps))
        #expect(pace { $0.scene.music = true } == .moving(fps: Tokens.Face.quietFps))
    }

    @Test("Nothing is drawn where nobody sees it, and Reduce Motion takes the pose and holds it")
    func nobodySees() {
        #expect(pace { $0.open = true; $0.around.screenOff = true } == .still)
        #expect(pace { $0.open = true; $0.around.reduceMotion = true } == .still)
        #expect(pace { $0.open = true; $0.around.reduceMotion = true; $0.quietFor = 0 } != .still)
    }
}

/// WHY: what the character does is how the user reads what Aethera is doing.
@Suite("Face director")
struct FaceDirectorTests {
    /// The director and the character together, played forward.
    private struct Play {
        var face = VisiEngine(.sprout, resting: VisiPad(.calm), random: VisiRandom(seed: 3))
        var director = FaceDirector()

        init(_ first: FaceScene = FaceScene()) { director.follow(first, &face) }

        mutating func scene(_ next: FaceScene) { director.follow(next, &face) }
        mutating func run(_ seconds: Double, voice: Double? = nil, mic: Float = 0) {
            for _ in 0..<Int(seconds * 60) {
                director.step(1.0 / 60, voice: voice, mic: mic, &face)
                face.step(1.0 / 60)
            }
        }
    }

    @Test("A whole conversation: it listens, thinks, gathers into the ball while it works, and is itself again to speak")
    func conversation() {
        var p = Play()
        p.scene(FaceScene(mood: .listening))
        #expect(p.face.activity == .listening)
        p.scene(FaceScene(mood: .thinking))
        p.run(0.3)
        #expect(p.face.activity == .thinking && p.face.form == .figure)  // a quick answer never shows the ball
        p.run(2)
        #expect(p.face.activity == .working && p.face.form == .ball)
        p.scene(FaceScene(mood: .speaking))
        p.run(0.2, voice: 0.6)
        #expect(p.face.activity == .speaking && p.face.form == .figure)
        p.scene(FaceScene())
        p.run(0.2)
        #expect(p.face.activity == .idle && p.face.feeling == nil)
    }

    @Test("The voice decides that it speaks, whatever the island shows; “let me look” ends and it thinks on")
    func voiceWins() {
        var p = Play()
        p.scene(FaceScene(mood: .thinking))
        p.run(0.2, voice: 0.5)
        #expect(p.face.activity == .speaking)
        p.run(0.1)
        #expect(p.face.activity == .thinking)
    }

    @Test("Starting Aethera is not news: a full shelf, a chosen look and earlier petting move nothing")
    func firstScene() {
        #expect(Play(FaceScene(shelved: 5, pets: 2, look: .flame)).face.feeling == nil)
        var p = Play(FaceScene(shelved: 5))
        p.scene(FaceScene(shelved: 6))
        #expect(p.face.feeling == VisiPad(.delighted))  // but a file it is given is
    }

    @Test("Its feelings say how it went: glad when done, unsure when nothing was found, flat when something broke")
    func feelings() {
        func feels(_ s: FaceScene) -> VisiPad? { var p = Play(); p.scene(s); return p.face.feeling }
        #expect(feels(FaceScene(mood: .happy)) == VisiPad(.delighted))
        #expect(feels(FaceScene(mood: .error)) == VisiPad(.unsure))
        #expect(feels(FaceScene(mood: .error, broken: true)) == VisiPad(.deflated))
        #expect(feels(FaceScene(mood: .speaking, tone: .question)) == VisiPad(.curious))
        #expect(feels(FaceScene(pets: 1)) == VisiPad(.delighted))
        #expect(feels(FaceScene(carrying: true)) == VisiPad(.curious))
    }

    @Test("Asleep its eyes are shut; woken it is startled for a moment, then itself")
    func sleep() {
        var p = Play()
        p.scene(FaceScene(asleep: true))
        p.run(1)
        #expect(p.face.mind.openLeft < 0.05)
        p.scene(FaceScene())
        #expect(p.face.feeling == VisiPad(.startled))
        p.run(1)
        #expect(p.face.feeling == nil && p.face.mind.openLeft > 0.9)
    }

    @Test("It rests in the mood of the hour, and is tired on an empty battery")
    func hours() {
        #expect(FaceScene(hour: 8).resting == .warm)
        #expect(FaceScene(hour: 14).resting == .calm)
        #expect(FaceScene(hour: 1).resting == .docile)
        #expect(FaceScene(tired: true, hour: 14).resting == .deflated)
    }

    @MainActor @Test("The scene is read from the notch: a question, an exclamation, an error, music, the charger")
    func fromModel() {
        let m = NotchModel()
        m.state = .result("Should I open it?")
        #expect(m.faceScene(asleep: false).tone == .question)
        m.card = .result(for: .answer, spoken: "Done!”", facts: "")
        #expect(m.faceScene(asleep: false).tone == .joy)
        m.state = .error("No microphone")
        #expect(m.faceScene(asleep: false).broken)
        m.state = .idle
        m.card = nil
        m.track = .init(title: "t", artist: "a", app: "Spotify", playing: true, duration: 9, position: 0, positionAt: .now, id: "1")
        #expect(m.faceScene(asleep: false).music)
        m.context.saveEnergy = true
        #expect(!m.faceScene(asleep: false).music)
        m.showPeek(.init(symbol: "battery.100.bolt", text: "Charging", good: true, urgency: 1), for: 60)
        #expect(m.faceScene(asleep: false).news == .charging)
    }
}

/// WHY: the character's camera must never cut its head off, and a change of look must not blink.
@Suite("Face engine")
struct FaceEngineTests {
    private func engine(_ look: VisiCharacter, _ mood: VisiFeeling.Name) -> VisiEngine {
        var e = VisiEngine(look, resting: VisiPad(mood), random: VisiRandom(seed: 2))
        for _ in 0..<120 { e.step(1.0 / 60) }
        return e
    }

    @Test("Every look in every feeling keeps its crown inside the picture")
    func headroom() {
        for look in VisiCharacter.allCases {
            for mood in VisiFeeling.Name.allCases {
                for shot in [Tokens.Face.ear, Tokens.Face.stage, Tokens.Face.talk, Tokens.Face.close] {
                    let cells = engine(look, mood).cells(size: CGSize(width: 100, height: 100), scale: 1,
                                                         framing: .portrait(tall: shot.tall, above: shot.above))
                    let unit = Double(cells[6].x), lift = Double(cells[6].y), zoom = Double(cells[12].x)
                    let half = Double(cells[1].y), pivot = Double(cells[1].z), tall = Double(cells[12].y)
                    let crown = (pivot + (half - pivot) * tall + Double(cells[13].y)) * zoom
                    #expect((crown + lift) * unit <= 51, "\(look) \(mood) at \(shot)")
                }
            }
        }
    }

    @Test("Small pictures leave out the texture finer than their pixels: it drew stripes over the shoulders")
    func fineTexture() {
        let e = engine(.keeper, .calm), shot = VisiFraming.portrait(tall: Tokens.Face.talk.tall, above: Tokens.Face.talk.above)
        let small = e.cells(size: CGSize(width: 56, height: 56), scale: 2, framing: shot)[5].z
        let stage = e.cells(size: CGSize(width: 236, height: 236), scale: 2, framing: shot)[5].z
        #expect(small == 0 && stage > 0)
    }

    @MainActor @Test("On a plain 1x monitor and in the closed notch it is drawn at twice its pixels: its edge was jagged (2026-12-21)")
    func smoothEdges() {
        #expect(FaceCanvas.pixels(30, on: 1) == 60)
        #expect(FaceCanvas.pixels(236, on: 1) == 472)
        #expect(FaceCanvas.pixels(32, on: 2) == 128)
        #expect(FaceCanvas.pixels(236, on: 2) == 472)  // Retina, large: fine as it is
    }

    @Test("A change of look passes through every shape between: no jump, and it ends as the new one")
    func morph() {
        var e = engine(.sprout, .calm)
        e.turn(into: .flame)
        var wide = e.figure.wide, largest = 0.0
        for _ in 0..<60 {
            e.step(1.0 / 60)
            largest = max(largest, abs(e.figure.wide - wide))
            wide = e.figure.wide
        }
        #expect(largest < 0.004)
        #expect(e.figure == VisiFigure(.flame))
    }

    @Test("Paused for an hour, it carries on where it stopped")
    func pause() {
        var e = engine(.sprout, .calm)
        let before = e.cells(size: CGSize(width: 100, height: 100), scale: 1, framing: .bust)
        e.step(1.0 / 60)
        let after = e.cells(size: CGSize(width: 100, height: 100), scale: 1, framing: .bust)
        for (a, b) in zip(before, after) { for i in 0..<4 { #expect(abs(a[i] - b[i]) < 0.6) } }
    }
}

/// WHY: the face moves with the words, so the level has to be the sound's own, at the moment it is heard.
@MainActor
@Suite("Voice envelope")
struct VoiceEnvelopeTests {
    /// `seconds` of a tone, silent in its second half.
    private func tone(_ seconds: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
        let count = Int(seconds * 24_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))!
        buffer.frameLength = AVAudioFrameCount(count)
        for i in 0..<count { buffer.floatChannelData![0][i] = i < count / 2 ? 0.3 * sin(Float(i) * 0.1) : 0 }
        return buffer
    }

    @Test("Loud where the sound is loud, zero where it is silent, nothing once it has ended")
    func follows() {
        let v = VoiceEnvelope()
        #expect(v.level(at: 10) == nil)
        v.queue(tone(1), now: 10)
        #expect((v.level(at: 10.2) ?? 0) > 0.7)
        #expect(v.level(at: 10.8) == 0)
        #expect(v.level(at: 11 + VoiceEnvelope.breath + 0.1) == nil)
    }

    @Test("Queued pieces follow each other; a breath between sentences is still speaking; a cut ends it at once")
    func queue() {
        let v = VoiceEnvelope()
        v.queue(tone(1), now: 10)
        v.queue(tone(1), now: 10.1)
        #expect((v.level(at: 11.2) ?? 0) > 0.7)
        #expect(v.level(at: 12.3) == 0)
        v.stop()
        #expect(v.level(at: 11.2) == nil)
    }

    @Test("A player that gave up at once (no sound device) leaves no face talking in silence")
    func neverPlayed() {
        let v = VoiceEnvelope()
        v.queue(tone(4), now: 10)
        v.played(now: 10.01)
        #expect(v.level(at: 10.5) == nil)
        v.queue(tone(1), now: 20)
        v.played(now: 21.02)   // really played: the breath after it still counts as speaking
        #expect(v.level(at: 21.1) == 0)
    }
}

@MainActor
@Suite("Face look")
struct FaceLookTests {
    @Test("The chosen look is kept, and the notch's button goes through all seven")
    func kept() {
        let suite = "face-look-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).look == .sprout)
        AppSettings(defaults: defaults).look = .keeper
        #expect(AppSettings(defaults: defaults).look == .keeper)
        var seen: Set<VisiCharacter> = [], look = VisiCharacter.sprout
        for _ in VisiCharacter.allCases { seen.insert(look); look = look.next }
        #expect(seen.count == VisiCharacter.allCases.count && look == .sprout)
    }
}
