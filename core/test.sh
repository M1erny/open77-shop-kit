#!/bin/sh
# Everything in core/, checked: schemas against the demo shop, the shelf filler, both providers, the OPEN//77
# resource in a sandbox. Needs node (22.6+), python3 and lua5.4. Writes only to core/.build/ (git-ignored).
#   sh core/test.sh
set -eu
cd "$(dirname "$0")/.."
B=core/.build
rm -rf "$B" && mkdir -p "$B"
EX=core/examples/corner24

echo "== stand-in models for the demo shop"
python3 core/tools/make-stand-ins.py "$EX/stand-ins.json" "$B/stand-ins"

echo "== shelves -> pick map (must match the committed one)"
node core/tools/fill-shelves.mjs --layout "$EX/layout.json" --manifest "$B/stand-ins/manifest.json" --catalogue "$EX/catalogue.json" --out "$B/pickmap.json"
cmp "$B/pickmap.json" "$EX/pickmap.json" || { echo "core/examples/corner24/pickmap.json is stale: copy $B/pickmap.json over it"; exit 1; }

echo "== schemas and cross-checks"
node core/tools/check-shop.mjs --manifest "$B/stand-ins/manifest.json" --catalogue "$EX/catalogue.json" \
  --layout "$EX/layout.json" --pickmap "$EX/pickmap.json" --files

# The OPEN//77 resource's own content (another folder of the kit) must fit the same schemas.
R=open77/resources/shop/content
if [ -f "$R/catalog.json" ]; then
  echo "== the OPEN//77 resource's catalogue and pick map"
  node core/tools/check-shop.mjs --manifest "$B/stand-ins/manifest.json" --catalogue "$R/catalog.json" --pickmap "$R/pickmap.json"
fi

echo "== provider, TypeScript"
node --test core/provider/ts/

echo "== provider, Lua"
lua5.4 core/provider/lua/provider_test.lua
lua5.4 core/provider/lua/open77/resource_test.lua
echo "core: all checks passed"
