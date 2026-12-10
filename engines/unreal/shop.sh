#!/bin/bash
# Your shop as an Unreal Engine level, built by script from its GLB modules and its goods.
#
#   engines/unreal/shop.sh check [level.json]            what the level is made of, and what is missing (no engine)
#   engines/unreal/shop.sh build [level.json] [--fresh]  import the modules and goods (once; --fresh: again) and make the level
#   engines/unreal/shop.sh walk  [level.json] [preset]   walk in, in a window: W A S D and the mouse, Alt+F4 to leave
#                                                        presets, lightest last: stills, good, balanced (default), fast, plain
#   engines/unreal/shop.sh open  [level.json]            the level in the editor
#
# The level file defaults to engines/unreal/levels/corner24.json. The engine is looked for in UE_ROOT, else in
# ~/Apps/UnrealEngine*, ~/UnrealEngine*, /opt/UnrealEngine*. What the engine makes goes to engines/unreal/.work/<level>
# (a copy of the project, the imported assets, logs): never beside the sources.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CMD="${1:-}"; shift || true
LEVEL="${SHOP_LEVEL:-$HERE/levels/corner24.json}"
FRESH=0; PRESET=""
for a in "$@"; do
  case "$a" in
    *.json) LEVEL="$a" ;;
    --fresh) FRESH=1 ;;
    *) PRESET="$a" ;;
  esac
done
LEVEL="$(realpath "$LEVEL")" || { echo "no level file"; exit 2; }
export SHOP_LEVEL="$LEVEL"
NAME="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["name"])' "$LEVEL")" || exit 2
WORK="${SHOP_WORK:-$HERE/.work/$NAME}"
export SHOP_OUT="$WORK/out"
PROJECT="$WORK/project/ShopKit.uproject"
mkdir -p "$SHOP_OUT"

find_engine() {
  if [ -n "${UE_ROOT:-}" ]; then echo "$UE_ROOT"; return; fi
  for d in "$HOME"/Apps/UnrealEngine* "$HOME"/UnrealEngine* /opt/UnrealEngine*; do
    [ -x "$d/Engine/Binaries/Linux/UnrealEditor" ] && { echo "$d"; return; }
  done
}

need_engine() {
  UE_ROOT="$(find_engine)"
  EDITOR="${UE_ROOT:-/nonexistent}/Engine/Binaries/Linux/UnrealEditor"
  [ -x "$EDITOR" ] || { echo "no Unreal Editor found: set UE_ROOT to the folder that holds Engine/"; exit 2; }
  # The project the engine works in is a copy: Content, Saved, Intermediate and DerivedDataCache stay in .work.
  mkdir -p "$WORK/project/Config"
  cp "$HERE/project/ShopKit.uproject" "$WORK/project/"
  sed "s#@MAP@#/Game/Shop/$NAME/Map.Map#g" "$HERE/project/Config/DefaultEngine.ini" > "$WORK/project/Config/DefaultEngine.ini"
  cp "$HERE/project/Config/DefaultInput.ini" "$WORK/project/Config/"
  vklayer
}

