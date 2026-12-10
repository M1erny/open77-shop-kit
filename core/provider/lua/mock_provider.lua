-- =============================================================================
-- open77-shop-kit -- core/provider/lua/mock_provider.lua
-- =============================================================================
-- A pretend store in memory (same behaviour as core/provider/ts/mock-provider.ts):
-- build the in-game ordering flow before you have a real store's API.
--
--   local mock = ShopKit.MockProvider.new(ShopKit.MockProvider.offersFromCatalogue(catalogue))
--   local provider = ShopKit.Provider.withRules(mock, { ageMode = "confirm" })
--
-- Links and checkout pages are on the reserved example.invalid domain: they
-- never reach anybody. Test hooks: mock.completeLink(id), mock.failNext(reason),
-- mock.pay(orderId); mock.now (seconds) and mock.stepSeconds move orders on.
-- =============================================================================

ShopKit = ShopKit or {}
local M = {}

local STEPS = { "open", "paid", "preparing", "on_the_way", "delivered" }

local function text(t)
    if type(t) == "string" then return t end
    if type(t) == "table" then
        if t.en then return t.en end
        for _, v in pairs(t) do return v end
    end
    return ""
end

-- Offers from a kit catalogue (decoded catalogue.json): the products that have a providerSku.
function M.offersFromCatalogue(catalogue, currency)
    local adult = {}
    for _, c in ipairs(catalogue.categories or {}) do
        if c.ageRestricted then adult[c.id] = true end
    end
    local out = {}
    for _, p in ipairs(catalogue.products or {}) do
        if p.providerSku then
            out[#out + 1] = {
                sku = p.providerSku, name = text(p.name),
                price = { amount = tonumber(p.price) or 0, currency = currency or "EUR" },
                ageRestricted = p.ageRestricted == true or p.age18 == true or adult[p.category] == true,
                available = true,
            }
        end
    end
    return out
end

-- Unix seconds -> "2026-12-10T21:00:00Z" without the os library (OPEN//77's sandbox has none).
local function iso(t)
    t = math.floor(t)
    local days, rem = t // 86400, t % 86400
    local z = days + 719468
    local era = z // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local d = doy - (153 * mp + 2) // 5 + 1
    local m = mp < 10 and mp + 3 or mp - 9
    local y = yoe + era * 400 + (m <= 2 and 1 or 0)
    return ("%04d-%02d-%02dT%02d:%02d:%02dZ"):format(y, m, d, rem // 3600, rem % 3600 // 60, rem % 60)
end
M.iso = iso

local function clock()
    if Open77 and Open77.time and Open77.time.unix then return Open77.time.unix() end
    if os and os.time then return os.time() end
    return 0
end

local function urlEncode(s)
    return (tostring(s):gsub("[^%w%-%._~]", function(c) return ("%%%02X"):format(c:byte()) end))
end

function M.new(offers)
    local self = { id = "mock", name = "Mock store (nothing is real)", stepSeconds = 60, now = clock }
    local bySku, order = {}, {}
    for _, o in ipairs(offers) do
        bySku[o.sku] = o
        order[#order + 1] = o.sku
    end
    local linked, pending, baskets, orders = {}, {}, {}, {}
    local nextFailure, count = nil, 0

    local function failing()
        local r = nextFailure
        nextFailure = nil
        return r
    end

    local function view(player)
        local lines, items, amount, restricted = {}, 0, 0, false
        local b = baskets[player.id] or {}
        for _, sku in ipairs(order) do
            local q = b[sku]
            if q then
                local o = bySku[sku]
                lines[#lines + 1] = { sku = sku, name = o.name, quantity = q, price = o.price, ageRestricted = o.ageRestricted }
                items = items + q
                amount = amount + (o.price and o.price.amount or 0) * q
                restricted = restricted or o.ageRestricted
            end
        end
        local total = nil
        if #lines > 0 then total = { amount = math.floor(amount * 100 + 0.5) / 100, currency = lines[1].price.currency } end
        return { lines = lines, itemCount = items, total = total, ageRestricted = restricted }
    end

    function self.failNext(reason) nextFailure = reason end
    function self.completeLink(playerId)
        if not pending[playerId] then return false end
        pending[playerId] = nil
        linked[playerId] = true
        return true
    end
    function self.pay(orderId)
        local o = orders[orderId]
        if not o or o.paidAt then return false end
        o.paidAt = self.now()
        return true
    end

    function self.link(player)
        local r = failing(); if r then return nil, r end
        pending[player.id] = true
        return { url = "https://example.invalid/link?player=" .. urlEncode(player.id) }
    end
    function self.linked(player) return { linked = linked[player.id] == true } end

    function self.search(_, query, limit)
        local r = failing(); if r then return nil, r end
        local out, q = {}, query:lower()
        for _, sku in ipairs(order) do
            local o, all = bySku[sku], true
            for word in q:gmatch("%S+") do
                if not o.name:lower():find(word, 1, true) then all = false break end
            end
            if all then out[#out + 1] = o end
            if #out >= (limit or 10) then break end
        end
        return out
    end
    function self.product(_, sku)
        local r = failing(); if r then return nil, r end
        local o = bySku[sku]
        if not o then return nil, "not_found" end
        return o
    end
    function self.basket(player)
        if not linked[player.id] then return nil, "not_linked" end
        return view(player)
    end
    function self.basketAdd(player, sku, quantity)
        local r = failing(); if r then return nil, r end
        if not linked[player.id] then return nil, "not_linked" end
        if not bySku[sku] then return nil, "not_found" end
        local b = baskets[player.id] or {}
        b[sku] = math.min(99, (b[sku] or 0) + quantity)
        baskets[player.id] = b
        return view(player)
    end
    function self.basketRemove(player, sku, quantity)
        local r = failing(); if r then return nil, r end
        if not linked[player.id] then return nil, "not_linked" end
        local b = baskets[player.id]
        if not b or not b[sku] then return nil, "not_found" end
        local left = quantity and (b[sku] - quantity) or 0
        b[sku] = left > 0 and left or nil
        return view(player)
    end
    function self.checkoutLink(player)
        local r = failing(); if r then return nil, r end
        if not linked[player.id] then return nil, "not_linked" end
        if not baskets[player.id] or next(baskets[player.id]) == nil then return nil, "invalid_argument" end
        count = count + 1
        local id = "MOCK-ORDER-" .. count
        orders[id] = { player = player.id, createdAt = self.now() }
        baskets[player.id] = nil
        return { url = "https://example.invalid/checkout/" .. id, orderId = id,
            expiresAt = iso(self.now() + 15 * 60) }
    end
    function self.orderStatus(player, orderId)
        local o = orders[orderId]
        if not o or o.player ~= player.id then return nil, "not_found" end
        local state = "open"
        if o.paidAt then
            local steps = math.floor((self.now() - o.paidAt) / self.stepSeconds)
            state = STEPS[math.min(#STEPS, 2 + steps)]
        end
        return { orderId = orderId, state = state, updatedAt = iso(self.now()) }
    end
    return self
end

ShopKit.MockProvider = M
return M
