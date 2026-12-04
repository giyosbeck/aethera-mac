#!/usr/bin/env bash
# Disk budget for the jarvis project: free space, model folder size, and what could be freed.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MIN_FREE_GB=15
free_gb=$(df -g "$HOME" | awk 'NR==2{print $4}')
echo "Free on disk : ${free_gb} GB (floor ${MIN_FREE_GB} GB)"
echo "models/      : $(du -sh "$ROOT/models" 2>/dev/null | cut -f1)"
du -sh "$ROOT"/models/* 2>/dev/null | sort -h | sed 's/^/  /' || true
echo "Reclaimable elsewhere (not touched by this script):"
du -sh "$HOME/Library/Developer/Xcode/DerivedData" "$HOME/Library/Developer/CoreSimulator" \
       "$HOME/.cache/huggingface" 2>/dev/null | sed 's/^/  /' || true
if [ "$free_gb" -lt "$MIN_FREE_GB" ]; then
  echo "WARNING: free space below ${MIN_FREE_GB} GB — ask the owner what to delete before downloading more." >&2
  exit 1
fi
