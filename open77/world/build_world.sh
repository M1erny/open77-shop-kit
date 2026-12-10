#!/usr/bin/env bash
# =============================================================================
# GLB modules -> an OPEN//77 world resource (the 3D shop), on Linux, without the editor window.
#
#   world/build_world.sh [--dry-run | --cook-test]
#
# Settings (environment; every one has a default that builds the example Corner 24):
#   STORE_ENV       a file with STORE_X STORE_Y STORE_Z STORE_YAW (default: ./store.env, then the
#                   variables themselves). The SAME four numbers go to the shop resource
#                   (convars <res>_origin / <res>_yaw): then shelves and packs line up.
#   GLB_DIR         the modules (default world/example/glb). Every *.glb is cooked, except:
#   COLLISION_GLB   collision boxes, not drawn (default: the *Collision*.glb in GLB_DIR)
#   DOORS_GLB       sliding doors, cooked parked open (default: the *Doors*.glb in GLB_DIR)
#   DOOR_MOVES      node=dx,dy,dz offsets that park them (default "Door_Leaf_L=-0.85,0,0 Door_Leaf_R=0.85,0,0")
#   LIGHTS          lights.json (default: GLB_DIR/lights.json when it exists)
#   WORLD_NAME      the world resource's name (default corner24_world)
#   TEXTURES        largest texture side, power of two 256..4096 (default 2048)
#   WORK            build folder (default ./build-world)
#   NCWE_HEADLESS   the exporter (default world/ncwe-headless/out/ncwe-headless; build it with
#                   world/ncwe-headless/build.sh)
#   GAME_DIR        the game (default ~/.local/share/Steam/steamapps/common/Cyberpunk 2077)
#   INSTALL_TO      a server's resources folder to copy the result into (e.g.
#                   <server>/resources/standalone); unset: it stays in WORK
#
# --dry-run prepares the inputs (doors, collision, checks) and prints the export command only.
# --cook-test cooks the meshes and stops ("all meshes cooked", or the pieces WolvenKit lost).
# Players need a FRESH game start to see a new world (the client keeps the old archive until then).
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-}"
say() { printf '%s\n' "$*"; }

GLB_DIR="${GLB_DIR:-$HERE/example/glb}"
WORLD_NAME="${WORLD_NAME:-corner24_world}"
TEXTURES="${TEXTURES:-2048}"
WORK="${WORK:-$PWD/build-world}"
NCWE_HEADLESS="${NCWE_HEADLESS:-$HERE/ncwe-headless/out/ncwe-headless}"
GAME_DIR="${GAME_DIR:-$HOME/.local/share/Steam/steamapps/common/Cyberpunk 2077}"
DOOR_MOVES="${DOOR_MOVES:-Door_Leaf_L=-0.85,0,0 Door_Leaf_R=0.85,0,0}"
PY="${PYTHON:-python3}"

STORE_ENV="${STORE_ENV:-$PWD/store.env}"
# shellcheck disable=SC1090
[ -f "$STORE_ENV" ] && . "$STORE_ENV"
for v in STORE_X STORE_Y STORE_Z STORE_YAW; do
  [ -n "${!v:-}" ] || { say "$v is not set: put STORE_X/Y/Z/YAW in $STORE_ENV (from /<res>.place in game)"; exit 1; }
done
AT="$STORE_X,$STORE_Y,$STORE_Z,$STORE_YAW"

first() { find "$GLB_DIR" -maxdepth 1 -iname "$1" -print -quit; }
COLLISION_GLB="${COLLISION_GLB:-$(first '*collision*.glb')}"
DOORS_GLB="${DOORS_GLB:-$(first '*doors*.glb')}"
LIGHTS="${LIGHTS:-$( [ -f "$GLB_DIR/lights.json" ] && echo "$GLB_DIR/lights.json" || true)}"

mkdir -p "$WORK"
models=()
while IFS= read -r m; do
  [ "$m" = "$COLLISION_GLB" ] || [ "$m" = "$DOORS_GLB" ] || models+=("$m")
done < <(find "$GLB_DIR" -maxdepth 1 -name '*.glb' | sort)
if [ -n "$DOORS_GLB" ]; then
  open_doors="$WORK/$(basename "${DOORS_GLB%.glb}")_Open.glb"
  # shellcheck disable=SC2086
  "$PY" -I "$HERE/tools/glb_move_nodes.py" "$DOORS_GLB" "$open_doors" $DOOR_MOVES
  models+=("$open_doors")
