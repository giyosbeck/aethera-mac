#!/usr/bin/env bash
# Build Aethera.app (Release), sign it (Developer ID if present, else the stable local identity), print where it is.
# Usage: scripts/build.sh [--test]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
xcodegen generate --quiet
[[ -f "$ROOT/Vendor/tinyasr/lib/libtinyasr.dylib" ]] || { echo "error: no Vendor/tinyasr — run scripts/build-tinyasr.sh first" >&2; exit 1; }
# tinyasr 25cfa0b or newer (paragraph breaks, tinyasr_set_para): an older Vendor/tinyasr would fail at link time.
nm -gU "$ROOT/Vendor/tinyasr/lib/libtinyasr.dylib" | grep -q '_tinyasr_set_para$' \
  || { echo "error: Vendor/tinyasr is older than scripts/build-tinyasr.sh's commit — run scripts/build-tinyasr.sh" >&2; exit 1; }
[[ -f "$ROOT/Vendor/tinylid/lib/libtinylid.dylib" ]] || { echo "error: no Vendor/tinylid — run scripts/build-tinylid.sh first" >&2; exit 1; }
DD="$ROOT/build/DD"
# The owner's settings (one hash per key, never a value) and databases' modification times: the tests run inside the
# app, and a run must leave them exactly as they were (Aethera/Core/TestHost.swift).
owner_state() {
  defaults export uz.aethera.mac - 2>/dev/null | python3 -c '
import hashlib, plistlib, sys
raw = sys.stdin.buffer.read()
for k, v in sorted(plistlib.loads(raw).items() if raw else []):
    print("setting", k, hashlib.sha256(plistlib.dumps(v)).hexdigest()[:12])'
  local data="$HOME/Library/Application Support/Aethera" f
  for f in aethera.sqlite aethera.sqlite-wal memory.sqlite memory.sqlite-wal; do
    [[ -e "$data/$f" ]] && echo "file $f $(stat -f %m "$data/$f")"
  done
  return 0
}
if [[ "${1:-}" == "--test" ]]; then
  before=$(owner_state)
  set +e
  xcodebuild -project Aethera.xcodeproj -scheme Aethera -configuration Debug -derivedDataPath "$DD" \
    -destination 'platform=macOS' test 2>&1 | grep -E "error:|warning: .*Aethera/|Test (Suite|case)|✔|✘|passed|failed|TEST (SUCCEEDED|FAILED)" | tail -60
  rc=${PIPESTATUS[0]}
  set -e
  after=$(owner_state)
  if [[ "$before" != "$after" ]]; then
    # The installed Aethera, if it runs, writes them too (a dictation during the run did, 2026-12-15): then the
    # change can't be pinned on the tests — say so loudly with its own latest log rows (time, kind, app; no text).
    if pgrep -qf '/Applications/Aethera.app/Contents/MacOS/Aethera'; then
      echo "warning: the owner's settings or databases changed during the test run while the installed Aethera ran:" >&2
      diff <(echo "$before") <(echo "$after") | sed 's/^/warning:   /' >&2 || true
      sqlite3 -readonly "file:$HOME/Library/Application Support/Aethera/aethera.sqlite?mode=ro" \
        "select datetime(ts,'unixepoch','localtime'), kind, app from events order by ts desc limit 3" 2>/dev/null \
        | sed 's/^/warning:   its latest log row: /' >&2
    else
      echo "error: the test run changed the owner's settings or databases (names and times only):" >&2
      diff <(echo "$before") <(echo "$after") >&2 || true
      rc=1
    fi
  fi
  exit "$rc"
fi
# tinyasr (GPL-3.0) is in every build since 2026-12-04: Aethera Mac is GPL-3.0 (LICENSE). Its models go inside the app
# (below): nothing else hears speech since Parakeet was removed, so no build leaves without them.
ASR_MODELS="$HOME/Library/Application Support/Aethera/Models/tinyasr"
for f in en-ru-uk.tzf uz.tzf silero_vad.onnx tinypar.tpar LICENSE; do
  [[ -f "$ASR_MODELS/$f" ]] || { echo "error: no $ASR_MODELS/$f — run scripts/build-tinyasr.sh first" >&2; exit 1; }
