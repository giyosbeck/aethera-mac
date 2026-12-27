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

## tiny-voca-ru

Source: https://huggingface.co/egnch/tiny-voca-ru (revision 4065388) — the Russian voice model (`onnx/model.onnx`,
`onnx/model.json`), bundled in `Contents/Resources/tiny-voca-ru` with its `LICENSE` and `NOTICE`; Aethera speaks with
its male voice. tiny-voca-ru by Evgeniy Chetvertkov, based on tiny-voca (Copyright 2026 Muhammed Nazeem). Apache
License 2.0. Trained on the dataset https://huggingface.co/datasets/egnch/tiny-voca-ru-dataset, licensed
CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Its Russian text frontend
(https://github.com/yilbegan/tiny-voca-ru @ ce5da76, `src/tiny_voca_ru/frontend/`: normalisation, stress, G2P) is
ported to Swift in `Aethera/Speech/RussianFrontend/` (Apache License 2.0; each file names its origin).

### ruaccent

The stress dictionary (`tiny-voca-ru/frontend/stress.txt.gz`, a subset of RUAccent's) and the unknown-word accent
model (`tiny-voca-ru/frontend/accent.onnx`) come from https://github.com/Den4ikAI/ruaccent via tiny-voca-ru.
MIT License, Copyright 2026 Denis Petrov — the full text ships as `tiny-voca-ru/frontend/LICENSE-ruaccent`.

## Gapiring

Gapiring by Gapi (https://gapi.uz), an adaptation of Kyutai Pocket TTS (https://huggingface.co/kyutai/pocket-tts),
CC BY 4.0 — the Uzbek voice: the Gapiring Edge v2 model files, the m1 voice and the tokenizer from
https://github.com/Islomov49/gapiring-ios (tag 0.2.0, `Sources/Gapiring/Model`), bundled unchanged in
`Contents/Resources/gapiring`. Licence: https://creativecommons.org/licenses/by/4.0/

`Aethera/Voice/Gapiring/` adapts the package's Swift runtime (`Engine.swift`, `Speech.swift`, `Tokenizer.swift`),
moved onto the onnxruntime C API; `AetheraTests/Fixtures/gapiring/` are its reference cases. MIT License:

```
Copyright (c) 2026 Gapi (https://gapi.uz)

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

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

## FFmpeg

Reading audio and video formats macOS can't open itself (MKV, WebM, AVI, WMV, FLV, OGG/Opus, FLAC, AMR, WMA…) for
subtitles: the `ffmpeg` program of FFmpeg 9.1 (https://ffmpeg.org, © the FFmpeg developers), a static arm64 build by
Martin Riedl (https://ffmpeg.martin-riedl.de, build 1795207104_9.1, `--enable-gpl --enable-version3`, no nonfree
parts), so GPL-3.0 — the same licence as Aethera Mac. Fetched and pinned by sha256 by `scripts/install-ffmpeg.sh`;
shipped unmodified as `Contents/MacOS/ffmpeg` and run as a separate program. Source: FFmpeg 9.1 from
https://ffmpeg.org/download.html and the build scripts at https://ffmpeg.martin-riedl.de (`ffmpeg -buildconf` lists
every library and option).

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

## Aethera's character: visi

Aethera's notch character (`Aethera/Components/Visi/`) is a Swift and Metal port of visi —
https://github.com/joshkim456/visi (commit a33c738): its figures, feelings, motion, colours and fragment shader.
`VisiData.swift` and `VisiShader.swift` are generated from it by `bench/visi_export.mjs`, and
`AetheraTests/Fixtures/visi-parity.json` is recorded from it. Aethera is not affiliated with the project.

```
MIT License

Copyright (c) 2026 joshkim456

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

## sherpa-onnx

Speech plumbing (Silero VAD): https://github.com/k2-fsa/sherpa-onnx v1.13.8, built from source by
`scripts/build-sherpa.sh` and shipped as `libsherpa-onnx-c-api.dylib` in its no-text-to-speech variant, so espeak-ng
(GPL-3.0) is not in any build. Copyright the sherpa-onnx authors
(Next-gen Kaldi). Apache License 2.0 — the full text is at the end of this file.

## ONNX Runtime

Runs the VAD and Smart Turn models: https://github.com/microsoft/onnxruntime, the build sherpa-onnx v1.13.8 pins,
shipped as `libonnxruntime.dylib`. MIT License:

```
MIT License

Copyright (c) Microsoft Corporation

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

## llama.cpp

Runs the memory-search embedding model on the Mac: https://github.com/ggml-org/llama.cpp (release b12318, from
`scripts/fetch-deps.sh`), shipped as `llama.framework`. MIT License:

```
MIT License

Copyright (c) 2023-2026 The ggml authors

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

## mediaremote-adapter

"Now Playing" for every app in the notch: https://github.com/ungive/mediaremote-adapter at commit 14eed93, built by
`scripts/build-mediaremote.sh` and shipped as `Resources/mediaremote`. BSD 3-Clause License:

```
BSD 3-Clause License

Copyright (c) 2025, Jonas van den Berg and contributors

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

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

## Qwen3-Embedding-0.6B

Memory search by meaning: https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF (Q8_0). Not inside the app —
`scripts/install-models.sh` downloads it to this Mac. Copyright Alibaba Cloud (Qwen team). Apache License 2.0 — the
full text is below.

## The looks of drawn videos

The 176 looks of the Video page's "Create" side (`Aethera/Resources/Film/styles.json`) are drawn by Aethera's own code
(`film.js`, `film.css`). Their palettes and descriptions were collected from the projects below and reworked; the `source`
field of every look names its origin (four are Aethera's own). None of these projects' code, fonts or pictures is included.

- MIT: lumtekvn/lumreels (Copyright (c) 2026 Lumtek); doorlessai/explainer-video (Copyright (c) 2026 Crazy Mei);
  alchaincyf/huashu-motion (Copyright (c) 2026 Huashu); alchaincyf/huashu-art-motion (Copyright (c) 2026 alchaincyf);
  artemnovitckii/claude-animation-skills (Copyright (c) 2026 Artem Novitckii); doorlessai/stickman-video-director
  (Copyright (c) 2026 Stickman Video Director contributors); charlie947/motion-graphics-skills (Copyright (c) 2026 Charlie
  Hills). The licence text is the MIT text under "Coucou" above, with these copyright lines.
- Apache-2.0 (text at the end of this file): nexu-io/openmotion and nexu-io/html-video; heygen-com/hyperframes (Copyright
  2026 HeyGen, Inc.); alexgreensh/anidoodle (Copyright 2026 Alex Greenshpun); Vincentwei1021/video-shotcraft (Copyright
  2026 Wei Yihao). Changed by Aethera: colours adjusted for contrast, descriptions shortened, everything drawn anew.

## Lucide

Source: https://github.com/lucide-icons/lucide — the lines of its icons (`Aethera/Resources/Film/icons.json`, made by
`scripts/film_icons.py`), for the pictures in drawn videos. ISC License; icons that come from Feather: MIT, Copyright (c)
2013-present Cole Bemis.

```
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.
```

## yt-dlp and Deno (fetched, not included)

The first time a YouTube link is used, Aethera fetches yt-dlp (https://github.com/yt-dlp/yt-dlp, Unlicense; its macOS
program also holds parts under other licences, listed in that project) and Deno (https://github.com/denoland/deno, MIT)
from their own GitHub releases and checks each against the SHA-256 the release names. Neither is part of Aethera.

## Apache License 2.0

The licence of sherpa-onnx and Qwen3-Embedding-0.6B (and of tiny-voca, above):

```
Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS
```
