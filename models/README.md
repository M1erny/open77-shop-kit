# Pack models: from a picture to a game-ready 3D product

Give it a product picture, say what kind of pack it is and how big it is. You get one `.glb` file that
OPEN//77 (through NCWE or WolvenKit), Roblox, Unreal, Godot, Unity and three.js all read, plus a
preview picture.

No Blender, no GPU, no 3D skills. You need Python 3.10 or newer and
[uv](https://docs.astral.sh/uv/getting-started/installation/), which fetches Pillow and numpy for you.
Without uv: `pip install pillow numpy` and use `python3` where these pages say `uv run`.

## Make your first pack in 5 minutes

Run these from the kit's top folder.

1. **Get a picture.** A packshot: the pack seen straight from the front. A PNG with a transparent
   background is best. A JPG on a plain white or grey background works too: the tool cuts the
   background away. No picture yet? Draw a plain one:

   ```sh
   uv run models/tools/make_label.py --kind can --size 66x66x115 --title "Nova Cola" --sub "zero sugar" \
       --amount "0.33 l" --bg "#1b1b2f" --fg "#ff2e63" --accent "#08d9d6" --pattern stripes --out nova.png
   ```

2. **Build the model.**

   ```sh
   uv run models/tools/make_pack.py --picture nova.png --kind can --size 66x66x115 --out my-models
   ```

   `--size` is **width x depth x height in millimetres**, as you look at the front.

3. **Look at it.** Open `my-models/renders/nova.png`. To see it in 3D, drag `my-models/nova.glb`
   into <https://gltf-viewer.donmccurdy.com/> or Blender (File > Import > glTF 2.0).

4. **Check it.** `python3 models/tools/check_glb.py my-models/nova.glb --size 66x66x115` prints PASS or
   says which rule broke.

5. **Put it in your game.** See [ENGINES.md](ENGINES.md) for OPEN//77, Roblox, Unreal and the web.

## Kinds

| kind | for | the picture shows | typical size (mm) |
|---|---|---|---|
| `can` | drink cans | the front | 66x66x115 (0.33 l), 66x66x168 (0.5 l), 53x53x134 (slim 0.25 l) |
| `bottle` | PET and glass bottles (`--glass` for a glassy finish) | the front, cap included | 65x65x205 (0.5 l), 90x90x315 (1.5 l) |
| `tub` (or `cup`) | yogurt, noodle cups, ice cream tubs | the front, lid included | 75x75x80 |
| `tube` | stacked crisps, sweet tubes | the front | 75x75x235 |
| `bag` | crisps and snack bags, crimped top and bottom | the front | 190x60x270 |
| `pouch` | stand-up pouches (nuts, sweets): crimped top, flat bottom | the front | 130x45x190 |
| `bar` (or `flowpack`) | chocolate bars, wafers, lying down | **the printed top** | 130x40x18 |
| `box` | cereal, biscuits, tea | the front | 195x70x290 |
| `carton` | gable-top milk and juice cartons | the front, roof and fin included | 72x72x245 |
| `roll` | rolls of mints or sweets, lying down | the side | 75x18x18 |
| `lollipop` | a wrapped ball on a stick | the whole lollipop, ball on top | 32x32x110 |

The round kinds (`can`, `bottle`, `tub`, `tube`) take their shape from the picture's outline, so a
cut-out bottle picture gives a bottle with that neck and shoulders. A picture that fills its frame (no
background to cut away) gets a standard shape for the kind instead. `bag`, `pouch` and `bar` also follow
the outline. `box`, `carton`, `roll` and `lollipop` are made from the size alone.

For a `carton` the picture is the whole front: the fin on top (top 6 %), the sloping roof panel (the
next 14 %) and the body. `make_label.py` draws it that way.

## Many products at once

Write a list, `goods.json`:

```json
{
  "products": [
    {"id": "nova-cola-033", "kind": "can", "size_mm": "66x66x115", "picture": "pictures/nova.png",
     "name": {"en": "Nova Cola"}, "size": "0.33 l"},
    {"id": "dusk-crisps", "kind": "bag", "size_mm": "190x60x270", "picture": "pictures/crisps.jpg",
     "name": {"en": "Dusk Crisps paprika"}, "size": "140 g", "options": {"turn": 90}}
  ]
}
```

```sh
uv run models/tools/make_pack.py --list goods.json --out my-models --manifest
```

Picture paths are relative to the list. `--only id1,id2` builds just those. `--manifest` also writes
`my-models/manifest.json` (format: [FORMAT.md](FORMAT.md)). Add a `"label"` block to an entry
(see [`assets/src/goods.json`](../assets/src/goods.json)) and `make_label.py --list goods.json` draws
its picture first.

Options per product (`"options": {...}`):

| option | what it does |
|---|---|
| `"material": "glass"` | bottle: glassy finish |
| `"turn": 90` | turn the picture (degrees, anticlockwise) before use |
| `"key": "none"` | keep the picture's background (no cutting) |
| `"segments": 24` | round kinds: fewer sides (default 32) |

## What you get

Every `.glb` follows the same rules, checked by `check_glb.py`:

- one mesh, one material, one 512 px JPEG texture, at most 4,000 triangles;
- metres, at the real pack size, standing on y = 0, centred;
- the printed front faces **+Z** (glTF's forward); +Y is up.

Most packs are 200 to 1,200 triangles and 30 to 100 KB. The texture holds the picture (the front), a
blurred mirror of it (the back) and a few colour swatches (caps, lids, bases).

## The tools

All in `models/tools/`. Each prints its own help with `--help`.

| tool | does |
|---|---|
| `make_pack.py` | picture + kind + size -> `.glb` + preview (+ `--textures`, `--manifest`) |
| `make_label.py` | draws a plain generic packshot from a few words and colours |
| `check_glb.py` | checks `.glb` files against the rules (standard library only) |
| `render.py` | preview pictures of any `.glb` (3/4 view, floor, shadow), drawn in Python |
| `contact_sheet.py` | many previews on one labelled page |
| `manifest.py` | writes `manifest.json` for a folder of models, drawing missing previews |
| `glb_texture.py` | takes the texture out of `.glb` files (for engines that want it separately) |

## When something looks wrong

| you see | do |
|---|---|
| the model has a white or grey rim | the background was not cut: use a PNG with transparency, or a plainer background |
| a bottle came out as a plain cylinder | the picture fills its frame: use a cut-out picture |
| the label is sideways | add `"options": {"turn": 90}` (or -90) |
| a bar's print reads upside down from the front | turn the picture 180 |
| `stretched 1.1 x 1.0 x 1.0` in the output | the picture's outline and the size disagree a little; the size wins. Fine unless the print looks squashed. |
| FAIL: `size ... vs ...` in `check_glb.py` | the `--size` you checked with differs from the one you built with |
