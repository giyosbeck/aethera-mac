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
            .overlay(alignment: .top) { cardAvatar }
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
            .animation(morph, value: model.browserOpen)
            .animation(morph, value: model.notes?.recording)
            Spacer(minLength: 0)
        }
        .frame(width: Tokens.Size.panelMax.width, height: Tokens.Size.panelMax.height, alignment: .top)
        .onChange(of: size) { _, s in lastArea = s.width * s.height }
    }

    @ViewBuilder
    private var content: some View {
        if model.browserOpen, model.state != .preparing, model.state != .transcribing {
            BrowserIslandView(model: model)
        } else {
            stateContent
        }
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
            case .compact(let activity, let moving):
                NotchLiveActivity(model: model, activity: activity, moving: moving)
            case .mark, .busy:
                NotchMarkEar(model: model)
            }
        } else if let card = model.card, showsCard {
            padded(NotchCardView(card: card, levels: model.levels, listening: model.state == .listening) {
                model.answerCard($0)
            })
        } else {
            // One character for every working state, so it keeps its identity (and blends its moods) from listening
            // through thinking to the answer.
            padded(HStack(spacing: Tokens.Space.m) {
                AetheraAvatar(mood: model.avatarMood, level: model.levels.last ?? 0)
                line
            })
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
            NotchLabel(text: text)
        case .error(let message):
            NotchLabel(text: message, role: .danger)
        case .idle:
            EmptyView()
        }
    }

    /// Over a card the character sits in the strip right of the camera — where the closed notch keeps it — so the
    /// card's own icon still says which tool ran.
    @ViewBuilder
    private var cardAvatar: some View {
        if model.state != .idle, model.card != nil, showsCard, !model.browserOpen {
            AetheraAvatar(mood: model.avatarMood, level: model.levels.last ?? 0, height: Tokens.Avatar.ear)
                .frame(width: Tokens.Size.markWing, height: model.collapsedSize.height)
                .offset(x: model.hasNotch ? (model.collapsedSize.width + Tokens.Size.markWing) / 2 : 0)
        }
    }

    /// Room for the island's round corners: nothing sits inside the curve.
    private func padded(_ v: some View) -> some View {
        v.padding(.horizontal, Tokens.Space.islandSide).padding(.top, Tokens.Space.xs).padding(.bottom, Tokens.Space.islandBottom)
    }
}
