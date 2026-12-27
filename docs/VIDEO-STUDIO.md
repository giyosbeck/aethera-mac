# Video in Aethera Studio: how it is built

Owner, 2026-12-27: give a video (or several, or a YouTube link), pick one or more style cards, add words if wanted, and
get finished videos. Or give only a topic, and the whole video is drawn. The AI does the work, live, in a real editor;
everything it does can also be done by hand. Montage and creation weigh the same.

## One edit, one renderer

`VideoEdit` (Codable value) is the whole edit: sources, clips (source, in, out, speed, volume), frame (16:9, 9:16, 4:5,
1:1; fill, blurred sides, card), captions (style + words), titles, look, music, progress bar. Nothing is baked into media.

`EditComposer` turns a `VideoEdit` into a composition, an audio mix and a video composition with our own compositor (Core
Image; text drawn with Core Text). The live player and the saved file use the same three objects, so what is seen is what
is saved. `EditSaver`: H.264 + AAC, 2560×1440 at 60 frames for wide video, 1080 across at 30 for the phone; `SoundMaster`
brings the sound to −14 LUFS. The bundled ffmpeg measures loudness and converts files AVFoundation can't open (MKV, WebM…).

A program we start is waited for with `ProcessExit`, never `Process.waitUntilExit()`: off the main thread that sometimes
never returns though the program is gone (measured: stuck after 287 runs; `ProcessExit` 1000 of 1000).

## One set of operations

`EditOp` is the only way an edit changes. `VideoEdit.applying(_:_:)` is pure; numbers out of range are clamped and unknown
names change nothing, so no answer of an AI can break an edit. Buttons, style cards and the AI all produce `[EditOp]`;
`EditHistory` gives undo and redo for hand and AI alike, and every step is a line in the editor (`EditLines`).

`StyleCard` = a recipe of operations + wording for the AI. It works with no AI connected: pauses, captions, frame and look
come from tinyasr's word times and the sound level on this Mac. `Director` gives the AI numbered phrases and the current
edit; the AI names phrases, never seconds, and code turns them into words and cuts.

## From long to short, and many at once

`VideoOrder` = files or links × cards × how many + words + music. For a card that picks parts, `Director.moments` reads the
transcript in pieces, snaps the AI's moments to whole sentences of an allowed length and drops overlaps; without an AI the
whole video is edited and the note says so. `VideoQueue` runs one job at a time (one heavy job on a 16 GB Mac): fetch →
hear (once per source, kept) → edit → save. Every result is a project that opens in the editor and is there tomorrow
(`VideoStore`). Measured on the owner's recordings (M1 Pro): 12 min → 3 Reels in 49 s, 57 min → 5 Reels in 273 s, without
the AI's own thinking time.

## Create: a film from a topic

