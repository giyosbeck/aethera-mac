#!/usr/bin/env bash
# Personal voice pack (NOT shipped, NOT committed): ~/Library/Application Support/Aethera/Voices
#   dmitri-ru : Piper ru_RU-dmitri-medium (CC0 data) — Russian male voice.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V="$HOME/Library/Application Support/Aethera/Voices"; mkdir -p "$V"
"$ROOT/scripts/disk-report.sh" >/dev/null
DMITRI="$ROOT/models/tts/vits-piper-ru_RU-dmitri-medium"
if [ ! -d "$DMITRI" ]; then
  mkdir -p "$ROOT/models/tts"
  curl -fsSL https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-ru_RU-dmitri-medium.tar.bz2 | tar xj -C "$ROOT/models/tts"
fi
if [ ! -d "$V/dmitri-ru" ]; then
  mkdir -p "$V/dmitri-ru"
  cp "$DMITRI/ru_RU-dmitri-medium.onnx" "$V/dmitri-ru/model.onnx"; cp "$DMITRI/tokens.txt" "$V/dmitri-ru/tokens.txt"
  cp "$DMITRI/ru_RU-dmitri-medium.onnx.json" "$V/dmitri-ru/model.onnx.json"
fi
[ -d "$V/espeak-ng-data" ] || cp -R "$DMITRI/espeak-ng-data" "$V/espeak-ng-data"
# Raw Piper ONNX files lack the metadata sherpa-onnx requires (it aborts the whole process without it).
# Add it once (same fields as sherpa-onnx's scripts/piper add_meta_data) and mark the voice as verified.
for d in "$V"/*-en "$V"/*-ru; do
  [ -f "$d/model.onnx" ] || continue
  [ -f "$d/metadata.ok" ] && continue
  "$ROOT/bench/.venv/bin/python" - "$d" <<'PY'
import json, sys, pathlib, onnx
d = pathlib.Path(sys.argv[1]); m = onnx.load(str(d / "model.onnx"))
have = {p.key for p in m.metadata_props}
if "sample_rate" not in have:
    cfg = json.loads((d / "model.onnx.json").read_text())
    meta = {"model_type": "vits", "comment": "piper", "language": cfg["language"]["code"],
            "voice": cfg["espeak"]["voice"], "has_espeak": "1", "n_speakers": str(cfg.get("num_speakers", 1)),
            "sample_rate": str(cfg["audio"]["sample_rate"])}
    for k, v in meta.items():
        p = m.metadata_props.add(); p.key = k; p.value = v
    onnx.save(m, str(d / "model.onnx"))
(d / "metadata.ok").write_text("ok\n")
print("verified", d.name)
PY
done
du -sh "$V"/*
