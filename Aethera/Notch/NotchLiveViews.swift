import SwiftUI

/// The closed notch with something going on — whatever live activity `NotchArbiter` chose, beside Aethera's character
/// (AetheraFace draws it at the ear's end): a timer's countdown, or the artwork of what plays — music or video, any app;
/// the character moves to the music. On a notched Mac all of it sits in one ear right of the camera (owner 2026-11-14) —
/// the camera housing hides the middle and a left ear would cover the menus; elsewhere it spreads across the pill.
struct NotchLiveActivity: View {
    let model: NotchModel
    let activity: LiveActivity

    var body: some View {
        HStack(spacing: 0) {
            if model.hasNotch { Spacer(minLength: 0) }
            value
                .frame(width: model.hasNotch ? model.rightEar - Tokens.Size.markWing : nil)
                .padding(.leading, model.hasNotch ? 0 : Tokens.Space.m)
            if !model.hasNotch { Spacer(minLength: 0) }
            Color.clear.frame(width: Tokens.Size.markWing)
        }
        .frame(width: model.visibleSize.width, height: model.collapsedSize.height)
    }

    @ViewBuilder
    private var value: some View {
        switch activity.value {
        case .countdown(let end):
            // The arbiter's clock may trail the wall clock by a moment: never a range that runs backwards.
            Text(timerInterval: Date.now...max(end, .now), countsDown: true)
                .font(Tokens.Font.mono).foregroundStyle(Tokens.Color.textPrimary).lineLimit(1).fixedSize()
        case .playing:
            SmallArtwork(image: model.artwork)
        case .paused:
            SmallArtwork(image: model.artwork).opacity(Tokens.Live.pausedOpacity)
                .overlay(Image(systemName: "pause.fill").font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textPrimary))
        }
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

/// A few seconds of news under the closed notch: a new song, the charger. The character stands right of the camera, where
/// the closed notch keeps it; for Aethera's own news it steps out beside the words.
struct NotchPeekView: View {
    let model: NotchModel
    let peek: NotchModel.Peek

    var body: some View {
        VStack(spacing: 0) {
            // The ears, as the live activity draws them, so the peek folds back into it without a jump.
            HStack {
                if peek.music {
                    SmallArtwork(image: model.artwork)
                } else if !peek.mark {
                    Image(systemName: peek.symbol).font(Tokens.Font.body)
                        .foregroundStyle(peek.good ? Tokens.Color.good : Tokens.Color.textPrimary)
                }
                Spacer()
                if model.peeksWaiting > 0 {
                    Text("+\(model.peeksWaiting)").font(Tokens.Font.caption).monospacedDigit()
                        .foregroundStyle(Tokens.Color.textSecondary)
                }
            }
            .padding(.horizontal, Tokens.Space.m)
            .frame(height: model.collapsedSize.height)
            VStack(alignment: peek.mark ? .leading : .center, spacing: Tokens.Space.xxs) {
                Text(peek.text).font(Tokens.Font.title).foregroundStyle(Tokens.Color.textPrimary)
                if let detail = peek.detail {
                    Text(detail).font(Tokens.Font.caption).foregroundStyle(Tokens.Color.textSecondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: peek.mark ? .leading : .center)
            .padding(.leading, peek.mark ? Tokens.Size.faceColumnSmall + Tokens.Space.s : Tokens.Space.islandSide)
            .padding(.trailing, Tokens.Space.islandSide)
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
