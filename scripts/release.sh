#!/usr/bin/env bash
# A signed, notarized Aethera.dmg for Macs other than this one (no Gatekeeper warning, no Keychain re-asks).
# Once per Mac, by the owner (Account Holder of team MW3X22MVGV):
#   1. Xcode → Settings → Accounts → sign in → Manage Certificates → + → "Developer ID Application".
#   2. An app-specific password at appleid.apple.com, then in Terminal (it asks for the password itself):
#        xcrun notarytool store-credentials aethera-notary --apple-id <apple id> --team-id MW3X22MVGV
# Usage: scripts/release.sh            → build/release/Aethera-<version>.dmg
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PROFILE="${AETHERA_NOTARY_PROFILE:-aethera-notary}"
OUT="$ROOT/build/release"
APP="$ROOT/build/DD/Build/Products/Release/Aethera.app"

# Preflight: both owner steps done — fail before a 5-minute build, not after.
SIGN=$(security find-identity -v -p codesigning | grep -m1 '"Developer ID Application' | awk '{print $2}' || true)
if [[ -z "$SIGN" ]]; then
  echo "error: no \"Developer ID Application\" certificate in the Keychain — see step 1 at the top of this script." >&2
  exit 1
fi
if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "error: notary credentials \"$PROFILE\" missing or rejected — see step 2 at the top of this script." >&2
  exit 1
fi

AETHERA_NO_PIPER=1 AETHERA_NO_DEV_KEYS=1 AETHERA_SIGN_IDENTITY="$SIGN" "$ROOT/scripts/build.sh"

# Paid / per-account developer keys (AI keys: users bring their own) must not travel inside a copy given to others (anyone can read Info.plist): a proxy comes first.
# Telegram's app keys and Google's installed-app client are meant to ship with the app (that's how those clients work).
for key in AetheraBraveSearchKey AetheraTavilyKey AetheraGroqKey AetheraAnthropicKey AetheraCRMToken; do
  if /usr/libexec/PlistBuddy -c "Print :$key" "$APP/Contents/Info.plist" >/dev/null 2>&1; then
    echo "error: $key is built into Info.plist — remove it from credentials (or add a proxy) before releasing." >&2
    exit 1
  fi
done
# No Piper: build.sh (AETHERA_NO_PIPER) ships sherpa-onnx without text-to-speech, so without espeak-ng, and fails if
# any espeak symbol is left. Russian replies use Apple voices in these builds; English is tiny-voca.
# tinyasr (GPL-3.0) and tinylid are in: Aethera Mac is GPL-3.0 since 2026-12-04 (LICENSE). tinyasr's models ship inside
# the app (build.sh fails without them: since Parakeet was removed on 2026-12-04 nothing else hears speech).
# tinylid's model is not bundled — without Models/tinylid the words alone pick the language. tinylid publishes no
# licence (THIRD_PARTY_NOTICES.md): its library is in this build, so releasing before the author's permission is the
# owner's call.
for f in en-ru-uk.tzf uz.tzf silero_vad.onnx LICENSE; do
  [[ -f "$APP/Contents/Resources/tinyasr/$f" ]] || { echo "error: tinyasr/$f is not inside the app" >&2; exit 1; }
done

notarize() {  # $1 = file; waits, prints Apple's log and fails unless Accepted
  local result status id
  result=$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json)
  status=$(plutil -extract status raw - <<<"$result" 2>/dev/null || echo "unknown")
  id=$(plutil -extract id raw - <<<"$result" 2>/dev/null || echo "")
  echo "notarization of $(basename "$1"): $status"
  if [[ "$status" != "Accepted" ]]; then
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2
    exit 1
  fi
}

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
mkdir -p "$OUT"
DMG="$OUT/Aethera-$VERSION-$BUILD.dmg"

# 1. The app itself: notarized and stapled, so it opens offline too.
ditto -c -k --keepParent "$APP" "$OUT/Aethera.zip"
notarize "$OUT/Aethera.zip"
xcrun stapler staple "$APP"
rm -f "$OUT/Aethera.zip"

# 2. The disk image: the app + a link to Applications, signed, notarized, stapled.
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Aethera.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Aethera" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp -s "$SIGN" "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

# 3. Gatekeeper's own verdict, as on another Mac.
spctl -a -vv "$APP"
spctl -a -t open --context context:primary-signature -vv "$DMG"
echo "release: $DMG"

# 4. Publish on GitHub Releases of the public releases repo (credentials: AETHERA_RELEASE_REPO=owner/name). The app
#    reads releases/latest/download/update.json (Aethera/App/Updater.swift); the .dmg is the release's asset.
REPO=$(grep -E '^AETHERA_RELEASE_REPO=' "$ROOT/credentials" 2>/dev/null | head -1 | cut -d= -f2- | tr -d '[:space:]' || true)
if [[ -n "${REPO:-}" ]]; then
  TAG="v$VERSION-$BUILD"
  SUM=$(shasum -a 256 "$DMG" | awk '{print $1}')
  NOTES_FILE="$OUT/notes-$TAG.txt"
  sed 's/^/- /' "$APP/Contents/Resources/whatsnew.txt" > "$NOTES_FILE" 2>/dev/null || echo "- Aethera $VERSION" > "$NOTES_FILE"
  python3 -I -c 'import json,sys; v,b,u,s,n=sys.argv[1:6]; print(json.dumps({"version":v,"build":b,"url":u,"sha256":s,"notes":n}))' \
    "$VERSION" "$BUILD" "https://github.com/$REPO/releases/download/$TAG/$(basename "$DMG")" "$SUM" \
    "$(head -1 "$APP/Contents/Resources/whatsnew.txt" 2>/dev/null)" > "$OUT/update.json"
  gh release create "$TAG" "$DMG" "$OUT/update.json" --repo "$REPO" --title "Aethera $VERSION ($BUILD)" \
    --notes-file "$NOTES_FILE"
  echo "published: https://github.com/$REPO/releases/tag/$TAG"
else
  echo "note: no AETHERA_RELEASE_REPO in credentials — not published (updates stay off)."
fi