fi
[ "${#models[@]}" -gt 0 ] || { say "no models in $GLB_DIR"; exit 1; }

args=(--game "$GAME_DIR" --resource "$WORK/$WORLD_NAME" --name "${WORLD_NAME//_/-}" --work "$WORK/ncwe-work"
      --textures "$TEXTURES" --at "$AT")
if [ -n "$COLLISION_GLB" ]; then
  "$PY" -I "$HERE/tools/glb_boxes_json.py" "$COLLISION_GLB" "$WORK/collision_boxes.json" | tail -1
  args+=(--collision "$WORK/collision_boxes.json")
fi
[ -n "$LIGHTS" ] && args+=(--lights "$LIGHTS")
"$PY" -I "$HERE/tools/glb_check.py" "${models[@]}"

if [ "$MODE" = "--dry-run" ]; then
  say "dry run: $NCWE_HEADLESS ${args[*]} ${models[*]}"
  exit 0
fi
[ -x "$NCWE_HEADLESS" ] || { say "ncwe-headless not built: world/ncwe-headless/build.sh"; exit 1; }
[ -d "$GAME_DIR/archive/pc/content" ] || { say "the game is not at GAME_DIR=$GAME_DIR"; exit 1; }
export DOTNET_ROOT="${DOTNET_ROOT:-$HOME/.dotnet}"
log="$WORK/build-world.log"

if [ "$MODE" = "--cook-test" ]; then
  rc=0
  "$NCWE_HEADLESS" "${args[@]}" --cook-test "${models[@]}" > "$log" 2>&1 || rc=$?
  grep -E 'import |-> |LEFT OUT|all meshes|left out|Exception' "$log" || true
  exit $rc
fi

# Clear the previous export but keep its manifest (the exporter reads the old version from it and
# counts up, so players' games download the new world) and its server/ folder (the manifest names
# server/main.lua, which the exporter writes on a first export only; without it the server refuses
# to start: "matched no files").
rm -rf "$WORK/ncwe-work"
[ -d "$WORK/$WORLD_NAME" ] && find "$WORK/$WORLD_NAME" -mindepth 1 -maxdepth 1 ! -name open77.lua ! -name server -exec rm -rf {} +
touch "$WORK/.cook-start"
rc=0
"$NCWE_HEADLESS" "${args[@]}" "${models[@]}" > "$log" 2>&1 || rc=$?
grep -E 'import |textures up to|lights:|collision:|export:|resource |LEFT OUT|all meshes|left out|Unhandled|Exception' "$log" || true
# A piece the cook left out is a hole in the shop: never install such a build.
if grep -qE 'LEFT OUT|left out' "$log"; then say "the cook left pieces out (see $log): nothing installed"; exit 1; fi
[ "$rc" = 0 ] || { say "ncwe-headless failed with exit $rc (see $log)"; exit 1; }
[ "$WORK/$WORLD_NAME/open77.lua" -nt "$WORK/.cook-start" ] || { say "export failed: no new open77.lua (see $log)"; exit 1; }
missing=$(cd "$WORK/$WORLD_NAME" && sed -nE 's/^\s*(server|client|shared)_script\s+"([^"]+)".*/\2/p' open77.lua \
  | while read -r f; do [ -e "$f" ] || echo "$f"; done)
[ -z "$missing" ] || { say "the world manifest names missing scripts ($missing)"; exit 1; }
zip=$(find "$WORK/$WORLD_NAME" -name '*.zip' -print -quit)
bytes=$(stat -c %s "$zip" 2>/dev/null || echo 0)
[ "$bytes" -le $((64 * 1048576)) ] || say "note: the package is $((bytes / 1048576)) MiB, over the documented 64 MiB per package (TEXTURES=1024 shrinks it)"
say "world: $WORK/$WORLD_NAME ($((bytes / 1024)) KiB package) at $AT"
if [ -n "${INSTALL_TO:-}" ]; then
  rm -rf "${INSTALL_TO:?}/$WORLD_NAME"; cp -r "$WORK/$WORLD_NAME" "$INSTALL_TO/"
  say "installed into $INSTALL_TO/$WORLD_NAME: add \"archivexl\" and \"$WORLD_NAME\" to resources.load, restart the server, start the game fresh"
fi
