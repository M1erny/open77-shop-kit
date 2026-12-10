# Getting the models into a game

Every model is a plain glTF 2.0 file: metres, +Y up, the printed front toward +Z, one mesh, one material,
one 512 px JPEG. Here is what each engine does with that.

| | OPEN//77 (Cyberpunk 2077) | Roblox | Unreal Engine 5 | Web (three.js) |
|---|---|---|---|---|
| **Import with** | NCWE (place in a world) or WolvenKit (cook to `.mesh`) | Studio 3D Importer, or Open Cloud upload | Interchange (drag into Content Browser) | `GLTFLoader` |
| **Up axis** | converted on import (game is Z up) | converted (Y up) | converted (Z up) | Y up, as is |
| **Front** | (check) facing after import; turn 180° in yaw if it looks away | the importer turns glTF 180°: the front lands on Roblox's front (-Z). Nothing to do | glTF +Z becomes UE **+Y** | +Z, toward the default camera |
| **Units** | metres, as is | studs: size the MeshPart to `dims / 0.28` | ×100 to centimetres, automatic | metres, as is |
| **Texture** | NCWE cooks the base colour into game textures | embedded texture is used by the importer; for a `MeshPart.TextureID` upload the JPEG separately as an **Image** (`glb_texture.py`) | becomes a material instance with the base colour | sRGB, handled by the loader |
| **Many packs** | merge a shelf's packs into one mesh per material before cooking | one MeshPart per product, cloned | Instanced Static Mesh, or Nanite | `InstancedMesh` per product |
| **Limits** | keep one cooked mesh under ~40k vertices (see below) | 20k triangles per mesh, 1024 px textures: ours fit | none that matter here | none that matter here |

## OPEN//77 (Cyberpunk 2077)

There are two ways to put products in Night City.

**A. Build them into your shop's world** (shelves full of goods that never move). This is how the
author's own shop was made.

1. Lay the packs out on your shelves in Blender (import the `.glb` files, duplicate, place), then join each
   shelf's packs into one object per material. The game draws a few big meshes far faster than thousands
   of small ones.
2. Keep each joined mesh under about 40,000 vertices. WolvenKit lost the indices of one 400,000-triangle
   mesh while cooking; pieces of 40k vertices cooked fine.
3. Export one `.glb` per shelf group and import them in **NCWE** (the OPEN//77 world editor) at the same
   position and rotation, as one group. NCWE converts glTF's axes to the game's. Check the facing: if the
   group looks away from the aisle, turn it 180°.
4. Give the packs one opaque packaging material. They need no collision.
5. Test in single player first (NCWE: Export > ArchiveXL mod), then ship the archive as a world mod: the
   server lists it in `requiredMods` and the client downloads it on connect (OPEN//77 docs: `mods.md`).

**B. Spawn single products as props** (a product on the counter, a dropped can). Cook the `.glb` into a
`.mesh` with WolvenKit, ship it in your world's archive, then from server Lua:

```lua
-- manifest: permissions { "world.props" }
Open77.props.create({ model = [[yourshop\products\cola-033.mesh]], position = pos, yaw = 90,
                      collision = false })
```

Raw `.mesh` paths need OPEN//77 Stable 156 or newer, and every player must have the archive mounted
(OPEN//77 docs: `props.md`).

**Shop icons.** The `renders/*.jpg` previews make good product pictures in a WebUI shop. Put them in a
resource and load them with `open77://<resource>/<path>` (OPEN//77 docs: `webui-assets.md`).

**Do not send the whole manifest to the game client.** The client drops any callback or net-event
frame with more than 1,024 JSON values or nested deeper than 8, even when the server accepted it. Send a
shop page at a time (keep it under about 750 values) and look the rest up on the server.

**On Linux.** NCWE Studio (the editor window) runs only on Windows. Its import and export code is open
source ([NCWE-CE](https://github.com/Open2077/NCWE-CE), GPL-3.0) and can be run headless on Linux with
the .NET SDK; it is not part of this kit. The OPEN//77 docs live in
[Open2077/open77-app](https://github.com/Open2077/open77-app/tree/main/content/docs), shared resources in
[Open2077/open77-resources](https://github.com/Open2077/open77-resources).

## Roblox

1. In Studio: File > Import 3D, pick the `.glb`. Or upload it as a Model asset with Open Cloud.
2. The importer turns a glTF model 180° about Y, so the pack's front (+Z in the file) becomes Roblox's
   front (-Z). Measured on 2026-11-01: an imported model's thumbnail, which looks at the front from -Z,
   showed the printed front.
3. The importer may scale a model. Set the MeshPart's size from the manifest: `dims` in metres / 0.28 =
   studs (W, H, D map to X, Y, Z).
4. To set the texture yourself, take it out with
   `python3 models/tools/glb_texture.py goods/cola-033.glb --out textures/` and upload it as an **Image**
   asset, not a Decal: a Decal wrapper id in a texture or ImageLabel fails to load
   (`AssetDelivery403IncorrectAssetType`).
5. Roblox moderates every picture. Look at the whole picture before you upload it, and leave out
   products marked `age_18` (alcohol, tobacco).

## Unreal Engine 5

1. Drag the `.glb` files into the Content Browser (Interchange), or script it:

   ```python
   import unreal
   src = unreal.InterchangeManager.create_source_data("/path/to/cola-033.glb")
   params = unreal.ImportAssetParameters()
   params.set_editor_property("is_automated", True)
   unreal.InterchangeManager.get_interchange_manager_scripted().import_asset("/Game/Shop/Products", src, params)
   ```

2. glTF (x, y up, z) arrives as Unreal (X, Z up, Y), in centimetres: the pack stands on Z = 0 with its
   front toward **+Y**. Turn the actor's yaw so +Y faces the aisle.
3. For full shelves, use Instanced Static Mesh components (one per product), or enable Nanite.

## Web (three.js)

```js
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
const gltf = await new GLTFLoader().loadAsync("goods/cola-033.glb");
const can = gltf.scene;           // metres, standing on y = 0, front toward +Z
scene.add(can);
```

For a shelf of the same product, take the mesh's geometry and material once and draw them with an
`InstancedMesh`. `<model-viewer>`, Babylon.js and PlayCanvas read the files as they are.

## Godot and Unity

Godot 4 imports `.glb` files directly (drop them in the project). Unity needs a glTF importer such as
glTFast. In both, check which way the front faces after import and turn the model if needed.
