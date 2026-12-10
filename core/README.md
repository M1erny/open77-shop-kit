# Core: the shop's files, the same for every engine

Four JSON files describe a shop, and every engine of the kit reads the same four: OPEN//77, Unreal, Roblox and
the web viewer. One **order provider** interface connects the shop to a real store's API.

| File | Says | Schema |
|---|---|---|
| `manifest.json` (e.g. [`assets/manifest.json`](../assets/manifest.json)) | each product's 3D model: size, file, 18+ ([models/FORMAT.md](../models/FORMAT.md)) | [model-manifest](schemas/model-manifest.schema.json) |
| `catalogue.json` | what the shop sells: categories, products, in-game prices | [catalogue](schemas/catalogue.schema.json) |
| `layout.json` | where things stand: fixtures, interaction points, what goes on each shelf level | [layout](schemas/layout.schema.json) |
| `pickmap.json` | every pack on the shelves: product, centre, size, yaw | [pickmap](schemas/pickmap.schema.json) |

The OPEN//77 resource's own `content/catalog.json` and `pickmap.json` are the same formats.

## Make your first shop's shelves in 15 minutes

Start from the demo, **Corner 24** (`examples/corner24/`): an invented corner shop with 16 generic products.

```sh
# 1. models: plain stand-ins of the right size until you have real ones (or the CC0 goods' assets/manifest.json, or your own set's)
python3 core/tools/make-stand-ins.py core/examples/corner24/stand-ins.json core/.build/stand-ins

# 2. shelves -> pick map: every pack placed from the layout and the models' sizes
node core/tools/fill-shelves.mjs --layout core/examples/corner24/layout.json \
     --manifest core/.build/stand-ins/manifest.json --catalogue core/examples/corner24/catalogue.json \
     --out my-pickmap.json

# 3. check everything against the schemas and against each other
node core/tools/check-shop.mjs --manifest core/.build/stand-ins/manifest.json \
     --catalogue core/examples/corner24/catalogue.json --layout core/examples/corner24/layout.json \
     --pickmap my-pickmap.json --files
```

Then copy the three example files, change the products, prices and shelves, and run steps 2 and 3 again.
Pick an engine: [OPEN//77](../open77/), [Unreal](../engines/unreal/README.md), [Roblox](../engines/roblox/README.md),
[web](../engines/web/README.md).

## The rules the files share

- **Store-local metres.** +X right when you stand on the street facing the shop, +Y into the shop, +Z up.
  The origin is on the floor, on the shop-window line, in the middle of the door. Where the shop stands in a
  game's world is that game's setting (OPEN//77: the resource's config), never these files.
- **Yaw** is degrees about +Z, counter-clockwise seen from above. A pack or shelf at 0 shows its front to the
  street (-Y). A person at 0 faces into the shop (+Y).
- **Models** stand on their base at y = 0, centred, metres, printed front towards glTF +Z (see `models/FORMAT.md`).
- **Ids** are lower case letters, digits, `_`, `.`, `-`. A catalogue product without `model` uses the model of its
  own id.
- **18+**: a category or product with `ageRestricted` (or `age18`), a model with `age_18`. The checker fails a
  product drawn with an 18+ model that is not age-restricted.
- **Small frames for OPEN//77**: the game client drops a network frame of more than 1,024 JSON values. A pick map is
  thousands of values, so a server sends only the facings near a player (the checker warns).

## Real orders: the order provider

A shop can let a player order the real products from a real store: search, a basket, a link to pay on their own
phone, the order's progress. The game never takes the money.

- `provider/ts/provider.ts` and `provider/lua/provider.lua`: the interface, the same nine calls in TypeScript and in
  OPEN//77 server Lua.
- `withRules` (both languages): consent before any account call, 18+ ask or refuse, https-only checkout links,
  checked arguments, a per-player limit, no blind retries.
- `provider/*/mock*`: a pretend store to build the flow with. `provider/lua/http_provider.lua`: a template for a
  store's JSON API.
- `provider/lua/open77/shopkit_orders/`: a ready OPEN//77 resource that offers the provider to your shop as server
  exports.
- **[Write a provider for your store's API](docs/WRITE_A_PROVIDER.md)**: the walk-through.

The OPEN//77 resource's till (`open77/resources/shop`) has its own provider for paying at the till in the game
(eddies, or a webhook); the order provider here is for a player's own account at a real store. A shop can use both.

## Tools

| Tool | Does |
|---|---|
| `tools/check-shop.mjs` | Schemas and cross-checks (ids, categories, models, 18+, files and their sha256). |
| `tools/fill-shelves.mjs` | Layout shelves + model sizes -> pick map. |
| `tools/make-stand-ins.py` | Plain coloured models at real sizes from a short list (standard library Python). |

Node 22.6+ and Python 3.10+, nothing to install. `sh core/test.sh` runs every check of this folder (it also
needs `lua5.4`).