`FilmOrder` (topic or whole text, looks, length, shape, language) → `FilmWriter.script` (one AI request: scenes as JSON) →
`FilmVoice` (Aethera's own voices, every word timed) → `FilmStage` draws each scene in an off-screen web view from
`film.css` / `film.js` → `FilmRenderer` films it frame by frame → every scene is a source and a clip of an ordinary
`VideoEdit`. So a film opens in the same editor, and one scene can be drawn again (`EditOp.scene`, undoable).

- The page is a function of time: `seek(t)` puts everything where it belongs, so a frame is the same however slowly it is
  drawn. Three scenes are drawn at once; they join the live player in the film's order.
- "The AI draws every scene itself": one request a scene for an HTML fragment, tried out at three moments (`check()`:
  nothing outside the frame, letters large enough, no overlaps, no script errors), one repair with what was wrong, then the
  ready-made layout. The page can load nothing (`default-src 'none'`), and its scripts can't touch ours.
- Without an AI the person's own text is said as it is, a sentence a scene; a topic alone needs an AI.
- `styles.json`: 201 looks in 12 groups. A look is data (colours, letters, backdrop, motion, layout, words for the AI);
  `samples.json` holds the words on the cards. Cards are drawn on this Mac and kept. 176 looks are made by
  `scripts/film_styles.py`; 25 are our own (`scripts/film_own.py`, run after it): atlas silk, girih, suzani, a bazaar, the
  brand's own blue. Their backdrops are in `grounds.js`, their motions in `film.css` / `film.js`.
- `acts.js`: 36 living pictures of our own (`FilmAct`), each acts one thought out: a jar leaks, a lock closes, a path forks.
  The AI names one in `act`; without an AI the word that says what happens in the sentence picks it, not the nouns around it.
- Several looks in one order share the script and the voice.

## Drawings over the footage

The speaker goes on talking while a picture says what they mean (`VideoInsert`): over the whole frame, or beside the speaker
(the upper square of a tall frame, the right one of a wide frame). It is a scene of a film, made by the same `FilmStage`.

- An insert holds seconds of the footage, not of the timeline: cuts and speed changes carry it along, and it goes when its
  sentence is cut. It is a source of its own without sound, on a track of its own; the voice and the captions go on.
- The AI names phrases and gives scenes (`Director`, `draw`), code finds the seconds, and each thing in a list or a
  comparison comes in when its word is said. Three are drawn at once (`DrawingQueue`); one that fails costs only itself.
- Without an AI only a sentence with a figure or an act is drawn, and its words aren't repeated: the captions say them.
- Titles under a drawing are taken away with it; the hook and the end title keep the screen to themselves.
- Captions over a light drawing turn dark or get a plate (`CaptionStyle.on(light:)`).
- By hand: the brush at a sentence (Text), the crosses under Look, or words ("draw the part about prices"). To change place
  or look, take it away and draw it again. A project from before, without inserts, opens as it was.
- Eight cards use them (`DrawnCards`, first group on the page). `Recipe.Drawings.often` is drawings a minute.

## YouTube links

yt-dlp (Unlicense) and Deno (MIT), which YouTube's player needs, are fetched on first use from their own GitHub releases
into App Support and only run when their SHA-256 is the one the release names; both change too often to be sealed in the app.
That catches a damaged or swapped download, not a takeover of those projects' own release pages: the same trust as
installing them by hand.
`VideoLink` keeps only the id of the video. Arguments are ours: no user settings, plug-ins, playlists or live streams, caps
on size and length. When a video fails, yt-dlp is fetched anew at the next try. The page says: your own videos, or ones you
have permission for. This is the one exception to "no Python in the shipped app" (CLAUDE.md): nothing of it is shipped.

## Rules kept

No zoom punch-ins (owner). 1.1× speed. 0.15 s of air before speech and 0.35 s after it. −14 LUFS, true peak ≤ −1 dB.
Captions inside the Instagram safe zone, on smoked glass. The first frame is a finished picture. The only sound files written
are the finished video and its own parts. Footage never leaves the Mac; the AI gets words. No AI cost without a click.

## When something goes wrong

- **Stop** ends the wait at once, whatever is being waited for (`StopFlag.until`), and what was made stays editable: every
  ending puts a fresh flag on the project.
- **The disk** is asked for the finished file twice and the sound three times (`EditSaver.room`) before a saving starts. A
  writer that fails in the middle asks for nothing more, so a watcher ends its pumps (tried on a disk filled mid-save).
- **Sound that ends before its picture** (most files, by 4–130 ms) plays to its end; only the rest is silence.
- **A video that failed** keeps what was asked for: "Try again". The text of a topic stays in its field until it is a script.
- **An AI that refuses** drawings (no credit, too many requests) is not asked for the rest of the film; the note says so.
- **Quitting** in the middle asks first; a kill or an update doesn't. All records are written on one queue, in order.

## Checks

No AI is called and nothing is heard; `VideoPaths` keeps the owner's own videos out of it.
`Aethera --selftest-video FILE_OR_LINK… --card ID --out DIR [--count N] [--answer FILE]`, `--film TEXT_FILE --card LOOK…`
(`--silent`, `--again TITLE`, `--drawings FILE`), `--film-cards DIR`. Pages: `--selftest-studio-shots DIR --only video
[--footage FILE]`, `--only moving` (cards under the pointer).
