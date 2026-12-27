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
| Size | `talk` | 440×148 | The notch in a conversation: listening, thinking, answer, error — one size, only the words change |
| Size | `listening` / `result` | 360×92 / 440×116 | Dictation: the voice's bars / the typed words |
| Size | `faceColumn` / `faceColumnSmall` / `stage` | 132 / 100 / 214 | The character's column at the left: conversation and cards / dictation and own news / home view |
| Size | `peekOwnWidth` / `artwork` | 400 / 44 | Aethera's own news with the character beside it / the mini player's cover |
| Size | `virtualNotch` | 180×30 | Collapsed pill on screens without a notch |
| Size | `panelMax` | 800×570 | Fixed panel window; the shape animates inside it |
| AppSize | `statLabel` | 140 | Dictations page: app names beside bars |
| Size | `home` / `cardWidth` / `cardMaxHeight` | 600×248 / 580 / 300 | Hover home view; cards |
| Font | `body` / `caption` | 13 medium / 11 regular | Notch text |
| Motion | `open` / `close` | spring 0.5 / 0.72 · ease (0.45,0,0.2,1) 0.34 s | Island growing / shrinking (NotchView picks by area) |
| Motion | `resultHold` | 1.4 s | How long a result stays before collapsing |
| Face | `Shot`: `ear` / `stage` / `talk` / `close` | 0.42 / 0.6 / 0.56 / 0.5 units tall | How close the character's camera is: closed notch / home view / listening, thinking / speaking |
| Face | `fps` / `quietFps` | 60 / 30 | Stage and conversation / closed notch, music, saving energy |
| Face | `settles` / `stirs` / `glances` / `restBetween` / `glanceEvery` | 2.4 / 0.7 / 1.8 / 3.6–6.4 s / 4 | Closed notch: moves after a change, then holds still but for a blink; every 4th stir looks around |
| Face | `sleepAfter` | 180 s | Quiet closed notch → asleep, not drawn at all |
| Face | `notices` / `follows` / `reach` / `bored` | 320 pt / 0.8 s / 700×560 / 2.5 s | Its eyes follow the pointer: from how near and how long after it stopped (closed notch), how far turns the head fully, when it loses interest |
| Face | `petStroke` / `petWithin` | 700 pt / 2.5 s | Stroking it with the pointer pets it |
| Face | `small` | 48 pt | Up to this size, and on every 1x monitor, it is drawn at twice its pixels: smooth edges |
| Face | `choice` | 56 | A look's picture in Settings and the tour |

## Components

| Tier | Component | File | Notes |
|---|---|---|---|
| 0 | `NotchShape` | `Notch/NotchShape.swift` | Animatable notch silhouette |
| 0 | `NotchBackground` | `Notch/NotchBackground.swift` | The island's surface in any shape: native Liquid Glass + `glassScrim` on macOS 26+, solid `notch` black below; the panel is forced dark (`darkAqua`) |
| 1 | `NotchLabel` | `Components/NotchLabel.swift` | Text with role: primary / secondary / danger |
| 1 | `WaveformView` | `Components/WaveformView.swift` | Live mic bars; exists only while listening |
| 1 | `NotchButton` | `Components/NotchButton.swift` | The one button inside the notch: symbol and/or title; plain / primary / danger |
| 2 | `NotchCardView` | `Notch/NotchCardView.swift` | Aethera card: icon, title, detail, rows; Copy for dictated words with no text field |
| 3 | `NotchHomeView` | `Notch/NotchHomeView.swift` | Hover the idle notch: the character's stage (`FaceStage`: click = talk, stroke = pet) and beside it the mini player or a greeting (`NotchGreeting`), timers, Talk, look, window; tabs, language and battery right of the camera |
| 3 | `NotchLiveActivity` | `Notch/NotchLiveViews.swift` | Closed notch: running timer, or the artwork, beside the character — which dances while music plays |
| 3 | `NotchPeekView` | `Notch/NotchLiveViews.swift` | A few seconds of news under the closed notch: new song (artwork left, the character right of the camera, title over a quieter artist line), charger; Aethera's own news with the character beside the words |
| 1 | `SmallArtwork` | `Notch/NotchLiveViews.swift` | Track artwork in a notch ear (a note until the player sends one) |
| 3 | `NotchPlayer` / `NotchProgress` | `Notch/NotchHomeView.swift` | Artwork, title, controls; progress bar that seeks when dragged |
| 3 | `NotchShelfView` | `Notch/NotchShelfView.swift` | Files kept on the notch: drop in, drag out, AirDrop |
| 2 | `NotchWidget` | `Notch/NotchHomeView.swift` | Rounded panel inside the home view |
| 3 | `NotchView` | `Notch/NotchView.swift` | State → content mapping for the notch |
| 3 | `AetheraFace` | `Components/AetheraFace.swift` | Aethera's character, one for the whole notch, drawn over the island. Where it stands: `FacePlacement`; what it does: `FaceDirector` from a `FaceScene`; how often it is drawn: `FacePace` (all pure, tested). `FaceCanvas` owns the Metal layer; `VisiEngine` + `VisiRenderer` (`Components/Visi/`) are the port of visi |
| 1 | `FaceStill` | `Components/AetheraFace.swift` | The character as a picture (choices, snapshots) |
| 2 | `FaceChoice` | `Components/FaceChoice.swift` | The seven looks to choose from: Settings → General, the tour |
| 0 | `glassSurface(_:in:)` | `Design/GlassSurface.swift` | The only place that calls `glassEffect`: `pane` / `control` / `accent`. On a pane (`\.onGlass`) it is a light fill with an edge, never glass on glass |
| 0 | `GlassGroup` / `StudioBackdrop` | `Design/GlassSurface.swift` | Neighbouring panes drawn together / what lies under all glass in a window |
| 1 | `.glassPrimary` / `.glassSecondary` / `RowButton` | `Components/Glass/GlassButton.swift` | The one main action (lapis glass) / every other button / a symbol at the end of a row |
| 1 | `GlassTabs` / `GlassField` / `GlassComposer` | `Components/Glass/` | One of a few / a line of text (`.search`) / a message with its Send button |
| 1 | `ContentRow` | `Components/Glass/GlassCard.swift` | A line of a long list: a light fill, not glass |
| 1 | `MessageBubble` / `StatusPill` / `ChoiceRow` | `Components/` | One side of a conversation / allowed, needed, info / one choice with a line under it |
| 2 | `GlassCard` / `PageHeader` / `EmptyState` | `Components/Glass/GlassCard.swift` | A pane on a page / its title / nothing here yet |
| 2 | `ToolTile` / `DropZone` | `Components/Glass/ToolTile.swift` | One tool on the first page / a place to drop a file |
| 2 | `GlassSection`, `SettingRow`, `SettingToggle`, `SettingPicker`, `SettingNote` | `Components/Glass/GlassSettings.swift` | Everything on a settings page |
| 1 | `GlassEditor` | `Components/Glass/GlassField.swift` | Several lines of text (a film's topic, a scene's words) |
| 1 | `Chip` / `FlowRow` | `Studio/Video/VideoPage.swift` | A chosen file or style, with a cross / things side by side that wrap |
| 1 | `MusicButton` | `Studio/Video/VideoPage.swift` | Add music, or the chosen song as a chip |
| 2 | `PictureCard` | `Studio/Video/PictureCard.swift` | A card with a picture, a name and a line; ringed when chosen |
| 2 | `StyleCardView` / `FilmStyleCard` | `Studio/Video/` | A montage style / a look of a drawn film; both move under the pointer |
| 3 | `FilmDesk` / `VideoEditorPage` / `VideoTimeline` / `VideoScenes` / `VideoLookPanel` | `Studio/Video/` | Create from a topic / the editor: player, timeline (drawings as `Tokens.Video.drawing` chips above the pieces), scenes, look |
| 2 | `StatTile` | `Components/StatTile.swift` | Big number + label + quiet detail (Dictations statistics) |
| 4 | `StudioPage` / `MainWindowView` | `Components/Glass/GlassCard.swift`, `Studio/MainWindowView.swift` | One page's column / the floating glass sidebar of `AppSection`s with the app's language (`InterfaceLanguageMenu`) at its foot + the chosen page |
| 2 | `NotchCardView` `.note` | `Notch/NotchCardView.swift` | A finished note: first lines, Copy transcript, Open |

