# Your shop in Unreal Engine

Walk into your shop in Unreal in about 15 minutes (plus the engine's first shader compile). Nothing is placed by
hand: a script imports your shop's GLB modules, puts every pack from the pick map on its shelf, adds the lights
and a start by the door, and saves the level. Change a module or the shelves, build again.

## Walk into the demo shop

You need Unreal Engine 5 (made and checked with 5.9 preview 2 on Linux; other versions untried), Blender for the demo's modules,
Python 3 and `uv` (or numpy).

```sh
# 1. the demo shop's modules (shell, fixtures, doors, lights) and plain stand-in goods
blender -b --factory-startup -P open77/world/example/make_example.py -- open77/world/example/glb
python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins

# 2. check, build, walk
engines/unreal/shop.sh check                  # what the level is made of; no engine
UE_ROOT=~/UnrealEngine engines/unreal/shop.sh build
engines/unreal/shop.sh walk                   # W A S D and the mouse; Alt+F4 to leave
```

`shop.sh open` opens the level in the editor. The engine is found from `UE_ROOT`, else `~/Apps/UnrealEngine*`,
`~/UnrealEngine*` or `/opt/UnrealEngine*`. Everything the engine makes goes to `engines/unreal/.work/<level>/`.

## Your own shop

Copy `levels/corner24.json` and point it at your files. Paths are relative to the level file.

```json
{
  "name": "MyShop",
  "modules": [
    { "name": "Shell", "file": "../my-shop/Shell.glb", "solid": true },
    { "name": "Fixtures", "file": "../my-shop/Fixtures.glb", "solid": true },
    { "name": "Doors", "file": "../my-shop/Doors.glb", "solid": false }
  ],
  "goods": { "manifest": "../../../models/my-set/manifest.json", "pickmap": "../my-shop/pickmap.json" },
  "lights": "../my-shop/lights.json",
  "start": { "position": [0.0, -1.5, 1.62], "yaw": 0 }
}
```

- **Modules** are GLBs in store-local metres (+X right seen from the street, +Y into the shop, +Z up), exported
  from Blender with +Y up, as the OPEN//77 world pipeline uses. `solid` modules stop a visitor: walls,
  fixtures, floor. The others (doors, signs) never collide, so a closed sliding door does not block the doorway.
- **Goods** come from the kit's model manifest and a pick map (`core/tools/fill-shelves.mjs` makes one from your
  shelves). Each model is imported once; each pack is an actor without collision. The builder checks the first
  model's imported size against the manifest and stops if the importer's axes or units ever change.
- **Lights** use the `lights.json` of the OPEN//77 world pipeline (Blender's watts). They stay in Blender's units
  so glowing signs and lamps keep the same balance as in Blender; `exposure` in the level file shifts the whole.
- **Start**: where a visitor's eyes are, store-local; yaw 0 faces into the shop.

Then `engines/unreal/shop.sh build path/to/my-shop.json` and `walk path/to/my-shop.json`.

## What the build does for you

| Problem | What the kit does |
|---|---|
| Two surfaces on one plane flicker as you walk (a stripe on a wall, a label on a box) | `scripts/shop_unflicker.py` lifts the overlay 1.5 mm off the surface under it, in copies of your GLBs (your files are never written). Back-to-back faces are left alone. |
| The importer makes Nanite meshes, which drop glass and thin details | Nanite is turned off for every imported mesh. |
| Every imported mesh gets a collision box, so closed doors and packs block the way | Only `solid` modules collide, with their own triangles. |
| Unreal 5.9 preview crashes on Linux with Mesa's Intel driver ("New calibration timestamp ahead of current time") | `vklayer/` is a tiny Vulkan layer that clamps the driver's calibrated timestamp. `shop.sh` builds it with gcc and turns it on for the engine only. `SHOPKIT_NO_VKLAYER=1` runs without it. A run that still dies is tried again. |
| The engine waits in a dialog about a newer graphics driver | `-unattended`. |
| Settings that pile up when switched | Walk presets (`scripts/shop_walk.py`: stills, good, balanced, fast, plain) each set every value explicitly. |

## Walk presets

`shop.sh walk [level] fast`. On an integrated GPU the lamps' shadows cost most of a frame, so the default
`balanced` turns them off and draws at 75% size. `stills` is full quality for pictures. The visitor is the
engine's flying one: no gravity or steps; time is slowed to 0.3 so its speed is a walk.

## Windows

`shop.sh` is a bash script. On Windows, run the same steps by hand:

```bat
set SHOP_LEVEL=C:\path\to\level.json
set SHOP_OUT=C:\path\to\work\out
python engines\unreal\scripts\shop_unflicker.py %SHOP_LEVEL% %SHOP_OUT%\glb
UnrealEditor-Cmd.exe C:\path\to\work\project\ShopKit.uproject -ExecCmds="py engines/unreal/scripts/shop_build.py" -unattended -nosplash
```

Copy `project/` to the work folder first and put your map (`/Game/Shop/<name>/Map.Map`) in place of `@MAP@` in
`DefaultEngine.ini`. The Vulkan layer is not needed on Windows.

## Checked here, and not

`uv run --no-project --with numpy python engines/unreal/tests/test_unreal.py` checks, without the engine:
every script compiles; store-local to Unreal places and turns (packs, the start, lights); all 431 packs of the
demo placed on their shelves; unflicker lifts a poster off a wall and then finds nothing left; the Vulkan layer
builds with `-Wall -Werror` and exports its entry points; and `shop.sh build` / `walk` with a stand-in editor
(project copy, map, layer, status, presets).

Not run in the kit's own tests: the import and build inside a real editor. The in-editor calls are the ones
used to build and walk a full convenience store (Unreal 5.9 preview 2, Linux, Vulkan, integrated Intel
graphics); one actor per pack was enough there for a few thousand packs. Only that engine version and that
laptop were tried.
