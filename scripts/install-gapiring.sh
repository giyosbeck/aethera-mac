#!/usr/bin/env bash
# Uzbek voice: Gapiring Edge v2 (the model folder of Islomov49/gapiring-ios 0.2.0), voice m1. Its Swift runtime (MIT)
# is ported onto Aethera's own ONNX Runtime in Aethera/Voice/Gapiring/ — the package's second ONNX Runtime stays out.
# Model files, voices and dictionary: CC BY 4.0 — credit: "Gapiring by Gapi (https://gapi.uz), an adaptation of
# Kyutai Pocket TTS (https://huggingface.co/kyutai/pocket-tts), CC BY 4.0" (README, THIRD_PARTY_NOTICES, About).
# scripts/build.sh copies the folder into Aethera.app/Contents/Resources/gapiring.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/models/gapiring"
REV="9f47233048b50305e12e64e87298e97b7a41f2c9"   # Islomov49/gapiring-ios tag 0.2.0
GH="https://raw.githubusercontent.com/Islomov49/gapiring-ios/$REV"

FREE_GB=$(df -g "$ROOT" | awk 'NR==2 {print $4}')
if [ "$FREE_GB" -lt 16 ]; then echo "only ${FREE_GB} GB free — the floor is 15 GB; not downloading" >&2; exit 1; fi

M="$GH/Sources/Gapiring/Model"
FILES=(
  "$M/bundle.json|bundle.json|f11272898d253ddb89bb89504c4a6460e2671ee0cd3b9ef5645fe2c455f2464f"
  "$M/tokenizer.json|tokenizer.json|7f210615ab309434b398f8b0323d68215b244ecca692a81652ea0c67cd1c2b44"
  "$M/init_states.onnx|init_states.onnx|3e09cbae1eaca7a6caa40c29b910a3d0c879cd194ece65378bd44682d0293613"
  "$M/text_conditioner_int8.onnx|text_conditioner_int8.onnx|0e2b36275200e0ec547dd45638b08b01faad01aa8f2d0ec52214f51a76d0eda1"
  "$M/flow_lm_main_int8.onnx|flow_lm_main_int8.onnx|a5af4e0e4a4126b449179737209a38140ce2fb15d2810d98f90162c439dc0d75"
  "$M/flow_lm_flow_int8.onnx|flow_lm_flow_int8.onnx|7baffd61cf0e6e75995756526749e09c1a751aa6b254ca031c5c677408cc4703"
  "$M/mimi_decoder_int8.onnx|mimi_decoder_int8.onnx|7008df92f364372980819258bae820427ffb7ec6cf8c5b5f61e7be69e76a2af6"
  "$M/voices/m1.bin|voices/m1.bin|d0414c245e37d8a03d8a4a797485aad28a7b02cb88b915cdbaf42be923f7b759"
  "$GH/LICENSE|LICENSE|7cb0284ebaf5ca6997f4f21c9249510c7209c66be156a622412950e61bd9d277"
)
mkdir -p "$DEST/voices"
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
