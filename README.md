# open77-shop-kit

Build a walk-in shop for **OPEN//77**, the Cyberpunk 2077 multiplayer platform. Players walk in off the
street, look at a pack on a shelf and a card pops up on it. **E** takes it, **R** puts it back, holding
**F** at the till pays in eddies. No product menus, and players install nothing by hand: their game
gets the shop's world package from the server.

The kit comes with a demo store, **Corner 24**: an invented corner shop with generic goods. Copy it, put
your own products on the shelves, and stand it anywhere in Night City. The same shop files also drive
Unreal, Roblox and a web viewer, if you want your shop there too.

![The kit's free example goods: 23 generic packs and 95 kinds of fresh produce and bread](assets/contact-sheet.jpg)

*The 118 example goods (CC0). Make your own from a picture in a few minutes with [`models/`](models/README.md).*

## Your shop in OPEN//77 in 15 minutes

You need an OPEN//77 server you can restart, Python 3 and the game. Full steps, with every command:
[open77/README.md](open77/README.md).

1. **Drop in the resource (2 min).** `cp -r open77/resources/shop <server>/resources/standalone/shop`
   and add `"shop"` to `resources.load` in `server.jsonc`.
2. **Place it (3 min).** Join, stand at the street where the door should be, face into the shop, type
   `/shop.place`. Keep the four numbers it prints.
3. **Shop (2 min).** Look at a shelf spot, see the card, press E. Hold F at the till. The default `mock`
   provider takes no money, so you can try every step safely. `shop.trace on` logs what happens.
4. **Build the 3D store (5 min, Linux).** `open77/world/ncwe-headless/build.sh` once, then
   `open77/world/build_world.sh` with your four numbers. Load `archivexl` and `corner24_world`.
5. **Take eddies (3 min).** `ensure open77_transactions`, one mint rule, and set the convar
   `shop_provider` to `"eddies"`.

No server yet? `open77/dev/local_stack.sh` sets up MariaDB and the server on one Linux machine next to
the game ([open77/dev/README.md](open77/dev/README.md)). Stuck? See
[open77/dev/TROUBLESHOOTING.md](open77/dev/TROUBLESHOOTING.md): the Proton CEF crash, OAuth loopback,
SQL error 1366, mint rules and where the logs are.

## What's in the box

| Folder | What it is | Start here |
|---|---|---|
| [`open77/`](open77/) | **The OPEN//77 part.** The `shop` server resource (Lua, client and server), the world pipeline from Blender to Night City (headless NCWE export on Linux), the local test stack, offline tests. | [open77/README.md](open77/README.md) |
| [`core/`](core/) | The shop's four files, the same for every engine: model manifest, catalogue, layout, pick map. JSON schemas, a checker, a shelf filler, and the **order provider** interface for real-store orders. | [core/README.md](core/README.md) |
| [`models/`](models/) | Picture + kind + size in mm → a game-ready `.glb` (one mesh, real size, front +Z). No Blender, no GPU. | [models/README.md](models/README.md) |
| [`assets/`](assets/) | 118 ready-made example goods, CC0: generic packs, fruit, veg and bread, with previews and a manifest. | [assets/README.md](assets/README.md) |
| [`engines/`](engines/) | The same shop in Unreal, Roblox and a three.js web viewer. | [engines/README.md](engines/README.md) |

How the OPEN//77 pieces talk to each other is drawn in [open77/README.md](open77/README.md#how-it-fits-together).
Two things worth knowing up front:

- **The client already knows the shop.** Products and shelves ship to every client in `shared/content.lua`,
  so only short answers go over the network. The game client silently drops a frame over **1,024 JSON
  values or 8 levels deep**; the server would accept 4,096, so you never see an error. `server/lib/wire.lua`
  keeps every answer under the client's limit.
- **One coordinate system.** Store-local metres: +X right as you face the shop from the street, +Y into
  the shop, +Z up, origin on the floor in the middle of the door. Where the shop stands in Night City is
  only the resource's config (`shop_origin`, `shop_yaw`), never the shop files.

## Add your own products

1. **Make the models.** One picture per product (a packshot, or draw a plain one with `make_label.py`):

   ```sh
   uv run models/tools/make_pack.py --picture my-cola.png --kind can --size 66x66x115 --out my-models
   python3 models/tools/check_glb.py my-models/my-cola.glb --size 66x66x115
   ```

   Many at once: write a `goods.json` list and run `make_pack.py --list goods.json --manifest`
   ([models/README.md](models/README.md)). Or use the CC0 goods in [`assets/`](assets/).
2. **List them** in `open77/resources/shop/content/catalog.json`: id, name, price in eddies, category,
   `age18` where needed.
3. **Put them on shelves.** Either in Blender (name each pack `pick.<productId>.<n>`, export, run
   `open77/world/tools/glb_pickmap.py`), or from shelf sizes with `core/tools/fill-shelves.mjs` and then
   `open77/world/tools/glb_shelves.py` to build the products GLB.
4. **Regenerate and test:** `python3 open77/tools/gen_content.py`, then `open77/tests/run_all.sh`.
   Sync the resource to the server and rebuild the world.

Details and both shelf routes: [open77/README.md#your-own-products](open77/README.md#your-own-products).

## Write an order provider

When a player holds F at the till, the till hands a priced basket and an idempotency key to a
**provider**. Three ship with the resource:

| Provider | Does |
|---|---|
| `mock` | No money, no network. Can pretend to fail or lose an answer, so you can test every error path. |
| `eddies` | Moves the eddies and the goods in one `open77_transactions` operation, exactly once. |
| `webhook` | POSTs the order as JSON to your own HTTPS service (the order id is the key against double orders). Your real store's keys stay in your service, never on the game server. |

Your own provider is one Lua file with a `place(ctx, order)` function. The contract is at the top of
[`providers.lua`](open77/resources/shop/server/providers/providers.lua); [`mock.lua`](open77/resources/shop/server/providers/mock.lua)
is a short example to copy.

Want players to order **real** products from a real store with their own account (search, basket, a
checkout link on their phone)? That is the bigger order-provider interface in `core/`, with a ready
`shopkit_orders` resource: [core/docs/WRITE_A_PROVIDER.md](core/docs/WRITE_A_PROVIDER.md). A shop can
use both.

## Run the tests

```sh
./test.sh
```

Runs everything that needs no game and no network: the shop resource in a fake OPEN//77 runtime that
counts the wire the way the game does, the world tools against the example GLBs, the core schemas and
providers, the engine adapters, the web build and a check of every example model. Needs Python 3.10+,
Node 22.6+ and `lua5.4`; `uv` for the model tools. Luau is checked when `luau-analyze` is on your PATH
(or `LUAU_DIR` is set).

## OPEN//77 links

- Platform docs: [Open2077/open77-app `content/docs`](https://github.com/Open2077/open77-app/tree/main/content/docs),
  especially `server-resources.md`, `callbacks.md`, `interactions.md`, `transactions.md`,
  `notifications.md`, `blips.md` and `server-acl.md`.
- Official resources (`open77_interactions`, `open77_transactions`, ...):
  [Open2077/open77-resources](https://github.com/Open2077/open77-resources).
- World editor: [NCWE-CE](https://github.com/Open2077/NCWE-CE); ArchiveXL fork
  [1.28.0-open77.2](https://github.com/Open2077/archive-xl/releases) for game 2.50.

## Roadmap

- [ ] Check cards, keys, prompts, blip and basket page in the live game with several players.
- [ ] Run the `eddies` provider against the official `open77_transactions` coordinator, and `webhook`
      against a real service.
- [ ] A rendered picture of Corner 24 in Night City for this page.
- [ ] Clear the game's own street litter at the shop's spot (needs the WolvenKit sector step; for now
      choose a clean spot).
- [ ] Ship the userenv stub for the Proton CEF crash (today it is described in TROUBLESHOOTING).
- [ ] More fixture types (freezer, coffee station, hot-food counter) and a second example store.

Ideas and fixes are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Licences

- Code: **MIT** ([LICENSE](LICENSE)).
- Example models and pictures in `assets/` and `open77/world/example/`: **CC0 1.0** ([assets/LICENSE](assets/LICENSE)).
- `open77/world/ncwe-headless/`: **GPL-3.0-only**, because it builds against NCWE-CE. It is a separate
  command-line tool, never loaded by the shop resource.
- Everything the kit downloads or links to: [THIRD_PARTY.md](THIRD_PARTY.md).

OPEN//77, Cyberpunk 2077, Unreal, Roblox and other names belong to their owners. This kit is a community
project and is not made or endorsed by them.
