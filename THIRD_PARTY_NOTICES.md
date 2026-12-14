# Third-party notices

Aethera includes code adapted from the projects below. Each keeps its own licence.

## Coucou

Source: https://github.com/Louis-CFM/coucou — adapted parts (each file names its origin in a header comment):

- `Aethera/Input/DictationKeyLogic.swift` — from `NotchBuddy/Sources/App/FlowKeyLogic.swift` (hold / double-tap
  hands-free / Esc / shortcut rules).
- `Aethera/Output/TextInserter.swift` — transient pasteboard types, the guarded clipboard restore and the
  layout-aware ⌘V key code, the focused-text-field check and the Chromium accessibility wake-up, from
  `NotchBuddy/Sources/App/FlowDictation.swift` (`FlowPaste`).
- `Aethera/Audio/SystemMute.swift` — from `NotchBuddy/Sources/App/SystemMute.swift` (mute while dictating, restore
  after a crash).

Aethera is independent and not affiliated with or endorsed by Coucou. The Coucou name, the Mochi character, its
icon and sounds are not used.

```
MIT License

Copyright (c) 2026 Louis Raillé

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## tiny-voca

Source: https://huggingface.co/n4ze3m/tiny-voca (revision d94d2a0) — the English voice model (`onnx/model.onnx`,
`config.json`), bundled in `Contents/Resources/tiny-voca`. `Aethera/Voice/TinyVoca.swift` adapts `finished` and
`shorter` from https://github.com/n4ze3m/tiny-voca `src/tiny_voca/infer.py`. Training audio is synthetic
(Qwen3-TTS); no recording of a real speaker. Apache License 2.0, Copyright (c) 2026 Muhammed Nazeem.

## dizione

Source: https://github.com/n4ze3m/dizione (commit 8cd889e) — `Aethera/Speech/Dizione/*.swift` is a Swift port of
`src/dizione/*.py` (each file names its origin); its data tables ship in `tiny-voca/phonemizer/tables`.
Apache License 2.0, Copyright (c) 2026 Muhammed Nazeem. Licence text: `tiny-voca/phonemizer/LICENSE.dizione`.

## CMU Pronouncing Dictionary

The phonemizer lexicon (`tiny-voca/phonemizer/lexicon.tsv`) is built from CMUdict (commit 7479086).
Copyright (C) 1993-2015 Carnegie Mellon University. All rights reserved. BSD-style licence, full text in
`tiny-voca/phonemizer/LICENSE.cmudict`.

## Wikipedia Homograph Data

The homograph model (`tiny-voca/phonemizer/homographs.json`) is trained on
https://github.com/google-research-datasets/WikipediaHomographData (commit 8f008f0), published by Google Research.
Apache License 2.0; text in `tiny-voca/phonemizer/LICENSE.homograph-data`.

## tinyasr

Speech recognition: tinyasr by dkaraush (https://github.com/dkaraush/tinyasr, commit 25cfa0b), its en-ru-uk and uz
models, its tinypar paragraph model and the Silero VAD it uses. GPL-3.0-or-later, models included — which is why Aethera Mac itself is licensed
under GPL-3.0 (`LICENSE`, since 2026-12-04). Built from source by `scripts/build-tinyasr.sh` into an embedded
`libtinyasr.dylib` in every build. The models ship inside the app since 2026-12-04 (`tinyasr/` in the app's
Resources, with tinyasr's `LICENSE`).

## tinylid

Spoken language identification (Uzbek / Russian / English): tinylid by dkaraush
(https://github.com/dkaraush/tinylid, commit 5fea3f0) and its model. GPL-3.0: the author added the licence at
commit 3aa39d3 (2026-12-07); since 5fea3f0 only `LICENSE` and `Cargo.toml` changed, so the code and model built here
are the licensed ones. Built from source by `scripts/build-tinylid.sh` into an embedded `libtinylid.dylib`; the model
ships inside the app since 2026-12-14 (`tinylid/` in the app's Resources, with the licence text).

## Silero VAD

Voice activity detection for Talk: the Silero VAD model (https://github.com/snakers4/silero-vad) as exported by
sherpa-onnx, run through sherpa-onnx. Ships inside the app since 2026-12-14 (`vad/silero_vad.onnx`). MIT License:

```
MIT License

Copyright (c) 2020-present Silero Team

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Smart Turn

End-of-turn detection: Smart Turn v3.2 by Daily / Pipecat (https://github.com/pipecat-ai/smart-turn,
https://huggingface.co/pipecat-ai/smart-turn-v3), `smart-turn-v3.2-cpu.onnx`. Ships inside the app since
2026-12-14 (`smart-turn/`). BSD 2-Clause License:

```
BSD 2-Clause License

Copyright (c) 2024–2025, Daily

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## Aethera's character: dsh-notch-pet, Gobbl, Blob Atelier

Aethera's notch character (`Aethera/Components/Avatar/`) is its own design — a lapis glass "A" with paper eyes and a
redline mouth. Its drawing technique, redraw schedule and mood behaviours are adapted from three MIT projects (each
file names its origin in a header comment):

- dsh-notch-pet — https://github.com/hyzmm/dsh-notch-pet (commit 721678b): `Aethera/Components/Avatar/AvatarPainter.swift`
  and `AvatarPose.swift` — the procedural SwiftUI face from `native/Sources/PetView.swift` (`PetAvatar`: glow behind
  a gradient body with rim and sheen, capsule eyes squashed to blink, blink timing, tilt, smile).
- Gobbl — https://github.com/jashjacob/gobbl (commit c80e208): `Aethera/Components/Avatar/AvatarSchedule.swift` — the
  redraw schedule from `Gobbl/Pet/GobView.swift` (`GobSchedule`: every frame, only at blink boundaries, or never).
- Blob Atelier — https://github.com/victoriawu-77/blob-atelier (commit c76954a): `Aethera/Components/Avatar/AvatarPose.swift`
  — mood behaviours re-implemented from `src/engine.js` (listening leans in with bigger eyes, thinking looks up,
  talking pulses in syllables, happy hops with squash and stretch, error shakes with "> <" eyes).

Aethera is not affiliated with these projects. Their characters (DSH's robot, Gobbl's "Gob", Blob Atelier's blobs and
its bundled assets) and Coucou's Mochi are not used.

```
MIT License

Copyright (c) 2026 WengXiang
Copyright (c) 2026 Xeve
Copyright (c) 2026 Victoria Wu

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
