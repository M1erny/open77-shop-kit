-- =============================================================================
-- open77-shop-kit -- core/provider/lua/provider.lua
-- =============================================================================
-- The ORDER PROVIDER interface for OPEN//77 server Lua (plain Lua 5.4 as well):
-- how a shop in the game reaches a real store's API. Same shape as
-- core/provider/ts/provider.ts.
--
-- A provider is a table of functions. Each answers in the OPEN//77 way:
-- value on success, or nil, reason[, retryAfterMs] -- it never raises for an
-- expected refusal. A provider may yield (Open77.http.*.await), so call it from
-- a managed task (a net event handler, a command, CreateThread).
--
--   provider.id, provider.name                       strings
--   provider.link(player)                    -> { url }          start linking the player's store account
--   provider.linked(player)                  -> { linked = bool }
--   provider.search(player, query, limit?)   -> { offer, ... }
--   provider.product(player, sku)            -> offer
--   provider.basket(player)                  -> basket
--   provider.basketAdd(player, sku, qty)     -> basket
--   provider.basketRemove(player, sku, qty?) -> basket           (qty nil: the whole line)
--   provider.checkoutLink(player)            -> { url, orderId?, expiresAt? }   https only
--   provider.orderStatus(player, orderId)    -> { orderId, state, updatedAt?, etaMinutes? }
--
--   player = { id = "<durable account key>", consent = bool, adultConfirmed = bool? }
--            built by the game SERVER from the session, never taken from a client message.
--   offer  = { sku, name, price = { amount, currency } | nil, ageRestricted = bool, available = bool, size?, imageUrl? }
--   basket = { lines = { { sku, name, quantity, price?, ageRestricted } }, itemCount, total?, ageRestricted }
--   state  = "open" | "paid" | "preparing" | "on_the_way" | "ready" | "delivered" | "cancelled" | "failed" | "unknown"
--
-- Reasons: consent_required, not_linked, age_restricted, age_confirmation_required,
-- not_found, out_of_stock, invalid_argument, rate_limited, uncertain, unavailable.
--
-- Provider.withRules(provider, opts) puts the shop's rules in front of any
-- provider (consent, 18+, https-only checkout, argument checks, a per-player
-- rate limit, no blind retries, raised errors -> "unavailable"). Always call
-- the wrapped provider.
--
-- OPEN//77 has no require in the server sandbox: list this file as a
-- server_script before the files that use it; it publishes ShopKit.Provider.
-- =============================================================================

ShopKit = ShopKit or {}
local P = {}

P.CALLS = { "link", "linked", "search", "product", "basket", "basketAdd", "basketRemove", "checkoutLink", "orderStatus" }

P.REASONS = {
    consent_required = true, not_linked = true, age_restricted = true, age_confirmation_required = true,
    not_found = true, out_of_stock = true, invalid_argument = true, rate_limited = true, uncertain = true,
    unavailable = true,
}

-- Calls that use the player's real store account: they need player.consent == true.
local NEEDS_CONSENT = { link = true, linked = true, basket = true, basketAdd = true, basketRemove = true,
    checkoutLink = true, orderStatus = true }

local function isInt(n, lo, hi)
    return type(n) == "number" and n == math.floor(n) and n >= lo and n <= hi
end

local function isSku(s)
    return type(s) == "string" and #s >= 1 and #s <= 128 and s:match("^[%w][%w_%.:%-/]*$") ~= nil
end

-- nil when the arguments are fine, else a short explanation.
function P.checkArgs(call, a, b)
    if call == "search" then
        if type(a) ~= "string" or #a > 100 or not a:match("%S") then return "query must be 1..100 characters" end
        if b ~= nil and not isInt(b, 1, 50) then return "limit must be 1..50" end
    elseif call == "product" then
        if not isSku(a) then return "bad sku" end
    elseif call == "basketAdd" then
        if not isSku(a) then return "bad sku" end
        if not isInt(b, 1, 99) then return "quantity must be 1..99" end
    elseif call == "basketRemove" then
        if not isSku(a) then return "bad sku" end
        if b ~= nil and not isInt(b, 1, 99) then return "quantity must be 1..99" end
    elseif call == "orderStatus" then
        if type(a) ~= "string" or #a < 1 or #a > 128 then return "bad order id" end
    end
    return nil
end

