#!/usr/bin/env bash
# Builds tinyasr — Telegram's on-device speech recognition (github.com/dkaraush/tinyasr, GPL-3.0-or-later, models
# included) — at a pinned commit as a static library in Vendor/tinyasr, and installs its models (en-ru-uk, uz) with
# their Silero VAD into ~/Library/Application Support/Aethera/Models/tinyasr.
# Owner 2026-12-03: "swap the speech recognition for Telegram's models"; 2026-12-04: every build carries it (Aethera
# Mac is GPL-3.0, LICENSE) and Kotib is gone.
# Usage: scripts/build-tinyasr.sh   (needs rustup; Rust 1.99.1; source in build/tinyasr-src, deletable)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT=074a327
TOOLCHAIN=1.99.1
SRC="$ROOT/build/tinyasr-src"
OUT="$ROOT/Vendor/tinyasr"
MODELS="$HOME/Library/Application Support/Aethera/Models/tinyasr"
command -v rustup >/dev/null || { echo "rustup missing: https://rustup.rs"; exit 1; }
rustup toolchain list | grep -q "^$TOOLCHAIN" || rustup toolchain install "$TOOLCHAIN" --profile minimal
rustup target add --toolchain "$TOOLCHAIN" aarch64-apple-darwin >/dev/null

if [ ! -d "$SRC/.git" ]; then
  git clone --filter=blob:none --sparse https://github.com/dkaraush/tinyasr.git "$SRC"
  git -C "$SRC" sparse-checkout set --no-cone '/Cargo.toml' '/LICENSE' '/README.md' '/include/' '/src/' \
    '/models/en-ru-uk.tzf.gz' '/models/uz.tzf.gz' '/models/silero_vad.onnx.gz'
fi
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

mkdir -p "$MODELS"
for f in en-ru-uk.tzf uz.tzf silero_vad.onnx; do
  gunzip -c "$SRC/models/$f.gz" > "$MODELS/$f.tmp" && mv "$MODELS/$f.tmp" "$MODELS/$f"
done
cp "$SRC/LICENSE" "$MODELS/LICENSE"
echo "tinyasr $COMMIT: $(du -sh "$OUT/lib/libtinyasr.dylib" | cut -f1) library, models $(du -sh "$MODELS" | cut -f1) in $MODELS"
