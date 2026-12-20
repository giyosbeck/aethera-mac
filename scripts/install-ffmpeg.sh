#!/usr/bin/env bash
# The ffmpeg Aethera bundles for subtitles of any audio or video file (MKV, WebM, AVI, OGG/Opus, FLAC, WMV, AMR…):
# FFmpeg 9.1, static arm64 build by martin-riedl.de (GPL-3.0, no nonfree parts; only system frameworks linked).
# Puts it in Vendor/ffmpeg/ffmpeg, where scripts/build.sh copies it into Aethera.app/Contents/MacOS.
# Usage: scripts/install-ffmpeg.sh [ffmpeg.zip]   — a local copy of the same zip (checked by the same sha256), else
#        it is downloaded from the publisher.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/ffmpeg.zip"
ZIP_SHA="1f66e9a690a7f1c9e60b012379f8869c11818d1797f45b21dbb2f2564ba61ae1"
BIN_SHA="bc18dd239c4e699e080f0d92d3707004a160da54e12f8d4946e4145080143d40"
OUT="$ROOT/Vendor/ffmpeg"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

ZIP="${1:-}"
if [[ -z "$ZIP" ]]; then
  ZIP="$TMP/ffmpeg.zip"
  curl -fL --retry 3 -o "$ZIP" "$URL"
fi
[[ "$(shasum -a 256 "$ZIP" | awk '{print $1}')" == "$ZIP_SHA" ]] || { echo "error: $ZIP is not the pinned ffmpeg.zip" >&2; exit 1; }
unzip -q -o "$ZIP" ffmpeg -d "$TMP/x"
[[ "$(shasum -a 256 "$TMP/x/ffmpeg" | awk '{print $1}')" == "$BIN_SHA" ]] || { echo "error: unexpected ffmpeg binary" >&2; exit 1; }
"$TMP/x/ffmpeg" -hide_banner -buildconf | grep -q -- '--enable-nonfree' && { echo "error: nonfree build" >&2; exit 1; }
mkdir -p "$OUT"
cp "$TMP/x/ffmpeg" "$OUT/ffmpeg"
chmod 755 "$OUT/ffmpeg"
echo "$BIN_SHA" > "$OUT/ffmpeg.sha256"
"$OUT/ffmpeg" -hide_banner -version | head -1
echo "installed: $OUT/ffmpeg"
