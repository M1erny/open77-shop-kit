# Model rules and the manifest format

## The rules every model meets

`models/tools/check_glb.py` checks these and exits with status 1 if a file breaks one.

| # | rule | why |
|---|---|---|
| 1 | glTF 2.0 binary (`.glb`), self-contained, no extensions (no Draco, meshopt, KTX2 or `KHR_*`) | every importer reads it, nothing to decompress |
| 2 | one mesh, one primitive of triangles, one opaque material; no normal, occlusion, emissive or metal-roughness map | one draw call; hundreds of packs on a shelf batch well |
| 3 | one JPEG colour texture, 512 px on its long side | small files, fine at shelf distance |
| 4 | texture coordinates (`TEXCOORD_0`) inside 0..1, no second set | safe for atlases and for engines that clamp |
| 5 | at most 4,000 triangles | a shop holds thousands of packs |
| 6 | no node transforms | the vertices are where the model is |
| 7 | metres, at the real size; stands on y = 0, centred on x and z (1 mm); the printed front faces +Z; +Y up | drop it on a shelf at y = 0 and it fits |
| 8 | faces point outward (positive volume) | correct with back-face culling |

Size is W x D x H: W across the front (glTF x), D front to back (glTF z), H height (glTF y).
`check_glb.py` compares a file with its size when it knows it (from `--size` or a manifest): 5 % slack.

## manifest.json

One file lists a folder of models. `make_pack.py --manifest` and `manifest.py` write it; shops, the
contact sheet and `check_glb.py --manifest` read it. Paths are relative to the manifest's own folder.

```json
{
  "note": "what this set is",
  "updated": "2026-12-10",
  "count": 2,
  "licence": "CC0-1.0",
  "products": [
    {
      "id": "cola-033",
      "brand": null,
      "name": {"en": "Cola", "pl": "Cola"},
      "size": "0.33 l",
      "kind": "can",
      "dims": [0.066, 0.066, 0.115],
      "file": "goods/cola-033.glb",
      "render": "renders/cola-033.jpg",
      "triangles": 508,
      "bytes": 38812,
      "sha256": "…",
      "source": {"picture": "src/labels/cola-033.png", "made_by": "models/tools/make_label.py + make_pack.py"},
      "age_18": false,
      "tags": ["drink", "soda"]
    }
  ]
}
```

Top level:

| field | type | |
|---|---|---|
| `note` | string | what the set is, where it came from |
| `updated` | date `YYYY-MM-DD` | when the manifest was written |
| `count` | number | number of entries in `products` |
| `licence` | string, optional | SPDX id for every model in the set, e.g. `CC0-1.0` |
| `products` | list | one entry per model |

Each product:

| field | type | required | |
|---|---|---|---|
| `id` | string | yes | unique in the file; also the `.glb` file name. Lower case, digits, `-` and `_` |
| `name` | object | yes | display names by language code: `{"en": "…"}`, more languages optional |
| `kind` | string | yes | `can`, `bottle`, `tub`, `tube`, `bag`, `pouch`, `bar`, `box`, `carton`, `roll`, `lollipop`, or `produce` / `other` for models not made by `make_pack.py` |
| `dims` | [W, D, H] metres | yes | the real size; the file matches it (rule 7) |
| `file` | path | yes | the `.glb` |
| `triangles`, `bytes`, `sha256` | number, number, hex string | yes | read from the file; a changed file has a new `sha256` (use it to know when to upload again) |
| `size` | string | no | what the label says: `0.33 l`, `140 g`. Empty if none |
| `brand` | string or null | no | `null` for generic goods |
| `render` | path or null | no | a preview picture (good as a shop icon) |
| `source` | object | no | `picture` (the packshot it was made from), `made_by` (tool or method) and any provenance notes |
| `age_18` | bool | no | alcohol, tobacco, energy drinks where the law says so: shops hide or gate these |
| `tags` | list of strings | no | free shelf / search tags |
| `price` | object | no | suggested prices by currency, e.g. `{"eddies": 12}`; shops may ignore it |
| `licence` | string | no | per-entry SPDX id when the set mixes licences |

Readers ignore fields they do not know, so a project can add its own (for example `evidence`,
`retailers`, `family`).

## Product lists (input of make_pack.py)

The same `products` list, written by hand, before the models exist:

| field | |
|---|---|
| `id`, `kind`, `name`, `size`, `brand`, `tags`, `age_18`, `price` | as above |
| `size_mm` | `"66x66x115"` or `[66, 66, 115]`: W x D x H in mm (or `dims` in metres) |
| `picture` | the packshot, relative to the list |
| `options` | `material` (`glass`), `turn` (degrees), `key` (`none`), `segments` |
| `label` | optional: `make_label.py` draws `picture` from it: `title`, `sub`, `amount`, `bg`, `fg`, `accent`, `liquid` (bottle), `pattern` |
