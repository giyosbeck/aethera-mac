#!/usr/bin/env bash
# Puts the on-device models Aethera needs into ~/Library/Application Support/Aethera/Models (one copy on disk).
#   VAD        : Silero VAD (MIT)                            ~2 MB
#   end of turn: Smart Turn v3.2 CPU (pipecat-ai, BSD-2)    ~9 MB
#   recall     : Qwen3-Embedding-0.6B Q8_0 GGUF (Apache-2.0) ~639 MB — memory by meaning (M3)
# Speech-to-text (tinyasr) and language identification (tinylid) come from scripts/build-tinyasr.sh and
# scripts/build-tinylid.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$HOME/Library/Application Support/Aethera/Models"; mkdir -p "$DEST"
"$ROOT/scripts/disk-report.sh" >/dev/null
VAD="$DEST/silero_vad.onnx"
if [ ! -f "$VAD" ]; then
  curl -fsSL https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx -o "$VAD.part"
  echo "9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6  $VAD.part" | shasum -a 256 -c - >/dev/null \
    && mv "$VAD.part" "$VAD" || { rm -f "$VAD.part"; echo "silero_vad checksum mismatch"; exit 1; }
fi
TURN="$DEST/smart-turn-v3.2-cpu.onnx"
if [ ! -f "$TURN" ]; then
  curl -fsSL https://huggingface.co/pipecat-ai/smart-turn-v3/resolve/main/smart-turn-v3.2-cpu.onnx -o "$TURN.part"
  echo "2bb026316b14a660486a75b1733cd3fbab8c2fd0314dc9af7be49f8cca967e4f  $TURN.part" | shasum -a 256 -c - >/dev/null \
    && mv "$TURN.part" "$TURN" || { rm -f "$TURN.part"; echo "smart-turn checksum mismatch"; exit 1; }
fi
EMB="$DEST/qwen3-embedding-0.6b-q8_0.gguf"
if [ ! -f "$EMB" ]; then
  curl -fL https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/resolve/main/Qwen3-Embedding-0.6B-Q8_0.gguf -o "$EMB.part"
  echo "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439  $EMB.part" | shasum -a 256 -c - >/dev/null \
    && mv "$EMB.part" "$EMB" || { rm -f "$EMB.part"; echo "embedding model checksum mismatch"; exit 1; }
fi
ls -la "$DEST"; du -sh "$DEST"
