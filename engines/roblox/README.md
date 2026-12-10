# Your shop in Roblox

Put your shop's goods on Roblox shelves in about 15 minutes: every pack from the shop's pick map, drawn as plain
parts at once, and as your real models once they are uploaded. Nothing waits for an asset: a model that is not
there yet is a coloured stand-in of the right size and shape.

## The demo shop's goods, in Studio

You need [Rojo](https://rojo.space) (or copy the files into Studio by hand) and Node 22+.

```sh
# the demo's plain models and the bank for Roblox (sizes in studs, ids, the pick map as Luau)
python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins
node engines/roblox/tools/make-bank.mjs --manifest core/.build/stand-ins/manifest.json \
     --pickmap core/examples/corner24/pickmap.json --studs-per-metre 5

cd engines/roblox && rojo serve          # then connect from Studio's Rojo plugin, and Play
```

`ServerScriptService.ShopKit.Demo` puts the 431 packs at the part named `ShopOrigin` (the middle of your shop's
door, on the floor, its front looking into the shop), or at the world's origin. Each pack has the attribute
`Product` (its catalogue id), so a click or a ray tells your shop what the player chose.

## What is where

| File | What |
|---|---|
| `src/shared/ShopKit/Pickmap.luau` | Store-local metres to studs: `(x, y, z) -> (x, z, -y) * studsPerMetre`, the same yaw. |
| `src/shared/ShopKit/ProductLooks.luau` | The stand-in: a bottle, can or box of the right size, its colour, a label band, the picture on the front once uploaded. |
| `src/shared/ShopKit/ShelfPacking.luau` | How many copies fit a slot and a crate, within a part budget. |
| `src/shared/ShopKit/ModelBank.luau` | Generated: each model's size in studs, its look, its mesh and picture ids. |
| `src/shared/ShopKit/ShopPickmap.luau` | Generated: the pick map as a Luau table. |
| `src/server/ShopKit/ModelLibrary.luau` | Loads the uploaded models with `InsertService`, checks their proportions, puts the picture on, places copies. |
| `src/server/ShopKit/ShopGoods.luau` | Every facing of the pick map: the model if loaded, else the stand-in. |
| `tools/make-bank.mjs` | Manifest (+ pick map) to the two generated files. |
| `tools/upload.mjs` | Uploads models to Roblox, with gates (below). |
| `tools/check-luau.mjs` | `luau-analyze` and the specs in `tests/`. |

**Scale.** Roblox's own scale is 0.28 m a stud: a drink can is 0.4 studs beside a 5-stud avatar. Shops usually
read better a little bigger than life: `--studs-per-metre 5` scales the whole shop, goods and positions alike.

## Upload your real models

Each GLB goes up as **two assets**: the mesh as a Model and its colour picture as an Image. The loaded MeshPart
gets the picture (`TextureID`), so the look never depends on what the importer did with the GLB's own texture,
and a picture can be withdrawn without touching the mesh.

```sh
node engines/roblox/tools/upload.mjs --manifest models/my-set/manifest.json            # dry run: checks every file, sends nothing
node engines/roblox/tools/upload.mjs --manifest models/my-set/manifest.json --upload   # sends, saves ids in roblox-assets.json
node engines/roblox/tools/make-bank.mjs --manifest models/my-set/manifest.json --pickmap shop/pickmap.json
```

Settings go in `engines/roblox/.roblox.local` (git-ignored) or the environment, never in code:

```sh
ROBLOX_API_KEY=...          # Open Cloud key: Assets read + write; Asset permissions write to grant the game use
ROBLOX_UNIVERSE_ID=...      # your experience: its owner becomes the assets' creator (InsertService needs that)
```

The gates, all on by default:

- **Dry run** unless `--upload`.
- **Ids are saved the moment they exist**: a rerun never uploads a file twice. A model keeps its ids only while
  its GLB is the uploaded one (same sha256); change it and it goes up again.
- **Moderation is read back** for every new asset. **Rejected: everything stops**, the model is marked withheld
  and is never uploaded again. Look at why first; do not send variants to see what passes.
- **No retries.** Any HTTP error or Roblox's rate limit (429) stops the run. Run it again later.
- The key is never printed, logged or put in an error.

Only upload models you made or have the rights to; real brands need the brand owner's permission.

## Checked here, and not

`node --test engines/roblox/tests/` runs the upload gates against a pretend Open Cloud (dry run, two assets
per model, ids saved at each step, a rejected picture or mesh stops and withholds, 429 and errors stop with no
retry and no key in the message) and `make-bank`. `node engines/roblox/tools/check-luau.mjs` (with the Luau CLI
on PATH or `LUAU_DIR`) analyzes every file and runs the specs: pick map to studs and yaw, packing, stand-in
colours, model fit checks.

Not run in Roblox here: `InsertService`, setting `TextureID` on a loaded MeshPart, the parts in a live place, and
no real upload was made. The loading and upload code follows a Roblox store that loads uploaded GLB models
this way; the separate picture is the kit's convention.
