# The world: from GLB modules to a shop standing in Night City

The resource (`resources/shop`) knows where the shelves are. The **world** is what players see and
bump into: walls, shelves, packs, doors, collision and lights. Players' games download it as an
ArchiveXL mod that loads before the game starts. This page builds it on Linux, without the editor
window, and gets it right the first time.

## The steps

```sh
# 0. once: the exporter (GPL-3.0, builds against NCWE-CE; .NET 10 SDK, no sudo needed)
world/ncwe-headless/build.sh

# 1. your modules (or the example's), checked against what the cook takes
python3 world/tools/glb_check.py world/example/glb/*.glb

# 2. the pick map from the products module -> the resource's content
python3 world/tools/glb_pickmap.py world/example/glb/Corner24_Products.glb \
    resources/shop/content/pickmap.json --catalog resources/shop/content/catalog.json
python3 tools/gen_content.py

# 3. the world at the shop's spot (the same four numbers as the resource's convars)
printf 'STORE_X=-1451.60\nSTORE_Y=1243.65\nSTORE_Z=23.06\nSTORE_YAW=81.1\n' > store.env
world/build_world.sh --cook-test          # cooks the meshes only: "all meshes cooked"
INSTALL_TO=<server>/resources/standalone world/build_world.sh
```

`build_world.sh` does the rest:

1. It parks the sliding doors open (`tools/glb_move_nodes.py`).
2. It turns the collision module into boxes (`tools/glb_boxes_json.py`).
3. It cooks every module with `ncwe-headless` at `--at x,y,z,yaw`.
4. It adds the collision boxes and `lights.json`.
5. It checks the result and copies it into the server.

Then add `"archivexl"` and `"corner24_world"` to `resources.load`, restart the server, and **start the
game fresh**: a running game keeps the old archive. Every build counts the world's version up, so
players' games download the new one.

The example builds in about 10 seconds: 4 meshes, 11 collision boxes and 8 lights, in a 64 KiB package.

## Modules and their rules

Build every module around the **same origin**: the store frame's origin is on the floor, in the
middle of the door, on the shop-window line. +X is to the right when you face the shop from the
street, +Y goes into the shop, +Z is up. Metres. Blender's glTF export turns Z-up into glTF's Y-up for
you, and the tools turn it back.

| Module | Rule |
|---|---|
| shell, fixtures | Plain meshes. Keep the materials few. |
| products | One node per pack, named `pick.<productId>.<n>`, with the custom property `faces` (`+x`, `-x`, `+y` or `-y`: the side its shelf is reached from). Packs may only turn about the vertical axis. Export with **Include > Custom Properties** on. |
| doors | The sliding leaves as separate nodes (`Door_Leaf_L`, `Door_Leaf_R`), closed. `DOOR_MOVES` parks them open. |
| collision | One box per solid thing, axis-aligned. Or many boxes joined into one mesh: `glb_boxes_json.py --joined 24` reads every 24 vertices in vertex order as one box. Index order is not per box. |
| `lights.json` | Store-frame lights: `spot`, `point` or `area` (an area light becomes a point). Power in Cycles watts. |

`world/example/make_example.py` builds all five modules and `lights.json` from scratch in about 4
seconds, and it is the best template to copy:

```sh
blender -b --factory-startup -P world/example/make_example.py -- world/example/glb
```

Products from the kit's [`../models`](../../models/README.md) (one `.glb` per product) go on the
shelves without Blender. `tools/glb_shelves.py pickmap.json manifest.json Products.glb --catalog
catalog.json` places a model at every pack of a pick map, for example one from
`../core/tools/fill-shelves.mjs`. `glb_pickmap.py` reads the same pick map back out of it, to the
millimetre.

## What we learned the hard way (game 2.50, December 2026)

