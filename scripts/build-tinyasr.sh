#!/usr/bin/env bash
# Builds tinyasr — Telegram's on-device speech recognition (github.com/dkaraush/tinyasr, GPL-3.0-or-later, models
# included) — at a pinned commit as a static library in Vendor/tinyasr, and installs its models (en-ru-uk, uz) with
# their Silero VAD and the tinypar paragraph model into ~/Library/Application Support/Aethera/Models/tinyasr.
# 2026-12-14: 074a327 → 25cfa0b (crash checks, tinypar; the en-ru-uk and uz models are byte-identical).
# Owner 2026-12-03: "swap the speech recognition for Telegram's models"; 2026-12-04: every build carries it (Aethera
# Mac is GPL-3.0, LICENSE) and Kotib is gone.
# Usage: scripts/build-tinyasr.sh   (needs rustup; Rust 1.99.1; source in build/tinyasr-src, deletable)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT=25cfa0b
TOOLCHAIN=1.99.1
SRC="$ROOT/build/tinyasr-src"
OUT="$ROOT/Vendor/tinyasr"
MODELS="$HOME/Library/Application Support/Aethera/Models/tinyasr"
command -v rustup >/dev/null || { echo "rustup missing: https://rustup.rs"; exit 1; }
rustup toolchain list | grep -q "^$TOOLCHAIN" || rustup toolchain install "$TOOLCHAIN" --profile minimal
rustup target add --toolchain "$TOOLCHAIN" aarch64-apple-darwin >/dev/null

[ -d "$SRC/.git" ] || git clone --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "$SRC"
# Set on every run, so a clone made for an older commit gets the files a newer one needs (tinypar since 25cfa0b).
git -C "$SRC" sparse-checkout set --no-cone '/Cargo.toml' '/LICENSE' '/README.md' '/include/' '/src/' \
  '/models/en-ru-uk.tzf.gz' '/models/uz.tzf.gz' '/models/silero_vad.onnx.gz' '/models/tinypar.tpar.gz'
git -C "$SRC" fetch --quiet --depth 1 origin "$COMMIT" 2>/dev/null || true
git -C "$SRC" checkout --quiet "$COMMIT"

# The toolchain's own bin first: cargo calls rustc by name (this Mac has no ~/.cargo/bin proxies on PATH), and
# stable 1.88 cannot build it.
TOOLBIN="$(dirname "$(rustup which --toolchain "$TOOLCHAIN" cargo)")"
(cd "$SRC" && PATH="$TOOLBIN:$PATH" MACOSX_DEPLOYMENT_TARGET=14.0 cargo build --release --features c-api \
  --target aarch64-apple-darwin)

rm -rf "$OUT" && mkdir -p "$OUT/lib" "$OUT/include"
# A dylib of its own, not a static archive: FluidAudio (in the app until 2026-12-14) linked a Rust library
# (text_processing_rs) with its own std, and two std copies in one binary clash (_rust_eh_personality defined twice; and one image cannot hold four
# personality routines for compact unwind). The dylib exports only the C API (_tinyasr_*); its std stays inside it.
echo '_tinyasr_*' > "$SRC/exports.txt"
xcrun clang -dynamiclib -arch arm64 -mmacosx-version-min=14.0 -install_name @rpath/libtinyasr.dylib \
  -Wl,-exported_symbols_list,"$SRC/exports.txt" \
  -Wl,-force_load,"$SRC/target/aarch64-apple-darwin/release/libtinyasr.a" \
  -framework Accelerate -lc++ -o "$OUT/lib/libtinyasr.dylib"
[ "$(nm -gU "$OUT/lib/libtinyasr.dylib" | grep -vc '_tinyasr_')" = 0 ] || { echo "error: libtinyasr.dylib exports more than _tinyasr_*" >&2; exit 1; }
cp "$SRC/include/tinyasr.h" "$SRC/LICENSE" "$OUT/include/"

# Pinned by SHA-256 (scripts/build.sh checks the same sums before bundling them): a file that differs is not moved in.
mkdir -p "$MODELS"
while read -r sum f; do
  gunzip -c "$SRC/models/$f.gz" > "$MODELS/$f.tmp"
  echo "$sum  $MODELS/$f.tmp" | shasum -a 256 -c --status \
    || { rm -f "$MODELS/$f.tmp"; echo "error: $f does not match its pinned checksum" >&2; exit 1; }
  mv "$MODELS/$f.tmp" "$MODELS/$f"
done <<'SUMS'
78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69 en-ru-uk.tzf
1d792a998e99f902e9fb5222efcbf9c0672bcd933f7b547f796dc5e29586058a uz.tzf
f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31 silero_vad.onnx
0a1d94dd4580a67ba3a38946ff66681e2640bf02e411604410a12b6103896ac9 tinypar.tpar
SUMS
cp "$SRC/LICENSE" "$MODELS/LICENSE"
echo "tinyasr $COMMIT: $(du -sh "$OUT/lib/libtinyasr.dylib" | cut -f1) library, models $(du -sh "$MODELS" | cut -f1) in $MODELS"
