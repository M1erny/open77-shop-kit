#!/usr/bin/env bash
# The world tools against the example GLBs, the dev scripts' syntax, and server_config.py on a copy.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kit="$(cd "$here/.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-$kit/../../kit-tmp}/open77-tools.XXXXXX" 2>/dev/null || mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
T="$kit/world/tools"
G="$kit/world/example/glb"
fail() { echo "  FAIL $*"; exit 1; }

# the pick map the resource ships is the one the example's products GLB makes
python3 -I "$T/glb_pickmap.py" "$G/Corner24_Products.glb" "$tmp/pickmap.json" \
  --catalog "$kit/resources/shop/content/catalog.json" >/dev/null
cmp -s "$tmp/pickmap.json" "$kit/resources/shop/content/pickmap.json" \
  || fail "content/pickmap.json is not what Corner24_Products.glb makes: run world/tools/glb_pickmap.py"
echo "  ok   pick map = the products GLB"

python3 -I "$T/glb_boxes_json.py" "$G/Corner24_Collision.glb" "$tmp/boxes.json" >/dev/null
python3 -I - "$tmp/boxes.json" <<'PY' || fail "collision boxes"
import json, sys
b = json.load(open(sys.argv[1]))
assert len(b) == 11, len(b)
floor = min(b, key=lambda x: x["min"][2])
assert abs(floor["max"][2]) < 1e-3, floor            # the floor's top at z 0
assert all(x["max"][k] > x["min"][k] for x in b for k in range(3))
PY
echo "  ok   collision boxes in the store frame"

python3 -I "$T/glb_move_nodes.py" "$G/Corner24_Doors.glb" "$tmp/doors.glb" Door_Leaf_L=-0.85,0,0 Door_Leaf_R=0.85,0,0 >/dev/null
python3 -I "$T/glb_check.py" "$tmp/doors.glb" | grep -q "x -1.75..1.75" || fail "doors not parked open"
if python3 -I "$T/glb_move_nodes.py" "$G/Corner24_Doors.glb" "$tmp/x.glb" Nope=1,0,0 >/dev/null 2>&1; then fail "a missing node must fail"; fi
echo "  ok   doors parked open; a wrong node name fails"

python3 -I "$T/glb_check.py" "$G"/*.glb >/dev/null || fail "glb_check"
echo "  ok   glb_check reads every example module"

# a pack without its side, and a product not in the catalogue, are refused
python3 -I - "$G/Corner24_Products.glb" "$tmp" "$T" <<'PY' || fail "pick map refusals"
import json, subprocess, sys
sys.path.insert(0, sys.argv[3])
from glb import Glb
g = Glb(sys.argv[1])
g.json["nodes"][0]["extras"]["faces"] = "up"
g.write(sys.argv[2] + "/bad.glb")
r = subprocess.run([sys.executable, "-I", sys.argv[3] + "/glb_pickmap.py", sys.argv[2] + "/bad.glb", sys.argv[2] + "/p.json"],
                   capture_output=True, text=True)
assert r.returncode != 0 and "faces" in r.stderr, r.stderr
PY
echo "  ok   glb_pickmap refuses a pack without a valid side"

# server_config.py on a JSONC copy: idempotent, keeps the order, places the shop
cat > "$tmp/server.jsonc" <<'J'
{
  // comment
  "resources": { "load": ["open77_interactions"] },
}
J
python3 -I "$kit/dev/server_config.py" "$tmp/server.jsonc" --x 1 --y 2 --z 3 --yaw 90 --provider eddies shop >/dev/null
python3 -I "$kit/dev/server_config.py" "$tmp/server.jsonc" --x 1 --y 2 --z 3 --yaw 90 --provider eddies shop | grep -q "nothing to change" \
  || fail "server_config.py is not idempotent"
python3 -I - "$tmp/server.jsonc" <<'PY' || fail "server_config.py result"
import json, sys
c = json.load(open(sys.argv[1]))
assert c["resources"]["load"] == ["open77_interactions", "open77_transactions", "shop"], c["resources"]["load"]
assert c["convars"]["shop_origin"] == "1.00,2.00,3.00" and c["convars"]["shop_yaw"] == "90"
assert c["startup"]["commands"][0] == "ensure open77_transactions"
x, y, z, r, h = (float(v) for v in c["convars"]["open77_pedestrians_exclusions"].split(","))
assert abs(x - (1 - 3.0)) < 0.01 and abs(y - 2.0) < 0.01, (x, y)    # store (0, 3) turned by 90 degrees
PY
echo "  ok   server_config.py writes the spot, the provider and the trace, once"

# models + pick map -> a products GLB -> the same pick map back (with the kit's stand-in models, when core/ is there)
core="$kit/../core"
if [ -f "$core/tools/make-stand-ins.py" ] && [ -f "$core/examples/corner24/stand-ins.json" ]; then
  python3 -I "$core/tools/make-stand-ins.py" "$core/examples/corner24/stand-ins.json" "$tmp/standins" >/dev/null
  python3 -I "$T/glb_shelves.py" "$core/examples/corner24/pickmap.json" "$tmp/standins/manifest.json" "$tmp/shelves.glb" \
    --catalog "$core/examples/corner24/catalogue.json" >/dev/null
  python3 -I "$T/glb_pickmap.py" "$tmp/shelves.glb" "$tmp/back.json" >/dev/null
  python3 -I - "$core/examples/corner24/pickmap.json" "$tmp/back.json" <<'PY' || fail "glb_shelves round trip"
import json, sys
a, b = (json.load(open(p)) for p in sys.argv[1:3])
key = lambda pm: sorted((pm["products"][f[0] - 1],) + tuple(f[1:]) for f in pm["facings"])
A, B = key(a), key(b)
assert len(A) == len(B)
for x, y in zip(A, B):
    assert x[0] == y[0] and x[8] == y[8] and max(abs(x[k] - y[k]) for k in range(1, 7)) <= 0.0015, (x, y)
PY
  echo "  ok   glb_shelves: models placed by a pick map read back as the same pick map"
else
  echo "  skip glb_shelves round trip (no ../core stand-ins)"
fi

for s in "$kit/dev/local_stack.sh" "$kit/world/build_world.sh" "$kit/world/ncwe-headless/build.sh" "$here/run_all.sh"; do
  bash -n "$s" || fail "syntax: $s"
done
echo "  ok   shell scripts parse"