### NCWE on Linux
NCWE Studio (the editor window) runs on **Windows only** (Windows App SDK). Its import, cook and
export code runs fine headless on Linux: that is `ncwe-headless`. The game's Oodle DLL is a Windows
PE, so `oodle-kraken-linux.patch` makes the exporter use WolvenKit's bundled Kraken library
(`libkraken.so`) instead. AssimpNet asks for `libdl.so`, while glibc 2.34+ only ships `libdl.so.2`, so
`build.sh` links it. Anything that only exists in Studio (the door tool, gizmo placement) has a
replacement here: doors parked open, and the spot from `/shop.place`.

### ArchiveXL
The `archivexl` resource in open77-resources ships ArchiveXL **1.27.1, which crashes game 2.50 on
load**. Use Open2077's fork, release **`v1.28.0-open77.2`** (github.com/Open2077/archive-xl,
releases). Swap its files into the server's `archivexl` resource. The fork is executable, so the
server needs `"requiredMods": { "unsecured": true }`, and players accept an "unsecured" warning when
they connect. The fork also handles cooked 2.5 collision placements, which you need if you want to
delete the game's own objects (below).

### WolvenKit's cook
* **Dense meshes lose their indices.** WolvenKit lost the indices of a 400,000-triangle product mesh
  cooked in one piece. `ncwe-headless` splits any model over 150,000 triangles per material, then per
  piece. A piece that still fails is **left out**: the exporter exits with code 3 and `build_world.sh`
  installs nothing. Keep dense groups under about **40,000 vertices per object**. `glb_check.py` warns
  about this.
* Textures are cooked at a power of two from 256 to 4,096 px (`TEXTURES=2048` by default). A package
  should stay under **64 MiB** (OPEN//77's documented limit per package). Normal maps cost twice as
  much as colour maps.
* WolvenKit 9.0.1 and 9.1.0 (which NCWE-CE uses) **cannot read game 2.5's streaming sectors**, so
  `--list-footprint` and `--clear-footprint` fail there. WolvenKit 10.0.0-beta.1 reads them. Deleting
  the game's own litter inside your shop therefore needs a separate step with ArchiveXL sector edits
  (`nodeDeletions`, `actorDeletions`, guarded by `expectedNodes`), and that step is not in this kit
  yet. **Choose a clean spot**: a bare sidewalk corner, not a pile of rubbish. Otherwise mattresses,
  bags and steam vents stand in your aisles and their collision bumps the player.

### Collision and doors
Collision must be **boxes in the store frame** (`--collision boxes.json`). There is no navmesh. Doors
from a headless export are static meshes, so they are exported **open**; closed leaves would seal the
entrance.

### Pedestrians walk through your walls
The game's pedestrian lanes know nothing about your shop. The resource registers exclusion zones
with `open77_pedestrians` (`exclude(key, { x, y, z, radius, height })`), taken from
`content/store.json` `pedestrians` and moved with the placement. A walker is removed only once it is
**inside** a zone, checked every 250 ms, so make the zones reach a few metres past the walls where
lanes come in, or people will step through the glass first. The server convar
`open77_pedestrians_exclusions` = `"x,y,z,radius,height"` does one circle without the resource;
`dev/local_stack.sh sync` writes it too.

### The spot
Stand at the entrance and face in, then run `/shop.place`. The four numbers it prints go to the
resource (convars `shop_origin` and `shop_yaw`) **and** to `store.env` for `build_world.sh`. When the
two disagree, the cards float beside the packs.

## Tools

| Tool | |
|---|---|
| `build_world.sh` | Modules to an installed world resource (`--dry-run`, `--cook-test`). |
| `ncwe-headless/build.sh` | Builds the exporter (GPL-3.0). |
| `tools/glb_check.py` | Size, triangles, dense objects, textures, the origin. |
| `tools/glb_pickmap.py` | Products GLB to `content/pickmap.json`. |
| `tools/glb_shelves.py` | Pick map + model manifest to a products GLB. |
| `tools/glb_boxes_json.py` | Collision GLB to boxes for `--collision`. |
| `tools/glb_move_nodes.py` | Moves named nodes (doors open). |

The Python tools use the standard library only.
