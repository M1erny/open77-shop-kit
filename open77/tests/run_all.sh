#!/usr/bin/env bash
# =============================================================================
# The open77/ kit's offline tests: open77/tests/run_all.sh (from anywhere).
# Needs Lua 5.4 (lua5.4, or LUA=...), python3; node is optional (the page's syntax check).
# Nothing here needs the game, the server package, Blender or the network.
# =============================================================================
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kit="$(cd "$here/.." && pwd)"

LUA="${LUA:-}"
if [ -z "$LUA" ]; then
  for c in lua5.4 lua54 lua; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -v 2>&1 | grep -q "Lua 5\.4"; then LUA="$c"; break; fi
  done
fi
[ -n "$LUA" ] || { echo "Lua 5.4 not found (the game's runtimes are 5.4; set LUA=...)" >&2; exit 2; }

echo "== content: shared/content.lua is what content/*.json makes"
python3 -I "$kit/tools/gen_content.py" --check

echo "== Lua: the resource in the fake OPEN//77 runtime (server and client)"
(cd "$kit" && "$LUA" tests/lua/run.lua)

echo "== world and dev tools"
bash "$here/test_tools.sh"

if command -v node >/dev/null 2>&1; then
  echo "== WebUI page: syntax"
  node --check "$kit/resources/shop/webui/app.js"
fi
echo "all green"
