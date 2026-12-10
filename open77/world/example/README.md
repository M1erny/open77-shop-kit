# Corner 24: the example store (CC0)

A 6 x 6 m corner shop: shop windows and a door gap at the front, a till counter on the left, a
two-sided shelf in the middle, a wall shelf on the right and a fridge with three glass doors at the
back. It holds 389 packs of the 16 generic products in `resources/shop/content/catalog.json`. It is
made only of coloured boxes and cylinders: no textures, no brands.

| File | |
|---|---|
| `glb/Corner24_Shell.glb` | floor, walls, shop windows, ceiling with light panels, the "CORNER 24" sign |
| `glb/Corner24_Fixtures.glb` | counter and till, the shelves, the fridge |
| `glb/Corner24_Products.glb` | the packs, each a node `pick.<productId>.<n>` with extras `product` and `faces` |
| `glb/Corner24_Doors.glb` | two sliding leaves, closed (`build_world.sh` parks them open) |
| `glb/Corner24_Collision.glb` | 11 boxes |
| `glb/lights.json` | 8 lights for `ncwe-headless --lights` |

Make them again, or change the shop and make your own (Blender 4.2 or newer, about 4 seconds):

```sh
blender -b --factory-startup -P world/example/make_example.py -- world/example/glb
python3 world/tools/glb_pickmap.py world/example/glb/Corner24_Products.glb resources/shop/content/pickmap.json
python3 tools/gen_content.py
```

`make_example.py` is short and commented: change `RUNS` to restock shelves, `PRODUCTS` for sizes and
colours, and the fixture boxes to move things around. Keep `content/store.json`'s till and footprint
in step with what you move.
