// Adapted from Coucou (https://github.com/Louis-CFM/coucou), MIT License,
// Copyright (c) 2026 Louis Raillé — NotchBuddy/Sources/App/FlowKeyLogic.swift. See THIRD_PARTY_NOTICES.md.
import Foundation

/// The fn key's dictation rules, with nothing from AppKit in it (AetheraTests/LogicTests.swift).
///
/// - Hold fn: Aethera listens. Release: the words are typed where you are.
/// - Two quick taps: hands-free, until the next fn press (the owner can turn this off in Settings).
/// - Esc, or another key pressed while fn is held (fn+F, fn+arrow…), cancels — it was a shortcut, not dictation.
///
/// The microphone opens on the first press, so a word said right away is not lost; a press too short to be a hold
/// waits a moment for the second tap and is dropped if none comes.
struct DictationKeyLogic: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case holding(since: TimeInterval)
        case tapWait(until: TimeInterval)
        case locked
    }

    enum Action: Equatable, Sendable {
        case none
        /// Open the microphone and show listening.
        case start
        /// Hands-free: keep listening after the key is released.
        case lock
        /// Stop listening and type what was said.
        case finish
        /// Stop listening and type nothing.
        case cancel
        /// The last press was dropped (too short, its wait ran out unnoticed) and a new one begins.
        case restart
    }

    /// A press shorter than this is a tap: fn taps are normal keyboard actions (input source, emoji).
    static let holdThreshold: TimeInterval = 0.25
    /// The second tap of a double tap comes within this after the first release.
    static let doubleTapWindow: TimeInterval = 0.40

    private(set) var phase: Phase = .idle
    /// Two quick taps lock listening on. Off: a short tap is simply dropped (the behaviour before hands-free).
    var handsFree = true

    var isActive: Bool { phase != .idle }
    var isLocked: Bool { phase == .locked }

    mutating func keyDown(at t: TimeInterval) -> Action {
        switch phase {
        case .idle:
            phase = .holding(since: t)
            return .start
        case .holding:
            return .none  // repeated flagsChanged edges (another modifier while fn is held)
        case .tapWait(let until):
            if t <= until { phase = .locked; return .lock }
            phase = .holding(since: t)
            return .restart
        case .locked:
            phase = .idle
            return .finish
        }
    }

    mutating func keyUp(at t: TimeInterval) -> Action {
        guard case .holding(let since) = phase else { return .none }
        if t - since >= Self.holdThreshold {
            phase = .idle
            return .finish
        }
        guard handsFree else { phase = .idle; return .cancel }
        phase = .tapWait(until: t + Self.doubleTapWindow)
        return .none
    }

    /// A key that types while fn is held, or between the two taps: a shortcut, not dictation.
    mutating func otherKey() -> Action {
        switch phase {
        case .holding, .tapWait:
            phase = .idle
            return .cancel
        case .idle, .locked:
            return .none  // typing while hands-free is allowed
        }
    }

    mutating func escape() -> Action {
        guard phase != .idle else { return .none }
        phase = .idle
        return .cancel
    }

    /// Called when the double-tap window may have run out.
    mutating func tick(at t: TimeInterval) -> Action {
        guard case .tapWait(let until) = phase, t > until else { return .none }
        phase = .idle
        return .cancel
    }

    /// Dictation ran too long (forgotten hands-free, or a key release that never arrived): stop and type what was
    /// heard.
    mutating func timeOut() -> Action {
        switch phase {
        case .locked, .holding:
            phase = .idle
            return .finish
        case .idle, .tapWait:
            return .none
        }
    }
}