# Unreal 5.9 preview on Linux checks that the host time of a GPU clock calibration is not ahead of its own clock;
# Mesa's Intel driver is sometimes ~0.1 ms ahead and the engine crashes ("New calibration timestamp ahead of current
# time"). A small Vulkan layer (vklayer/) clamps that time. Built once with gcc; SHOPKIT_NO_VKLAYER=1 runs without it.
vklayer() {
  [ "${SHOPKIT_NO_VKLAYER:-0}" = 1 ] && return
  local dir="$HERE/.work/vklayer" so="$HERE/.work/vklayer/libshopkit_no_calibrated_ts.so" inc
  for inc in "$UE_ROOT/Engine/Source/ThirdParty/Vulkan/Include" /usr/include; do
    [ -f "$inc/vulkan/vk_layer.h" ] && break
  done
  if [ ! -f "$so" ] || [ "$HERE/vklayer/no_calibrated_ts.c" -nt "$so" ]; then
    mkdir -p "$dir"
    gcc -shared -fPIC -O2 -fvisibility=hidden -I"$inc" -o "$so" "$HERE/vklayer/no_calibrated_ts.c" \
      || { echo "vklayer: build failed, running without it"; return; }
  fi
  cp "$HERE/vklayer/VK_LAYER_SHOPKIT_no_calibrated_timestamps.json" "$dir/"
  # An implicit layer: the engine overwrites VK_LAYER_PATH, which makes the loader ignore VK_ADD_LAYER_PATH.
  export VK_ADD_IMPLICIT_LAYER_PATH="$dir${VK_ADD_IMPLICIT_LAYER_PATH:+:$VK_ADD_IMPLICIT_LAYER_PATH}"
  export SHOPKIT_CALIBRATED_TS_FIX=1
}

# run <script> [command before each try]: the editor runs the script over its frames without a window; the script
# writes out/status. A run that ends without one (the engine died on the timing check above) is tried again, 4 times.
run() {
  local try status
  for try in 1 2 3 4; do
    rm -f "$SHOP_OUT/status"
    [ -n "${2:-}" ] && eval "$2"
    "$EDITOR" "$PROJECT" -ExecCmds="py $HERE/scripts/$1" -RenderOffscreen -unattended -nosplash -nopause -stdout \
      -ResX=1600 -ResY=900 > "$SHOP_OUT/${1%.py}.engine.log" 2>&1
    status="$(cat "$SHOP_OUT/status" 2>/dev/null || true)"
    [ -n "$status" ] && break
    echo "$1: the editor ended early (try $try), see $SHOP_OUT/${1%.py}.engine.log"
  done
  echo "$1: ${status:-no status after four tries} (log: $SHOP_OUT/run.log)"
  [ "$status" = ok ]
}

unflicker() {
  local py=(python3)
  python3 -c "import numpy" 2>/dev/null || py=(uv run --no-project --with numpy python)
  "${py[@]}" "$HERE/scripts/shop_unflicker.py" "$LEVEL" "$SHOP_OUT/glb" | grep -E '^pass' || { echo "shop_unflicker failed"; exit 2; }
}

case "$CMD" in
  check)
    python3 "$HERE/scripts/shop_level.py" "$LEVEL" ;;
  build)
    python3 "$HERE/scripts/shop_level.py" "$LEVEL" || { echo "fix the level file first"; exit 2; }
    need_engine
    unflicker
    [ "$FRESH" = 1 ] && rm -rf "$WORK/project/Content/Shop"
    run shop_build.py "rm -rf '$WORK/project/Content/Shop/$NAME/Map.umap'" ;;
  open)
    need_engine
    exec "$EDITOR" "$PROJECT" ;;
  walk)
    need_engine
    CMDS="$(python3 "$HERE/scripts/shop_walk.py" ${PRESET:+"$PRESET"})" || exit 2
    # The engine's own flying visitor (no gravity: it glides at eye height; solid modules stop it). Time is slowed
    # so that its 12 m/s is a walk. -unattended: the engine otherwise waits in a dialog about a newer Mesa driver.
    for try in 1 2 3; do
      "$EDITOR" "$PROJECT" "/Game/Shop/$NAME/Map" -game -windowed -ResX="${RES_X:-1280}" -ResY="${RES_Y:-720}" \
        -nosplash -unattended -stdout -ExecCmds="$CMDS,slomo 0.3" > "$SHOP_OUT/walk.engine.log" 2>&1
      grep -q "InOutTiming.CPUTimestamp" "$SHOP_OUT/walk.engine.log" || break
      echo "walk: the engine stopped on its own GPU timing check (try $try); starting again"
    done ;;
  *)
    sed -n '2,13p' "$0"; exit 2 ;;
esac
