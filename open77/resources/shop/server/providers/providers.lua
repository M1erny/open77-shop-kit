-- =============================================================================
-- shop -- server/providers/providers.lua: the ORDER PROVIDER interface
-- =============================================================================
-- The till does not know who takes the money or the order. It asks a provider,
-- chosen by ShopConfig.order.provider (or the convar <res>_provider):
--
--   mock     no money, no network; for building and testing (the default)
--   eddies   the game's own money: open77_transactions moves eddies and goods
--   webhook  POSTs the order to your own HTTPS service (a real store's API sits
--            behind it; your service holds its keys, never the game server)
--
-- Write your own as server/providers/<name>.lua, list it in open77.lua after
-- this file and before server/services/till.lua, and call Shop.Providers.register.
--
-- A provider is a table:
--
--   name = "myshop"
--   start()               optional: once when the resource starts (define items, warm up)
--   ready()               optional: true, or nil, reason ("not_configured", ...)
--   quote(ctx, basket)    optional: the price of a basket at the till
--       -> { ok = true, total = number, currency = "eddies" [, lines = priced lines] }
--       -> { ok = false, reason = "code" [, message = "words for the player"] }
--       Without quote() the till uses the catalogue's prices.
--   place(ctx, order)     REQUIRED: take the order, after the player held the key
--       -> { ok = true, ref = "your order id" [, message = "..."] }
--       -> { ok = false, reason = "code" [, message = "..."] [, retryable = true] }
--       -> { ok = false, reason = "in_doubt", inDoubt = true }   the outcome is unknown
--   status(ctx, order)    optional: asked for an order whose place() was in doubt
--       -> { state = "placed", ref = "..." } | { state = "failed", reason = "..." } | { state = "unknown" }
--
--   ctx    = { playerId, account, lang, resource }
--            account is the player's durable key ("license:..."); do not show it to players
--   basket = { lines = { { productId, qty, price, subtotal, name, age18 } }, total, items, age18 }
--   order  = basket + { id, opId, currency, tillId, createdAt }
--            opId is the IDEMPOTENCY KEY: the same order may be placed again with the same opId
--            (an answer was lost, the player held again). It must never charge twice.
--
-- place() runs in a coroutine: it may Wait() and call Open77.http.request.await / exports.
-- It must not raise: an error is caught, logged and told to the player as "internal_error".
-- =============================================================================

Shop = Shop or {}
local P = { list = {} }
local R = Shop.Runtime

function P.register(name, provider)
    assert(type(name) == "string" and name:match("^[%w_]+$"), "provider name: letters, digits and _")
    assert(type(provider) == "table" and type(provider.place) == "function", "a provider needs place(ctx, order)")
    provider.name = name
    P.list[name] = provider
    return provider
end

function P.names()
    local out = {}
    for name in pairs(P.list) do out[#out + 1] = name end
    table.sort(out)
    return out
end

function P.chosen()
    local name = R.convar("provider", "")
    if name == "" then name = (ShopConfig.order or {}).provider or "mock" end
    return name
end

-- The provider the till uses, or nil, reason.
function P.current()
    local name = P.chosen()
    local p = P.list[name]
    if not p then return nil, "unknown_provider:" .. tostring(name) end
    return p
end

function P.ready()
    local p, why = P.current()
    if not p then return nil, why end
    if p.ready then
        local ok, ready, reason = pcall(p.ready)
        if not ok then return nil, "provider_error" end
        if not ready then return nil, reason or "provider_unavailable" end
    end
    return true
end

-- Calls one of the provider's functions; an error inside it becomes { ok = false, reason = "internal_error" }.
function P.invoke(fnName, ...)
    local p, why = P.current()
    if not p then return { ok = false, reason = why } end
    local fn = p[fnName]
    if not fn then return nil end
    local ok, res = pcall(fn, ...)
    if not ok then
        R.error(("provider %s.%s failed: %s"):format(p.name, fnName, tostring(res)))
        return { ok = false, reason = "internal_error" }
    end
    if type(res) ~= "table" then
        R.error(("provider %s.%s answered %s, not a table"):format(p.name, fnName, type(res)))
        return { ok = false, reason = "internal_error" }
    end
    return res
end

function P.startAll()
    for name, p in pairs(P.list) do
        if p.start and name == P.chosen() then
            local ok, err = pcall(p.start)
            if not ok then R.error(("provider %s.start failed: %s"):format(name, tostring(err))) end
        end
    end
end

Shop.Providers = P
return P
