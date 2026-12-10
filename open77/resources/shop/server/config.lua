-- =============================================================================
-- shop -- server/config.lua: what a server owner may change
-- =============================================================================
-- The products, shelves and tills are content, not config: content/*.json, turned
-- into shared/content.lua by open77/tools/gen_content.py.
--
-- Convars (server.jsonc "convars", or `setr` on the console) win over this file,
-- so the same resource folder works at any spot without an edit. <res> is the
-- resource's folder name (GetCurrentResourceName(), "shop" unless you renamed it):
--   <res>_origin    "x,y,z"   where the store frame's origin stands in Night City
--   <res>_yaw       "deg"     the store's turn about +Z (0: the shop's +Y on world +Y)
--   <res>_bucket    "n"       routing bucket (0 for the open world)
--   <res>_provider  "mock" | "eddies" | "webhook" | your own
--   <res>_trace     "on"      log every callback with its size (test sessions)
--   <res>_webhook_token       the webhook provider's bearer token (never in a file)
-- =============================================================================

ShopConfig = {
    language = "en",            -- the language of cards, toasts and receipts (content names need it)

    store = {
        origin = nil,           -- { x = ..., y = ..., z = ... }; nil: convar, then /<res>.place, else not placed
        yaw = 0.0,
        bucket = 0,
        allowAdminPlacement = true,   -- /<res>.place stands the store at an admin's feet (kept in Open77.kvp)
    },

    -- Keeps the platform's walking pedestrians out of the shell (open77_pedestrians exports
    -- exclude / unexclude). A world mod has collision but no navmesh: without this, walkers on
    -- the game's pedestrian lanes walk through your walls. The zones are content/store.json
    -- "pedestrians" (store frame).
    pedestrians = { enabled = true },

    shelves = {
        reach = 2.4,            -- m from the player's feet to a pack's centre, horizontally (the client
                                -- picks within 2.2 m of the eyes; this leaves room for lag)
        maxItems = 25,          -- units in one basket
        basketMinutes = 120,    -- a basket left alone this long is dropped
    },

    till = {
        reach = 2.6,            -- m from the player's feet to a till point, horizontally
        quoteSeconds = 300,     -- a receipt is good for this long; then the till asks again
        receiptLines = 10,      -- lines on a receipt answer; the rest is "+N more" (wire budget)
        holdMs = 1500,          -- how long the confirm key is held at a till to pay
    },

    -- 18+ products (age18 in content/catalog.json):
    --   "confirm"  the hold at the till also confirms "I am 18 or older" (the card says so)
    --   "deny"     18+ products cannot be taken at all
    --   "hook"     like "confirm", and another resource may veto with the cancellable event
    --              "<res>:ageCheck" (playerId, { productId, ... }): CancelEvent() refuses the sale
    --   "off"      no check (a server with no 18+ rule)
    age = { mode = "confirm" },

    -- Who takes the order at the till (server/providers/*.lua). Convar <res>_provider wins.
    order = { provider = "mock" },

    providers = {
        -- No money, no network: an order is kept in memory and the till says "placed".
        -- outcome: "ok", "fail" (every order refused) or "doubt" (the first answer is lost and the
        -- order is "pending" until the next hold asks again) -- for trying the till's error paths.
        mock = { outcome = "ok" },

        -- Eddies through open77_transactions: the player's cash wallet pays the till, the goods go
        -- from the store's account into the player's pockets, in ONE operation. Needs, once per
        -- server start (startup.commands in server.jsonc):
        --   ensure open77_transactions
        --   tunable.set open77_transactions mint1 <res> sys:<res>.store * 5000
        eddies = {
            storeAccount = nil,         -- default "sys:<res>.store" (needs the mint rule above)
            tillAccount = nil,          -- default "sys:<res>.till" (where the money goes)
            testFundsAccount = nil,     -- default "sys:<res>.testfunds" (/<res>.eddies, its own mint rule)
            pocketsCapacityG = 30000,   -- only used when the player has no pockets account yet
            reservationTtlMs = 30000,
            statusPolls = 6,            -- an answer in doubt: how many status asks before "pending"
            memo = "Corner 24",         -- ASCII only: it goes raw into the ledger's SQL tables
        },

        -- POSTs the order as JSON to your own service (see open77/README.md, "Write an order
        -- provider"). The server needs "http.request", the host in http.allowedHosts of
        -- server.jsonc, and the token in the convar <res>_webhook_token (or its env variable).
        webhook = {
            url = nil,                  -- e.g. "https://orders.example.com/open77/order"
            timeoutMs = 10000,
        },
    },

    -- Default keys (players can rebind them in the game's key settings, OPEN//77 keybindings).
    -- E is also the prompts' key: while a pack card is up, the card owns it.
    keys = { take = "E", putBack = "R", confirm = "F" },

    blip = { enabled = true },

    -- The WebUI basket page at the till (E on the "Basket" prompt). The shelves and the till work
    -- without it: under Proton the in-game browser may restart (dev/TROUBLESHOOTING.md).
    webBasket = true,
}
