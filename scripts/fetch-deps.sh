#!/usr/bin/env bash
# Downloads pinned native binary dependencies into Vendor/ (gitignored). Re-run safely; skips what exists.
#   llama.cpp  — LLM inference (router / answers), MIT
#   sherpa-onnx — Silero VAD, Apache-2.0. NOTE: v1.13.8 links espeak-ng (GPL-3.0) for its text-to-speech, which
#                 Aethera doesn't use: scripts/build.sh ships the no-TTS build (scripts/build-sherpa.sh --no-tts).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V="$ROOT/Vendor"; mkdir -p "$V"; cd "$V"
LLAMA=b12318
SHERPA=v1.13.8
if [ ! -d llama.xcframework ]; then
  curl -fsSL "https://github.com/ggml-org/llama.cpp/releases/download/$LLAMA/llama-$LLAMA-xcframework.zip" -o llama.zip
  unzip -q llama.zip && rm llama.zip
  [ -d build-apple/llama.xcframework ] && mv build-apple/llama.xcframework . && rm -rf build-apple
fi
if [ ! -d sherpa-onnx ]; then
  curl -fsSL "https://github.com/k2-fsa/sherpa-onnx/releases/download/$SHERPA/sherpa-onnx-$SHERPA-osx-arm64-shared-lib.tar.bz2" -o sherpa.tar.bz2
  mkdir -p sherpa-onnx && tar xjf sherpa.tar.bz2 -C sherpa-onnx --strip-components=1 && rm sherpa.tar.bz2
  mkdir -p sherpa-onnx/include
  curl -fsSL "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$SHERPA/sherpa-onnx/c-api/c-api.h" -o sherpa-onnx/include/c-api.h
fi
echo "llama.cpp $LLAMA, sherpa-onnx $SHERPA ready in $V"
echo "NOTE: scripts/build.sh needs scripts/build-sherpa.sh --no-tts too (sherpa-onnx without espeak-ng)"
