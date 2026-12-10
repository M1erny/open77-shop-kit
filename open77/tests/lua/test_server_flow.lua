-- The whole server path in the fake runtime: shelf -> basket -> till -> order (mock provider),
-- with every refusal a player can meet.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")

F.convars.shop_origin = "-1000.0,500.0,20.0"
F.convars.shop_yaw = "30"
F.addPlayer(1, {})
F.addPlayer(2, {})
F.loadResource(RESOURCE_ROOT)

local W = Shop.World
local PL = W.placement

-- the first pack of a product: { x, y, z, out } in the store frame
local function packOf(pid)
    local pm = ShopContent.pickmap
    for _, f in ipairs(pm.facings) do
        if pm.products[f[1]] == pid then return { x = f[2], y = f[3], z = f[4], out = f[9] } end
    end
    error("no pack of " .. pid)
end

-- stand 0.8 m in front of a product's pack, on its open side
local function standBy(id, pid)
    F.advance(2)            -- walking there takes a moment (and keeps under the 10 presses a second)
    local p = packOf(pid)
    local d = ({ { 0.8, 0 }, { -0.8, 0 }, { 0, 0.8 }, { 0, -0.8 } })[p.out]
    F.standAt(id, PL, p.x + d[1], p.y + d[2], 0)
end

local function standAtTill(id)
    local t = ShopContent.store.tills[1]
    F.standAt(id, PL, t.at[1] + 1.0, t.at[2], 0)
end

local function call(id, what, ...) return F.callback(id, "shop:" .. what, ...) end

T.test("the resource starts placed from the convars, with the mock provider ready", function()
    T.eq(PL.source, "convar")
    T.eq(PL.yaw, 30)
    T.ok(F.logged("ready: 16 products"), "the ready line")
    T.ok(F.logged("provider mock %(ready%)"), "mock ready")
    local s = call(1, "setup")
    T.eq(s.placed, true)
    T.eq(s.version, ShopContent.version)
    T.eq(s.keys.take, "E")
    T.ok(s.blip and s.blip.position, "a blip in world space")
end)

T.test("the pedestrian zones follow the placement", function()
    local z = F.zones["shop:store:shell"]
    T.ok(z ~= nil, "the shell zone is registered with open77_pedestrians")
    local w = Shop.Geometry.toWorld(PL, ShopContent.store.pedestrians[1].at)
    T.ok(math.abs(z.x - w.x) < 1e-6 and math.abs(z.y - w.y) < 1e-6, "in world space")
end)

T.test("take: too far from the shelf is refused, in words", function()
    F.standAt(1, PL, 0, -2, 0)
    local r = call(1, "take", "cola_soda", "p1")
    T.eq(r.ok, false)
    T.eq(r.reason, "too_far")
    T.eq(r.message, ShopText.en.too_far)
end)

T.test("take within reach puts one in the basket; the same press twice adds one", function()
    standBy(1, "cola_soda")
    local r = call(1, "take", "cola_soda", "p2")
    T.eq(r.ok, true)
    T.eq(r.basket.items, 1)
    T.eq(r.basket.total, 4)
    local again = call(1, "take", "cola_soda", "p2")
    T.eq(again.basket.items, 1, "the same press id changes nothing twice")
    local r2 = call(1, "take", "cola_soda", "p3")
    T.eq(r2.basket.items, 2)
    T.eq(r2.basket.lines[1], { p = "cola_soda", q = 2 })
end)

T.test("put back takes one out; nothing to put back is refused", function()
    local r = call(1, "putBack", "cola_soda", "p4")
    T.eq(r.ok, true)
    T.eq(r.basket.items, 1)
    local none = call(1, "putBack", "lemon_soda", "p5")
    T.eq(none.reason, "not_in_basket")
end)

T.test("unknown products and bad arguments are refused", function()
    T.eq(call(1, "take", "not_a_product", "p6").reason, "unknown_product")
    T.eq(call(1, "take", { evil = true }, "p7").reason, "unknown_product")
    T.eq(call(1, "take", ("x"):rep(200), "p8").reason, "unknown_product")
end)

T.test("the basket is full at shelves.maxItems", function()
    ShopConfig.shelves.maxItems = 3
    standBy(2, "lemon_soda")
    for i = 1, 3 do T.eq(call(2, "take", "lemon_soda", "f" .. i).ok, true) end
    T.eq(call(2, "take", "lemon_soda", "f4").reason, "basket_full")
    ShopConfig.shelves.maxItems = 25
end)

T.test("the till: too far, then a receipt, then the hold places the order", function()
    T.eq(call(1, "checkout", "till").reason, "too_far_till")
    standAtTill(1)
    local r = call(1, "checkout", "till")
    T.eq(r.ok, true)
    T.eq(r.total, 4)
    T.eq(r.items, 1)
    T.eq(r.lines[1], { n = "Cola Soda, can", q = 1, s = 4 })
    T.eq(r.provider, "mock")
    local done = call(1, "confirm", r.orderId, false)
    T.eq(done.ok, true)
    T.match(done.ref, "^MOCK%-")
    T.eq(done.basket.items, 0, "the basket is empty after the order")
    local published
    for _, e in ipairs(F.published) do if e.name == "shop:orderPlaced" then published = e.args[1] end end
    T.ok(published and published.orderId == r.orderId and published.total == 4, "shop:orderPlaced published")
    local replay = call(1, "confirm", r.orderId, false)
    T.eq(replay.ok, true)
    T.eq(replay.replay, true, "the same hold again places nothing new")
    T.eq(F.ownExports.getOrder(r.orderId).state, "placed")
end)

