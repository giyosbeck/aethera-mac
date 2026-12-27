# Aethera Studio

A studio with a voice assistant for macOS. Click "Talk to Aethera" in the notch and speak Uzbek, Russian or English — it opens
apps and sites, finds songs and videos on YouTube, sets timers and makes dashboards from your spreadsheets, and
answers in the language you speak. Hold fn (or a key you choose) to dictate text into any app. The assistant, Aethera, lives in the MacBook
notch; the Studio window edits your footage in the style you pick (or draws a whole video from a topic), turns videos into
subtitles and tables into dashboards, and keeps your conversations, dictations, works and memories in one place.

Your voice is heard on the Mac: speech recognition and spoken-language identification use Telegram's open on-device
models. Understanding and answers come from the AI service you connect in Settings → AI (Claude, ChatGPT, Gemini,
Groq or any OpenAI-compatible server), which receives what a request needs. A song or video
you ask for by name is looked up on DuckDuckGo and YouTube.

## What it uses

| Job | Engine |
|-----|--------|
| Speech to text | [tinyasr](https://github.com/dkaraush/tinyasr) (Telegram), models `en-ru-uk` and `uz`, bundled in the app |
| Which language is spoken | [tinylid](https://github.com/dkaraush/tinylid) (Telegram), bundled in the app |
| Commands and replies | The AI service you connect in Settings → AI: Claude (Anthropic), ChatGPT (OpenAI), Gemini, Groq or any OpenAI-compatible server — your own API key |
| Memory search by meaning | Qwen3-Embedding 0.6B (GGUF) through [llama.cpp](https://github.com/ggml-org/llama.cpp), on the Mac |
| Voice activity, end of turn | Silero VAD through [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), [Smart Turn](https://github.com/pipecat-ai/smart-turn) v3.2 — both bundled in the app |
| Voice | tiny-voca for English; tiny-voca-ru for Russian (Evgeniy Chetvertkov, Apache-2.0; trained on [tiny-voca-ru-dataset](https://huggingface.co/datasets/egnch/tiny-voca-ru-dataset), CC BY 4.0; stress from ruaccent, MIT); [Gapiring](https://gapi.uz) Edge by Gapi (CC BY 4.0, an adaptation of Kyutai Pocket TTS) for Uzbek — one voice per language, listed in `Aethera/Voice/Voices.swift` |
| Now Playing in the notch | [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter), bundled in the app |

Videos are edited, drawn and saved on the Mac; the AI service gets the words of a video, never its picture or sound. A
YouTube link is fetched with [yt-dlp](https://github.com/yt-dlp/yt-dlp), which the app downloads the first time it is
needed: use it for your own videos or ones you have permission for.

Full list with licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Requirements

- Apple Silicon Mac, macOS 14 or later (Liquid Glass notch on macOS 26)
- Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen), cmake, [rustup](https://rustup.rs)
- About 1 GB of disk for the on-device models (speech, memory search)
- An API key for the AI service you choose (Settings → AI explains where to get one)

## Build from source

```bash
scripts/fetch-deps.sh          # llama.cpp and sherpa-onnx binaries into Vendor/
scripts/build-sherpa.sh --no-tts  # sherpa-onnx from source, without text-to-speech (what every build ships)
scripts/build-tinyasr.sh       # Telegram's speech recognition + its models
scripts/build-tinylid.sh       # Telegram's language identification
scripts/install-models.sh      # VAD, end-of-turn, embeddings
scripts/install-tiny-voca.sh   # English voice
scripts/install-tiny-voca-ru.sh  # Russian voice
scripts/install-gapiring.sh    # Uzbek voice (Gapiring Edge)
scripts/build.sh               # signed Release build in build/DD/Build/Products/Release/Aethera.app
scripts/build.sh --test        # unit tests
```

A `credentials` file at the repo root (copy [credentials.example](credentials.example)) is optional: a personal
build can carry your own AI key from it (`ANTHROPIC_API_KEY` or `GROQ_API_KEY`), and `AETHERA_RELEASE_REPO` names the
public repo that release builds update from. `scripts/release.sh` makes a notarized `.dmg` with no keys inside (it
refuses a build that carries one); only those release builds check for updates and install them at a quiet moment.

## Licence

Aethera Mac is free software under the [GNU General Public License v3.0](LICENSE). tinyasr and its models are
GPL-3.0-or-later.

tinylid is GPL-3.0 too (the author added the licence on 2026-12-07). Its code is not in this repository:
`scripts/build-tinylid.sh` fetches and builds it locally. The Silero VAD (MIT) and Smart Turn (BSD-2-Clause) models
ship inside the app as well; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
