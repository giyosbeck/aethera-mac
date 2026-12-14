import SwiftUI

/// The closed notch with something going on — whatever live activity `NotchArbiter` chose, drawn from its glyph and
/// value: a recording or a note being written (the character, elapsed time or percent), a timer (icon, countdown), a
/// research (character, percent) or media — music or video, any app (artwork, bars or a pause sign). On a notched Mac it
/// sits in one ear right of the camera (owner 2026-11-14) — the camera housing hides the middle and a left ear would
/// cover the menus; on other screens it spreads across the pill. `moving` false: everything in it holds still.
struct NotchLiveActivity: View {
    let model: NotchModel
    let activity: LiveActivity
    let moving: Bool

    var body: some View {
        if model.hasNotch {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: Tokens.Space.s) { symbol; value }
                    .frame(width: model.rightEar)
            }
            .frame(width: model.visibleSize.width, height: model.collapsedSize.height)
        } else {
            HStack { symbol; Spacer(); value }
                .padding(.horizontal, Tokens.Space.m)
                .frame(width: model.visibleSize.width, height: model.collapsedSize.height)
        }
    }

    @ViewBuilder
    private var symbol: some View {
        switch activity.glyph {
        case .character:
            // A recording: the character carries the red dot on its shoulder; a note or a research: it thinks.
            // Holding still, it is drawn once at a fixed moment instead of on a schedule.
            if moving {
                AetheraAvatar(mood: model.avatarMood, height: Tokens.Avatar.ear)
            } else {
                AetheraAvatar(mood: model.avatarMood, height: Tokens.Avatar.ear)
                    .environment(\.avatarClock, .still(near: model.clock))
            }
        case .symbol(let name):
            Image(systemName: name).font(Tokens.Font.body).foregroundStyle(Tokens.Color.accent)
        case .artwork:
            SmallArtwork(image: model.artwork)
        }
    }

    @ViewBuilder
    private var value: some View {
        switch activity.value {
        case .elapsed(let since):
            Text(timerInterval: since...Date.distantFuture, countsDown: false)
                .font(Tokens.Font.mono).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1).fixedSize()
        case .countdown(let end):
            // The arbiter's clock may trail the wall clock by a moment: never a range that runs backwards.
            Text(timerInterval: Date.now...max(end, .now), countsDown: true)
                .font(Tokens.Font.mono).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1).fixedSize()
        case .percent(let p):
            Text("\(Int(p * 100))%").font(Tokens.Font.mono).foregroundStyle(Tokens.Color.textPrimary)
        case .bars:
            MusicBars(moving: moving)
        case .paused:
            Image(systemName: "pause.fill").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
        }
    }
}

extension AvatarClock {
    /// The character drawn once, at a moment near `date` when it is not blinking (frozen mid-blink it looked asleep),
    /// well past any change of mood.
    static func still(near date: Date) -> AvatarClock {
        var t = date.timeIntervalSinceReferenceDate
        while AvatarPose.blink(t, period: Tokens.Avatar.blinkPeriod) < 1
            || AvatarPose.blink(t, period: Tokens.Avatar.blinkPeriodBusy) < 1 { t += 0.2 }
        let now = Date(timeIntervalSinceReferenceDate: t)
        return AvatarClock(now: now, moodStart: now.addingTimeInterval(-2 * Tokens.Avatar.transition))
    }
}

/// The closed notch with nothing going on: Aethera's character in a small ear right of the hardware notch (the camera
/// housing hides anything drawn inside it), or centred in the floating pill on screens without a notch. It blinks now
/// and then, and after `Tokens.Avatar.sleepAfter` of quiet it falls asleep and stops redrawing.
struct NotchMarkEar: View {
    let model: NotchModel
    /// This ear appears whenever the notch goes quiet (anything else replaces it), so its birth is "quiet since".
    @State private var quietSince = Date()
    @Environment(\.avatarSleepAfter) private var sleepAfter

    /// Screen off or locked: asleep at once (nobody sees it blink). Saving energy: asleep sooner.
    private var sleepsAt: Date {
        if model.context.screenOff { return .distantPast }
        let after = model.context.saveEnergy ? min(sleepAfter, Tokens.Live.sleepAfterSaving) : sleepAfter
        return quietSince.addingTimeInterval(after)
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.hasNotch { Spacer(minLength: 0) }
            AetheraAvatar(mood: model.avatarMood, height: Tokens.Avatar.ear, sleepsAt: sleepsAt)
                .frame(width: model.hasNotch ? Tokens.Size.markWing : nil)
        }
        .frame(width: model.visibleSize.width, height: model.visibleSize.height)
    }
}