-- Does `impl` have every call? Answers true, or false and the missing names.
function P.complete(impl)
    local missing = {}
    for _, name in ipairs(P.CALLS) do
        if type(impl[name]) ~= "function" then missing[#missing + 1] = name end
    end
    if type(impl.id) ~= "string" then missing[#missing + 1] = "id" end
    return #missing == 0, missing
end

local function https(url)
    return type(url) == "string" and url:sub(1, 8) == "https://"
end

-- The clock in seconds: OPEN//77's server sandbox has no os library (Open77.time.unix there).
function P.clock()
    if Open77 and Open77.time and Open77.time.unix then return Open77.time.unix() end
    if os and os.time then return os.time() end
    return 0
end

-- opts: ageMode "confirm" (default) | "deny"; perMinute (30); now() in seconds (P.clock);
--       log(message) (print). Answers the wrapped provider, or nil, "incomplete:<names>".
function P.withRules(impl, opts)
    opts = opts or {}
    local okAll, missing = P.complete(impl)
    if not okAll then return nil, "incomplete:" .. table.concat(missing, ",") end
    local ageMode = opts.ageMode or "confirm"
    local perMinute = opts.perMinute or 30
    local now = opts.now or P.clock
    local log = opts.log or print
    local calls = {}

    local function limited(player)
        local t = now()
        local recent, kept = calls[player.id] or {}, {}
        for _, at in ipairs(recent) do
            if t - at < 60 then kept[#kept + 1] = at end
        end
        calls[player.id] = kept
        if #kept >= perMinute then return math.max(1, math.ceil((60 - (t - kept[1])) * 1000)) end
        kept[#kept + 1] = t
        return 0
    end

    local function guard(call, player, a, b, run)
        if type(player) ~= "table" or type(player.id) ~= "string" or player.id == "" then
            return nil, "invalid_argument"
        end
        if P.checkArgs(call, a, b) then return nil, "invalid_argument" end
        if NEEDS_CONSENT[call] and player.consent ~= true then return nil, "consent_required" end
        local wait = limited(player)
        if wait > 0 then return nil, "rate_limited", wait end
        local results = table.pack(pcall(run))
        if not results[1] then
            log(("[provider %s] %s raised: %s"):format(impl.id, call, tostring(results[2])))
            return nil, "unavailable"
        end
        local value, reason, retry = results[2], results[3], results[4]
        if value == nil then
            return nil, P.REASONS[reason] and reason or "unavailable", retry
        end
        return value
    end

    local W = { id = impl.id, name = impl.name or impl.id }
    function W.link(player)
        return guard("link", player, nil, nil, function()
            local v, r, t = impl.link(player)
            if v and not https(v.url) then return nil, "unavailable" end
            return v, r, t
        end)
    end
    function W.linked(player) return guard("linked", player, nil, nil, function() return impl.linked(player) end) end
    function W.search(player, query, limit)
        return guard("search", player, query, limit, function()
            return impl.search(player, (query:gsub("^%s+", ""):gsub("%s+$", "")), limit)
        end)
    end
    function W.product(player, sku) return guard("product", player, sku, nil, function() return impl.product(player, sku) end) end
    function W.basket(player) return guard("basket", player, nil, nil, function() return impl.basket(player) end) end
    function W.basketAdd(player, sku, quantity)
        return guard("basketAdd", player, sku, quantity, function()
            local offer, r, t = impl.product(player, sku)
            if not offer then return nil, r, t end
            if offer.ageRestricted then
                if ageMode == "deny" then return nil, "age_restricted" end
                if player.adultConfirmed ~= true then return nil, "age_confirmation_required" end
            end
            if offer.available == false then return nil, "out_of_stock" end
            return impl.basketAdd(player, sku, quantity)
        end)
    end
    function W.basketRemove(player, sku, quantity)
        return guard("basketRemove", player, sku, quantity, function() return impl.basketRemove(player, sku, quantity) end)
    end
    function W.checkoutLink(player)
        return guard("checkoutLink", player, nil, nil, function()
            local v, r, t = impl.checkoutLink(player)
            if v and not https(v.url) then return nil, "unavailable" end
            return v, r, t
        end)
    end
    function W.orderStatus(player, orderId)
        return guard("orderStatus", player, orderId, nil, function() return impl.orderStatus(player, orderId) end)
    end
    return W
end

ShopKit.Provider = P
return P