done
# Talk's voice activity detector, the end-of-turn model and spoken-language ID go inside the app too (2026-12-14):
# without the VAD the Talk button could not start on any other Mac.
MODELS="$HOME/Library/Application Support/Aethera/Models"
for f in silero_vad.onnx smart-turn-v3.2-cpu.onnx tinylid/tinylid.bin; do
  [[ -f "$MODELS/$f" ]] || { echo "error: no $MODELS/$f — run scripts/install-models.sh and scripts/build-tinylid.sh first" >&2; exit 1; }
done
# Pinned bytes, checked against upstream on 2026-12-14 (sherpa-onnx asr-models release digest, the Hugging Face file
# install-models.sh pins, tinylid.bin.gz at 5fea3f0, tinyasr's models at 25cfa0b as scripts/build-tinyasr.sh pins
# them): a file changed in Application Support is never signed into a build.
while read -r sum f; do
  echo "$sum  $MODELS/$f" | shasum -a 256 -c - >/dev/null 2>&1 \
    || { echo "error: $MODELS/$f does not match its pinned checksum" >&2; exit 1; }
done <<'SUMS'
9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6 silero_vad.onnx
2bb026316b14a660486a75b1733cd3fbab8c2fd0314dc9af7be49f8cca967e4f smart-turn-v3.2-cpu.onnx
866dcbc28e0c02df2ef06bed564d0b94ccb7c680baa835fcc3f06ab01e7c123b tinylid/tinylid.bin
78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69 tinyasr/en-ru-uk.tzf
1d792a998e99f902e9fb5222efcbf9c0672bcd933f7b547f796dc5e29586058a tinyasr/uz.tzf
f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31 tinyasr/silero_vad.onnx
0a1d94dd4580a67ba3a38946ff66681e2640bf02e411604410a12b6103896ac9 tinyasr/tinypar.tpar
SUMS
xcodebuild -project Aethera.xcodeproj -scheme Aethera -configuration Release -derivedDataPath "$DD" build \
  2>&1 | grep -E "error:|warning: .*Aethera/|BUILD (SUCCEEDED|FAILED)" | tail -40