Notch tokens added 2026-11-13: `Color.surface/surfaceHover/good`, `Radius.widget`, `Size.cardWidth/cardMaxHeight/home/
liveWing/rowHeight/button/icon`, `Font.title/mono`, `Motion.hoverOpen/hoverClose`. Check layouts without a live app:
`Aethera --selftest-notch DIR` renders every notch state to PNG.
## Aethera Studio: Liquid Glass (owner, 2026-12-27)

Every window (Studio, settings, the tour) stands on `StudioBackdrop` and is made of glass panes with components on them.
- Glass floats above content: sidebar, cards, tabs, composer, tiles. Long lists are `ContentRow`s.
- Never glass on glass: `GlassCard` sets `\.onGlass`, and `glassSurface` draws a fill there by itself.
- One lapis button per page (`.glassPrimary`); everything else is `.glassSecondary`.
- Below macOS 26 glass is `.regularMaterial`. Text colours come from tokens that keep 4.5:1 in light and dark.
- Tokens: `Glass.*` (veil, aurora, tint, inset, edge, radii), `AppColor.*`, `AppSize.*`, `Window.*`, `Text.*`.
- Check: `--selftest-window DIR` draws every page flat (layout, demo data, light + dark); a drawn picture has no glass, so
  a Debug build's `--selftest-studio-shots DIR [--only PAGE]` photographs the real windows.

2026-11-13 (owner: "everything sticks to the borders"): `Space.islandSide/islandBottom`, taller listening/result/cards,
`Radius.widget` 14.
2026-11-17 Notes (`Size.recordDot`, the Notes / Stop notes button, the recording mood) — removed with call notes on
2026-12-14.
2026-12-21 Aethera's character is a port of visi (github.com/joshkim456/visi, MIT) instead of the lapis "A" of
2026-11-17 (owner: bigger in the notch, in the media's place, and bigger still while talking). It is one creature that
never cuts: it peeks right of the camera, walks onto the stage at the left when the notch opens, comes closer to speak,
gathers into a ball when an answer takes long, dances to music, watches the pointer, likes being stroked, reaches for a
carried file, is warm in the morning, quiet at night and flat on an empty battery, and sleeps when nothing happens.
Its voice level comes from the samples Aethera hands to the player (`VoiceEnvelope`) — nothing is recorded.
Rules: no frame without a reason (`FacePace`), a pose instead of motion with Reduce Motion, words never under it.
The shader and data are generated: `node bench/visi_export.mjs <visi checkout>`; `VisiParityTests` compares the port
with the original number by number. Snapshots: `--selftest-notch DIR` (every notch state, `face-moods`, `face-hours`);
the walk from place to place, live:
`--selftest-face-tour`; cost: `--selftest-face-cost [SECONDS] [--out FILE]`.
