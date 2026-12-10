# Your shop in OPEN//77

A walk-in convenience store for **OPEN//77**, the Cyberpunk 2077 multiplayer platform. Players walk
in, look at a pack on a shelf, and a card appears on it. They press **E** to take it and **R** to put it
back. They hold **F** at the till to pay. The shop has no product menus and runs on eddies.

This folder has everything for that:

| Folder | What it is |
|---|---|
| [`resources/shop/`](resources/shop/) | The server resource. Drop it into a server and it runs. Its products, shelves and tills come from JSON. |
| [`world/`](world/README.md) | From Blender models to the 3D shop in Night City: collision, open doors, the pick map, the headless NCWE export on Linux. |
| [`world/example/`](world/example/) | **Corner 24**, a small example store (a room, shelves, a fridge, a till, 389 generic packs), CC0. |
| [`dev/`](dev/) | A local test server on Linux (MariaDB without sudo, tmux), and [TROUBLESHOOTING.md](dev/TROUBLESHOOTING.md). |
| [`tests/`](tests/) | Offline tests. The resource runs in a fake OPEN//77 runtime that counts the network the way the game does. |

## Your shop in OPEN//77 in 15 minutes

You need an OPEN//77 server (Linux or Windows) that you can restart, Python 3, and the game. Lua 5.4 is
only needed for the tests.

**1. Put the resource on the server (2 min).**

```sh
cp -r open77/resources/shop <server>/resources/standalone/shop
```

In `server.jsonc`, add `"shop"` to `resources.load`. The resource needs `open77_interactions` and
`open77_notifications`, which every server package has.

**2. Stand the shop somewhere (3 min).** Start the server, join, and walk to where the shop's door
should be. Stand on the street and face the way into the shop. Then type:

```
/shop.place
```

The shelves are now there, invisible until the 3D shop is built. The command prints four numbers.
Keep them; step 4 needs them. To place the shop from the config, set the convars `shop_origin` to
`"x,y,z"` and `shop_yaw` to `"deg"` in `server.jsonc`. Convars win over `/shop.place`. The command needs
the ACL right `command.shop.place`. From the server console, run `shop.place <playerId>`.

**3. Shop (2 min).** Walk to where the shelves are and look at a spot where a pack will be. A card shows
the pack's name and price. Press E to take it. Go to the till, look at it, and hold F. The default
provider is `mock`: it takes no money and says the order went through. `shop.trace on` in the console
logs every step.

**4. Build the 3D shop (5 min, Linux).** Build `ncwe-headless` once. Then export Corner 24 at the
four numbers from step 2:

```sh
open77/world/ncwe-headless/build.sh                   # .NET 10 SDK; clones NCWE-CE (GPL-3.0)
printf 'STORE_X=...\nSTORE_Y=...\nSTORE_Z=...\nSTORE_YAW=...\n' > store.env
INSTALL_TO=<server>/resources/standalone open77/world/build_world.sh
```

