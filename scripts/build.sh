#!/usr/bin/env bash
# Build Aethera.app (Release), sign it (Developer ID if present, else the stable local identity), print where it is.
# Usage: scripts/build.sh [--test]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
xcodegen generate --quiet
[[ -f "$ROOT/Vendor/tinyasr/lib/libtinyasr.dylib" ]] || { echo "error: no Vendor/tinyasr — run scripts/build-tinyasr.sh first" >&2; exit 1; }
[[ -f "$ROOT/Vendor/tinylid/lib/libtinylid.dylib" ]] || { echo "error: no Vendor/tinylid — run scripts/build-tinylid.sh first" >&2; exit 1; }
DD="$ROOT/build/DD"
if [[ "${1:-}" == "--test" ]]; then
  xcodebuild -project Aethera.xcodeproj -scheme Aethera -configuration Debug -derivedDataPath "$DD" \
    -destination 'platform=macOS' test 2>&1 | grep -E "error:|warning: .*Aethera/|Test (Suite|case)|✔|✘|passed|failed|TEST (SUCCEEDED|FAILED)" | tail -60
  exit "${PIPESTATUS[0]}"
fi
# AETHERA_NO_PIPER=1 (scripts/release.sh): no Piper voices (personal voice packs) — see the swap before signing.
# tinyasr (GPL-3.0) is in every build since 2026-12-04: Aethera Mac is GPL-3.0 (LICENSE). Its models go inside the app
# (below): nothing else hears speech since Parakeet was removed, so no build leaves without them.
ASR_MODELS="$HOME/Library/Application Support/Aethera/Models/tinyasr"
for f in en-ru-uk.tzf uz.tzf silero_vad.onnx LICENSE; do
  [[ -f "$ASR_MODELS/$f" ]] || { echo "error: no $ASR_MODELS/$f — run scripts/build-tinyasr.sh first" >&2; exit 1; }
done
EXTRA=()
[[ -n "${AETHERA_NO_PIPER:-}" ]] && EXTRA=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) AETHERA_NO_PIPER')
xcodebuild -project Aethera.xcodeproj -scheme Aethera -configuration Release -derivedDataPath "$DD" build \
  ${EXTRA[@]+"${EXTRA[@]}"} 2>&1 | grep -E "error:|warning: .*Aethera/|BUILD (SUCCEEDED|FAILED)" | tail -40
