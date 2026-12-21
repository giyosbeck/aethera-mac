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
    }

    enum Window {
        /// The Aethera window (conversations, browser, dictations…), and the smallest it can get.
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
        /// Talking with Aethera: one size for listening, thinking and the answer, so only the words change.
        static let talk = CGSize(width: 440, height: 148)
        /// Dictation: small, it only shows that it hears.
        static let listening = CGSize(width: 360, height: 92)
        /// The words it typed, or why it couldn't.
        static let result = CGSize(width: 440, height: 116)
        /// The character's column at the island's left, in a conversation and in dictation.
        static let faceColumn: CGFloat = 132
        static let faceColumnSmall: CGFloat = 100
        /// Used on screens without a hardware notch (external displays).
        static let virtualNotch = CGSize(width: 180, height: 30)
        /// Panel window is created once at the largest size; SwiftUI animates the visible shape inside it. The
        /// transparent rest of it lets clicks through (see NotchPanelController's hover tracking).
        static let panelMax = CGSize(width: 800, height: 570)
        /// Cards (confirmations, results, lists) and the hover home view.
        static let cardWidth: CGFloat = 580
        static let cardMaxHeight: CGFloat = 300
        static let home = CGSize(width: 600, height: 248)
        /// The home view's left side: the character's stage.
        static let stage: CGFloat = 214
        /// The browser inside the island (owner: "the browser must work inside the island, not in its own window").
        /// A peek: one line of text under the closed notch.
        static let peekWidth: CGFloat = 340
        static let peekLine: CGFloat = 26
        /// Aethera's own news: the character stands beside the words.
        static let peekOwnWidth: CGFloat = 400
        /// A peek with a title and a quieter line under it (song + artist).
        static let peekTwoLines: CGFloat = 44
        static let artwork: CGFloat = 44
        static let artworkSmall: CGFloat = 20
        /// A video's thumbnail in a notch ear: kept 16:9 instead of cropped to a square.
        static let artworkWide = CGSize(width: 32, height: 18)
        static let shelfItem = CGSize(width: 72, height: 74)
        /// Live activity (a running timer): how far the notch grows on each side of the hardware notch.
        static let liveWing: CGFloat = 70
        /// The idle Aethera mark's ear, right of the hardware notch (owner 2026-11-14: the notch hid Aethera entirely).
        static let markWing: CGFloat = 44
        /// A live activity's ear right of the hardware notch (owner 2026-11-14: artwork and bars both on the right):
        /// media (music or video) is two small things; a countdown or a percentage needs a little more.
        static let liveEarMedia: CGFloat = 88
        static let liveEar: CGFloat = 100
        /// AE mark height beside words inside the island (190:100 symbol).
        static let markInline: CGFloat = 13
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
        /// The character moves to the media this long after a play or a new track, then holds still while it keeps playing.
        static let mediaMoves: TimeInterval = 6
        /// Paused media's artwork under its pause sign.
        static let pausedOpacity = 0.4
        /// Paused media stays in the ear this long (hover to resume), then leaves.
        static let pausedStays: TimeInterval = 180
        /// A Space change (entering or leaving full screen) is read again this long after, when its animation is over.
        static let settleAfterSpaceChange: TimeInterval = 1
        /// Saving energy (battery, Low Power Mode): the idle character falls asleep after this instead of
        /// `Face.sleepAfter`.
        static let sleepAfterSaving: TimeInterval = 30
    }

    /// Aethera's character on the notch (AetheraFace): one creature that stands in the closed notch's ear, walks onto the
    /// stage of the home view and comes closer to talk. At rest it costs nothing: it is drawn only while something moves.
    enum Face {
        /// How close the camera is: figure units from the picture's top to its foot, and of them above the head's middle.
        struct Shot: Equatable, Sendable { var tall: Double, above: Double }
        static let ear = Shot(tall: 0.42, above: 0.2)
        static let stage = Shot(tall: 0.6, above: 0.25)
        static let talk = Shot(tall: 0.56, above: 0.23)
        /// While it speaks.
        static let close = Shot(tall: 0.5, above: 0.21)

        /// Frames a second: in a conversation or on the stage; everywhere else, and while saving energy.
        static let fps = 60.0
        static let quietFps = 30.0
        /// The closed notch: it moves this long after a change, then holds still but for a stir now and then.
        static let settles: TimeInterval = 2.4
        static let stirs: TimeInterval = 0.7
        static let glances: TimeInterval = 1.8
        /// Seconds between stirs (a blink; every `glanceEvery`th one looks around).
        static let restBetween: ClosedRange<TimeInterval> = 3.6...6.4
        static let glanceEvery = 4
        /// Nothing happening for this long in the closed notch: it falls asleep and is not drawn at all.
        static let sleepAfter: TimeInterval = 180
        /// The closed notch notices the pointer within this far (points), and watches it this long after it stopped.
        static let notices: CGFloat = 320
        static let follows: TimeInterval = 0.8
        /// The pointer this far away turns the head all the way.
        static let reach = CGSize(width: 700, height: 560)
        /// It loses interest in a pointer that hasn't moved for this long, and faces you.
        static let bored: TimeInterval = 2.5
        /// Petting: this many points of strokes over it within `petWithin` seconds.
        static let petStroke: CGFloat = 700
        static let petWithin: TimeInterval = 2.5
        /// Up to this size (the closed notch) it is drawn at twice its pixels.
        static let small: CGFloat = 48
        /// Its picture in Settings and the tour.
        static let choice: CGFloat = 56
    }
}
