# Write a provider for your store's API

A **provider** connects your in-game shop to a real store: a player searches, fills a basket, gets a link and
pays on their own phone. The game never takes the money. One provider works in every engine of the kit,
because every engine calls the same nine functions.

You will need: your store's API documentation, a test account, and 30 minutes.

## 1. Start from the mock (5 minutes)

Run the tests. They show the whole flow, from search to a delivered order, against a pretend store:

```sh
lua5.4 core/provider/lua/provider_test.lua      # OPEN//77 server Lua
node --test core/provider/ts/                    # TypeScript (Node 22.6 or newer)
```

On an OPEN//77 server, the `shopkit_orders` resource (`core/provider/lua/open77/`) runs the mock right away:

```sh
cp -r core/provider/lua/open77/shopkit_orders <server>/resources/
# in the server console:
ensure shopkit_orders
```

Your shop resource calls it through server exports:

```lua
-- the player table comes from YOUR server's session, never from a client message
local player = { id = accountId, consent = askedAndAgreed, adultConfirmed = confirmedAdult }
local result = Open77.exports.call("shopkit_orders", "search", player, "water", 10):await()
if result.ok then ... else print(result.reason) end
```

Add your shop's resource name to `allowedCallers` in `shopkit_orders/server/config.lua`. In the console,
`shopkit.mocklink <account>` finishes a link and `shopkit.mockpay <orderId>` pays an order.

## 2. Know the nine calls

| Call | Answers | Needs consent |
|---|---|---|
| `link(player)` | `{ url }`: the store's login page | yes |
| `linked(player)` | `{ linked }` | yes |
| `search(player, query, limit?)` | a list of offers | no |
| `product(player, sku)` | one offer | no |
| `basket(player)` | the basket | yes |
| `basketAdd(player, sku, quantity)` | the basket | yes |
| `basketRemove(player, sku, quantity?)` | the basket | yes |
| `checkoutLink(player)` | `{ url, orderId?, expiresAt? }`: https only | yes |
| `orderStatus(player, orderId)` | `{ orderId, state, etaMinutes? }` | yes |

An **offer** is `{ sku, name, price = { amount, currency } or nil, ageRestricted, available }`.
Lua answers `value` or `nil, reason`; TypeScript answers `{ ok: true, value }` or `{ ok: false, reason }`.

Reasons: `consent_required`, `not_linked`, `age_restricted`, `age_confirmation_required`, `not_found`,
`out_of_stock`, `invalid_argument`, `rate_limited`, `uncertain`, `unavailable`.

## 3. Copy the HTTP template (15 minutes)

`core/provider/lua/http_provider.lua` already talks to a JSON web API with `Open77.http`. Copy it and change:

1. **The paths** in each function (`/products`, `/accounts/<player>/basket` ...) to your API's.
2. **`mapOffer`**: your product's fields to the kit's offer. Set `ageRestricted` whenever your store marks a
   product as 18+.
3. **`mapBasket`**: your basket to the kit's basket.
4. **Errors**: `reasonFor` turns HTTP statuses into reasons. A timeout *after* a write is `uncertain`.

Then in `config.lua` set `provider = "http"` and your `baseUrl`, and on the server:

```sh
# the key lives in the server's own config, never in git
set shopkit_orders_api_key "..."
```

and allow the host in `server.jsonc`:

```jsonc
"http": { "enabled": true, "allowedHosts": ["api.my-store.example"] }
```

Uncomment `permissions { "http.request" }` in `open77.lua`. The resource carries copies of the provider files
(the server sandbox has no `require`): after you change any of `core/provider/lua/*.lua`, run
`core/provider/lua/open77/sync.sh`.

In TypeScript (Roblox gateways, web servers, Unreal back ends), implement `OrderProvider` from
`core/provider/ts/provider.ts` the same way; `mock-provider.ts` is a complete example.

### Linking a player's account

Most stores log a player in with OAuth 2.1 and PKCE. `link()` answers the store's login page, the player
opens it on their phone or browser, and your server receives the code on its own address
(OPEN//77: `Open77.http.listen` with the `http.serve` permission). Keep each player's token on the server,
sealed, and key it by the player's durable account id. Never send a token to a game client or into a log.

## 4. Keep the rules (they are already in the wrapper)

Always call your provider through `withRules` (Lua: `ShopKit.Provider.withRules`). It enforces:

- **Consent first.** Nothing that uses a player's real account runs before the player agreed in the game.
  Ask once, in plain words: what is linked, what the shop sees, how to unlink.
- **18+.** An age-restricted product is refused (`ageMode = "deny"`) or needs the player to confirm they are
  an adult (`"confirm"`). The game never claims to check an age: the store does, at delivery or collection.
- **No payment in the game.** The checkout link must be `https://` and opens on the player's own device.
- **Checked arguments and a per-player limit** (30 calls a minute by default).
- **No blind retries.** If a write may have reached the store (`uncertain`), show the basket again and let
  the player decide. Never add twice.
- **Errors stay on the server.** A provider that raises becomes `unavailable`; the message goes to the log.

## 5. Test it

Copy the `http template` test in `core/provider/lua/provider_test.lua`: give the fake HTTP your API's real
answers (from its docs or a test account) and check every reason. Then try it on your server with your own
test account before any player sees it.

## Before you go live

- Written permission from the store to use its API, name and products in a game.
- The store's API terms allow ordering from a game and your rate of calls.
- A privacy note that says what the shop sends to the store (the player's account link and basket).
- Age rules for your country (alcohol, tobacco, energy drinks) checked with the store.
