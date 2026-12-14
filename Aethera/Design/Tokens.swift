import AppKit
import SwiftUI

/// Design tokens — the single source of truth for every colour, size, radius, font and motion value in the UI.
/// Views never use raw literals; add a token here first (see docs/DESIGN-SYSTEM.md).
enum Tokens {
    enum Color {
        /// The island's solid fill below macOS 26 (and the hardware notch's own colour). On macOS 26+ the island is
        /// Liquid Glass instead (`NotchBackground`, owner 2026-11-29) and the camera cutout shows black inside it.
        static let notch = SwiftUI.Color.black
        /// Dark scrim on the island's glass: white text stays readable over a bright page (glass alone goes mid-grey).
        static let glassScrim = SwiftUI.Color.black.opacity(0.25)
        static let textPrimary = SwiftUI.Color.white
        static let textSecondary = SwiftUI.Color.white.opacity(0.6)
        static let accent = SwiftUI.Color(red: 0.38, green: 0.55, blue: 1.0)
        static let danger = SwiftUI.Color(red: 1.0, green: 0.42, blue: 0.38)
        static let waveform = SwiftUI.Color.white.opacity(0.9)
        /// Widget and row backgrounds inside the black notch.
        static let surface = SwiftUI.Color.white.opacity(0.08)
        static let surfaceHover = SwiftUI.Color.white.opacity(0.16)
        static let good = SwiftUI.Color(red: 0.35, green: 0.85, blue: 0.5)
    }

