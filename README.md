# Aethera Mac

A voice assistant for macOS. Say "Aethera" (or hold the dictation key) and talk in Uzbek,
Russian or English: it opens apps, dictates text, sends Telegram messages, reads mail, sets reminders, takes meeting
notes and researches a topic. Its UI lives in the MacBook notch.

Your voice is heard on the Mac: speech recognition and spoken-language identification use Telegram's open on-device
models. Understanding and answers come from the AI service you connect in Settings → AI (Claude, ChatGPT, Gemini,
Groq or any OpenAI-compatible server), which receives what a request needs.

## What it uses

| Job | Engine |
|-----|--------|
| Speech to text | [tinyasr](https://github.com/dkaraush/tinyasr) (Telegram), models `en-ru-uk` and `uz`, bundled in the app |
| Which language is spoken | [tinylid](https://github.com/dkaraush/tinylid) (Telegram), optional |
| Commands and replies | The AI service you connect in Settings → AI: Claude (Anthropic), ChatGPT (OpenAI), Gemini, Groq or any OpenAI-compatible server — your own API key |
| Memory search by meaning | Qwen3-Embedding 0.6B (GGUF) through [llama.cpp](https://github.com/ggml-org/llama.cpp), on the Mac |
| Wake word, voice activity | [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) |
| English voice | tiny-voca; Russian uses Apple voices (or Piper in a personal build) |
| Speakers in meeting notes | [FluidAudio](https://github.com/FluidInference/FluidAudio) diarization |
| Telegram | TDLib through [TDLibKit](https://github.com/Swiftgram/TDLibKit) |

Full list with licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Requirements

- Apple Silicon Mac, macOS 14 or later (Liquid Glass notch on macOS 26)
- Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen), cmake, [rustup](https://rustup.rs)
- About 1 GB of disk for the on-device models (speech, wake word, memory search)
- An API key for the AI service you choose (Settings → AI explains where to get one)

## Build from source

```bash
scripts/fetch-deps.sh          # llama.cpp and sherpa-onnx binaries into Vendor/
scripts/build-sherpa.sh        # sherpa-onnx with the wake-word fix
scripts/build-tinyasr.sh       # Telegram's speech recognition + its models
scripts/build-tinylid.sh       # Telegram's language identification (optional, see Licence)
scripts/install-models.sh      # language model, wake word, VAD, end-of-turn, embeddings
scripts/install-tiny-voca.sh   # English voice
scripts/build.sh               # signed Release build in build/DD/Build/Products/Release/Aethera.app
scripts/build.sh --test        # unit tests
```

Optional keys (Telegram app ID, Google sign-in for Gmail, web search) go in a `credentials` file at the repo root;
copy [credentials.example](credentials.example). Without them those features stay off.

## Licence

Aethera Mac is free software under the [GNU General Public License v3.0](LICENSE). tinyasr and its models are
GPL-3.0-or-later.

tinylid has not published a licence yet. Its code is not in this repository: `scripts/build-tinylid.sh` fetches and
builds it locally. We have asked the author for a licence
([dkaraush/tinylid#2](https://github.com/dkaraush/tinylid/issues/2)). Until one exists, binary releases that include
tinylid should not be redistributed.
