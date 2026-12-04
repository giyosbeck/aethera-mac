# Aethera — design system

All UI values live in `Aethera/Design/Tokens.swift`. Views use tokens and the components below — never raw
colours, sizes or fonts. New token → add it here and in `Tokens.swift` first, then use it.

## Tokens

| Group | Token | Value | Use |
|---|---|---|---|
| Color | `notch` | black | Island fill below macOS 26 (on 26+ the island is Liquid Glass, see `NotchBackground`) |
| Color | `glassScrim` | black 25 % | Dark layer on the island's glass so white text reads over a bright page |
| Color | `textPrimary` / `textSecondary` | white / white 60 % | Text inside the notch |
| Color | `accent` | #618CFF | Highlights (future: confirmation buttons) |
| Color | `danger` | #FF6B61 | Errors |
| Color | `waveform` | white 90 % | Mic level bars |
| Space | `xxs xs s m l xl` | 2 / 4 / 8 / 12 / 16 / 20 | Padding and gaps (`xxs`: title over a quieter line) |
| Space | `islandSide` / `islandBottom` | 26 / 20 | Inside the island: clear of the round corners and the bottom edge |
| Radius | `notchTop` / `notchBottom` | 6 / 18 | Notch silhouette corners |
| Size | `listening` | 320×92 | Notch while recording / transcribing |
| Size | `result` | 440×116 | Notch showing inserted text or an error |
| Size | `virtualNotch` | 180×30 | Collapsed pill on screens without a notch |
| Size | `panelMax` | 800×570 | Fixed panel window; the shape animates inside it |
| AppSize | `statLabel` / `triggerField` | 140 / 200 | Dictations page: app names beside bars; snippet trigger field |
| AppSize | `avatar` / `topicList` / `media` / `videoNote` / `sticker` / `voiceBars` / `voiceWidth` | 36 / 230 / 320×360 / 200 / 140 / 22 / 220 | Telegram page: chat picture, forum topics column, media in a bubble, round video, sticker, voice bars |
| Size | `home` / `cardWidth` / `cardMaxHeight` | 580×236 / 460 / 300 | Hover home view; cards |
| Font | `body` / `caption` | 13 medium / 11 regular | Notch text |
| Motion | `expand` | spring 0.32 / 0.82 | Small in-island changes (research progress) |
| Motion | `open` / `close` | spring 0.5 / 0.72 · ease (0.45,0,0.2,1) 0.34 s | Island growing / shrinking (NotchView picks by area) |
| Motion | `resultHold` | 1.4 s | How long a result stays before collapsing |
| Brand | `ink` / `paper` | #101828 / #F2F4F6 | Brand ink and paper — the character's open mouth and its eyes, rim and sheen |
| Avatar | `ear` / `inline` / `large` | 22 / 30 / 96 | Character height: closed-notch ear (and the island's strip beside the camera) / next to words / gallery |
| Avatar | `fps` | 12 | Frames a second while it moves (listening, thinking, a mood change, a hop) |
| Avatar | `blinkPeriod` / `blinkPeriodBusy` / `blinkLength` | 4.4 / 3.1 / 0.16 s | Blinks — idle redraws only at their edges |
| Avatar | `sleepAfter` | 180 s | Quiet closed notch → asleep, zero redraws |
| Avatar | `springResponse` / `springDamping` / `transition` | 0.5 / 0.72 / 0.7 s | Mood change blend (Motion.open's spring), settled within `transition` |
| Avatar | `happyFor` / `errorFor` / `speakingFor` | 2.4 / 0.9 / 8 s | Short moods move this long, then blink or hold still |

## Components

| Tier | Component | File | Notes |
|---|---|---|---|
| 0 | `NotchShape` | `Notch/NotchShape.swift` | Animatable notch silhouette |
| 0 | `NotchBackground` | `Notch/NotchBackground.swift` | The island's surface in any shape: native Liquid Glass + `glassScrim` on macOS 26+, solid `notch` black below; the panel is forced dark (`darkAqua`) |
| 1 | `NotchLabel` | `Components/NotchLabel.swift` | Text with role: primary / secondary / danger |
| 1 | `WaveformView` | `Components/WaveformView.swift` | Live mic bars; exists only while listening |
| 1 | `NotchButton` | `Components/NotchButton.swift` | The one button inside the notch: symbol and/or title; plain / primary / danger |
| 2 | `WakeCalibrationControl` | `Components/WakeCalibrationControl.swift` | "Teach Aethera my voice" (Settings + onboarding) |
| 2 | `NotchCardView` | `Notch/NotchCardView.swift` | Aethera card: icon, title, detail, rows, Yes/No for a question; Copy for dictated words with no text field |
| 3 | `NotchHomeView` | `Notch/NotchHomeView.swift` | Hover the idle notch: now playing, next event, timers, battery, Talk to Aethera |
| 3 | `NotchLiveActivity` | `Notch/NotchLiveViews.swift` | Closed notch: running timer, or artwork + `MusicBars` while music plays |
| 3 | `NotchPeekView` | `Notch/NotchLiveViews.swift` | A few seconds of news under the closed notch: new song (artwork + bars in the ears, title over a quieter artist line), charger |
| 1 | `SmallArtwork` | `Notch/NotchLiveViews.swift` | Track artwork in a notch ear (a note until the player sends one) |
| 3 | `NotchPlayer` / `NotchProgress` | `Notch/NotchHomeView.swift` | Artwork, title, controls; progress bar that seeks when dragged |
| 3 | `NotchShelfView` | `Notch/NotchShelfView.swift` | Files kept on the notch: drop in, drag out, AirDrop |
| 2 | `NotchWidget` | `Notch/NotchHomeView.swift` | Rounded panel inside the home view |
| 3 | `NotchView` | `Notch/NotchView.swift` | State → content mapping for the notch |
| 1 | `AetheraAvatar` | `Components/Avatar/AetheraAvatar.swift` | Aethera's character (lapis glass "A", paper eyes, redline mouth): moods sleeping · idle · listening · thinking · speaking · happy · error · recording from `AvatarMood.resolve` (`Notch/AvatarMood.swift`); redraws on `AvatarSchedule`; drawn by `AvatarPainter` from an `AvatarPose` |
| 1 | `AetheraGlyph` | `Components/AetheraGlyph.swift` | The AE mark with simple moods — kept for non-notch use; the notch now uses `AetheraAvatar` |
| 1 | `MessageBubble` | `Components/AppCard.swift` | One side of a conversation (owner: lapis, right; Aethera: left) |
| 2 | `AppCard` (`fill:`) | `Components/AppCard.swift` | Rounded panel on a page of the Aethera window |
| 2 | `PageHeader` | `Components/AppCard.swift` | Page title + subtitle + trailing buttons |
| 2 | `EmptyState` | `Components/AppCard.swift` | Symbol + title + how to fill an empty page |
| 1 | `ChatAvatar` | `Components/ChatAvatar.swift` | Round chat picture, or two initials on lapis (Telegram page) |
| 3 | `TelegramMessageRow` | `AppWindow/TelegramMessageViews.swift` | One Telegram message: sender, photo/video/round video/sticker/GIF, voice player, file row, caption, time, voice-to-text button (UZ/RU/EN) |
| 2 | `StatTile` | `Components/StatTile.swift` | Big number + label + quiet detail (Dictations statistics) |
| 4 | `MainWindowView` | `AppWindow/MainWindowView.swift` | Sidebar of `AppSection`s + the chosen page |
| 3 | `NotesPage` | `AppWindow/NotesPage.swift` | Notes: recording status (start/stop/progress), keep-audio switch, notes list (Open, Finder, Trash after asking), Transcribe a file… |
| 2 | `NotchCardView` `.note` | `Notch/NotchCardView.swift` | A finished note: first lines, Copy transcript, Open |

Notch tokens added 2026-11-13: `Color.surface/surfaceHover/good`, `Radius.widget`, `Size.cardWidth/cardMaxHeight/home/
liveWing/rowHeight/button/icon`, `Font.title/mono`, `Motion.hoverOpen/hoverClose`. Check layouts without a live app:
`Aethera --selftest-notch DIR` renders every notch state to PNG.
Aethera window (2026-11-13): `AppColor.*` (system colours — light + dark), `AppSize.*`, `Window.main/mainMin`,
`Text.headline/message`. `Aethera --selftest-window DIR` renders every page (demo data, light + dark); the sidebar's
translucent material doesn't show in those snapshots — check the real window for it.
2026-11-13 (owner: "everything sticks to the borders"): `Space.islandSide/islandBottom`, taller listening/result/cards,
`Radius.widget` 14, `NotchWidget(fill:)` lets the player fill its column.
2026-11-17 Notes: `Size.recordDot` (8) — the red recording dot in the notch ear (`NotchLiveActivity`, recording beats
timers/research/music); the home view's Now tab has a Notes / Stop notes button beside Talk. Snapshots: `3i`–`3k`, `9c`
in `--selftest-notch`, `notes-*` and `onboarding-notes-*` in `--selftest-window`.
2026-11-17 Aethera's character (`AetheraAvatar`, `Tokens.Avatar.*`, `Brand.ink/paper`) replaces the AE glyph in the
notch: closed-notch ear (idle → asleep after `sleepAfter`), Notes recording (red light on its shoulder) and research
(thinking) ears, Aethera's own peeks (happy), beside the island's words (listening / thinking / speaking / error), in
the strip right of the camera over cards (happy, error on a problem card), and in the home view's ear.
`NotchButton(avatar:)` draws it as a button's icon. Rules: one pure mood function, no `repeatForever`, frames only
while it listens/thinks (a recording only blinks — calls are long); a finished schedule parks on `.distantFuture`
(running out made SwiftUI re-ask nonstop, ~4 % CPU asleep). Snapshots: `--selftest-notch DIR` writes `DIR/avatar/` (`a*` in the notch, `b-gallery`,
`c-strip-<mood>`, `d-change-<from>-<to>`); cost: `--selftest-avatar-cost [SECONDS] [--out FILE]`.
