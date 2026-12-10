# The `shop` resource: reference

The guide is [../../README.md](../../README.md). This page lists every setting, callback, event,
export and command.

**Rename it by renaming the folder.** Callbacks (`<res>:take`), commands (`<res>.place`), convars
(`<res>_origin`), events and the ledger's accounts (`sys:<res>.store`) all follow
`GetCurrentResourceName()`. Two copies under different names run side by side on one server. Below,
`<res>` is `shop`.

## Files

| Path | Runtime | What |
|---|---|---|
| `content/catalog.json` | (source) | Products: `id`, `name {en}`, `price` (whole eddies), `category`, `weightG`, `age18`. The kit's core `catalogue.json` is also read: `ageRestricted`, `store.currency`. |
| `content/store.json` | (source) | `footprint`, `tills [{ id, at, radius, name }]`, `entrance`, `blip`, `pedestrians [{ id, at, radius, height }]`. A core `layout.json` can be used instead. |
| `content/pickmap.json` | (source) | Every pack: `[product, x, y, z, hx, hy, hz, yaw, out]` (out: 1 +x, 2 -x, 3 +y, 4 -y). |
| `shared/content.lua` | both | **Generated** from the three files by `open77/tools/gen_content.py`. |
| `shared/i18n.lua` | both | Every word a player reads. Add a language by copying the `en` block. |
| `server/config.lua` | server | `ShopConfig`: reach, basket size, age rule, provider, keys. |
| `server/lib/wire.lua` | server | Measures answers and pushes the way the game client counts them ([The wire](#the-wire)). |
| `server/providers/*.lua` | server | The order provider interface and `mock`, `eddies`, `webhook`. |
| `server/services/*.lua` | server | `world` (placement, setup), `basket`, `till`, `pedestrians`. |
| `client/immersive.lua` | client | The gaze pick, the cards, the keys, the till hold. Platform-free, so it can be tested offline. |
| `client/main.lua` | client | The platform: camera, anchors, key mappings, blip, basket prompt, the WebUI page. |
| `webui/` | client | The basket page at the till (put back, pay). Optional: `ShopConfig.webBasket`. |

All coordinates in `content/` are in the **store frame**: metres, +X to the right when you stand on
the street facing the shop, +Y into the shop, +Z up. The origin is on the floor, in the middle of the
door, on the shop-window line. Yaw is in degrees about +Z, counter-clockwise seen from above.

## Settings

`server/config.lua` (`ShopConfig`) holds the defaults. Convars override them, so one folder works at
any spot without editing a file. Set convars in `server.jsonc` under `"convars"`, or with
`OP77_CONFIG__CONVARS__<NAME>` in the environment.

| Convar | Example | Meaning |
|---|---|---|
| `shop_origin` | `"-1451.60,1243.65,23.06"` | Where the store frame's origin stands in Night City. |
| `shop_yaw` | `"81.1"` | How far the shop is turned about +Z. 0 puts the shop's +Y on the world's +Y. |
| `shop_bucket` | `"0"` | Routing bucket. |
| `shop_provider` | `"eddies"` | `mock` (default), `eddies`, `webhook`, or your own. |
| `shop_trace` | `"on"` | Log every callback with its size. |
| `shop_webhook_token` | (environment only) | The webhook provider's bearer token. |

If `shop_origin` is not set, the placement comes from `ShopConfig.store.origin`. If that is not set
either, `/shop.place` places the shop and keeps the spot in `Open77.kvp`. **Give `ncwe-headless --at`
the same four numbers** so that the 3D shop and the shelves line up.

| `ShopConfig` | Default | |
|---|---|---|
| `shelves.reach` | 2.4 | Metres from the player's feet to a pack's centre, measured horizontally. The client picks within 2.2 m of the eyes. |
| `shelves.maxItems` | 25 | Units in one basket. |
| `till.reach` | 2.6 | Metres from the player's feet to a till point. |
| `till.quoteSeconds` | 300 | How long a receipt stays valid. |
| `till.receiptLines` | 10 | Receipt lines sent to the client; the rest is shown as "+N". |
| `till.holdMs` | 1500 | How long F is held to pay. |
| `age.mode` | `confirm` | `confirm`: the hold also confirms 18+. `deny`: 18+ products cannot be taken. `hook`: like `confirm`, and another resource may veto with the cancellable event `shop:ageCheck(playerId, {productId...})`. `off`: no check. |
| `keys` | E, R, F | Default keys for take, put back and hold to pay. Players can rebind them. |
| `webBasket` | true | The "Basket" prompt and page at the till. |

## Callbacks (client to server)

Every one checks the player, the placement, the reach and ownership again on the server. Every answer
is `{ ok = true, ... }` or `{ ok = false, reason = "code", message = "words" }`.

| Name | Arguments | Answer |
|---|---|---|
| `shop:setup` | | `{ placed, placement {origin, yaw}, version, keys, holdMs, age, blip, trace }` |
| `shop:basket` | | `{ basket = { rev, items, total, lines = { {p = id, q = n} } } }` |
| `shop:take` | productId, pressId | `{ productId, basket }`. The same press id gives the same answer: a press is never applied twice. |
| `shop:putBack` | productId, pressId | `{ productId, basket }` |
| `shop:checkout` | tillId | The receipt: `{ orderId, total, currency, items, age18, lines = { {n, q, s} }, more, provider }`. When an earlier payment is still in doubt it answers that order, with `pending` or `done`. |
| `shop:confirm` | orderId, ageConfirmed | `{ orderId, ref, total, message, basket }`, or a refusal: `too_far_till`, `quote_expired`, `basket_changed`, `age_restricted`, `pending`, or the provider's own reason. |

Server to client: `shop:setup` is pushed when the placement or the trace setting changes, and on
`onPlayerReady`.

## Events and exports (server to server)

* `shop:orderPlaced` (host-wide): `{ orderId, ref, total, currency, items, provider, playerId, tillId }`.
  Use it for a receipt in chat, a quest step or statistics.
* `shop:ageCheck` (cancellable, `age.mode = "hook"`): `(playerId, { productId, ... })`. Call
  `CancelEvent()` to refuse the sale.
* Exports, through `Open77.exports.call("shop", name, ...)`: `getCatalog(lang)`, `getTill(tillId)`,
  `isPlaced()`, `getOrder(orderId)`. None of them returns an account or personal data.

## Commands (console, or a player with the ACL right `command.<name>`)

| Command | |
|---|---|
| `shop.place [playerId]` | Places the shop at the player's feet, facing the way they face. Prints the convars and the `store.env` lines. |
| `shop.unplace` | Removes the `/shop.place` spot. |
| `shop.status` | Placement, content version, provider readiness, baskets, orders. |
| `shop.trace on/off` | Logs every callback with its outcome and size. The clients log their side into the game's log. |
| `shop.wire` | The biggest answer of every callback since start, against the client's limits. |
| `shop.eddies <playerId> <amount>` | Test money (eddies provider; needs the `testfunds` mint rule). |

## The wire

Measured on game client 2.50 and server 2.50.0+op77.261 in December 2026:

| Limit | Who enforces it | What happens |
|---|---|---|
| **1,024 JSON values** per frame (keys not counted; the frame uses about 8 itself) | the game client | The frame is **dropped**. The game's log says "dropped a malformed callback frame" and the server is never told. The player's call waits for its timeout. |
| **depth 8** | the game client | Same. |
| 49,152 bytes (48 KiB) of JSON | the server | `callback_payload_too_large`. |
| a string over 16 KiB | the server | Cut. |
| 4,096 values, depth 16 | the server (as documented) | Looser than the client's limits, so the documented limits are **not** the ones that bind. |

A 31 KB answer with 1,579 values was dropped every time: the byte limit is not the problem. What
`server/lib/wire.lua` does:

* It measures every callback answer. An answer over the client's limits is replaced by
  `{ ok = false, reason = "answer_too_large" }`, and the server log names the callback and its counts.
  The handler has already run, though: only its answer is withheld.
* It wraps `TriggerClientEvent`. A push over the limits is not sent (`false, "payload_too_large"`).
* It keeps this resource's own budget at 75 % (768 values, depth 7). `tests/lua/test_wire_budget.lua`
  fails when the worst answer grows past it.
* `Wire.fit(list, maxValues)` and `Wire.page(list, n, maxValues)` keep a growing list inside a frame.

**Payloads from a WebUI page.** Tables decoded from the page's JSON can carry the bridge's own
metatables, and `Open77.net` refuses them with `callback_arguments_not_serializable`. `client/main.lua`
copies every page payload with `ShopImm.plain` before it calls the server. Do the same in your own
pages.

## Eddies

```jsonc
"resources": { "load": [ ..., "open77_transactions", "shop" ] },
"convars": { "shop_provider": "eddies" },
"startup": { "commands": [
  "ensure open77_transactions",
  "tunable.set open77_transactions mint1 shop sys:shop.store * 5000",
  "tunable.set open77_transactions mint2 shop sys:shop.testfunds money 100000"
] }
```

* `ensure open77_transactions` must come before the `tunable.set` lines. Mint rules are set live, so
  repeat them after every restart (that is why they go in `startup.commands`).
* `open77_transactions` is server-only. **Never** list it as a `dependency` in `open77.lua`: a client
  refuses a manifest that names it (`missing_dependency`). The resource reaches it through exports.
* The database must be **utf8mb4**. The ledger writes memos and names straight into its tables, so on a
  latin1 database one "Ż" fails the whole payment with SQL 1366. This resource sends ASCII only to the
  ledger, but other resources may not. `dev/local_stack.sh install-db` creates the database as utf8mb4,
  and `db-utf8` converts an existing one.
* One operation moves the money (cash wallet to `sys:shop.till`) and the goods (`sys:shop.store` to
  the player's pockets). When the outcome is unknown, it is checked with the same operation id and
  never paid twice.

## Webhook

Set `ShopConfig.providers.webhook.url` to `https://...` and the convar `shop_webhook_token` from the
environment. Then add the host to `http.allowedHosts` in `server.jsonc`. The request and answer are
described at the top of [server/providers/webhook.lua](server/providers/webhook.lua). Your service
must answer a known `opId` with the order it already made.

## Permissions

`network.events`, `players.life.read` (heading for `/shop.place`), `ui.vanilla.map` (blip),
`ui.vanilla.hud` (toasts), `input.actions` (keys), and `http.request` (only the webhook provider uses
it; remove it if you do not). The dependencies are `open77_interactions` and `open77_notifications`,
both client-delivered.
