# Engines

The same shop in every engine, from the same files: the model manifest (`assets/manifest.json` or one you make with `models/`, format in `models/FORMAT.md`), the catalogue,
and the pick map (`core/`). Each engine converts store-local metres (+X right seen from the street, +Y into the
shop, +Z up) once, in one place:

| Engine | Folder | Store-local (x, y, z) becomes | A pack's yaw becomes | Start here |
|---|---|---|---|---|
| OPEN//77 (Cyberpunk 2077) | `../open77/` | world = the store's origin, turned by its yaw (Z up, metres) | plus the store's yaw | `../open77/` |
| Unreal Engine | `unreal/` | (100x, -100y, 100z) cm | -yaw | [unreal/README.md](unreal/README.md) |
| Roblox | `roblox/` | (x, z, -y) x studs per metre | the same, about +Y | [roblox/README.md](roblox/README.md) |
| Web (three.js) | `web/` | (x, z, -y) m | the same, about +Y | [web/README.md](web/README.md) |

A pack's yaw is 0 when its printed front faces -Y (towards the street) and grows counter-clockwise seen from above.
The models' printed front is glTF +Z, so at yaw 0 every engine shows the front to a shopper who walked in.
