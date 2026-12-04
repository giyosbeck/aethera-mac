import Foundation

/// The closed notch shows one peek at a time; the rest wait their turn instead of wiping each other out (idea from
/// Coucou's session board: an urgency order and a "+N" for what is waiting; own code). Pure, so it is tested.
///
/// - A more urgent peek takes over at once; the one it interrupts goes back to the front of the line with its full
///   time.
/// - A new song replaces any older song, shown or waiting: only the current track matters.
/// - Otherwise first in, first out.
struct PeekQueue: Equatable {
    private(set) var current: NotchModel.Peek?
    private(set) var waiting: [NotchModel.Peek] = []

    /// Peeks waiting behind the one on screen ("+N").
    var extra: Int { waiting.count }

    /// Returns true when the peek on screen changed (its timer must start).
    mutating func add(_ p: NotchModel.Peek) -> Bool {
        if p.music {
            waiting.removeAll(where: \.music)
            if current?.music == true {
                current = p
                return true
            }
        }
        guard let shown = current else {
            current = p
            return true
        }
        if p.urgency > shown.urgency {
            waiting.insert(shown, at: 0)
            current = p
            return true
        }
        // Behind everything at least as urgent, ahead of anything less urgent.
        let index = waiting.firstIndex { $0.urgency < p.urgency } ?? waiting.endIndex
        waiting.insert(p, at: index)
        return false
    }

    /// The peek `serial` had its time. Returns true when another one is now on screen (or none is left).
    mutating func finish(_ serial: UUID) -> Bool {
        guard current?.serial == serial else { return false }
        current = waiting.isEmpty ? nil : waiting.removeFirst()
        return true
    }
}
