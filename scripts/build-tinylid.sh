#!/usr/bin/env bash
# Builds tinylid — Telegram's spoken language identification (github.com/dkaraush/tinylid; 58 languages, a 4-bit
# Whisper-tiny encoder) — at a pinned commit as a library in Vendor/tinylid, and installs its model into
# ~/Library/Application Support/Aethera/Models/tinylid. Owner 2026-12-04: "use Telegram's language detection ourselves,
# so we don't use Parakeet or anything" — it picks Uzbek / Russian / English before tinyasr writes the words.
# The repo publishes NO licence (THIRD_PARTY_NOTICES.md): permission from the author is pending.
# Usage: scripts/build-tinylid.sh   (needs rustup; Rust 1.99.1, as tinyasr; source in build/tinylid-src, deletable)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT=5fea3f0
TOOLCHAIN=1.99.1
SRC="$ROOT/build/tinylid-src"
OUT="$ROOT/Vendor/tinylid"
MODELS="$HOME/Library/Application Support/Aethera/Models/tinylid"
command -v rustup >/dev/null || { echo "rustup missing: https://rustup.rs"; exit 1; }
rustup toolchain list | grep -q "^$TOOLCHAIN" || rustup toolchain install "$TOOLCHAIN" --profile minimal
rustup target add --toolchain "$TOOLCHAIN" aarch64-apple-darwin >/dev/null

if [ ! -d "$SRC/.git" ]; then
  git clone --filter=blob:none --sparse https://github.com/dkaraush/tinylid.git "$SRC"
  git -C "$SRC" sparse-checkout set --no-cone '/Cargo.toml' '/Cargo.lock' '/README.md' '/include/' '/src/' \
    '/tinylid.bin.gz'
fi
git -C "$SRC" fetch --quiet --depth 1 origin "$COMMIT" 2>/dev/null || true
git -C "$SRC" checkout --quiet "$COMMIT"

# std + the C API, single-threaded (no `threads` feature): Aethera runs it on its own queue, and a short command's
# few seconds take ~10-40 ms on one core (measured 2026-12-04, M1 Pro).
TOOLBIN="$(dirname "$(rustup which --toolchain "$TOOLCHAIN" cargo)")"
(cd "$SRC" && PATH="$TOOLBIN:$PATH" MACOSX_DEPLOYMENT_TARGET=14.0 cargo rustc --release --features c-api --lib \
  --crate-type staticlib --target aarch64-apple-darwin)

rm -rf "$OUT" && mkdir -p "$OUT/lib" "$OUT/include"
# A dylib of its own, for the reason libtinyasr.dylib is one (scripts/build-tinyasr.sh): two Rust std copies in one
# binary clash. It exports only the C API (_tinylid_*).
echo '_tinylid_*' > "$SRC/exports.txt"
xcrun clang -dynamiclib -arch arm64 -mmacosx-version-min=14.0 -install_name @rpath/libtinylid.dylib \
  -Wl,-exported_symbols_list,"$SRC/exports.txt" \
  -Wl,-force_load,"$SRC/target/aarch64-apple-darwin/release/libtinylid.a" \
  -o "$OUT/lib/libtinylid.dylib"
[ "$(nm -gU "$OUT/lib/libtinylid.dylib" | grep -vc '_tinylid_')" = 0 ] || { echo "error: libtinylid.dylib exports more than _tinylid_*" >&2; exit 1; }
cp "$SRC/include/tinylid.h" "$SRC/README.md" "$OUT/include/"

mkdir -p "$MODELS"
gunzip -c "$SRC/tinylid.bin.gz" > "$MODELS/tinylid.bin.tmp" && mv "$MODELS/tinylid.bin.tmp" "$MODELS/tinylid.bin"
echo "tinylid $COMMIT: $(du -sh "$OUT/lib/libtinylid.dylib" | cut -f1) library, model $(du -sh "$MODELS" | cut -f1) in $MODELS"
