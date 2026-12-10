-- lua5.4 core/provider/lua/provider_test.lua   (run from the kit's root; plain Lua 5.4, no OPEN//77 needed)
package.path = "core/provider/lua/?.lua;" .. package.path
local Provider = require("provider")
local Mock = require("mock_provider")
local Http = require("http_provider")

local passed, failed = 0, 0
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("ok   " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, what) if a ~= b then error((what or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local catalogue = {
    categories = { { id = "drinks" }, { id = "adult", ageRestricted = true } },
    products = {
        { id = "still_water_500", category = "drinks", price = 3, name = { en = "Still water 0.5 l" }, providerSku = "MOCK-1001" },
        { id = "sparkling_water_1500", category = "drinks", price = 4, name = { en = "Sparkling water 1.5 l" }, providerSku = "MOCK-1002" },
        { id = "lager_can_500", category = "adult", price = 6, name = { en = "Lager 500 ml can" }, providerSku = "MOCK-9001" },
        { id = "game_only", category = "drinks", price = 1, name = "Synth-coffee" },
    },
}

local function setup(ageMode)
    local t = 1000000
    local mock = Mock.new(Mock.offersFromCatalogue(catalogue))
    mock.now = function() return t end
    local shop = assert(Provider.withRules(mock, { ageMode = ageMode, now = function() return t end, log = function() end }))
    return mock, shop, function(s) t = t + s end
end
local alex = { id = "acct-1", consent = true }

test("iso time without the os library", function()
    eq(Mock.iso(0), "1970-01-01T00:00:00Z"); eq(Mock.iso(1796932800), "2026-12-10T20:00:00Z")
    eq(Mock.iso(951782400), "2000-02-29T00:00:00Z")
end)

test("offers come only from products with a providerSku", function()
    eq(#Mock.offersFromCatalogue(catalogue), 3)
end)

test("search and product need no account", function()
    local _, shop = setup()
    local found = assert(shop.search({ id = "acct-9", consent = false }, "  water "))
    eq(#found, 2, "found")
    eq(assert(shop.product({ id = "acct-9" }, "MOCK-9001")).ageRestricted, true)
end)

test("consent first, then a link", function()
    local mock, shop = setup()
    local v, r = shop.basketAdd({ id = "acct-1", consent = false }, "MOCK-1001", 1)
    eq(v, nil); eq(r, "consent_required")
    v, r = shop.basketAdd(alex, "MOCK-1001", 1)
    eq(r, "not_linked")
    local link = assert(shop.link(alex))
    eq(link.url:sub(1, 29), "https://example.invalid/link?")
    assert(mock.completeLink("acct-1"))
    local basket = assert(shop.basketAdd(alex, "MOCK-1001", 2))
    eq(basket.itemCount, 2); eq(basket.total.amount, 6)
end)

test("18+ in confirm and deny modes", function()
    for _, mode in ipairs({ "confirm", "deny" }) do
        local mock, shop = setup(mode)
        shop.link(alex); mock.completeLink("acct-1")
        local _, r = shop.basketAdd(alex, "MOCK-9001", 1)
        eq(r, mode == "deny" and "age_restricted" or "age_confirmation_required", mode)
        local b, r2 = shop.basketAdd({ id = "acct-1", consent = true, adultConfirmed = true }, "MOCK-9001", 1)
        if mode == "deny" then eq(r2, "age_restricted") else eq(b.ageRestricted, true) end
    end
end)

test("bad arguments stop before the store", function()
    local _, shop = setup()
    for _, args in ipairs({ { "search", "" }, { "search", ("x"):rep(101) }, { "search", "water", 500 },
        { "basketAdd", "MOCK-1001", 0 }, { "basketAdd", "MOCK-1001", 1.5 }, { "basketAdd", "../x", 1 } }) do
        local _, r = shop[args[1]](alex, args[2], args[3])
        eq(r, "invalid_argument", args[1])
    end
    local _, r = shop.search(nil, "water")
    eq(r, "invalid_argument", "no player")
end)

test("checkout link and the order's progress", function()
    local mock, shop, tick = setup()
    shop.link(alex); mock.completeLink("acct-1")
    shop.basketAdd(alex, "MOCK-1001", 1); shop.basketAdd(alex, "MOCK-1002", 3)
    eq(assert(shop.basketRemove(alex, "MOCK-1002", 1)).itemCount, 3)
    local c = assert(shop.checkoutLink(alex))
    eq(c.url:sub(1, 8), "https://")
    eq(assert(shop.orderStatus(alex, c.orderId)).state, "open")
    mock.pay(c.orderId)
    eq(assert(shop.orderStatus(alex, c.orderId)).state, "paid")
    tick(120)
    eq(assert(shop.orderStatus(alex, c.orderId)).state, "on_the_way")
    tick(600)
    eq(assert(shop.orderStatus(alex, c.orderId)).state, "delivered")
    local _, r = shop.orderStatus({ id = "acct-2", consent = true }, c.orderId)
    eq(r, "not_found")
end)

test("rate limit, unknown reasons, raised errors, plain-http links", function()
    local mock, shop, tick = setup()
    for _ = 1, 30 do shop.search(alex, "water") end
    local _, r, wait = shop.search(alex, "water")
    eq(r, "rate_limited"); assert(wait > 0)
    tick(61)
    mock.failNext("teapot")
    _, r = shop.search(alex, "water")
    eq(r, "unavailable", "unknown reason")
    local broken = mock
    broken.search = function() error("socket hang up") end
    local logged
    local wrapped = Provider.withRules(broken, { log = function(m) logged = m end })
    _, r = wrapped.search(alex, "water")
    eq(r, "unavailable"); assert(logged:find("socket hang up"))
    broken.link = function() return { url = "http://shop.invalid/login" } end
    _, r = wrapped.link(alex)
    eq(r, "unavailable", "plain http link")
    local incomplete, why = Provider.withRules({ id = "x" })
    eq(incomplete, nil); assert(why:find("^incomplete:"))
end)

-- A pretend Open77.http: the http_provider template against canned answers.
local function fakeHttp(routes, log)
    return {
        request = { await = function(o)
            local q = {}
            for k, v in pairs(o.query or {}) do q[#q + 1] = k .. "=" .. v end
            table.sort(q)
            local key = o.method .. " " .. o.url:gsub("^https://api%.shop%.example/v1", "") .. (#q > 0 and ("?" .. table.concat(q, "&")) or "")
            log[#log + 1] = { key = key, o = o }
            local answer = routes[key]
            if type(answer) == "function" then answer = answer(o) end
            if not answer then return { ok = false, status = 404 } end
            if answer.err then return nil, answer.err end
            return answer
        end },
    }
end

test("http template: requests, mapping and failures", function()
    local log = {}
    local routes = {
        ["GET /products?limit=5&q=cola"] = { ok = true, status = 200, json = { items = {
            { sku = "C-1", name = "Cola 330 ml", price = { amount = 1.29, currency = "EUR" }, inStock = true },
            { sku = "B-1", name = "Lager 500 ml", price = { amount = 1.99, currency = "EUR" }, adult = true } } } },
        ["GET /products/C-1"] = { ok = true, status = 200, json = { sku = "C-1", name = "Cola 330 ml", price = { amount = 1.29, currency = "EUR" } } },
        ["GET /products/B-1"] = { ok = true, status = 200, json = { sku = "B-1", name = "Lager", adult = true } },
        ["POST /accounts/acct-1/basket/items"] = function(o) return { ok = true, status = 200, json = { lines = { { sku = o.json.sku, name = "Cola", quantity = o.json.quantity } } } } end,
        ["POST /accounts/acct-1/checkout"] = { ok = true, status = 200, json = { url = "https://pay.shop.example/o/77", orderId = "77" } },
        ["GET /accounts/acct-1/orders/77"] = { ok = true, status = 200, json = { state = "preparing", etaMinutes = 25 } },
        ["GET /accounts/acct-2/basket"] = { ok = false, status = 401 },
        ["POST /accounts/acct-3/basket/items"] = { err = "timeout" },
        ["GET /products?limit=10&q=busy"] = { ok = false, status = 429, headers = { ["retry-after"] = "12" } },
    }
    local store = Http.new({ id = "test", baseUrl = "https://api.shop.example/v1", apiKey = "k", http = fakeHttp(routes, log) })
    local shop = assert(Provider.withRules(store, { log = function() end }))
    local found = assert(shop.search(alex, "cola", 5))
    eq(#found, 2); eq(found[2].ageRestricted, true); eq(found[1].price.amount, 1.29)
    eq(log[1].o.auth.bearer, "k", "api key as bearer")
    local b = assert(shop.basketAdd(alex, "C-1", 2))
    eq(b.itemCount, 2)
    local _, r = shop.basketAdd(alex, "B-1", 1)
    eq(r, "age_confirmation_required")
    eq(assert(shop.checkoutLink(alex)).orderId, "77")
    eq(assert(shop.orderStatus(alex, "77")).state, "preparing")
    _, r = shop.basket({ id = "acct-2", consent = true })
    eq(r, "not_linked", "401")
    _, r = shop.basketAdd({ id = "acct-3", consent = true }, "C-1", 1)
    eq(r, "uncertain", "timeout after a write")
    local _, r2, wait = shop.search(alex, "busy")
    eq(r2, "rate_limited"); eq(wait, 12000)
end)

test("runs in a sandbox without os (as on an OPEN//77 server)", function()
    local saved = os
    os = nil
    Open77 = { time = { unix = function() return 1796932800 end } }
    local ok, err = pcall(function()
        local mock = Mock.new(Mock.offersFromCatalogue(catalogue))
        local shop = assert(Provider.withRules(mock, { log = function() end }))
        shop.link(alex); mock.completeLink("acct-1")
        shop.basketAdd(alex, "MOCK-1001", 1)
        local c = assert(shop.checkoutLink(alex))
        eq(c.expiresAt, "2026-12-10T20:15:00Z")
    end)
    os = saved
    Open77 = nil
    assert(ok, err)
end)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
