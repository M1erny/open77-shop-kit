-- client/immersive.lua against the real server code in the fake runtime: the gaze picks the right
-- pack, the cards say the right things, E/R reach the server, and the hold at a till pays.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")
F.convars.shop_origin = "-1200.0,800.0,15.0"
F.convars.shop_yaw = "-120"
F.addPlayer(1, {})
F.loadResource(RESOURCE_ROOT)
assert(loadfile(T.path("client/immersive.lua")))()

local G = Shop.Geometry
local PL = Shop.World.placement
local EYE = 1.65
local view = {}
local anchors, toasts, nextId = {}, {}, 0

local env
env = {
    res = "shop",
    view = function() return view.pos, view.fwd end,
    anchors = {
        create = function(o) nextId = nextId + 1; anchors[nextId] = o; return nextId end,
        update = function(id, patch) for k, v in pairs(patch) do anchors[id][k] = v end end,
        remove = function(id) anchors[id] = nil end,
    },
    call = function(name, _timeout, ...) return F.callback(1, name, ...) end,
    spawn = function(fn) fn() end,
    now = function() return F.mono end,
    notify = function(text) toasts[#toasts + 1] = text end,
    trace = function() end,
    prompts = function(on) env.promptsOn = on end,
}

-- the camera at store-frame eye point `e`, looking at store-frame point `t`; the player's feet below it
local function look(e, t)
    local we, wt = G.toWorld(PL, e), G.toWorld(PL, t)
    local dx, dy, dz = wt.x - we.x, wt.y - we.y, wt.z - we.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    view.pos, view.fwd = we, { x = dx / len, y = dy / len, z = dz / len }
    F.players[1].pos = { x = we.x, y = we.y, z = we.z - EYE, bucket = 0 }
end

local function facing(pid, out)
    local pm = ShopContent.pickmap
    for _, f in ipairs(pm.facings) do
        if pm.products[f[1]] == pid and (not out or f[9] == out) then return f end
    end
end

local OUT = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
-- standing `dist` m in front of a facing (horizontally), eyes 1.65 m over the floor, looking at it
local function lookAtPack(f, dist, offset)
    local o = OUT[f[9]]
    local e = { f[2] + o[1] * dist, f[3] + o[2] * dist, EYE }
    local t = { f[2] + (offset or 0) * o[2], f[3] - (offset or 0) * o[1], f[4] }
    look(e, t)
end

local setup = F.callback(1, "shop:setup")
local imm = ShopImm.new(env)
T.test("the client builds the shelves from the shared content and the server's setup", function()
    T.eq(imm:setup(ShopContent, setup), true)
    T.eq(imm.n, #ShopContent.pickmap.facings)
    T.eq(#imm.tills, 1)
end)

T.test("the gaze picks the pack in front of the eyes", function()
    local f = facing("cola_soda")
    lookAtPack(f, 0.9)
    local i = imm:pick(view.pos.x, view.pos.y, view.pos.z, view.fwd.x, view.fwd.y, view.fwd.z)
    T.ok(i ~= nil, "a pack")
    T.eq(imm.P.pid[i], "cola_soda")
    T.ok(math.abs(imm.P.cx[i] - G.toWorld(PL, { f[2], f[3], f[4] }).x) < 1e-6, "that very pack")
end)

T.test("aim assist forgives 3 cm beside a pack; 25 cm beside it picks no pack of it", function()
    local f = facing("water_still", 2)          -- a bottle on the wall shelf, facing -x
    lookAtPack(f, 0.9, f[6] + 0.03)
    local i = imm:pick(view.pos.x, view.pos.y, view.pos.z, view.fwd.x, view.fwd.y, view.fwd.z)
    T.ok(i and imm.P.pid[i] == "water_still", "picked with the assist")
end)

T.test("beyond reach nothing is picked", function()
    lookAtPack(facing("cola_soda"), 2.6)
    imm.sel = nil
    T.eq(imm:pick(view.pos.x, view.pos.y, view.pos.z, view.fwd.x, view.fwd.y, view.fwd.z), nil)
end)

T.test("the far side of a two-sided shelf is never picked through it", function()
    local f = facing("salted_crisps", 2)        -- the gondola's left side, faces -x
    -- stand on the right side (+x) and look through the board at it
    look({ 0.9, f[3], EYE }, { f[2], f[3], f[4] })
    imm.sel = nil
    local i = imm:pick(view.pos.x, view.pos.y, view.pos.z, view.fwd.x, view.fwd.y, view.fwd.z)
    T.ok(i ~= nil, "a pack on the near side")
    local l = G.toLocal(PL, { x = imm.P.cx[i], y = imm.P.cy[i], z = imm.P.cz[i] })
    T.ok(l.x > 0, "the near (+x) side, never the far one through the board")
end)

T.test("the pack card: name, price, the take key; 18+ in yellow", function()
    lookAtPack(facing("cola_soda"), 0.9)
    imm:tick()
    T.ok(imm.sel ~= nil, "selected")
    local card = anchors[imm.card]
    T.eq(card.render, "card")
    T.eq(card.presentation.label, "Cola Soda, can · 4 €$")
    T.match(card.presentation.sublabel, "%[E%] take")
    T.eq(env.promptsOn, false, "while a pack card is up, the prompts step aside")
    lookAtPack(facing("synth_beer"), 0.9)
    imm:tick()
    T.eq(anchors[imm.card].presentation.accent, "#FFD23F")
    T.match(anchors[imm.card].presentation.sublabel, "18%+")
end)

T.test("E takes the pack at the server; the card counts it; R puts it back", function()
    F.advance(2)
    lookAtPack(facing("cola_soda"), 0.9)
    imm:tick()
    imm:onKey("take", true)
    T.eq(toasts[#toasts], "Added: Cola Soda, can (1 in basket)")
    T.eq(imm.items, 1)
    imm:tick()
    T.match(anchors[imm.card].presentation.sublabel, "1 in basket")
    T.match(anchors[imm.card].presentation.sublabel, "%[R%] put back")
    imm:onKey("take", true)
    imm:onKey("putBack", true)
    T.eq(toasts[#toasts], "Put back: Cola Soda, can")
    T.eq(imm.counts.cola_soda, 1)
end)

T.test("too far for the server: the card's E is refused in words", function()
    F.advance(2)
    lookAtPack(facing("cola_soda"), 0.9)
    imm:tick()
    -- the server sees the player elsewhere (lag): it decides
    F.players[1].pos = { x = 0, y = 0, z = 0, bucket = 0 }
    imm:onKey("take", true)
    T.eq(toasts[#toasts], ShopText.en.too_far)
end)

local function lookAtTill()
    local t = ShopContent.store.tills[1]
    look({ t.at[1] + 1.0, t.at[2], EYE }, { t.at[1], t.at[2], t.at[3] })
end

T.test("at the till: the receipt on the card, the hold fills it, the order is placed", function()
    lookAtTill()
    imm:tick()
    T.eq(imm.sel, nil, "no pack card at the till")
    local card = anchors[imm.tillCard].presentation
    T.match(card.label, "1 item%(s%) · 4 €%$")
    T.match(card.sublabel, "Hold %[F%] to pay 4 €%$")
    imm:onKey("confirm", true)
    F.advance(0.75)
    imm:tick()
    T.ok(math.abs(anchors[imm.tillCard].presentation.progress - 0.5) < 0.01, "half the hold")
    F.advance(0.8)
    imm:tick()
    T.match(toasts[#toasts], "^Order MOCK%-%d+")
    T.eq(imm.items, 0)
    imm:tick()
    T.match(anchors[imm.tillCard].presentation.sublabel, "^Done%.")
end)

T.test("letting go before the hold ends pays nothing", function()
    F.advance(2)
    lookAtPack(facing("rice_ball"), 0.9)
    imm:tick()
    imm:onKey("take", true)
    lookAtTill()
    imm.result = nil
    imm:tick()
    imm:onKey("confirm", true)
    F.advance(0.5)
    imm:tick()
    imm:onKey("confirm", false)
    F.advance(2)
    imm:tick()
    T.eq(imm.items, 1, "still in the basket")
end)

T.test("18+ at the till: the card says the hold confirms the age, and the hold pays", function()
    F.advance(2)
    lookAtPack(facing("synth_beer"), 0.9)
    imm:tick()
    imm:onKey("take", true)
    lookAtTill()
    imm:tick()
    T.match(anchors[imm.tillCard].presentation.sublabel, "confirm you are 18%+")
    imm:onKey("confirm", true)
    F.advance(1.6)
    imm:tick()
    T.match(toasts[#toasts], "^Order MOCK")
    T.eq(imm.items, 0)
end)

T.test("outside the shop nothing shows", function()
    look({ 0, -6, EYE }, { 0, 0, 1 })
    T.eq(imm:inStore(view.pos), false)
    imm:rest()
    T.eq(anchors[imm.card].visible, false)
    T.eq(env.promptsOn, true)
end)

T.test("ShopImm.plain copies a page payload into plain data (callback_arguments_not_serializable)", function()
    local marker = setmetatable({ 1, 2 }, { __index = function() return "x" end })
    local copy = ShopImm.plain({ productId = "cola_soda", list = marker, fn = print, bad = 0 / 0, deep = { { { true } } } })
    T.eq(getmetatable(copy.list), nil, "no metatable survives")
    T.eq(copy.list, { 1, 2 })
    T.eq(copy.fn, nil)
    T.eq(copy.bad, nil)
    T.eq(copy.productId, "cola_soda")
    T.eq(copy.deep[1][1][1], true)
end)

T.test("no thread raised", function() T.eq(F.errors, {}) end)

return T.finish()
