import SwiftUI

/// The whole notch UI. The hosting panel is fixed at `Tokens.Size.panelMax`; this view draws a black notch shape
/// of `model.visibleSize` at the top centre and animates between sizes.
struct NotchView: View {
    let model: NotchModel
    let home: NotchHome
    /// The island's area before this change: bigger now = open spring, smaller = close ease.
    @State private var lastArea: CGFloat = 0

    var body: some View {
        let size = model.visibleSize
        let morph = size.width * size.height >= lastArea ? Tokens.Motion.open : Tokens.Motion.close
        return VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                if model.hasNotch {
                    NotchBackground(shape: NotchShape(topRadius: Tokens.Radius.notchTop,
                                                      bottomRadius: NotchShape.islandRadius(height: model.visibleSize.height,
                                                                                            collapsed: !model.isExpanded)))
                } else {
                    // No hardware notch (external display): a floating island, round on every side.
                    NotchBackground(shape: RoundedRectangle(cornerRadius: min(model.visibleSize.height / 2,
                                                                              Tokens.Radius.island),
                                                            style: .continuous))
                }
                content
                    .transition(.opacity)
            }
            .frame(width: model.visibleSize.width, height: model.visibleSize.height)
            .offset(x: model.shapeOffsetX)
            .padding(.top, model.hasNotch ? 0 : Tokens.Radius.islandGap)
            .animation(morph, value: model.state)
            .animation(morph, value: model.card)
            .animation(morph, value: model.home)
            .animation(morph, value: model.timerEnds)
            .animation(morph, value: model.peek)
            .animation(morph, value: model.tab)
            .animation(morph, value: model.presentation)
            Spacer(minLength: 0)
        }
        .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height, alignment: .top)
        // The character is one creature for the whole island: over it, and carried by the same spring.
        .overlay { AetheraFace(model: model).animation(morph, value: model.facePlacement) }
        .onChange(of: size) { _, s in lastArea = s.width * s.height }
    }

    @ViewBuilder
    private var content: some View {
        stateContent
    }

    @ViewBuilder
    private var stateContent: some View {
        if model.state == .idle {
            // What the closed notch shows is NotchArbiter's call alone (busy can't happen here: the browser is
            // drawn above, every other busy state isn't idle).
            switch model.presentation {
            case .home:
                NotchHomeView(model: model, home: home)
            case .peek(let peek):
                NotchPeekView(model: model, peek: peek)
            case .compact(let activity, _):
                NotchLiveActivity(model: model, activity: activity)
            case .mark, .away, .busy:
                Color.clear  // the character alone
            }
        } else if let card = model.card, showsCard {
            besideFace(NotchCardView(card: card, levels: model.levels, listening: model.state == .listening) {
                model.answerCard($0)
            })
        } else {
            besideFace(line)
        }
    }

    /// Cards show while Aethera listens on or has answered.
    private var showsCard: Bool {
        switch model.state {
        case .listening, .result: true
        case .idle, .preparing, .transcribing, .thinking, .error: false
        }
    }

    /// What the island says beside the character: it listens (the voice's bars), works, answers, or reports a problem.
    @ViewBuilder
    private var line: some View {
        switch model.state {
        case .listening:
            WaveformView(levels: model.levels)
        case .preparing:
            NotchLabel(text: String(localized: "Preparing speech model…"), role: .secondary)
        case .transcribing:
            NotchLabel(text: String(localized: "Transcribing…"), role: .secondary)
        case .thinking:
            NotchLabel(text: String(localized: "Thinking…"), role: .secondary)
        case .result(let text):
            NotchLabel(text: text, lines: 4)
        case .error(let message):
            NotchLabel(text: message, role: .danger)
        case .idle:
            EmptyView()
        }
    }

    /// The words' side of the island: right of the character's column, clear of the camera above and the round corners.
    private func besideFace(_ words: some View) -> some View {
        let small = model.dictating && model.visibleSize.height <= Tokens.Size.result.height
        return words
            .frame(maxWidth: .infinity, alignment: small ? .center : .leading)
            .padding(.leading, (small ? Tokens.Size.faceColumnSmall : Tokens.Size.faceColumn) + Tokens.Space.s)
            .padding(.trailing, Tokens.Space.islandSide)
            .padding(.top, model.hasNotch ? model.collapsedSize.height : Tokens.Space.islandBottom)
            .padding(.bottom, Tokens.Space.islandBottom)
            .frame(maxHeight: .infinity)
    }
}
