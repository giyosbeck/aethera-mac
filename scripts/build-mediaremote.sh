#!/usr/bin/env bash
# Builds ungive/mediaremote-adapter (BSD-3-Clause) at a pinned commit into Vendor/mediaremote/:
#   MediaRemoteAdapter.framework + mediaremote-adapter.pl. macOS 15.4+ only serves "Now Playing" (any app: YouTube in
#   a browser, Spotify, Music, podcasts) to Apple-signed processes; the adapter runs inside /usr/bin/perl to get it.
#   The framework is bundled with Aethera, never linked. License text goes along (Vendor/mediaremote/LICENSE).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT=14eed93
OUT="$ROOT/Vendor/mediaremote"
if [[ -d "$OUT/MediaRemoteAdapter.framework" && -f "$OUT/mediaremote-adapter.pl" ]]; then echo "mediaremote ready"; exit 0; fi
SRC="$(mktemp -d)"
git clone -q https://github.com/ungive/mediaremote-adapter "$SRC"
git -C "$SRC" checkout -q "$COMMIT"
cmake -S "$SRC" -B "$SRC/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 >/dev/null
cmake --build "$SRC/build" --config Release >/dev/null
mkdir -p "$OUT"
rm -rf "$OUT/MediaRemoteAdapter.framework"
cp -R "$SRC/build/MediaRemoteAdapter.framework" "$OUT/"
cp "$SRC/bin/mediaremote-adapter.pl" "$SRC/LICENSE" "$OUT/"
rm -rf "$SRC"
echo "mediaremote-adapter $COMMIT ready in $OUT"
