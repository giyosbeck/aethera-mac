import Foundation

/// What the notch knows, reduced to what Aethera's character reacts to.
struct FaceScene: Equatable, Sendable {
    /// How a spoken answer ends.
    enum Tone: Equatable, Sendable { case plain, question, joy }
    /// The news under the closed notch.
    enum News: Equatable, Sendable { case song, own, charging, unplugged, saved }

    var mood = FaceMood.idle
    /// Something broke (an error), rather than "couldn't find it".
    var broken = false
    var tone = Tone.plain
    var news: News?
    var home = false
    /// Music plays and may be danced to.
    var music = false
    /// A file is being carried; how many the shelf holds.
    var carrying = false
    var shelved = 0
    /// How often it was petted since launch.
    var pets = 0
    var asleep = false
    var tired = false
    var hour = 12
    var look = VisiCharacter.sprout

    /// The quiet notch this scene would have grown from.
    fileprivate var asItWas: FaceScene {
        FaceScene(home: home, carrying: carrying, shelved: shelved, pets: pets, asleep: asleep, tired: tired, hour: hour, look: look)
    }

    /// The feeling it rests in: calm through the day, warm in the morning, softer at night, flat on an empty battery.
    var resting: VisiFeeling.Name {
        if tired { return .deflated }
        return switch hour {
        case 5..<11: .warm
        case 23..., ..<5: .docile
        default: .calm
        }
    }
}

/// Turns what happens on the notch into what the character does and feels: a quick reaction to each change, and the voice
/// and the microphone at every step. No views and no clocks of its own, so a test can play a whole conversation to it.
struct FaceDirector: Sendable {
    /// Thinking this long, it stops looking up and gathers itself into the ball (0.6 s later).
    static let gathers = 0.8
    private static let quietMic: Float = 0.08, loudMic: Float = 0.2
    /// The user spoke at least this long, then paused this long: a nod. No more than one in `nodGap`.
    private static let spoke = 0.7, paused = 0.45, nodGap = 2.6
    /// A word this much louder than the voice has been moves the head; no more than one in `accentGap`.
    private static let onset = 0.22, accentGap = 1.1

    private(set) var scene = FaceScene()
    private var begun = false
    private var thinking = 0.0
    private var spokenFor = 0.0, quietFor = 0.0, sinceNod = nodGap
    private var usual = 0.4, sinceAccent = 0.0
    private var speaking = false

    /// Something changed on the notch. The strongest reason to react wins.
    mutating func follow(_ next: FaceScene, _ face: inout VisiEngine) {
        // Its first scene is how things are, not news: it doesn't rejoice over a full shelf when Aethera starts.
        let was = begun ? scene : next.asItWas
        guard next != was || !begun else { return }
        (scene, begun) = (next, true)
        face.rest(in: VisiPad(next.resting))
        face.asleep = next.asleep
        face.groove = next.music ? 1 : 0
        if next.look != was.look {
            face.turn(into: next.look)
            face.feel(VisiPad(.delighted), hold: 1.2, over: 0.4)
        }
        if next.mood != was.mood || next.tone != was.tone { enter(next, from: was, &face) }
        else { react(next, was, &face) }
    }

    private mutating func enter(_ next: FaceScene, from was: FaceScene, _ face: inout VisiEngine) {
        thinking = 0
        (spokenFor, quietFor) = (0, 0)
        if !speaking { face.act(Self.activity(next.mood)) }
        switch next.mood {
        case .idle:
            if was.asleep, !next.asleep { wake(&face) } else { face.feel(nil) }
        case .listening: face.feel(VisiPad(.curious), hold: 1.1, over: 0.35)
        case .thinking: face.feel(nil)
        case .speaking:
            switch next.tone {
            case .plain: face.feel(VisiPad(.warm))
            case .question: face.feel(VisiPad(.curious), settles: true)
            case .joy: face.feel(VisiPad(.delighted), hold: 1.8, over: 0.4, settles: true)
            }
        case .happy: face.feel(VisiPad(.delighted), hold: 2.2, over: 0.35, settles: true)
        case .error: face.feel(VisiPad(next.broken ? .deflated : .unsure), over: 0.5)
        }
    }

