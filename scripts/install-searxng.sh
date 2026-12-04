#!/usr/bin/env bash
# Local SearXNG for research mode (AGPL-3.0; its own process on 127.0.0.1, not linked into the app).
# HONEST MODE (owner rule "never bypass bot checks"): upstream SearXNG disguises every request as Chrome/Firefox
# (TLS fingerprint impersonation + random browser User-Agents). This script turns that off, sends an Aethera
# User-Agent, and removes the Google/Startpage engines (built to get around Google's JS check). Engines that refuse
# a plain client are simply skipped by SearXNG — nothing is retried around a block.
# Usage: scripts/install-searxng.sh   (re-run after changing COMMIT; ~150 MB)
set -euo pipefail
COMMIT=219b63b207c98b85471de5abab773e76432f1961  # searxng/searxng master, 2026-11-13 (rolling, no releases)
DIR="$HOME/Library/Application Support/Aethera/searxng"
PORT=18888
mkdir -p "$DIR"
cd "$DIR"
if [[ ! -d src/.git ]]; then git clone --quiet --filter=blob:none https://github.com/searxng/searxng src; fi
git -C src fetch --quiet origin
git -C src checkout --quiet --force "$COMMIT"

# --- honest mode patches (each must apply, or the install stops) ---
patch_line() {  # file, python-regex, replacement, expected minimum count
  python3 - "$@" <<'EOF'
import re, sys
path, pattern, repl, minimum = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
s = open(path).read()
s2, n = re.subn(pattern, repl, s, flags=re.M)
if n < minimum:
    sys.exit(f"honest-mode patch failed: {path}: {pattern!r} matched {n} < {minimum}")
open(path, "w").write(s2)
EOF
}
patch_line src/searx/network/client.py '^DEFAULT_IMPERSONATE = "[^"]*"' 'DEFAULT_IMPERSONATE = "none"' 1
for f in src/searx/engines/*.py; do
  if grep -q 'params\["impersonate"\] = "' "$f"; then
    patch_line "$f" 'params\["impersonate"\] = "[^"]*"' 'params["impersonate"] = "none"' 1
  fi
done
patch_line src/searx/utils.py '(def gen_useragent\(os_string: str \| None = None\) -> str:\n    """[^"]*"""\n)' \
  '\1    return "AetheraResearch/1.0 (local SearXNG, personal use)"\n' 1
if grep -rqE 'impersonate"\] = "(chrome|firefox|safari|edge)' src/searx/engines; then
  echo "honest-mode check failed: an engine still impersonates a browser" >&2; exit 1
fi

# --- Python env ---
if [[ ! -x venv/bin/python ]]; then uv venv --quiet --python 3.12 venv; fi
VIRTUAL_ENV="$DIR/venv" uv pip install --quiet -r src/requirements.txt

# --- settings (secret made here, never in the repo) ---
# Rewritten on every run (the secret is kept), so a change to the engine list reaches existing installs.
SECRET=$(sed -n 's/^  secret_key: "\(.*\)"$/\1/p' settings.yml 2>/dev/null || true)
[[ -n "$SECRET" ]] || SECRET=$(openssl rand -hex 32)
cat > settings.yml <<EOF
use_default_settings:
  engines:
    remove:
      - google
      - google images
      - google news
      - google videos
      - google scholar
      - google cse
      - startpage
general:
  instance_name: "Aethera (local)"
server:
  bind_address: "127.0.0.1"
  port: $PORT
  secret_key: "$SECRET"
  limiter: false
  public_instance: false
  image_proxy: false
search:
  formats: [html, json]
  safe_search: 0
outgoing:
  request_timeout: 4.0
EOF

# --- launcher: exits by itself when the app that started it is gone (no orphan server) ---
cat > aethera_run.py <<'EOF'
import os, runpy, sys, threading, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "src"))
parent = os.getppid()
def watch():
    while os.getppid() == parent:
        time.sleep(2)
    os._exit(0)
threading.Thread(target=watch, daemon=True).start()
sys.argv = ["searx.webapp"]
runpy.run_module("searx.webapp", run_name="__main__")
EOF
du -sh "$DIR"
echo "installed: $DIR (port $PORT, honest mode)"
