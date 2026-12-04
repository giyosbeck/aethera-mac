import Foundation

/// How Aethera's character feels right now. One pure rule (`resolve`) maps the notch's state to it, so every case is
/// unit-tested instead of decided inside views.
enum AvatarMood: Equatable, Sendable, CaseIterable {
    case sleeping, idle, listening, thinking, speaking, happy, error, recording

    /// What the notch knows, reduced to what the character reacts to.
    struct Input: Equatable, Sendable {
        var state: NotchState = .idle
        var card: NotchCard.Kind?
        /// A peek with Aethera's own news (something it remembered).
        var peekMark = false
        /// Notes: a call is being recorded / a note is being written.
        var notesRecording = false
        var notesWriting = false
        var researching = false
    }

    /// The rules, most important first:
    /// - an error, or a card saying something went wrong → error;
    /// - Aethera listens (with or without a question card) → listening;
    /// - it loads, transcribes or works out a command → thinking;
    /// - it says something: a finished action or a note → happy, a spoken answer or a question → speaking;
    /// - idle: a call being recorded beats everything (he must always see it), then its own background work
    ///   (a note being written, a research) → thinking, then its own news → happy, else idle.
    static func resolve(_ i: Input) -> AvatarMood {
        if case .error = i.state { return .error }
        if i.card == .problem, i.state != .idle { return .error }
        switch i.state {
        case .listening:
            return .listening
        case .preparing, .transcribing, .thinking:
            return .thinking
        case .result:
            switch i.card {
            case .result, .copy, .note: return .happy
            case .answer, .confirm, .problem, nil: return .speaking
            }
        case .error, .idle:
            if i.notesRecording { return .recording }
            if i.notesWriting || i.researching { return .thinking }
            if i.peekMark { return .happy }
            return .idle
        }
    }

    /// Idle long enough in the closed notch → asleep. Every other mood stays as it is.
    static func settled(_ mood: AvatarMood, sleepsAt: Date?, now: Date) -> AvatarMood {
        guard mood == .idle, let sleepsAt, now >= sleepsAt else { return mood }
        return .sleeping
    }

    /// Moods that move every frame for as long as they last (the rest move briefly, blink, or hold still). A
    /// recording is not one of them: a call can last an hour, so its light is steady and it only blinks.
    var movesContinuously: Bool {
        switch self {
        case .listening, .thinking: true
        case .sleeping, .idle, .speaking, .happy, .error, .recording: false
        }
    }
}

extension NotchModel {
    var avatarInput: AvatarMood.Input {
        AvatarMood.Input(state: state, card: card?.kind, peekMark: peek?.mark == true,
                         notesRecording: notes?.recording == true, notesWriting: notes.map { !$0.recording } ?? false,
                         researching: research != nil)
    }

    var avatarMood: AvatarMood { AvatarMood.resolve(avatarInput) }
}