APP="$DD/Build/Products/Release/Aethera.app"
CRED="$ROOT/credentials"
if [[ -f "$CRED" ]]; then
  # Update feed for copies on other Macs (Aethera/App/Updater.swift): the newest GitHub release's update.json of the
  # public releases repo (scripts/release.sh publishes it). Release builds only (AETHERA_RELEASE, set by release.sh):
  # a personal build has no feed, so it is never replaced by a release. Absent = updates stay off.
  RELEASE_REPO=$(grep -E '^AETHERA_RELEASE_REPO=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${AETHERA_RELEASE:-}" && "${RELEASE_REPO:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    FEED="https://github.com/$RELEASE_REPO/releases/latest/download/update.json"
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraUpdateFeed" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraUpdateFeed string $FEED" "$PL"
    echo "update feed: built in"
  fi
  # Groq: the developer's own key for this personal build (Settings → AI can switch to it; users paste their own).
  GROQ=$(grep -E '^GROQ_API_KEY=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${GROQ:-}" && -z "${AETHERA_NO_DEV_KEYS:-}" ]]; then  # release.sh sets AETHERA_NO_DEV_KEYS
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraGroqKey" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraGroqKey string $GROQ" "$PL"
    echo "groq key: built in"
  fi
  # The AI (Settings → AI): the developer's own Anthropic key for this personal build, so it works before anyone pastes
  # a key. Users bring their own; release.sh refuses a build that carries one.
  ANTHROPIC=$(grep -E '^ANTHROPIC_API_KEY=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${ANTHROPIC:-}" && -z "${AETHERA_NO_DEV_KEYS:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraAnthropicKey" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraAnthropicKey string $ANTHROPIC" "$PL"
    echo "anthropic key: built in"
  fi
fi
# Signing identity: a "Developer ID Application" certificate when this Mac has one (team MW3X22MVGV — needed for
# notarization, scripts/release.sh), else the stable self-signed local identity. AETHERA_SIGN_IDENTITY overrides.
SIGN="${AETHERA_SIGN_IDENTITY:-}"
if [[ -z "$SIGN" ]]; then
  SIGN=$(security find-identity -v -p codesigning | grep -m1 '"Developer ID Application' | awk '{print $2}' || true)
fi
ENTITLEMENTS="Aethera/Aethera.entitlements"
SIGN_FLAGS=(--force --options runtime)
if [[ -n "$SIGN" ]]; then
  # Every embedded library carries the same Team ID now, so library validation can stay on (the self-signed build
  # needs it off — dyld refused "different Team IDs"). Notarization also wants a secure timestamp.
  ENTITLEMENTS="$DD/Aethera.release.entitlements"
  cp Aethera/Aethera.entitlements "$ENTITLEMENTS"
  /usr/libexec/PlistBuddy -c "Delete :com.apple.security.cs.disable-library-validation" "$ENTITLEMENTS" >/dev/null 2>&1 || true
  SIGN_FLAGS+=(--timestamp)
  echo "signing: Developer ID ($SIGN)"
else
  SIGN="Aethera Local Signing"
  echo "signing: local self-signed identity (no Developer ID Application certificate in the Keychain)"
fi
# Sign inside-out: embedded frameworks/dylibs first (they arrive with their vendors' signatures), then the app.
# sherpa-onnx without text-to-speech in every build since the Piper voices went (2026-12-15): Aethera only uses its
# voice activity detector, and its TTS carries espeak-ng (GPL-3.0). Same v1.13.8 C API, swapped in after linking.
NOTTS="$ROOT/Vendor/sherpa-onnx/lib-notts/libsherpa-onnx-c-api.dylib"
[[ -f "$NOTTS" ]] || { echo "error: no $NOTTS — run scripts/build-sherpa.sh --no-tts first" >&2; exit 1; }
cp "$NOTTS" "$APP/Contents/Frameworks/libsherpa-onnx-c-api.dylib"
# espeak-ng's own symbols and its data path (not "eSpeaker" in FluidAudio/sherpa speaker names). grep -c reads
# everything: grep -q would quit early and, under pipefail, turn the check off.
HITS=$( { for f in "$APP/Contents/MacOS/Aethera" "$APP"/Contents/Frameworks/*.dylib; do nm -a "$f" 2>/dev/null; strings "$f"; done; } \
  | grep -cE '_espeak_|espeak_ng|espeak-ng' || true)
if [[ "$HITS" -gt 0 ]]; then
  echo "error: espeak-ng is still in this build ($HITS hits)" >&2; exit 1
fi
echo "sherpa-onnx without TTS: espeak-ng left out"
for item in "$APP"/Contents/Frameworks/*; do
  codesign "${SIGN_FLAGS[@]}" -s "$SIGN" "$item"
done
# What's new, for Aethera to know about itself: the latest feat/fix commit subjects, newest first (SelfKnowledge).
# Commits whose feature was removed later are skipped by hash, so Aethera never calls a gone feature new
# (68968f3: the Telegram bridge, removed 2026-12-14; c765b45: "Russian or English stay a choice", undone by 63b1d48).
RETIRED='^(68968f300146fdfae2de715fca7b16b9b2275ff5|c765b451ad71affcc290fbd3c24ec3f08a762496) '
git -C "$ROOT" log --since="14 days ago" --pretty=format:'%H %s' 2>/dev/null | grep -v -E "$RETIRED" | cut -d' ' -f2- \
  | grep -E '^(feat|fix)' | sed -E 's/^(feat|fix)(\([^)]*\))?!?: //' | head -30 > "$APP/Contents/Resources/whatsnew.txt" || true
# Build number = commits on this branch, so every release is newer than the last (the updater compares it).
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git -C "$ROOT" rev-list --count HEAD)" "$APP/Contents/Info.plist"
# Licences of adapted code (Coucou, …), shown in Settings → About → Acknowledgements.
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
# English voice: tiny-voca (Apache-2.0) when scripts/install-tiny-voca.sh has put it in models/ — the model, the
# phonemizer data and their licences (data only; sealed by the app signature below). ~27 MB.
TV="$ROOT/models/tiny-voca"
if [[ -f "$TV/model.onnx" && -f "$TV/phonemizer/g2p.bin" ]]; then
  OUT="$APP/Contents/Resources/tiny-voca"
  rm -rf "$OUT"
  mkdir -p "$OUT/phonemizer/tables"
  cp "$TV/model.onnx" "$TV/config.json" "$TV/LICENSE" "$OUT/"
  for f in lexicon.tsv align.json g2p.json g2p.bin g2p.index.json homographs.json sources.json \
           LICENSE.cmudict LICENSE.homograph-data LICENSE.dizione; do
    cp "$TV/phonemizer/$f" "$OUT/phonemizer/"
  done
  cp "$TV"/phonemizer/tables/*.txt "$OUT/phonemizer/tables/"
  echo "tiny-voca: bundled ($(du -sh "$OUT" | cut -f1))"
else
  echo "tiny-voca: not installed (scripts/install-tiny-voca.sh) — English falls back to Apple voices"
fi
# Russian voice: tiny-voca-ru (Apache-2.0, trained on CC BY 4.0 data) when scripts/install-tiny-voca-ru.sh has put it
# in models/ — the model, its config, the frontend's stress dictionary and accent model (ruaccent, MIT), the licences.
TR="$ROOT/models/tiny-voca-ru"
if [[ -f "$TR/model.onnx" && -f "$TR/frontend/stress.txt.gz" && -f "$TR/frontend/accent.onnx" ]]; then
  OUT="$APP/Contents/Resources/tiny-voca-ru"
  rm -rf "$OUT"
  mkdir -p "$OUT/frontend"
  cp "$TR/model.onnx" "$TR/model.json" "$TR/LICENSE" "$TR/NOTICE" "$OUT/"
  cp "$TR/frontend/stress.txt.gz" "$TR/frontend/accent.onnx" "$TR/frontend/LICENSE-ruaccent" "$OUT/frontend/"
  echo "tiny-voca-ru: bundled ($(du -sh "$OUT" | cut -f1))"
else
  echo "tiny-voca-ru: not installed (scripts/install-tiny-voca-ru.sh) — Russian falls back to Apple voices"
fi
# Uzbek voice: Gapiring Edge (model CC BY 4.0, runtime MIT) when scripts/install-gapiring.sh has put it in models/ —
# the graphs, the tokenizer, the m1 voice and the LICENSE. ~120 MB.
GP="$ROOT/models/gapiring"
if [[ -f "$GP/flow_lm_main_int8.onnx" && -f "$GP/voices/m1.bin" ]]; then
  OUT="$APP/Contents/Resources/gapiring"
  rm -rf "$OUT"
  mkdir -p "$OUT/voices"
  cp "$GP"/bundle.json "$GP"/tokenizer.json "$GP"/*.onnx "$GP"/LICENSE "$OUT/"
  cp "$GP/voices/m1.bin" "$OUT/voices/"
  echo "gapiring: bundled ($(du -sh "$OUT" | cut -f1))"
else
  echo "gapiring: not installed (scripts/install-gapiring.sh) — Uzbek is not spoken"
fi
# Speech recognition: tinyasr's models (GPL-3.0, with their LICENSE) inside the app, so every Mac hears — not only one
# that ran scripts/build-tinyasr.sh (ModelPaths.tinyasr prefers this folder). Data only; sealed by the signature below.
ASR_OUT="$APP/Contents/Resources/tinyasr"
rm -rf "$ASR_OUT"
mkdir -p "$ASR_OUT"
cp "$ASR_MODELS/en-ru-uk.tzf" "$ASR_MODELS/uz.tzf" "$ASR_MODELS/silero_vad.onnx" "$ASR_MODELS/tinypar.tpar" \
  "$ASR_MODELS/LICENSE" "$ASR_OUT/"
echo "tinyasr models: bundled ($(du -sh "$ASR_OUT" | cut -f1))"
# Each in its own folder (ModelPaths.vad / .smartTurn / .tinylid prefer these): the Silero VAD as sherpa-onnx ships it
# (MIT) — not tinyasr's own silero_vad.onnx, a different export —, Smart Turn v3.2 (BSD-2-Clause) and tinylid's model
# (GPL-3.0, with its LICENSE). The MIT and BSD texts are in THIRD_PARTY_NOTICES.md.
VAD_OUT="$APP/Contents/Resources/vad"; TURN_OUT="$APP/Contents/Resources/smart-turn"; LID_OUT="$APP/Contents/Resources/tinylid"
rm -rf "$VAD_OUT" "$TURN_OUT" "$LID_OUT"
mkdir -p "$VAD_OUT" "$TURN_OUT" "$LID_OUT"
cp "$MODELS/silero_vad.onnx" "$VAD_OUT/"
cp "$MODELS/smart-turn-v3.2-cpu.onnx" "$TURN_OUT/"
cp "$MODELS/tinylid/tinylid.bin" "$LID_OUT/"
cp "$ROOT/LICENSE" "$LID_OUT/LICENSE"  # tinylid's LICENSE is the same GPL-3.0 text (checked 2026-12-14)
echo "VAD, Smart Turn, tinylid: bundled ($(du -shc "$VAD_OUT" "$TURN_OUT" "$LID_OUT" | tail -1 | cut -f1))"
# ffmpeg (FFmpeg 9.1 static, GPL-3.0, scripts/install-ffmpeg.sh) beside the app's binary: subtitles of any audio or
# video file macOS can't read itself (MKV, WebM, AVI, OGG/Opus…; FFmpegAudio finds it with forAuxiliaryExecutable).
# Pinned by sha256; signed on its own (hardened runtime, no entitlements) before the app seals it.
FF="$ROOT/Vendor/ffmpeg/ffmpeg"
[[ -x "$FF" ]] || { echo "error: no $FF — run scripts/install-ffmpeg.sh first" >&2; exit 1; }
[[ "$(shasum -a 256 "$FF" | awk '{print $1}')" == "$(cat "$ROOT/Vendor/ffmpeg/ffmpeg.sha256")" ]] \
  || { echo "error: $FF is not the pinned ffmpeg — run scripts/install-ffmpeg.sh" >&2; exit 1; }
cp "$FF" "$APP/Contents/MacOS/ffmpeg"
codesign "${SIGN_FLAGS[@]}" -s "$SIGN" "$APP/Contents/MacOS/ffmpeg"
echo "ffmpeg: bundled ($(du -sh "$APP/Contents/MacOS/ffmpeg" | cut -f1))"
# The media adapter framework lives in Resources (perl loads it, Aethera never links it) — signed like the rest.
if [[ -d "$APP/Contents/Resources/mediaremote/MediaRemoteAdapter.framework" ]]; then
  codesign "${SIGN_FLAGS[@]}" -s "$SIGN" "$APP/Contents/Resources/mediaremote/MediaRemoteAdapter.framework"
fi
codesign "${SIGN_FLAGS[@]}" --entitlements "$ENTITLEMENTS" -s "$SIGN" "$APP"
codesign --verify --deep "$APP" && echo "signed: $APP"
