#!/bin/bash
# Lists every UI string key the Swift compiler extracted (SWIFT_EMIT_LOC_STRINGS) and syncs them into a catalog.
# Usage: bench/l10n_sync.sh <derivedDataPath> <catalog.xcstrings>
# The catalog is updated in place: new keys are added, keys no longer in the code are marked stale.
set -euo pipefail
dd="$1"; catalog="$2"
files=()
while IFS= read -r f; do files+=("$f"); done < <(
  find "$dd/Build/Intermediates.noindex/Aethera.build" -name '*.stringsdata' ! -name 'ExtractedAppShortcutsMetadata*')
[ ${#files[@]} -gt 0 ] || { echo "no .stringsdata under $dd — build with SWIFT_EMIT_LOC_STRINGS=YES first" >&2; exit 1; }
xcrun xcstringstool sync "$catalog" --stringsdata "${files[@]}"
echo "synced ${#files[@]} stringsdata files into $catalog"
