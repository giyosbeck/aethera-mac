import SwiftUI

/// Where Aethera's character stands in the island and how close it is. It is one creature: the view moves and grows it
/// from one place to the next with the island's own spring, so opening the notch looks like it walking out of its corner.
/// Pure, so every case is a unit test instead of a decision inside a view.
struct FacePlacement: Equatable, Sendable {
    /// The square it is drawn in: its middle from the notch's middle, its foot from the island's top, its side.
    var x: CGFloat
    var foot: CGFloat
    var side: CGFloat
    var shot: Tokens.Face.Shot
    /// The island around it, from the notch's middle: nothing of it shows outside, so broad shoulders end at the round
    /// corners. Its top is round too where there is no hardware notch.
    var roomX: CGFloat = 0
    var roomWidth: CGFloat
    var corner: CGFloat = 0
    var roundTop = false

    /// How it is framed. Broad shoulders fade out inside the island, on both sides alike.
    var framing: VisiFraming {
        .portrait(tall: shot.tall, above: shot.above, inset: max(0, roomX - roomWidth / 2 - (x - side / 2)) / side)
    }

    /// By itself, filling a picture.
    static func picture(side: CGFloat) -> FacePlacement {
        FacePlacement(x: 0, foot: side, side: side, shot: Tokens.Face.talk, roomWidth: side)
    }

    struct Input: Equatable, Sendable {
        var presentation: NotchPresentation = .mark
        /// Aethera says something right now (its voice, or an answer on screen).
        var speaking = false
        var dictating = false
        var hasNotch = true
        /// The hardware notch, or the floating pill.
        var closed = Tokens.Size.virtualNotch
        /// The whole island as it is now, and its middle from the notch's.
        var island = Tokens.Size.virtualNotch
        var islandX: CGFloat = 0

        /// Nothing hangs below the notch.
        var closedNotch: Bool {
            switch presentation {
            case .mark, .compact, .away: true
            case .busy, .home, .peek: false
            }
        }
    }

    static func resolve(_ i: Input) -> FacePlacement {
        var p = stand(i)
        p.roomX = i.islandX
        // The hardware notch's silhouette flares at the top: its sides are that much further in (NotchShape).
        p.roomWidth = i.island.width - (i.hasNotch ? 2 * Tokens.Radius.notchTop : 0)
        p.corner = NotchShape.islandRadius(height: i.island.height, collapsed: i.hasNotch && i.closedNotch)
        p.roundTop = !i.hasNotch
        return p
    }

    private static func stand(_ i: Input) -> FacePlacement {
        switch i.presentation {
        case .busy:
            return i.dictating && i.island.height <= Tokens.Size.result.height
                ? left(of: i, column: Tokens.Size.faceColumnSmall, side: i.island.height, shot: Tokens.Face.talk)
                : left(of: i, column: Tokens.Size.faceColumn, side: Tokens.Size.talk.height,
                       shot: i.speaking ? Tokens.Face.close : Tokens.Face.talk)
        case .home:
            var p = left(of: i, column: Tokens.Size.stage, side: i.island.height - Tokens.Space.m, shot: Tokens.Face.stage)
            p.x -= Tokens.Space.s  // broad shoulders stay off the words beside it
            return p
        case .peek(let peek) where peek.mark:
            // Its own news: it steps out beside the words.
            return left(of: i, column: Tokens.Size.faceColumnSmall, side: i.island.height, shot: Tokens.Face.talk)
        case .peek:
            return ear(i, x: (i.closed.width + Tokens.Size.markWing) / 2)
        case .compact(let activity, _):
            let end = i.hasNotch ? i.closed.width / 2 + activity.ear : i.island.width / 2
            return ear(i, x: end - Tokens.Size.markWing / 2)
        case .mark, .away:
            return ear(i, x: i.hasNotch ? (i.closed.width + Tokens.Size.markWing) / 2 : 0)
        }
    }

    private static func ear(_ i: Input, x: CGFloat) -> FacePlacement {
        FacePlacement(x: x, foot: i.closed.height, side: i.closed.height, shot: Tokens.Face.ear, roomWidth: i.island.width)
    }

    /// Standing on the island's lower edge, in the middle of a column at its left.
    private static func left(of i: Input, column: CGFloat, side: CGFloat, shot: Tokens.Face.Shot) -> FacePlacement {
        FacePlacement(x: (column - i.island.width) / 2 + Tokens.Space.s, foot: i.island.height, side: side, shot: shot,
                      roomWidth: i.island.width)
    }
}

extension NotchModel {
    var facePlacement: FacePlacement {
        let answering = if case .result = state { true } else { false }
        return FacePlacement.resolve(.init(presentation: presentation, speaking: answering, dictating: dictating, hasNotch: hasNotch,
                                           closed: collapsedSize, island: visibleSize, islandX: shapeOffsetX))
    }
}

/// The island's spring carries all of it at once.
extension FacePlacement: Animatable {
    typealias Two = AnimatablePair<CGFloat, CGFloat>

    var animatableData: AnimatablePair<AnimatablePair<Two, Two>, AnimatablePair<Two, AnimatablePair<Double, Double>>> {
        get { .init(.init(.init(x, foot), .init(side, corner)), .init(.init(roomX, roomWidth), .init(shot.tall, shot.above))) }
        set {
            (x, foot) = (newValue.first.first.first, newValue.first.first.second)
            // A spring may swing past its end: never smaller than nothing.
            (side, corner) = (max(1, newValue.first.second.first), max(0, newValue.first.second.second))
            (roomX, roomWidth) = (newValue.second.first.first, max(1, newValue.second.first.second))
            shot = .init(tall: newValue.second.second.first, above: newValue.second.second.second)
        }
    }
}
