-- server/lib/wire.lua: counting as the game client counts, and the guards in front of the wire.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")
F.convars.shop_origin = "0,0,0"
F.addPlayer(1, {})
F.loadResource(RESOURCE_ROOT)
local W = Shop.Wire

T.test("every value counts, object keys do not; depth starts at 1", function()
    local m = W.measure({ a = 1, b = { 1, 2 }, c = "x" })
    T.eq(m.values, 6)
    T.eq(m.depth, 3)
    T.eq(W.measure(1, 2, 3).values, 3, "each argument is a value")
end)

T.test("bytes are the JSON text as the server writes it: UTF-8 as is", function()
    T.eq(W.measure("Żółw").bytes, 2 + 9, "7 bytes of UTF-8 and two quotes, in a frame of 2")
    T.eq(W.measure('a"b').bytes, 2 + 6)
    T.eq(W.measure({ 1, 2 }).bytes, 2 + 5)
end)

T.test("the client's limits: 1,024 values with the frame's 8, depth 8", function()
    local list = {}
    for i = 1, 1016 do list[i] = i end
    T.eq(W.judge(W.measure(list)), "over", "the list and its 1,016 numbers: 1,017 values + 8 > 1,024")
    list[1016] = nil
    T.eq(select(2, W.judge(W.measure(list))), "values", "1,016 values are over the resource's budget of 768 only")
    T.eq(W.judge(W.measure(list)), "budget")
    local deep = { { { { { { { { 1 } } } } } } } }
    T.eq(W.judge(W.measure(deep)), "over", "9 deep")
    T.eq(W.judge(W.measure({ x = 1 })), nil)
    T.eq(W.judge(W.measure(0 / 0)), "over", "NaN cannot be sent")
end)

T.test("fit and page keep a growing list inside a budget", function()
    local list = {}
    for i = 1, 100 do list[i] = { n = "item " .. i, q = i, s = i * 2 } end
    local part, left = W.fit(list, 40)
    T.eq(#part, 10, "4 values per item")
    T.eq(left, 90)
    local page, n, pages = W.page(list, 3, 40)
    T.eq(n, 3)
    T.eq(pages, 10)
    T.eq(page[1].q, 21)
end)

T.test("an answer the game would drop is withheld as answer_too_large, and the log says why", function()
    local real = Shop.World.setupFor
    Shop.World.setupFor = function()
        local big = {}
        for i = 1, 2000 do big[i] = i end
        return { ok = true, big = big }
    end
    local r = F.callback(1, "shop:setup")
    Shop.World.setupFor = real
    T.eq(r.ok, false)
    T.eq(r.reason, "answer_too_large")
    T.ok(F.logged("callback shop:setup answers 2003 values"), "the error names the callback and its counts")
    T.eq(W.seen["answer shop:setup"].over, 1)
end)

T.test("a push the game would drop is not sent", function()
    local before = #F.clientEvents
    local big = {}
    for i = 1, 1100 do big[i] = "x" end
    local sent, why = TriggerClientEvent("shop:setup", 1, big)
    T.eq(sent, false)
    T.eq(why, "payload_too_large")
    T.eq(#F.clientEvents, before, "nothing reached the client")
    T.ok(F.logged("event shop:setup to 1 carries"), "logged")
end)

T.test("trace on: every callback is logged with its size", function()
    F.command("shop.trace", 0, { "on" })
    F.callback(1, "shop:basket")
    T.ok(F.logged("trace shop:basket player=1 %-> ok %(%d+ bytes, %d+ values, depth %d%)"), "the trace line")
    F.command("shop.trace", 0, { "off" })
end)

return T.finish()
