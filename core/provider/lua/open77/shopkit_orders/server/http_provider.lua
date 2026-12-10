-- =============================================================================
-- open77-shop-kit -- core/provider/lua/http_provider.lua
-- =============================================================================
-- A template provider for a store with a plain JSON web API, for OPEN//77
-- server Lua. Copy it, change the paths and the two map functions, keep the rest.
-- Walk-through: core/docs/WRITE_A_PROVIDER.md.
--
--   local store = ShopKit.HttpProvider.new({
--       id = "my-store", name = "My Store",
--       baseUrl = "https://api.my-store.example/v1",
--       apiKey = GetConvar("my_store_api_key", ""),   -- a server convar: never in a file in git
--   })
--   local provider = ShopKit.Provider.withRules(store, { ageMode = "confirm" })
--
-- The API this template expects (rename the paths to yours):
--   GET    /products?q=<query>&limit=<n>     -> { items = { product, ... } }
--   GET    /products/<sku>                   -> product
--   POST   /accounts/<player>/link           -> { url }          (the store's own login page)
--   GET    /accounts/<player>                -> { linked = bool }
--   GET    /accounts/<player>/basket         -> basket
--   POST   /accounts/<player>/basket/items   { sku, quantity } -> basket
--   DELETE /accounts/<player>/basket/items/<sku>?quantity=<n>  -> basket
--   POST   /accounts/<player>/checkout       -> { url, orderId, expiresAt }
--   GET    /accounts/<player>/orders/<id>    -> { state, updatedAt, etaMinutes }
--   product = { sku, name, price = { amount, currency }, adult = bool, inStock = bool }
--
-- The server must allow the API's host: server.jsonc "http.allowedHosts", and
-- the resource needs permission "http.request".
-- =============================================================================

ShopKit = ShopKit or {}
local H = {}

-- The store's product -> the kit's offer. Change this to your API's field names.
function H.mapOffer(p)
    if type(p) ~= "table" or type(p.sku) ~= "string" then return nil end
    local price = nil
    if type(p.price) == "table" and tonumber(p.price.amount) then
        price = { amount = tonumber(p.price.amount), currency = tostring(p.price.currency or "") }
    end
    return { sku = p.sku, name = tostring(p.name or p.sku), price = price,
        ageRestricted = p.adult == true, available = p.inStock ~= false,
        size = p.size, imageUrl = p.imageUrl }
end

-- The store's basket -> the kit's basket.
function H.mapBasket(b)
    if type(b) ~= "table" then return nil end
    local lines, items, restricted = {}, 0, false
    for _, l in ipairs(b.lines or b.items or {}) do
        local q = tonumber(l.quantity) or 0
        lines[#lines + 1] = { sku = l.sku, name = tostring(l.name or l.sku), quantity = q,
            price = l.price, ageRestricted = l.adult == true }
        items = items + q
        restricted = restricted or l.adult == true
    end
    return { lines = lines, itemCount = items, total = b.total, ageRestricted = restricted }
end

-- HTTP status -> reason. 409 / 412 after a write: the store may have it; never retry blindly.
local function reasonFor(status, wrote)
    if status == 401 or status == 403 then return "not_linked" end
    if status == 404 then return "not_found" end
    if status == 409 then return wrote and "uncertain" or "unavailable" end
    if status == 422 or status == 400 then return "invalid_argument" end
    if status == 429 then return "rate_limited" end
    return "unavailable"
end

function H.new(cfg)
    assert(type(cfg.baseUrl) == "string" and cfg.baseUrl:sub(1, 8) == "https://", "baseUrl must be https")
    local http = cfg.http or (Open77 and Open77.http)
    local self = { id = cfg.id or "http", name = cfg.name or cfg.id or "Store" }
    local enc = (http and http.urlEncode) or function(s)
        return (tostring(s):gsub("[^%w%-%._~]", function(c) return ("%%%02X"):format(c:byte()) end))
    end

    -- One request; answers the decoded JSON body, or nil, reason[, retryAfterMs].
    local function call(method, path, body, query)
        local wrote = method ~= "GET"
        local options = {
            method = method, url = cfg.baseUrl .. path, query = query, json = body,
            headers = { ["accept"] = "application/json" },
            timeout = cfg.timeoutMs or 8000, responseType = "json",
        }
        if cfg.apiKey and cfg.apiKey ~= "" then options.auth = { bearer = cfg.apiKey } end
        local res, err = http.request.await(options)
        if not res then
            -- timeout after a write: it may have arrived. Before sending (dns, refused): it did not.
            if wrote and (err == "timeout" or err == "cancelled") then return nil, "uncertain" end
            return nil, "unavailable"
        end
        if not res.ok then
            local retry = nil
            if res.status == 429 and res.headers then retry = (tonumber(res.headers["retry-after"]) or 30) * 1000 end
            return nil, reasonFor(res.status, wrote), retry
        end
        return res.json or {}
    end

    local function acct(player) return "/accounts/" .. enc(player.id) end

    function self.link(player)
        local v, r, t = call("POST", acct(player) .. "/link")
        if not v then return nil, r, t end
        return { url = v.url }
    end
    function self.linked(player)
        local v, r, t = call("GET", acct(player))
        if not v then return nil, r, t end
        return { linked = v.linked == true }
    end
    function self.search(_, query, limit)
        local v, r, t = call("GET", "/products", nil, { q = query, limit = tostring(limit or 10) })
        if not v then return nil, r, t end
        local out = {}
        for _, p in ipairs(v.items or {}) do
            local o = H.mapOffer(p)
            if o then out[#out + 1] = o end
        end
        return out
    end
    function self.product(_, sku)
        local v, r, t = call("GET", "/products/" .. enc(sku))
        if not v then return nil, r, t end
        local offer = H.mapOffer(v)
        if not offer then return nil, "unavailable" end
        return offer
    end
    function self.basket(player)
        local v, r, t = call("GET", acct(player) .. "/basket")
        if not v then return nil, r, t end
        return H.mapBasket(v)
    end
    function self.basketAdd(player, sku, quantity)
        local v, r, t = call("POST", acct(player) .. "/basket/items", { sku = sku, quantity = quantity })
        if not v then return nil, r, t end
        return H.mapBasket(v)
    end
    function self.basketRemove(player, sku, quantity)
        local v, r, t = call("DELETE", acct(player) .. "/basket/items/" .. enc(sku), nil,
            quantity and { quantity = tostring(quantity) } or nil)
        if not v then return nil, r, t end
        return H.mapBasket(v)
    end
    function self.checkoutLink(player)
        local v, r, t = call("POST", acct(player) .. "/checkout")
        if not v then return nil, r, t end
        return { url = v.url, orderId = v.orderId, expiresAt = v.expiresAt }
    end
    function self.orderStatus(player, orderId)
        local v, r, t = call("GET", acct(player) .. "/orders/" .. enc(orderId))
        if not v then return nil, r, t end
        return { orderId = orderId, state = v.state or "unknown", updatedAt = v.updatedAt, etaMinutes = v.etaMinutes }
    end
    return self
end

ShopKit.HttpProvider = H
return H
