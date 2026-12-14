#!/usr/bin/env bash
# Russian voice: tiny-voca-ru (Apache-2.0, 4.5M params, 24 kHz, voices F and M; Aethera speaks with M) and the data
# its text frontend needs (ported to Swift in Aethera/Speech/RussianFrontend/).
#   models/tiny-voca-ru/model.onnx, model.json, LICENSE, NOTICE — egnch/tiny-voca-ru, pinned revision below
#   models/tiny-voca-ru/frontend/stress.txt.gz, accent.onnx    — the stress dictionary and the unknown-word accent
#                                                                model, from ruaccent (MIT; yilbegan/tiny-voca-ru)
# Trained on egnch/tiny-voca-ru-dataset (CC BY 4.0). The 10.5 MB homograph model is left out (owner 2026-12-15).
# scripts/build.sh copies the folder into Aethera.app/Contents/Resources/tiny-voca-ru.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/models/tiny-voca-ru"
HF_REV="406538817cc365e55b6571c12b81ca74e4cb878c"   # egnch/tiny-voca-ru
GH_REV="ce5da767253437bc7dba4c1bf1d6cfc11091b865"   # yilbegan/tiny-voca-ru, 2026-11-25
HF="https://huggingface.co/egnch/tiny-voca-ru/resolve/$HF_REV"
GH="https://raw.githubusercontent.com/yilbegan/tiny-voca-ru/$GH_REV/src/tiny_voca_ru/frontend/data"

FREE_GB=$(df -g "$ROOT" | awk 'NR==2 {print $4}')
if [ "$FREE_GB" -lt 16 ]; then echo "only ${FREE_GB} GB free — the floor is 15 GB; not downloading" >&2; exit 1; fi

# url|local-name|sha256
FILES=(
  "$HF/onnx/model.onnx|model.onnx|52427c7cba5cd0ae92634d93fd52ed7fb42935617bb3393f0d89a9d069210f42"
  "$HF/onnx/model.json|model.json|7d2e5e81352cc4bf84dad569dc52ce5d1e444e3010685564bdb68b38c68d5ee7"
  "$HF/LICENSE|LICENSE|cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
  "$HF/NOTICE|NOTICE|b4aa174906ece3851ad63e42f219e00ea289a30ffc37b8d11b812de15b60e3dd"
  "$GH/stress.txt.gz|frontend/stress.txt.gz|5db248f5131abe59bf7b20a6ee1ffec8f946bfeb7e5bb69cbe6c6a6a1735e539"
  "$GH/accent.onnx|frontend/accent.onnx|4e393144e45626f6f1062a0784ef06f921b97321a8e7b87ac2a09a892286500a"
  "$GH/LICENSE-ruaccent|frontend/LICENSE-ruaccent|620b0f9b112f013b9856aabeac3a472f6531695ba7b76989951391da28515ea6"
)
mkdir -p "$DEST/frontend"
for entry in "${FILES[@]}"; do
  IFS='|' read -r url name sum <<<"$entry"
  out="$DEST/$name"
  if [ ! -f "$out" ]; then
    curl -fsSL --retry 3 -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  got=$(shasum -a 256 "$out" | awk '{print $1}')
  if [ "$got" != "$sum" ]; then echo "checksum mismatch: $name ($got)" >&2; rm -f "$out"; exit 1; fi
done
du -sh "$DEST"
