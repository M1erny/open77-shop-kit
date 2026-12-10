-- shopkit_orders: the provider behind the shop's rules, published as server exports.
local cfg = ShopKitOrders

local inner
if cfg.provider == "http" then
    local key = GetConvar(cfg.http.apiKeyConvar or "shopkit_orders_api_key", "")
    inner = ShopKit.HttpProvider.new({
        id = cfg.http.id, name = cfg.http.name, baseUrl = cfg.http.baseUrl,
        apiKey = key, timeoutMs = cfg.http.timeoutMs,
    })
else
    inner = ShopKit.MockProvider.new(cfg.mockOffers)
end

local provider, why = ShopKit.Provider.withRules(inner, {
    ageMode = cfg.ageMode, perMinute = cfg.perMinute,
    log = function(message) print(message) end,          -- never the player's token or the API key
})
if not provider then error("shopkit_orders: provider is " .. tostring(why)) end

local allowed = {}
for _, name in ipairs(cfg.allowedCallers or {}) do allowed[name] = true end

-- A player table from another resource: only the fields the rules read, copied.
local function playerFrom(p)
    if type(p) ~= "table" or type(p.id) ~= "string" or #p.id < 1 or #p.id > 128 then return nil end
    return { id = p.id, consent = p.consent == true, adultConfirmed = p.adultConfirmed == true }
end

-- Every export answers one table, so it crosses resources whole:
-- { ok = true, value = ... } or { ok = false, reason = "...", retryAfterMs = n? }.
local function publish(name)
    exports(name, function(player, a, b)
        local caller = GetInvokingResource()
        if not allowed[caller] then return { ok = false, reason = "caller_denied" } end
        local who = playerFrom(player)
        if not who then return { ok = false, reason = "invalid_argument" } end
        local value, reason, retry = provider[name](who, a, b)
        if value == nil then return { ok = false, reason = reason or "unavailable", retryAfterMs = retry } end
        return { ok = true, value = value }
    end)
end

for _, name in ipairs(ShopKit.Provider.CALLS) do publish(name) end

-- Mock only: finish a link or pay an order from the server console while you build the flow.
if cfg.provider ~= "http" then
    RegisterCommand("shopkit.mocklink", function(src, args)
        if src ~= 0 then return end
        print(inner.completeLink(args[1] or "") and "linked" or "no pending link for that account")
    end, true)
    RegisterCommand("shopkit.mockpay", function(src, args)
        if src ~= 0 then return end
        print(inner.pay(args[1] or "") and "paid" or "no such open order")
    end, true)
end

print(("shopkit_orders: %s provider ready (%s), callers: %s"):format(
    provider.id, cfg.ageMode or "confirm", table.concat(cfg.allowedCallers or {}, ", ")))
