#!/usr/bin/env bash
# English voice: tiny-voca (Apache-2.0, 4.5M params, 24 kHz) + the dizione phonemizer data it was trained with.
#   models/tiny-voca/model.onnx, config.json          — n4ze3m/tiny-voca, pinned revision below
#   models/tiny-voca/phonemizer/*                     — built data (CMUdict lexicon, g2p model, homographs, alignment)
#   models/tiny-voca/phonemizer/tables/*.txt          — dizione's hand-written tables (n4ze3m/dizione, pinned commit)
#   models/tiny-voca/phonemizer/g2p.bin + g2p.index.json — g2p.npz re-packed as raw float32 for Swift (bench/tinyvoca_pack_g2p.py)
# Licences stay next to the data. scripts/build.sh copies the folder into Aethera.app/Contents/Resources/tiny-voca.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/models/tiny-voca"
HF_REV="d94d2a0338fd1e0eab7dd896ec0ad23d8cdf7c14"        # n4ze3m/tiny-voca, 2026-11-17
DIZIONE_REV="8cd889e4de7be6bd1dd2e6891344a0729fa14dd4"   # n4ze3m/dizione "Read braces that hold no pronunciation as text"
HF="https://huggingface.co/n4ze3m/tiny-voca/resolve/$HF_REV"
GH="https://raw.githubusercontent.com/n4ze3m/dizione/$DIZIONE_REV"

"$ROOT/scripts/disk-report.sh" >/dev/null
FREE_GB=$(df -g "$ROOT" | awk 'NR==2 {print $4}')
if [ "$FREE_GB" -lt 16 ]; then echo "only ${FREE_GB} GB free — the floor is 15 GB; not downloading" >&2; exit 1; fi

# path-on-server  local-name  sha256
FILES=(
  "$HF/onnx/model.onnx|model.onnx|fe6d918791a15b82e37465981d7f27a070e46b46635e5a3482fc8dff87a1ae46"
  "$HF/config.json|config.json|27bcbf322fc428581f0e959be1c141dd7751c61f4fed5eded326e779b215f69c"
  "$HF/LICENSE|LICENSE|cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
  "$HF/phonemizer/lexicon.tsv|phonemizer/lexicon.tsv|3fc930345c6b3cabc533981c4b212fa309eec83913fcdbd42919338270d64b06"
  "$HF/phonemizer/align.json|phonemizer/align.json|864763dbd558a864950266b2c30627f1cad203e75062ee842ee63c653e823b75"
  "$HF/phonemizer/g2p.json|phonemizer/g2p.json|c518fd839ea0109c0b2b4f778c17506bf0d7653557b8b8c97a4c8dd9883d4432"
  "$HF/phonemizer/g2p.npz|phonemizer/g2p.npz|eb3fd519ff00e72d850928d2fccb968adc36134bca2f3bda09de7e794c2ed01b"
  "$HF/phonemizer/homographs.json|phonemizer/homographs.json|9c3a96fcdf79fa27d1b3686dc6a507c37e4f754966928608ee9ddb617ba39192"
  "$HF/phonemizer/lexicon.json|phonemizer/lexicon.json|4d67c1f94b86405a5b8766fb13b8cd92a1371204767dd709582a337e8e0ab334"
  "$HF/phonemizer/sources.json|phonemizer/sources.json|f4c54924d30a5bc0bc1e3d7b058adb924484b3fab8541bc8d8bcecfb028fdbad"
  "$HF/phonemizer/LICENSE.cmudict|phonemizer/LICENSE.cmudict|bd4ce8e44170a5f9f481310ca85c51de3c4f851a65e679b40e603b143bd3542a"
  "$HF/phonemizer/LICENSE.homograph-data|phonemizer/LICENSE.homograph-data|cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
  "$GH/LICENSE|phonemizer/LICENSE.dizione|cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
)
TABLES=(
  "abbreviations 89064821a56c06aa38756642b9774b561edc53399b433f2b2dbc07156c6df2f7"
  "chat 6b8e80ffca0c15917aff103d5805a0a62b43d7e3fbce5a7c9a4ca0b707eec1ce"
  "endings ce4ab4798e96b6adec09d3bd5d1d0413976460cb8d02092377d67bd18f34d9c3"
  "exceptions 978f6687c0c919b59ef391f29d64d2f82ef43d37150ef4b5a88a6c9394c1fcbd"
  "function_words d74956771ca5dcd8247b2eb9c2ceadcf525ad3e6df621361071a3e1ee6f9e148"
  "homograph_fixes fcaa38ab846ed3f9122c90a027b770e59f37d46581295acb2a797f33e7e5e504"
  "homograph_rules 7971282ac2f3ed80934881f4c9f9a2348b2f1e7634df6947cb5f1847a87782ec"
  "letters 1cb533378c70c437b952b3938df48f5e94e18187bf612f4881b339ccf5b06882"
  "phrases 9cd5e6b2ed62cfe838738aae88287a163055ae09493a56568ccdd9daab9183bd"
  "units b1ebe3d00c9da9579e9d6dcef6cd6a843505c82f1553fa7ec111a740b7a06e5a"
)
for t in "${TABLES[@]}"; do
  read -r table sum <<<"$t"
  FILES+=("$GH/src/dizione/data/$table.txt|phonemizer/tables/$table.txt|$sum")
done

mkdir -p "$DEST/phonemizer/tables"
for entry in "${FILES[@]}"; do
  IFS='|' read -r url name sum <<<"$entry"
  out="$DEST/$name"
  if [ ! -f "$out" ]; then
    curl -fsSL --retry 3 -o "$out.part" "$url"
    mv "$out.part" "$out"
  fi
  if [ "$sum" != "-" ]; then
    got=$(shasum -a 256 "$out" | awk '{print $1}')
    if [ "$got" != "$sum" ]; then echo "checksum mismatch: $name ($got)" >&2; rm -f "$out"; exit 1; fi
  fi
done

# The g2p weights as raw little-endian float32 + an index, so Swift needs no .npy/.zip reader.
if [ ! -f "$DEST/phonemizer/g2p.bin" ] || [ "$DEST/phonemizer/g2p.npz" -nt "$DEST/phonemizer/g2p.bin" ]; then
  [ -x "$ROOT/bench/.venv/bin/python" ] || { echo "bench/.venv missing: uv venv bench/.venv --python 3.13 && uv pip install -p bench/.venv numpy" >&2; exit 1; }
  "$ROOT/bench/.venv/bin/python" -I "$ROOT/bench/tinyvoca_pack_g2p.py" "$DEST/phonemizer"
fi
du -sh "$DEST"