APP="$DD/Build/Products/Release/Aethera.app"
# The app's Telegram keys (one pair for every user, registered by the developer at my.telegram.org) come from the
# gitignored `credentials` file into the built Info.plist — never into the repo, never printed.
CRED="$ROOT/credentials"
if [[ -f "$CRED" ]]; then
  TG_ID=$(grep -E '^TELEGRAM_API_ID=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  TG_HASH=$(grep -E '^TELEGRAM_API_HASH=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${TG_ID:-}" && -n "${TG_HASH:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraTelegramAPIID" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Delete :AetheraTelegramAPIHash" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraTelegramAPIID string $TG_ID" "$PL"
    /usr/libexec/PlistBuddy -c "Add :AetheraTelegramAPIHash string $TG_HASH" "$PL"
    echo "telegram app keys: built in"
  fi
  # Aethera CRM (crm.aethera.uz): the Mac service token and the AETHERA group id, for "Send group history to the CRM".
  CRM_URL=$(grep -E '^CRM_URL=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  CRM_TOKEN=$(grep -E '^CRM_MAC_TOKEN=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  CRM_GROUP=$(grep -E '^CRM_GROUP_ID=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  # The token opens the owner's own CRM: never in a copy for others (release.sh sets AETHERA_NO_DEV_KEYS).
  if [[ -n "${CRM_URL:-}" && -n "${CRM_TOKEN:-}" && -n "${CRM_GROUP:-}" && -z "${AETHERA_NO_DEV_KEYS:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    for k in AetheraCRMURL AetheraCRMToken AetheraCRMGroupID; do /usr/libexec/PlistBuddy -c "Delete :$k" "$PL" >/dev/null 2>&1 || true; done
    /usr/libexec/PlistBuddy -c "Add :AetheraCRMURL string $CRM_URL" "$PL"
    /usr/libexec/PlistBuddy -c "Add :AetheraCRMToken string $CRM_TOKEN" "$PL"
    /usr/libexec/PlistBuddy -c "Add :AetheraCRMGroupID string $CRM_GROUP" "$PL"
    echo "aethera crm: built in"
  fi
  # Google sign-in for Gmail: the developer's OAuth client (Desktop type) — users only pick their account.
  G_ID=$(grep -E '^GOOGLE_CLIENT_ID=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  G_SECRET=$(grep -E '^GOOGLE_CLIENT_SECRET=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${G_ID:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraGoogleClientID" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Delete :AetheraGoogleClientSecret" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraGoogleClientID string $G_ID" "$PL"
    /usr/libexec/PlistBuddy -c "Add :AetheraGoogleClientSecret string ${G_SECRET:-}" "$PL"
    echo "google sign-in client: built in"
  fi
  # Update feed for copies on other Macs (Aethera/App/Updater.swift): the newest GitHub release's update.json of the
  # public releases repo (scripts/release.sh publishes it). Absent = updates stay off.
  RELEASE_REPO=$(grep -E '^AETHERA_RELEASE_REPO=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ "${RELEASE_REPO:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    FEED="https://github.com/$RELEASE_REPO/releases/latest/download/update.json"
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraUpdateFeed" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraUpdateFeed string $FEED" "$PL"
    echo "update feed: built in"
  fi
  # Research mode's web search: Brave Search API (developer key). Without it research uses DuckDuckGo's HTML page.
  BRAVE=$(grep -E '^BRAVE_SEARCH_KEY=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${BRAVE:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraBraveSearchKey" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraBraveSearchKey string $BRAVE" "$PL"
    echo "brave search key: built in"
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
  # Research search: Tavily API (free 1,000 credits/month, no card — the owner registers at app.tavily.com himself).
  TAVILY=$(grep -E '^TAVILY_API_KEY=' "$CRED" | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
  if [[ -n "${TAVILY:-}" ]]; then
    PL="$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Delete :AetheraTavilyKey" "$PL" >/dev/null 2>&1 || true
    /usr/libexec/PlistBuddy -c "Add :AetheraTavilyKey string $TAVILY" "$PL"
    echo "tavily key: built in"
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
if [[ -n "${AETHERA_NO_PIPER:-}" ]]; then
  NOTTS="$ROOT/Vendor/sherpa-onnx/lib-notts/libsherpa-onnx-c-api.dylib"
  [[ -f "$NOTTS" ]] || { echo "error: no $NOTTS — run scripts/build-sherpa.sh --no-tts first" >&2; exit 1; }
  cp "$NOTTS" "$APP/Contents/Frameworks/libsherpa-onnx-c-api.dylib"
  # espeak-ng's own symbols and its data path (not "eSpeaker" in FluidAudio/sherpa speaker names). grep -c reads
  # everything: grep -q would quit early and, under pipefail, turn the check off.
  HITS=$( { for f in "$APP/Contents/MacOS/Aethera" "$APP"/Contents/Frameworks/*.dylib; do nm -a "$f" 2>/dev/null; strings "$f"; done; } \
    | grep -cE '_espeak_|espeak_ng|espeak-ng' || true)
  if [[ "$HITS" -gt 0 ]]; then
    echo "error: espeak-ng is still in this no-Piper build ($HITS hits)" >&2; exit 1
  fi
  echo "no Piper: espeak-ng left out"
fi
for item in "$APP"/Contents/Frameworks/*; do
  codesign "${SIGN_FLAGS[@]}" -s "$SIGN" "$item"
done
# What's new, for Aethera to know about itself: the latest feat/fix commit subjects, newest first (SelfKnowledge).
git -C "$ROOT" log --since="14 days ago" --pretty=format:%s 2>/dev/null \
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
# Speech recognition: tinyasr's models (GPL-3.0, with their LICENSE) inside the app, so every Mac hears — not only one
# that ran scripts/build-tinyasr.sh (ModelPaths.tinyasr prefers this folder). Data only; sealed by the signature below.
# tinylid's model stays out: tinylid publishes no licence.
ASR_OUT="$APP/Contents/Resources/tinyasr"
rm -rf "$ASR_OUT"
mkdir -p "$ASR_OUT"
cp "$ASR_MODELS/en-ru-uk.tzf" "$ASR_MODELS/uz.tzf" "$ASR_MODELS/silero_vad.onnx" "$ASR_MODELS/LICENSE" "$ASR_OUT/"
echo "tinyasr models: bundled ($(du -sh "$ASR_OUT" | cut -f1))"
# The media adapter framework lives in Resources (perl loads it, Aethera never links it) — signed like the rest.
if [[ -d "$APP/Contents/Resources/mediaremote/MediaRemoteAdapter.framework" ]]; then
  codesign "${SIGN_FLAGS[@]}" -s "$SIGN" "$APP/Contents/Resources/mediaremote/MediaRemoteAdapter.framework"
fi
codesign "${SIGN_FLAGS[@]}" --entitlements "$ENTITLEMENTS" -s "$SIGN" "$APP"
codesign --verify --deep "$APP" && echo "signed: $APP"
