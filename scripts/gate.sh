#!/bin/bash
# The checks before a change ships. Usage: scripts/gate.sh [build|test|l10n|free|router|requests|all]
#   free (default): Release build, full tests, l10n (catalog == code) - no AI, no cost.
#   router: the two router benches (~$0.35 of the developer's key). requests: the development two thirds of the 553
#   requests a person may make, judged (~$1); fails under 95 % right or on any false promise, false claim or wrong change.
#   all: everything. After a change to the router, its prompts or the turn pipeline, run all. Logs: build/gate/.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/gate"
mkdir -p "$OUT"
cd "$ROOT"
what="${1:-free}"
fail=0
case $what in build|test|l10n|free|router|requests|all) ;; *) echo "unknown step: $what"; exit 2;; esac

prune_stringsdata() {
  # xcodebuild never deletes the .stringsdata of a removed source file — without this the l10n check sees ghosts.
  find build/DD/Build/Intermediates.noindex/Aethera.build -name '*.stringsdata' | while read -r f; do
    base=$(basename "$f" .stringsdata)
    [[ "$base" == ExtractedAppShortcutsMetadata* ]] && continue
    if ! find Aethera AetheraTests -name "$base.swift" | grep -q .; then unlink "$f"; echo "pruned $base"; fi
  done
}

if [[ $what == build || $what == free || $what == all ]]; then
  if scripts/build.sh > "$OUT/build.log" 2>&1; then echo "BUILD ok"; else echo "BUILD FAILED"; grep -E 'error:' "$OUT/build.log" | sort -u | head -40; exit 1; fi
fi
if [[ $what == test || $what == free || $what == all ]]; then
  scripts/build.sh --test > "$OUT/test.log" 2>&1; rc=$?
  R=$(ls -td build/DD/Logs/Test/*.xcresult | head -1)
  xcrun xcresulttool get test-results summary --path "$R" 2>/dev/null | python3 -c "import json,sys;d=json.load(sys.stdin);print('TESTS',d.get('result'),'total',d.get('totalTestCount'),'passed',d.get('passedTests'),'failed',d.get('failedTests'),'skipped',d.get('skippedTests'))" || echo "TESTS no summary"
  if [[ $rc != 0 ]]; then fail=1; grep -E 'error:|✘' "$OUT/test.log" | sort -u | head -40; fi
fi
if [[ $what == l10n || $what == free || $what == all ]]; then
  prune_stringsdata > "$OUT/prune.log"
  python3 bench/l10n_check.py --derived-data build/DD > "$OUT/l10n.log" 2>&1 || fail=1
  tail -1 "$OUT/l10n.log" | sed 's/^/L10N /'; grep FAIL "$OUT/l10n.log" | head -40
fi
if [[ $what == router || $what == all ]]; then
  APP=build/DD/Build/Products/Release/Aethera.app/Contents/MacOS/Aethera
  "$APP" --selftest-router bench/router_tests.json > "$OUT/router.jsonl" 2>/dev/null
  "$APP" --selftest-router bench/router_tests_uz.json --uzbek > "$OUT/router-uz.jsonl" 2>/dev/null
  for f in router router-uz; do
    bench=bench/router_tests.json; [[ $f == router-uz ]] && bench=bench/router_tests_uz.json
    python3 - "$OUT/$f.jsonl" "$f" "$bench" <<'PY' || fail=1
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.startswith('{"') or l.startswith('{')]
rows=[r for r in rows if 'utt' in r]
want=len(json.load(open(sys.argv[3])))
if len(rows)!=want: print(f"ROUTER {sys.argv[2]}: only {len(rows)}/{want} cases answered — AI unreachable?"); sys.exit(1)
ok=sum(r['ok'] for r in rows); bad=[r for r in rows if not r['ok']]
ms=sorted(r['ms'] for r in rows)
p=lambda q: ms[min(len(ms)-1,int(q*len(ms)))] if ms else 0
print(f"ROUTER {sys.argv[2]}: {ok}/{len(rows)} ok, rules {sum(r.get('rules',False) for r in rows)}, p50 {p(.5)} ms, p90 {p(.9)} ms")
for r in bad: print('  BAD', json.dumps(r, ensure_ascii=False))
sys.exit(0 if rows and not bad else 1)
PY
  done
fi
if [[ $what == requests || $what == all ]]; then
  R="$OUT/requests-$(date +%Y%m%d-%H%M%S).jsonl"
  caffeinate -i python3 bench/voice_requests.py run --app build/DD/Build/Products/Release/Aethera.app --set dev --shards 4 \
    --out "$R" < /dev/null 2>&1 | tail -1
  python3 bench/voice_requests.py score "$R" --set dev --judge > "${R%.jsonl}.txt" 2>&1 < /dev/null || fail=1
  grep -E '^(ALL|lang|TARGETS)' "${R%.jsonl}.txt" | sed 's/^/REQUESTS /'
fi
[[ $fail == 0 ]] && echo "GATE PASS" || echo "GATE FAIL"
exit $fail
