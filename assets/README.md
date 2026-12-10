# Example goods (CC0)

118 ready-made products to stock a shop with today: 23 plain generic packs and 95 kinds of fresh
produce and bread. All free to use for anything, no credit needed ([CC0 1.0](LICENSE)).

![All 118 models](contact-sheet.jpg)

| folder | what |
|---|---|
| `goods/` | 23 packs: cans, bottles, cartons, crisps bags, a crisps tube, bars, a roll of mints, a lollipop, pouches, boxes, cups |
| `produce/` | 95 fresh goods: fruit, vegetables, herbs in pots, mushrooms, salad bags, bread, rolls and buns |
| `renders/` | a 256 px preview of every model (good as a shop icon) |
| `manifest.json` | every model's name, kind, size in metres, file, preview, triangles and hash ([format](../models/FORMAT.md)) |
| `contact-sheet.jpg` | all of them on one page |
| `src/goods.json` | the packs' list: names, sizes and label words and colours |
| `src/labels/` | the label pictures the packs were made from |

Every model follows the kit's rules: one mesh, one material, one 512 px JPEG, at most 4,000 triangles,
metres at real size, standing on y = 0, front toward +Z. See [../models/ENGINES.md](../models/ENGINES.md)
to put them in OPEN//77, Roblox, Unreal or a web page.

## Use them

Pick by `kind` or `tags` in `manifest.json`, place the `file` on a shelf at y = 0, and show `render` in
your shop's menu. For example, every drink:

```sh
python3 -c "import json; [print(p['id'], p['size']) for p in json.load(open('assets/manifest.json'))['products'] if 'drink' in p.get('tags', [])]"
```

## Change them or add your own

Edit `src/goods.json` (words, colours, sizes, pattern) and rebuild everything:

```sh
assets/build.sh
```

It draws the labels, builds the packs, writes the previews and the manifest, checks every model and
remakes the contact sheet (about 40 seconds). Needs [uv](https://docs.astral.sh/uv/).

## Where they come from

- **Packs:** the labels were drawn by `models/tools/make_label.py` from plain words and colours
  (no real brands, logos or photos), with Pillow's built-in font Aileron (CC0), and turned into models
  by `models/tools/make_pack.py`.
- **Produce:** modelled in code by the kit's author, with textures painted in code from noise and
  colours; no photos or downloaded pictures were used.
