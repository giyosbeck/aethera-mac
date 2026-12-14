#!/usr/bin/env bash
# Builds sherpa-onnx (pinned tag) from source and installs the C-API dylibs into Vendor/sherpa-onnx/lib. Aethera uses it
# for the voice activity detector only (the Piper voices went on 2026-12-15; until 2026-12-14 it also carried a
# keyword-spotter patch for the wake word, which is gone too).
# Usage: scripts/build-sherpa.sh   (needs cmake; ~10-15 min; build dir in build/sherpa-src, ~1.5 GB, deletable)
#        scripts/build-sherpa.sh --no-tts → Vendor/sherpa-onnx/lib-notts: the same library without text-to-speech, so
#        without espeak-ng (GPL-3.0). scripts/build.sh ships that one in every build; the full one in lib/ is only
#        what the app links against at build time (and what the unit tests run with).
set -euo pipefail
NOTTS=0
[[ "${1:-}" == "--no-tts" ]] && NOTTS=1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG=v1.13.8
SRC="$ROOT/build/sherpa-src"
command -v cmake >/dev/null || { echo "cmake missing: brew install cmake"; exit 1; }
if [ ! -d "$SRC/.git" ]; then
  git clone --depth 1 --branch "$TAG" https://github.com/k2-fsa/sherpa-onnx.git "$SRC"
fi
cd "$SRC"
git checkout -- .
if [[ $NOTTS == 1 ]]; then
  cmake -S . -B build-notts -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DBUILD_SHARED_LIBS=ON -DSHERPA_ONNX_ENABLE_C_API=ON -DSHERPA_ONNX_ENABLE_TTS=OFF \
    -DSHERPA_ONNX_ENABLE_PYTHON=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF -DSHERPA_ONNX_ENABLE_CHECK=OFF \
    -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF -DSHERPA_ONNX_ENABLE_BINARY=OFF \
    -DSHERPA_ONNX_BUILD_C_API_EXAMPLES=OFF
  cmake --build build-notts --target sherpa-onnx-c-api -j "$(sysctl -n hw.ncpu)"
  OUT="$ROOT/Vendor/sherpa-onnx/lib-notts"
  mkdir -p "$OUT"
  cp build-notts/lib/libsherpa-onnx-c-api.dylib "$OUT/"
  HITS=$( { nm -a "$OUT/libsherpa-onnx-c-api.dylib"; strings "$OUT/libsherpa-onnx-c-api.dylib"; } \
    | grep -cE '_espeak_|espeak_ng|espeak-ng' || true)
  if [[ "$HITS" -gt 0 ]]; then
    echo "error: espeak-ng still in the no-TTS library ($HITS hits)" >&2; exit 1
  fi
  echo "installed sherpa-onnx $TAG without TTS (no espeak-ng) into $OUT"
  exit 0
fi
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DBUILD_SHARED_LIBS=ON -DSHERPA_ONNX_ENABLE_C_API=ON -DSHERPA_ONNX_ENABLE_TTS=ON \
  -DSHERPA_ONNX_ENABLE_PYTHON=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF -DSHERPA_ONNX_ENABLE_CHECK=OFF \
  -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF -DSHERPA_ONNX_ENABLE_BINARY=OFF \
  -DSHERPA_ONNX_BUILD_C_API_EXAMPLES=OFF
cmake --build build --target sherpa-onnx-c-api -j "$(sysctl -n hw.ncpu)"
LIB="$ROOT/Vendor/sherpa-onnx/lib"
[ -d "$LIB.prebuilt" ] || cp -R "$LIB" "$LIB.prebuilt"
cp build/lib/libsherpa-onnx-c-api.dylib "$LIB/"
ORT=$(find build -name 'libonnxruntime*.dylib' -type f | head -1)
[ -n "$ORT" ] && cp "$ORT" "$LIB/libonnxruntime.dylib"
# onnxruntime C API headers for Smart Turn (same ORT build as the dylib above).
for h in onnxruntime_c_api.h onnxruntime_error_code.h onnxruntime_ep_c_api.h; do
  f=$(find build -name "$h" -path "*onnxruntime*include*" | head -1); [ -n "$f" ] && cp "$f" "$ROOT/Vendor/sherpa-onnx/include/"
done
echo "installed sherpa-onnx $TAG into $LIB (prebuilt kept in $LIB.prebuilt)"
