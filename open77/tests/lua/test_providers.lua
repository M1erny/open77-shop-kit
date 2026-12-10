-- The eddies provider against the open77_transactions stand-in, and the webhook provider against
-- a scripted HTTP answer.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")
F.convars.shop_origin = "0,0,0"
F.convars.shop_provider = "eddies"
F.addPlayer(1, {})
F.tx.mintRules["sys:shop.store"] = true
F.loadResource(RESOURCE_ROOT)
local PL = Shop.World.placement

local function packOf(pid)
    local pm = ShopContent.pickmap
    for _, f in ipairs(pm.facings) do
        if pm.products[f[1]] == pid then return f end
    end
end

local function take(pid, op)
    F.advance(2)
    local f = packOf(pid)
    local d = ({ { 0.8, 0 }, { -0.8, 0 }, { 0, 0.8 }, { 0, -0.8 } })[f[9]]
    F.standAt(1, PL, f[2] + d[1], f[3] + d[2], 0)
    return F.callback(1, "shop:take", pid, op)
end

local function atTill()
    local t = ShopContent.store.tills[1]
    F.standAt(1, PL, t.at[1] + 1.0, t.at[2], 0)
end

T.test("eddies: the items are defined in open77_transactions at start", function()
    T.ok(F.tx.defs.cola_soda and F.tx.defs.cola_soda.weightG == 350, "defined with their weight")
    T.ok(F.logged("eddies: 16 items defined"), "logged")
end)

T.test("eddies: no money in the wallet -> refused in words, nothing moved", function()
    take("cola_soda", "e1")
    atTill()
    local r = F.callback(1, "shop:checkout", "till")
    T.eq(r.provider, "eddies")
    local no = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(no.reason, "insufficient_funds")
    T.match(no.message, "Not enough eddies")
    T.eq(F.tx.commits, nil)
end)

T.test("eddies: paid: money to the till, the goods into the pockets, one operation, ASCII only", function()
    F.tx.seedWallet("cash:ulic1", 100)
    local r = F.callback(1, "shop:checkout", "till")
    local ok = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(ok.ok, true)
    T.match(ok.message, "Paid 4")
    T.eq(F.tx.accounts["cash:ulic1"].balance, 96)
    T.eq(F.tx.accounts["sys:shop.till"].balance, 4)
    T.eq(F.tx.accounts["char:ulic1"].items.cola_soda, 1)
    T.eq(F.tx.lastSpec.kind, "shop.sale")
    T.eq(F.tx.commits, 1)
end)

T.test("eddies: a commit whose answer is lost is asked about, never paid twice", function()
    take("lemon_soda", "e2")
    atTill()
    local r = F.callback(1, "shop:checkout", "till")
    F.tx.faults[1] = "in_doubt_after_apply"
    local ok = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(ok.ok, true, "status() said committed")
    T.eq(F.tx.commits, 2)
    T.eq(F.tx.accounts["cash:ulic1"].balance, 92)
end)

T.test("eddies: the outcome stays unknown -> pending; the next hold settles it with the same operation", function()
    take("water_still", "e3")
    atTill()
    local r = F.callback(1, "shop:checkout", "till")
    F.tx.faults[1] = "in_doubt_after_apply"
    F.tx.statusHeld = true
    local first = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(first.reason, "pending")
    F.tx.statusHeld = nil
    local second = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(second.ok, true)
    T.eq(F.tx.commits, 3, "committed once")
    T.eq(F.tx.accounts["cash:ulic1"].balance, 89)
end)

T.test("eddies: test money with /shop.eddies (its own mint rule)", function()
    F.command("shop.eddies", 0, { "1", "50" })
    T.eq(F.tx.accounts["cash:ulic1"].balance, 89, "no mint rule: refused")
    F.tx.mintRules["sys:shop.testfunds"] = true
    F.command("shop.eddies", 0, { "1", "50" })
    T.eq(F.tx.accounts["cash:ulic1"].balance, 139)
end)

-- ---------------------------------------------------------------------------
-- webhook
-- ---------------------------------------------------------------------------
T.test("webhook: not configured -> the till is offline, nothing sent", function()
    F.convars.shop_provider = "webhook"
    take("rice_ball", "w1")
    atTill()
    local r = F.callback(1, "shop:checkout", "till")
    T.eq(r.reason, "provider_unavailable")
    T.eq(r.detail, "webhook_not_configured")
end)

T.test("webhook: the order goes out as JSON with its idempotency key; the service's ref comes back", function()
    ShopConfig.providers.webhook.url = "https://orders.example.test/open77"
    F.convars.shop_webhook_token = "test-token"
    local seen
    F.httpServe = function(req)
        seen = req
        return { status = 200, body = json.encode({ ok = true, ref = "A-1001", message = "Order A-1001 is ready." }) }
    end
    local r = F.callback(1, "shop:checkout", "till")
    local ok = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(ok.ok, true)
    T.eq(ok.ref, "A-1001")
    T.eq(ok.message, "Order A-1001 is ready.")
    T.eq(seen.method, "POST")
    T.eq(seen.headers.Authorization, "Bearer test-token")
    local body = json.decode(seen.body)
    T.eq(body.type, "order.place")
    T.eq(seen.headers["Idempotency-Key"], body.opId)
    T.eq(body.lines, { { productId = "rice_ball", qty = 1, price = 6 } })
    T.ok(not seen.body:find("lic1", 1, true), "the account goes as a hash, never the license")
end)

T.test("webhook: a refusal is told in the service's words; a 5xx is in doubt and the retry reuses the opId", function()
    take("milk_chocolate", "w2")
    atTill()
    F.httpServe = function() return { status = 200, body = json.encode({ ok = false, reason = "out_of_stock", message = "Sold out, sorry." }) } end
    local r = F.callback(1, "shop:checkout", "till")
    local no = F.callback(1, "shop:confirm", r.orderId, false)
    T.eq(no.reason, "out_of_stock")
    T.eq(no.message, "Sold out, sorry.")
    local r2 = F.callback(1, "shop:checkout", "till")
    local ids = {}
    F.httpServe = function(req) ids[#ids + 1] = json.decode(req.body).opId; return { status = 503, body = "" } end
    T.eq(F.callback(1, "shop:confirm", r2.orderId, false).reason, "pending")
    F.httpServe = function(req) ids[#ids + 1] = json.decode(req.body).opId; return { status = 200, body = '{"ok":true,"ref":"A-7"}' } end
    T.eq(F.callback(1, "shop:confirm", r2.orderId, false).ok, true)
    T.eq(ids[1], ids[2], "the same opId both times")
end)

T.test("no thread raised and nothing non-ASCII reached the ledger", function()
    T.eq(F.errors, {})
end)

return T.finish()