    /// The same mood, but something else happened.
    private func react(_ next: FaceScene, _ was: FaceScene, _ face: inout VisiEngine) {
        if next.pets != was.pets { return face.feel(VisiPad(.delighted), hold: 2.4, over: 0.3, settles: true) }
        if next.shelved > was.shelved { return face.feel(VisiPad(.delighted), hold: 1.8, over: 0.3, settles: true) }
        if next.carrying != was.carrying { return face.feel(next.carrying ? VisiPad(.curious) : nil, over: 0.35) }
        if was.asleep, !next.asleep { return wake(&face) }
        if let news = next.news, news != was.news {
            switch news {
            case .song: face.feel(VisiPad(.delighted), hold: 1.4, over: 0.5)
            case .own, .charging, .saved: face.feel(VisiPad(.delighted), hold: 2.2, over: 0.4, settles: true)
            case .unplugged: face.feel(VisiPad(.unsure), hold: 1.8)
            }
            return
        }
        // Hello: the notch opened.
        if next.home, !was.home { face.feel(VisiPad(.warm), hold: 2.2, over: 0.5) }
    }

    private func wake(_ face: inout VisiEngine) { face.feel(VisiPad(.startled), hold: 0.5, over: 0.2) }

    /// A step before the character moves: `voice` is how loud Aethera speaks (nil: it doesn't), `mic` how loud the user is.
    mutating func step(_ dt: Double, voice: Double?, mic: Float, _ face: inout VisiEngine) {
        speak(dt, voice, &face)
        guard !speaking else { return }
        switch scene.mood {
        case .thinking:
            thinking += dt
            if thinking >= Self.gathers { face.act(.working) }
        case .listening: listen(dt, mic, &face)
        default: break
        }
    }

    private mutating func speak(_ dt: Double, _ voice: Double?, _ face: inout VisiEngine) {
        guard let voice else {
            if speaking {
                speaking = false
                thinking = 0
                face.act(Self.activity(scene.mood))
            }
            return
        }
        if !speaking { (speaking, usual, sinceAccent) = (true, 0.4, Self.accentGap / 2) }
        face.act(.speaking)
        face.hear(voice)
        sinceAccent += dt
        if voice > usual + Self.onset, sinceAccent >= Self.accentGap {
            face.accent(nil)
            sinceAccent = 0
        }
        usual += (voice - usual) * (1 - exp(-dt * 4))
    }

    /// It nods when the user finishes a stretch of speech.
    private mutating func listen(_ dt: Double, _ mic: Float, _ face: inout VisiEngine) {
        sinceNod += dt
        if mic > Self.loudMic { (spokenFor, quietFor) = (spokenFor + dt, 0) }
        else if mic < Self.quietMic { quietFor += dt }
        guard spokenFor >= Self.spoke, quietFor >= Self.paused else { return }
        if sinceNod >= Self.nodGap {
            face.accent(.softNod)
            sinceNod = 0
        }
        spokenFor = 0
    }

    private static func activity(_ mood: FaceMood) -> VisiActivity {
        switch mood {
        case .listening: .listening
        case .thinking: .thinking
        case .idle, .speaking, .happy, .error: .idle
        }
    }
}

extension NotchModel {
    /// `asleep`: the closed notch has been quiet for long (AetheraFace keeps that time).
    func faceScene(asleep: Bool, now: Date = .now) -> FaceScene {
        var s = FaceScene(mood: faceMood, home: home, carrying: dragging, shelved: shelf.count, pets: pets, asleep: asleep,
                          tired: context.lowBattery, hour: Calendar.current.component(.hour, from: now), look: look)
        if case .error = state { s.broken = true }
        s.tone = Self.tone(of: card?.title ?? { if case .result(let said) = state { said } else { "" } }())
        if case .peek(let peek) = presentation {
            s.news = peek.music ? .song : peek.mark ? .own : peek.good ? (peek.urgency == 1 ? .charging : .saved) : .unplugged
        }
        s.music = switch presentation {
        case .compact(let activity, let moving): moving && activity.value == .playing
        case .peek(let peek): peek.music && !context.saveEnergy
        case .home: track?.playing == true && !context.saveEnergy
        case .busy, .mark, .away: false
        }
        return s
    }

    private static func tone(of said: String) -> FaceScene.Tone {
        let end = said.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "»”\"')"))).last
        return end == "?" ? .question : end == "!" ? .joy : .plain
    }
}
