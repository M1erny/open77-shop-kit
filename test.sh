#!/usr/bin/env bash
# Every offline check of the kit, in one go: ./test.sh
# Needs python3 (3.10+), node (22.6+) and lua5.4; uv for the model tools (https://docs.astral.sh/uv/).
# Nothing here needs the game, a server, Blender or a network connection (except npm install for the
# web viewer the first time). Luau is checked when luau-analyze is on PATH or LUAU_DIR is set.
set -euo pipefail
cd "$(dirname "$0")"

echo "### open77: the shop resource, world tools, dev scripts"
bash open77/tests/run_all.sh

echo "### core: schemas, shelf filler, order providers"
sh core/test.sh

echo "### engines: Unreal, Roblox, web"
sh engines/test.sh

echo "### assets: every example model against the kit's rules and the manifest schema"
python3 models/tools/check_glb.py --manifest assets/manifest.json | tail -n 1
node core/tools/check-shop.mjs --manifest assets/manifest.json --files

echo "kit: all checks passed"