T.test("an empty basket has nothing to pay", function()
    T.eq(call(1, "checkout", "till").reason, "basket_empty")
end)

T.test("a basket changed after the receipt, and an old receipt, are refused", function()
    standBy(1, "cola_soda")
    call(1, "take", "cola_soda", "c1")
    standAtTill(1)
    local r = call(1, "checkout", "till")
    standBy(1, "cola_soda")
    call(1, "take", "cola_soda", "c2")
    standAtTill(1)
    T.eq(call(1, "confirm", r.orderId, false).reason, "basket_changed")
    local r2 = call(1, "checkout", "till")
    F.advance(301)
    T.eq(call(1, "confirm", r2.orderId, false).reason, "quote_expired")
    T.eq(call(2, "confirm", r2.orderId, false).reason, "unknown_order", "another player's order is not theirs")
    local r3 = call(1, "checkout", "till")
    T.eq(call(1, "confirm", r3.orderId, false).ok, true)
end)

T.test("18+: the hold must confirm the age; deny refuses the take; a hook may veto", function()
    standBy(1, "synth_beer")
    T.eq(call(1, "take", "synth_beer", "a1").ok, true)
    standAtTill(1)
    local r = call(1, "checkout", "till")
    T.eq(r.age18, true)
    T.eq(call(1, "confirm", r.orderId, false).reason, "age_restricted")
    ShopConfig.age.mode = "hook"
    F.veto["shop:ageCheck"] = true
    T.eq(call(1, "confirm", r.orderId, true).reason, "age_denied")
    F.veto["shop:ageCheck"] = nil
    T.eq(call(1, "confirm", r.orderId, true).ok, true)
    ShopConfig.age.mode = "deny"
    standBy(1, "synth_beer")
    T.eq(call(1, "take", "synth_beer", "a2").reason, "age_denied")
    ShopConfig.age.mode = "confirm"
end)

T.test("a provider that refuses: the player reads why, nothing is placed, the basket stays", function()
    ShopConfig.providers.mock.outcome = "fail"
    standBy(1, "rice_ball")
    call(1, "take", "rice_ball", "m1")
    standAtTill(1)
    local r = call(1, "checkout", "till")
    local no = call(1, "confirm", r.orderId, false)
    T.eq(no.reason, "mock_refused")
    T.match(no.message, "refused")
    T.eq(call(1, "basket").basket.items, 1)
    ShopConfig.providers.mock.outcome = "ok"
end)

T.test("an answer in doubt: kept, never placed twice; the next look at the till settles it", function()
    ShopConfig.providers.mock.outcome = "doubt"
    local r = call(1, "checkout", "till")
    local first = call(1, "confirm", r.orderId, false)
    T.eq(first.reason, "pending")
    T.eq(Shop.Till.orders[r.orderId].state, "doubt")
    local again = call(1, "checkout", "till")
    T.eq(again.ok, true)
    T.ok(again.done and again.done.ok, "status() said it was placed: the receipt carries the outcome")
    T.eq(again.done.basket.items, 0)
    local n = 0
    for _ in pairs(Shop.Providers.list.mock.orders) do n = n + 1 end
    T.eq(n, 4, "four orders in this suite, none twice")
    ShopConfig.providers.mock.outcome = "ok"
end)

T.test("a provider that does not exist: the till says it is offline, nothing breaks", function()
    F.convars.shop_provider = "nope"
    standBy(1, "rice_ball")
    call(1, "take", "rice_ball", "u1")
    standAtTill(1)
    T.eq(call(1, "checkout", "till").reason, "provider_unavailable")
    F.convars.shop_provider = nil
end)

T.test("/shop.place stands the store at an admin's feet, unless a convar places it", function()
    F.command("shop.place", 0, { "1" })
    T.ok(F.chat == nil, "console replies print")
    T.eq(F.kvpStore["shop:placement"], nil, "convar placement wins: nothing saved")
    F.convars.shop_origin = nil
    F.players[1].pos = { x = 10, y = 20, z = 5, bucket = 0 }
    F.players[1].heading = -45
    F.command("shop.place", 0, { "1" })
    T.eq(F.kvpStore["shop:placement"].yaw, -45)
    T.eq(W.placement.source, "admin")
    local pushed = F.clientEvents[#F.clientEvents]
    T.eq(pushed.name, "shop:setup")
    T.eq(pushed.args[1].placement.origin, { x = 10, y = 20, z = 5 })
    F.command("shop.unplace", 0, {})
    T.eq(W.placement, nil)
    T.eq(call(1, "take", "cola_soda", "z1").reason, "not_placed")
    T.eq(call(1, "setup").placed, false)
end)

T.test("no thread raised, no error was logged", function()
    T.eq(F.errors, {})
    for _, l in ipairs(F.logs) do T.ok(l.level ~= "error", l.line) end
end)

return T.finish()