Add `"archivexl"` and `"corner24_world"` to `resources.load`. Then restart the server and start the game
fresh. On game 2.50 use the ArchiveXL fork **1.28.0-open77.2**, because 1.27.1 crashes the game when it
loads ([world/README.md](world/README.md#archivexl)). If you are on Windows, NCWE Studio does step 4 in
its own window.

**5. Take real money (3 min).** To make eddies pay at the till, add these lines to
`startup.commands` in `server.jsonc`:

```
ensure open77_transactions
tunable.set open77_transactions mint1 shop sys:shop.store * 5000
```

Then set the convar `shop_provider` to `"eddies"`. The goods land in the player's pockets.
`shop.eddies <playerId> 100` gives test money, but it needs its own mint rule
([resources/shop/README.md](resources/shop/README.md#eddies)).

You can test it all on one Linux machine next to the game. `dev/local_stack.sh` sets up the database
and the server, and `sync` writes steps 1, 2 and 5 into `server.jsonc` for you ([dev/README.md](dev/README.md)).

## How it fits together

```text
 Blender / models/ ─► GLB modules ─► world/build_world.sh ─► corner24_world   (3D: walls, shelves, packs,
   (shell, fixtures,   │  glb_check   (ncwe-headless: cook,   ArchiveXL mod     collision, lights; the
    products, doors,   │  doors open   collision boxes,       preloaded by      players' games download it)
    collision)         │  boxes        lights, --at x,y,z,yaw)│
                       │                                       │ same x,y,z,yaw
                       └─► glb_pickmap ─► content/pickmap.json │
                                          content/catalog.json ├─► tools/gen_content.py ─► shared/content.lua
                                          content/store.json   │       (server AND every client load it)
                                                               ▼
 game client                                         OPEN//77 server: resources/shop
 ┌──────────────────────────────┐   callbacks       ┌───────────────────────────────────────────┐
 │ client/immersive.lua         │ ─ shop:take ────► │ basket.lua  reach, 18+, press ids         │
 │  camera ray -> pick map      │ ─ shop:putBack ─► │ till.lua    receipt, hold, order states   │
 │  native cards (anchors)      │ ─ shop:checkout ► │   └► providers/  mock | eddies | webhook  │
 │  E / R / hold F              │ ─ shop:confirm ─► │        eddies ─► open77_transactions      │
 │ client/main.lua: keys, blip, │ ◄─ answers ────── │        webhook ─► your HTTPS service ─► a  │
 │  basket prompt + WebUI page  │   (wire.lua: <1,024 JSON values, <8 deep)   real store's API │
 └──────────────────────────────┘                   │ world.lua placement, setup; pedestrians   │
                                                    └───────────────────────────────────────────┘
```

The client knows the products and shelves already, because `shared/content.lua` ships to it. Over
the network go only short answers: a basket of 25 lines is 82 JSON values. That matters because the
game client silently drops any frame with more than 1,024 JSON values or nesting deeper than 8. The
server would accept 4,096, so it never notices
([resources/shop/README.md](resources/shop/README.md#the-wire)).

## Your own products

1. **Models.** [`../models`](../models/README.md) makes a game-ready `.glb` from a product picture in
   minutes: one mesh, real size, front towards +Z. Its manifest lists them.
2. **Catalogue.** List the products in [`resources/shop/content/catalog.json`](resources/shop/content/catalog.json),
   each with an id, a name, a price in eddies, a category and `age18` if needed. The kit's
   [`../core`](../core/README.md) `catalogue.json` is taken as it is.
3. **Shelves.** You can do this in two ways:
   * **In Blender.** Place the packs, name each one `pick.<productId>.<n>`, and give it the custom
     property `faces` (`+x`, `-x`, `+y` or `-y`: the aisle side). Export `Products.glb` with custom
     properties on, then run `python3 world/tools/glb_pickmap.py Products.glb resources/shop/content/pickmap.json`.
   * **From a layout.** `../core/tools/fill-shelves.mjs` writes `pickmap.json` from shelf sizes. Then
     `python3 world/tools/glb_shelves.py pickmap.json <models>/manifest.json Products.glb --catalog catalog.json`
     builds the products GLB for the world export.
4. **Regenerate and test.** Run `python3 open77/tools/gen_content.py`, then `open77/tests/run_all.sh`.
   After that, sync the resource and rebuild the world.

The tills, the footprint and the pedestrian zones are in `content/store.json`. A `../core` `layout.json`
works in its place: its till points and sales floor are read from it.

## Order providers: who takes the order at the till

When the player holds F, the till calls a **provider** with the priced basket and an idempotency key.
Three providers ship with the resource:

* **`mock`**: no money and no network. It can also pretend to fail or to lose an answer
  (`providers.mock.outcome`), so you can see every error path at the till.
* **`eddies`**: open77_transactions moves the money and the goods in one operation, exactly once.
* **`webhook`**: POSTs the order as JSON to your own HTTPS service, which talks to a real store. The
  real store's keys stay in your service and never reach the game server.

To write your own, add one Lua file with a `place(ctx, order)` function. The contract is at the top
of [`server/providers/providers.lua`](resources/shop/server/providers/providers.lua), and
[`mock.lua`](resources/shop/server/providers/mock.lua) is a short example. For orders at a **real
store** from the player's own account (login, search, basket, a checkout link to their phone), the
kit's [`../core`](../core/docs/WRITE_A_PROVIDER.md) has the full order-provider interface and a
ready `shopkit_orders` resource. A shop can use both.

## Tests

```sh
open77/tests/run_all.sh
```

This runs 7 Lua suites in a fake OPEN//77 runtime: the server path, the client against the server,
the client sandbox, the wire limits and the providers. It also checks the world tools against the
example GLBs and the dev scripts. Nothing needs the game or the network.

## Licences

The code is MIT. The example models in `world/example/` are CC0. `world/ncwe-headless/` is
**GPL-3.0**, because it builds against NCWE-CE. It is a separate program and is never linked into the
resource. See [../THIRD_PARTY.md](../THIRD_PARTY.md).