/// The media's artwork in a notch ear (a note when the player sends none yet — artwork arrives after the title).
/// A video's wide thumbnail stays 16:9 (owner 2026-11-14: media is video too, not only music).
struct SmallArtwork: View {
    let image: NSImage?

    nonisolated static func isWide(_ size: CGSize) -> Bool { size.height > 0 && size.width / size.height > 1.2 }

    var body: some View {
        if let image {
            let size = Self.isWide(image.size) ? Tokens.Size.artworkWide
                : CGSize(width: Tokens.Size.artworkSmall, height: Tokens.Size.artworkSmall)
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Space.xs, style: .continuous))
        } else {
            Image(systemName: "music.note").font(Tokens.Font.body).foregroundStyle(Tokens.Color.good)
        }
    }
}

/// Four bars bouncing while music plays — an animation the GPU runs, nothing measured or polled. Not `moving`: the
/// bars rest at their low heights, drawn once (no schedule in the tree at all).
struct MusicBars: View {
    var moving = true
    /// 12 frames a second is enough for bars this small; a repeatForever animation redrew the whole notch panel at the
    /// display's rate and kept ~16 % of a core busy for as long as music played (measured 2026-11-17).
    static let fps = 12.0
    /// Frames drawn since launch — the notch-cost self-test counts redraws with it.
    nonisolated(unsafe) static var frames = 0

    var body: some View {
        Group {
            if moving {
                TimelineView(.animation(minimumInterval: 1 / Self.fps)) { context in
                    let _ = Self.frames &+= 1
                    bars(at: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(at: 0)
            }
        }
        .frame(height: Tokens.Size.icon)
    }

    private func bars(at t: TimeInterval) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                Capsule().fill(Tokens.Color.good)
                    .frame(width: 3, height: Self.height(bar: i, at: t))
            }
        }
    }

    /// Each bar eases between its two heights with its own period, as the old animation did.
    static func height(bar i: Int, at t: TimeInterval) -> CGFloat {
        let low: [CGFloat] = [5, 11, 6, 13], high: [CGFloat] = [12, 7, 14, 9]
        let period = [0.84, 0.72, 1.0, 0.78][i]
        let phase = CGFloat((1 - cos(2 * .pi * t / period)) / 2)
        return low[i] + (high[i] - low[i]) * phase
    }
}

/// A few seconds of news under the closed notch: a new song, the charger.
struct NotchPeekView: View {
    let model: NotchModel
    let peek: NotchModel.Peek

    var body: some View {
        VStack(spacing: 0) {
            // The ears, exactly as the live activity draws them, so the peek folds back into it without a jump.
            HStack {
                if peek.music {
                    SmallArtwork(image: model.artwork)
                } else if peek.mark {
                    AetheraAvatar(mood: model.avatarMood, height: Tokens.Avatar.ear)
                } else {
                    Image(systemName: peek.symbol).font(Tokens.Font.body)
                        .foregroundStyle(peek.good ? Tokens.Color.good : Tokens.Color.textPrimary)
                }
                Spacer()
                if model.peeksWaiting > 0 {
                    Text("+\(model.peeksWaiting)").font(Tokens.Font.caption).monospacedDigit()
                        .foregroundStyle(Tokens.Color.textSecondary)
                }
                if peek.music { MusicBars(moving: !model.context.saveEnergy) }
            }
            .padding(.horizontal, Tokens.Space.m)
            .frame(height: model.collapsedSize.height)
            VStack(spacing: Tokens.Space.xxs) {
                Text(peek.text).font(Tokens.Font.title).foregroundStyle(Tokens.Color.textPrimary)
                if let detail = peek.detail {
                    Text(detail).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, Tokens.Space.islandSide)
            .frame(maxHeight: .infinity)
            .padding(.bottom, Tokens.Space.s)
        }
        .frame(width: model.visibleSize.width, height: model.visibleSize.height)
    }
}

extension NotchModel.Peek {
    /// A new song: title on top, the artist quieter under it (owner 2026-11-14: one "Title — Artist" line under a
    /// lone corner icon looked unfinished).
    static func song(_ t: NotchModel.Track) -> Self {
        .init(symbol: "music.note", text: t.title.isEmpty ? t.app : t.title, detail: t.artist.isEmpty ? nil : t.artist,
              music: true)
    }
}
