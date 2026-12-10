#!/bin/sh
# Every engine-free check of engines/: Unreal (scripts, coordinates, unflicker, Vulkan layer, launcher with a
# stand-in editor), Roblox (upload gates, bank, Luau when the CLI is there), web (coordinates, build).
#   sh engines/test.sh          needs node 22.6+, python3, and numpy or uv; gcc for the Vulkan layer
set -eu
cd "$(dirname "$0")/.."
echo "== demo stand-ins"
python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins

echo "== Unreal"
if python3 -c "import numpy" 2>/dev/null; then python3 engines/unreal/tests/test_unreal.py
else uv run --no-project --with numpy python engines/unreal/tests/test_unreal.py; fi

echo "== Roblox"
node --test engines/roblox/tests/
if command -v luau-analyze >/dev/null 2>&1 || [ -n "${LUAU_DIR:-}" ]; then node engines/roblox/tools/check-luau.mjs
else echo "skip Luau: put the Luau CLI on PATH or set LUAU_DIR"; fi

echo "== web"
(cd engines/web && { [ -d node_modules ] || npm install --no-audit --no-fund; } && npm test && npm run build)
echo "engines: all checks passed"
