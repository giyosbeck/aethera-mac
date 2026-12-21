import Foundation

/// How often the character is drawn. The closed notch is on screen all day, so at rest nothing is drawn at all: it moves
/// for a moment after a change, stirs now and then (a blink, a look around), and asleep it doesn't even do that.
enum FacePace: Equatable, Sendable {
    /// Not drawn until something changes.
    case still
    /// At rest, but it will stir by itself.
    case resting
    case moving(fps: Double)

    struct Input: Equatable, Sendable {
        var scene = FaceScene()
        /// In a conversation, or on the stage.
        var open = false
        /// Seconds since something last changed, and since it last noticed the pointer.
        var quietFor: TimeInterval = 0
        var unnoticedFor = TimeInterval.infinity
        /// It is in the middle of a blink: resting now, it would stand there with its eyes shut.
        var blinking = false
        var around = Around()
    }

    /// What around the notch slows it down — and nothing else of `NotchContext`: another app coming to the front is no
    /// reason to move.
    struct Around: Equatable, Sendable {
        var screenOff = false
        var saveEnergy = false
        var reduceMotion = false
        var fullScreen = false
    }

    static func resolve(_ i: Input) -> FacePace {
        if i.around.screenOff { return .still }
        let settling = i.quietFor < Tokens.Face.settles || i.unnoticedFor < Tokens.Face.follows
            || (i.blinking && !i.scene.asleep)
        if i.around.reduceMotion { return settling ? .moving(fps: Tokens.Face.quietFps) : .still }
        let fps = i.around.saveEnergy ? Tokens.Face.quietFps : Tokens.Face.fps
        if i.open { return .moving(fps: fps) }
        if settling { return .moving(fps: Tokens.Face.quietFps) }
        if i.scene.asleep || i.around.fullScreen { return .still }
        return i.scene.music ? .moving(fps: Tokens.Face.quietFps) : .resting
    }
}

extension NotchContext {
    var forFace: FacePace.Around {
        .init(screenOff: screenOff, saveEnergy: saveEnergy, reduceMotion: reduceMotion, fullScreen: fullScreen)
    }
}
