#!/usr/bin/env bash
# Puts the models Aethera needs into ~/Library/Application Support/Aethera/Models (one copy on disk).
#   router LLM : Qwen3.5-2B Q4_K_M GGUF (Apache-2.0)        ~1.2 GB
#   wake word  : sherpa-onnx KWS zipformer gigaspeech 3.3M   ~19 MB
#   VAD        : Silero VAD (MIT)                            ~2 MB
#   end of turn: Smart Turn v3.2 CPU (pipecat-ai, BSD-2)    ~9 MB
#   recall     : Qwen3-Embedding-0.6B Q8_0 GGUF (Apache-2.0) ~639 MB — memory by meaning (M3)
# Speech-to-text (tinyasr) and language identification (tinylid) come from scripts/build-tinyasr.sh and
# scripts/build-tinylid.sh; FluidAudio fetches only the diarization models, into ~/Library/Application Support/FluidAudio.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$HOME/Library/Application Support/Aethera/Models"; mkdir -p "$DEST"
"$ROOT/scripts/disk-report.sh" >/dev/null
LLM="$DEST/qwen3.5-2b-q4_k_m.gguf"
if [ ! -f "$LLM" ]; then
  if [ -f "$ROOT/models/gguf/Qwen3.5-2B-Q4_K_M.gguf" ]; then mv "$ROOT/models/gguf/Qwen3.5-2B-Q4_K_M.gguf" "$LLM"
  else curl -fL "https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/resolve/main/Qwen3.5-2B-Q4_K_M.gguf" -o "$LLM"; fi
fi
KWS="$DEST/kws"
if [ ! -d "$KWS" ]; then
  SRC="$ROOT/models/kws/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01"
  if [ ! -d "$SRC" ]; then
    mkdir -p "$ROOT/models/kws"
    curl -fsSL https://github.com/k2-fsa/sherpa-onnx/releases/download/kws-models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01.tar.bz2 | tar xj -C "$ROOT/models/kws"
  fi
  mkdir -p "$KWS"
  P=epoch-12-avg-2-chunk-16-left-64; cp "$SRC/encoder-$P.int8.onnx" "$KWS/encoder.onnx"; cp "$SRC/decoder-$P.onnx" "$KWS/decoder.onnx"
  cp "$SRC/joiner-$P.int8.onnx" "$KWS/joiner.onnx"; cp "$SRC/tokens.txt" "$KWS/tokens.txt"
fi
VAD="$DEST/silero_vad.onnx"
[ -f "$VAD" ] || curl -fsSL https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx -o "$VAD"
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
ls -la "$DEST" "$KWS"; du -sh "$DEST"
