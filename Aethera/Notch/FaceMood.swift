import Foundation

/// How Aethera's character feels right now. One pure rule (`resolve`) maps the notch's state to it, so every case is
/// unit-tested instead of decided inside views.
enum FaceMood: Equatable, Sendable, CaseIterable {
    case idle, listening, thinking, speaking, happy, error

    /// What the notch knows, reduced to what the character reacts to.
    struct Input: Equatable, Sendable {
        var state: NotchState = .idle
        var card: NotchCard.Kind?
        /// A peek with Aethera's own news (something it remembered).
        var peekMark = false
    }

    /// The rules, most important first:
    /// - an error, or a card saying something went wrong → error;
    /// - Aethera listens (with or without a question card) → listening;
    /// - it loads, transcribes or works out a command → thinking;
    /// - it says something: a finished action → happy, a spoken answer or a question → speaking;
    /// - idle: its own news → happy, else idle.
    static func resolve(_ i: Input) -> FaceMood {
        if case .error = i.state { return .error }
        if i.card == .problem, i.state != .idle { return .error }
        switch i.state {
        case .listening:
            return .listening
        case .preparing, .transcribing, .thinking:
            return .thinking
        case .result:
            switch i.card {
            case .result, .copy: return .happy
            case .answer, .problem, nil: return .speaking
            }
        case .error, .idle:
            if i.peekMark { return .happy }
            return .idle
        }
    }
}

extension NotchModel {
    var faceMoodInput: FaceMood.Input {
        FaceMood.Input(state: state, card: card?.kind, peekMark: peek?.mark == true)
    }

    var faceMood: FaceMood { FaceMood.resolve(faceMoodInput) }
}