    /// Aethera brand palette (company/brand/BRAND.md). Used in onboarding, settings and the app icon.
    enum Brand {
        static let lapis = SwiftUI.Color(red: 0x14 / 255, green: 0x31 / 255, blue: 0x9F / 255)       // #14319F
        static let lapisDeep = SwiftUI.Color(red: 0x0D / 255, green: 0x22 / 255, blue: 0x70 / 255)   // #0D2270
        static let lapisLight = SwiftUI.Color(red: 0x1E / 255, green: 0x42 / 255, blue: 0xC2 / 255)  // icon top
        static let redline = SwiftUI.Color(red: 0xE8 / 255, green: 0x44 / 255, blue: 0x2E / 255)     // #E8442E
        static let good = SwiftUI.Color(red: 0.16, green: 0.62, blue: 0.36)
        /// Brand ink (text) and paper (background) — the avatar's shadow line and its eyes.
        static let ink = SwiftUI.Color(red: 0x10 / 255, green: 0x18 / 255, blue: 0x28 / 255)        // #101828
        static let paper = SwiftUI.Color(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xF6 / 255)      // #F2F4F6
        /// Lapis for text/tint on top of the window background: brand lapis in light mode, a lighter lapis in dark
        /// mode — plain #14319F on a dark window is unreadable (seen in onboarding, 2026-11-12).
        static let lapisOnBackground = SwiftUI.Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0x8F / 255, green: 0xA8 / 255, blue: 0xFF / 255, alpha: 1)
                : NSColor(srgbRed: 0x14 / 255, green: 0x31 / 255, blue: 0x9F / 255, alpha: 1)
        })
    }

    /// The Aethera window: system colours, so light and dark mode both work; brand lapis for the owner's side.
    enum AppColor {
        static let background = SwiftUI.Color(nsColor: .windowBackgroundColor)
        static let card = SwiftUI.Color(nsColor: .controlBackgroundColor)
        static let border = SwiftUI.Color(nsColor: .separatorColor)
        static let textPrimary = SwiftUI.Color(nsColor: .labelColor)
        static let textSecondary = SwiftUI.Color(nsColor: .secondaryLabelColor)
        static let userBubble = Brand.lapis
        static let userText = SwiftUI.Color.white
        static let assistantBubble = SwiftUI.Color(nsColor: .quaternaryLabelColor).opacity(0.6)
        static let highlight = Brand.lapisOnBackground
        /// A label over a photo or video (duration, "GIF"): dark glass so white text reads on any picture.
        static let mediaLabel = SwiftUI.Color.black.opacity(0.45)
        /// Time and ticks inside the owner's own (lapis) bubble.
        static let userTextSecondary = SwiftUI.Color.white.opacity(0.7)
        /// Telegram's seven name colors (red, orange, violet, green, cyan, blue, pink), by the person's accent id.
        static let names: [SwiftUI.Color] = [
            SwiftUI.Color(red: 0xCC / 255, green: 0x50 / 255, blue: 0x49 / 255),
            SwiftUI.Color(red: 0xD6 / 255, green: 0x77 / 255, blue: 0x22 / 255),
            SwiftUI.Color(red: 0x95 / 255, green: 0x5C / 255, blue: 0xDB / 255),
            SwiftUI.Color(red: 0x40 / 255, green: 0xA9 / 255, blue: 0x20 / 255),
            SwiftUI.Color(red: 0x30 / 255, green: 0x9E / 255, blue: 0xBA / 255),
            SwiftUI.Color(red: 0x36 / 255, green: 0x8A / 255, blue: 0xD1 / 255),
            SwiftUI.Color(red: 0xC7 / 255, green: 0x50 / 255, blue: 0x8B / 255),
        ]
    }

    enum AppSize {
        static let sidebar = (min: CGFloat(180), ideal: CGFloat(200), max: CGFloat(240))
        static let sessionList: CGFloat = 270
        static let bubbleMaxWidth: CGFloat = 520
        static let radius: CGFloat = 12
        static let bubbleRadius: CGFloat = 16
        static let pageMaxWidth: CGFloat = 820
        static let symbol: CGFloat = 34
        static let skillCard: CGFloat = 300
        /// App names beside their bars on the Dictations page.
        static let statLabel: CGFloat = 140
        /// A snippet's trigger field beside its text.
        static let triggerField: CGFloat = 200
        /// Telegram page: chat avatar, the topics column of a forum group, media inside a bubble.
        static let avatar: CGFloat = 36
        static let topicList: CGFloat = 230
        static let media = CGSize(width: 320, height: 360)
        static let videoNote: CGFloat = 200
        static let sticker: CGFloat = 140
        static let voiceBars: CGFloat = 22
        static let voiceWidth: CGFloat = 220
        /// The small picture beside a group member's messages.
        static let senderAvatar: CGFloat = 30
    }

    enum Window {
        /// The Aethera window (conversations, browser, Telegram…), and the smallest it can get.
        static let main = CGSize(width: 1040, height: 700)
        static let mainMin = CGSize(width: 780, height: 520)
        static let onboarding = CGSize(width: 660, height: 600)
        static let settings = CGSize(width: 560, height: 420)
        static let screenPicker: CGFloat = 380
    }

    enum Text {
        static let largeTitle = SwiftUI.Font.system(size: 30, weight: .bold)
        static let title = SwiftUI.Font.system(size: 20, weight: .semibold)
        static let headline = SwiftUI.Font.system(size: 14, weight: .semibold)
        static let message = SwiftUI.Font.system(size: 14)
        static let body = SwiftUI.Font.system(size: 13)
        static let caption = SwiftUI.Font.system(size: 11)
    }

    enum Space {
        /// Between a title and the quieter line under it.
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
        /// Inside the island: sides clear of the round corners, a bottom that doesn't touch the edge (owner
        /// 2026-11-13: "everything is stuck to the borders").
        static let islandSide: CGFloat = 26
        static let islandBottom: CGFloat = 20
    }

    enum Radius {
        /// Bottom corner radius of the expanded notch shape.
        static let notchBottom: CGFloat = 18
        /// Dynamic Island: the largest bottom radius of an expanded notch (short states are fully round).
        static let island: CGFloat = 38
        /// Screens without a notch: the island floats this far below the top edge, round on every side.
        static let islandGap: CGFloat = 6
        static let notchTop: CGFloat = 6
        /// Widgets, rows and buttons inside the notch.
        static let widget: CGFloat = 14
        static let artwork: CGFloat = 12
    }

    enum Size {
        /// Expanded panel sizes per state (points). The collapsed size is the real notch, read from NSScreen.
        static let listening = CGSize(width: 320, height: 92)
        static let result = CGSize(width: 440, height: 116)
        /// Used on screens without a hardware notch (external displays).
        static let virtualNotch = CGSize(width: 180, height: 30)
        /// Panel window is created once at the largest size; SwiftUI animates the visible shape inside it. The
        /// transparent rest of it lets clicks through (see NotchPanelController's hover tracking).
        static let panelMax = CGSize(width: 800, height: 570)
        /// Cards (confirmations, results, lists) and the hover home view.
        static let cardWidth: CGFloat = 460
        static let cardMaxHeight: CGFloat = 300
        static let home = CGSize(width: 580, height: 236)
        /// The browser inside the island (owner: "the browser must work inside the island, not in its own window").
        static let browserIsland = CGSize(width: 760, height: 520)
        /// A peek: one line of text under the closed notch.
        static let peekWidth: CGFloat = 340
        static let peekLine: CGFloat = 26
        /// A peek with a title and a quieter line under it (song + artist).
        static let peekTwoLines: CGFloat = 44
        static let artwork: CGFloat = 76
        static let artworkSmall: CGFloat = 20
        /// A video's thumbnail in a notch ear: kept 16:9 instead of cropped to a square.
        static let artworkWide = CGSize(width: 32, height: 18)
        static let shelfItem = CGSize(width: 72, height: 74)
        /// Live activity (a running timer): how far the notch grows on each side of the hardware notch.
        static let liveWing: CGFloat = 70
        /// The idle Aethera mark's ear, right of the hardware notch (owner 2026-11-14: the notch hid Aethera entirely).
        static let markWing: CGFloat = 40
        /// A live activity's ear right of the hardware notch (owner 2026-11-14: artwork and bars both on the right):
        /// media (music or video) is two small things; a countdown or a percentage needs a little more.
        static let liveEarMedia: CGFloat = 80
        static let liveEar: CGFloat = 100
        /// AE mark height beside words inside the island (190:100 symbol).
        static let markInline: CGFloat = 13
        /// The red "recording" dot beside the notch while Notes records a call.
        static let recordDot: CGFloat = 8
        static let rowHeight: CGFloat = 17
        static let button: CGFloat = 28
        static let icon: CGFloat = 16
        static let waveformBarWidth: CGFloat = 3
        static let waveformBars = 24
        static let waveformMaxHeight: CGFloat = 22
    }

    enum Font {
        static let body = SwiftUI.Font.system(size: 13, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 11, weight: .regular)
        static let title = SwiftUI.Font.system(size: 14, weight: .semibold)
        static let mono = SwiftUI.Font.system(size: 13, weight: .semibold).monospacedDigit()
    }

    enum Motion {
        static let expand = Animation.spring(response: 0.32, dampingFraction: 0.82)
        /// The island growing (opening, a card coming in): a soft spring. Shrinking: a quick ease with no bounce, so
        /// it never overshoots past the hardware notch. Curves from Coucou's island (MIT).
        static let open = Animation.spring(response: 0.5, dampingFraction: 0.72)
        static let close = Animation.timingCurve(0.45, 0, 0.2, 1, duration: 0.34)
        /// How long the inserted text stays visible before the notch collapses.
        static let resultHold: Duration = .milliseconds(1400)
        /// Pointer on the notch this long before the home view opens; off it this long before it closes.
        static let hoverOpen: Duration = .milliseconds(120)
        static let hoverClose: Duration = .milliseconds(350)
    }

    /// Smart notch (NotchArbiter): how long live activities move and stay.
    enum Live {
        /// Media's bars move this long after a play or a new track, then hold still while it keeps playing.
        static let mediaMoves: TimeInterval = 6
        /// Paused media stays in the ear this long (hover to resume), then leaves.
        static let pausedStays: TimeInterval = 180
        /// A Space change (entering or leaving full screen) is read again this long after, when its animation is over.
        static let settleAfterSpaceChange: TimeInterval = 1
        /// Saving energy (battery, Low Power Mode): the idle character falls asleep after this instead of
        /// `Avatar.sleepAfter`.
        static let sleepAfterSaving: TimeInterval = 30
    }

    /// Aethera's character in the notch (AetheraAvatar). It must cost nothing at rest: redraws only at blinks when
    /// idle or recording a call, none at all asleep; frames only while it listens or thinks, and briefly to speak,
    /// hop, shake or change mood.
    enum Avatar {
        /// Character heights: the closed notch's ear (and the island's strip beside the camera), next to words
        /// inside the island, and the large gallery sizes.
        static let ear: CGFloat = 22
        static let inline: CGFloat = 30
        static let large: CGFloat = 96
        /// Frames a second while it moves (listening, thinking, a mood change, a hop).
        static let fps = 12.0
        /// One blink every `blinkPeriod` seconds (idle), lasting `blinkLength`; busy moods blink a little faster.
        static let blinkPeriod = 4.4
        static let blinkPeriodBusy = 3.1
        static let blinkLength = 0.16
        /// Nothing happening for this long in the closed notch: it falls asleep and stops redrawing.
        static let sleepAfter: TimeInterval = 180
        /// Mood change: a damped spring (Tokens.Motion.open's response/damping), settled within `transition`.
        static let springResponse = 0.5
        static let springDamping = 0.72
        static let transition: TimeInterval = 0.7
        /// Short moods: happy hops twice, an error shakes once, speech without a voice level moves this long.
        static let happyFor: TimeInterval = 2.4
        static let errorFor: TimeInterval = 0.9
        static let speakingFor: TimeInterval = 8
    }
}
