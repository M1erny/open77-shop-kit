-- The biggest answers this resource can give stay inside its budget (75 % of the game client's
-- limits): a full basket of different products, the longest receipt, the setup. Grow the content or
-- an answer, and this fails long before the game would drop a frame.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")
F.convars.shop_origin = "0,0,0"
F.addPlayer(1, {})
F.loadResource(RESOURCE_ROOT)
local W = Shop.Wire

local function within(name, answer)
    local m = W.measure(answer)
    local verdict, limit = W.judge(m)
    T.eq(verdict, nil, ("%s: %d values, depth %d, %d bytes (over: %s)"):format(name, m.values, m.depth, m.bytes, tostring(limit)))
    io.write(("    %-28s %4d values  depth %d  %6d bytes\n"):format(name, m.values, m.depth, m.bytes))
end

-- a basket with the most lines it can have: every product once, up to maxItems, names at their longest
local function fullBasket()
    local account = "license:budget"
    local b = Shop.Basket.get(account, true)
    local n = 0
    for _, p in ipairs(ShopContent.catalog.products) do
        if n >= ShopConfig.shelves.maxItems then break end
        b.order[#b.order + 1] = p.id
        b.qty[p.id] = 1
        n = n + 1
    end
    -- the content has 16 products; a shop with more fills all 25 lines: pad with long fake ids
    for i = n + 1, ShopConfig.shelves.maxItems do
        local id = ("a_product_with_a_long_id_%02d"):format(i)
        b.order[#b.order + 1] = id
        b.qty[id] = 1
    end
    return account
end

T.test("the basket answer with every line filled", function()
    local account = fullBasket()
    local v = Shop.Basket.view(account)
    -- the padded ids are not in the catalogue, so view() skips them: count as if they were
    local lines = {}
    for i = 1, ShopConfig.shelves.maxItems do lines[i] = { p = ("a_product_with_a_long_id_%02d"):format(i), q = 99 } end
    v.lines = lines
    within("basket (25 lines)", { ok = true, basket = v })
    within("take answer", { ok = true, productId = "a_product_with_a_long_id_01", basket = v })
end)

T.test("the longest receipt", function()
    local lines = {}
    for i = 1, ShopConfig.shelves.maxItems do
        lines[i] = { productId = "p" .. i, qty = 9, price = 999, subtotal = 8991, name = ("Ż"):rep(60) }
    end
    local order = { id = "o123456789ab", lines = lines, total = 224775, currency = "eddies", items = 225, age18 = true,
        state = "quoted" }
    local r = Shop.Till.receipt(order, "en", { pending = true, message = ShopText.en.pending })
    T.eq(#r.lines, ShopConfig.till.receiptLines)
    T.eq(r.more, ShopConfig.shelves.maxItems - ShopConfig.till.receiptLines)
    within("receipt (full)", r)
end)

T.test("the setup", function()
    within("setup", Shop.World.setupFor(1))
end)

T.test("every answer the suite produced, as the fake counted it", function()
    for key, s in pairs(F.wireStats) do
        T.ok(s.values <= W.BUDGET.values and s.depth <= W.BUDGET.depth, key)
    end
end)

return T.finish()
