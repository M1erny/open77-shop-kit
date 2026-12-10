-- =============================================================================
-- shop -- client/immersive.lua  (presentation only: the server decides)
-- =============================================================================
-- Shopping without menus:
--
--   gaze   the camera ray against the packs of the pick map (oriented boxes in
--          world space, bucketed on a 1 m grid): the nearest pack the ray enters
--          within REACH whose shelf faces the player. A small ASSIST forgives a
--          near miss; STICK keeps the card from flickering between neighbours.
--   card   ONE native world anchor (Open77.anchors, render "card") moved onto the
--          pack: name and price, the keys, 18+ in yellow, how many are in the
--          basket. Patched only when something on it changes.
--   keys   take (E), put back (R): one callback each, named by a press id so a
--          lost answer asked again changes nothing twice.
--   till   looking at a till asks for a receipt; the card shows the total and
--          "hold F to pay"; the hold's progress fills the card; the server places
--          the order through its provider and the card says what happened, in the
--          server's own words.
--
-- Everything platform-specific comes in through `env` (client/main.lua builds it),
-- so this file runs as it is in the offline tests, against the real server code.
-- The client sandbox has no setmetatable: methods are copied onto each instance.
-- =============================================================================

ShopImm = ShopImm or {}
local M = {}

local RAD = math.pi / 180
local REACH = 2.2          -- m from the eyes to a pack (the server accepts 2.4 m feet to pack)
local ASSIST = 0.04        -- m: a ray this close to a pack still picks it
local STICK = 0.03         -- m: the picked pack keeps the card until the ray leaves it by this much
local CELL = 1.0           -- m: grid cell
local WALK_EPS = 0.02      -- m: a cell the ray passes this close to is walked too
local TILL_SLACK = 0.5     -- m beyond a till's radius
local TILL_COS = math.cos(40 * RAD)
local RECEIPT_AGE = 240    -- s a receipt is shown before it is asked again (the server keeps it 300 s)
local DONE_SHOW = 12       -- s the "Done" card stays
local FAIL_SHOW = 6        -- s a failure stays
local CALL_MS = 10000      -- ms for a shelf or till call
local PAY_MS = 60000       -- ms for the hold's call: a provider may wait on its own service

ShopImm.REACH, ShopImm.ASSIST = REACH, ASSIST

local COLORS = { normal = "#22D8E2", age = "#FFD23F", ok = "#3DDC84", warn = "#FF4D5A" }
local TEXT, BG = "#F2F5F7", "#0B0F14E6"

local function T(self, key) return ShopText.get(self.lang, key) end

-- ---------------------------------------------------------------------------
-- Payload copying (the fix for "callback_arguments_not_serializable")
-- ---------------------------------------------------------------------------
-- Tables decoded from a WebUI page's JSON can carry the bridge's own metatables (array markers)
-- or null sentinels, which Open77.net refuses to send. Every page payload is copied before it goes
-- to the server: strings, finite numbers and booleans are kept, tables are copied without
-- metatables, anything else is dropped, and the depth is capped.
function ShopImm.plain(value, depth)
    depth = depth or 0
    local kind = type(value)
    if kind == "string" or kind == "boolean" then return value end
    if kind == "number" then
        if value ~= value or value == math.huge or value == -math.huge then return nil end
        return value
    end
    if kind ~= "table" or depth > 16 then return nil end
    local copy = {}
    for k, v in pairs(value) do
        if type(k) == "string" or (type(k) == "number" and k % 1 == 0) then copy[k] = ShopImm.plain(v, depth + 1) end
    end
    return copy
end

local function cut(s, max)
    s = tostring(s or "")
    if #s <= max then return s end
    local n = max - 3
    while n > 0 and (s:byte(n + 1) or 0) >= 0x80 and (s:byte(n + 1) or 0) < 0xC0 do n = n - 1 end
    return s:sub(1, n) .. "…"
end

local function text(t, lang)
    if type(t) == "string" then return t end
    if type(t) ~= "table" then return nil end
    return t[lang] or t.en
end

function ShopImm.new(env)
    local self = { env = env, lang = "en", enabled = false, counts = {}, items = 0, total = 0, rev = 0,
        sel = nil, card = nil, cardSig = nil, till = nil, tillCard = nil, tillSig = nil, hold = nil,
        receipt = nil, asking = false, busy = {}, result = nil, seq = 0 }
    for name, fn in pairs(M) do self[name] = fn end
    return self
end

local function toWorld(pl, x, y, z)
    local c, s = math.cos(pl.yaw * RAD), math.sin(pl.yaw * RAD)
    return pl.origin.x + x * c - y * s, pl.origin.y + x * s + y * c, pl.origin.z + z
end

-- content = ShopContent (shared/content.lua); setup = the server's setup answer.
function M:setup(content, setup)
    self:clear()
    self.enabled = false
    if type(content) ~= "table" or type(setup) ~= "table" or type(setup.placement) ~= "table" then return false end
    local pl = setup.placement
    pl = { origin = { x = pl.origin.x, y = pl.origin.y, z = pl.origin.z or 0 }, yaw = pl.yaw or 0 }
    self.placement = pl
    self.lang = setup.lang or "en"
    self.keys = setup.keys or { take = "E", putBack = "R", confirm = "F" }
    self.holdMs = setup.holdMs or 1500
    self.res = self.env.res or "shop"
    self.products = {}
    for _, p in ipairs(content.catalog.products) do self.products[p.id] = p end
    self.footprint = content.store.footprint
    -- tills in world space
    self.tills = {}
    for i, t in ipairs(content.store.tills) do
        local x, y, z = toWorld(pl, t.at[1], t.at[2], t.at[3])
        self.tills[i] = { id = t.id, x = x, y = y, z = z, r = t.radius, name = text(t.name, self.lang) }
    end
    -- packs as parallel arrays (a hot loop reads them every frame)
    local P = { pid = {}, cx = {}, cy = {}, cz = {}, hx = {}, hy = {}, hz = {}, c = {}, s = {}, ox = {}, oy = {},
        ax = {}, ay = {}, az = {}, r = {} }
    local outward = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
    local pc, ps = math.cos(pl.yaw * RAD), math.sin(pl.yaw * RAD)
    local grid, n = {}, 0
    local pm = content.pickmap
    for _, f in ipairs(pm.facings) do
        local pid = pm.products[f[1]]
        if self.products[pid] then
            n = n + 1
            local wx, wy, wz = toWorld(pl, f[2], f[3], f[4])
            local yaw = (pl.yaw + f[8]) * RAD
            local o = outward[f[9]] or { 0, -1 }
            local ox, oy = o[1] * pc - o[2] * ps, o[1] * ps + o[2] * pc
            P.pid[n], P.cx[n], P.cy[n], P.cz[n] = pid, wx, wy, wz
            P.hx[n], P.hy[n], P.hz[n] = f[5], f[6], f[7]
            P.r[n] = math.sqrt(f[5] * f[5] + f[6] * f[6] + f[7] * f[7]) + STICK
            P.c[n], P.s[n] = math.cos(yaw), math.sin(yaw)
            P.ox[n], P.oy[n] = ox, oy
            -- the card sits just above the pack, on its shelf's front edge
            local depth = math.abs(f[6] * (ox * -P.s[n] + oy * P.c[n])) + math.abs(f[5] * (ox * P.c[n] + oy * P.s[n]))
            P.ax[n], P.ay[n], P.az[n] = wx + ox * depth, wy + oy * depth, wz + f[7] + 0.045
            local ex = math.abs(f[5] * P.c[n]) + math.abs(f[6] * P.s[n]) + ASSIST + WALK_EPS
            local ey = math.abs(f[5] * P.s[n]) + math.abs(f[6] * P.c[n]) + ASSIST + WALK_EPS
            for gx = math.floor((wx - ex) / CELL), math.floor((wx + ex) / CELL) do
                for gy = math.floor((wy - ey) / CELL), math.floor((wy + ey) / CELL) do
                    local key = gx * 1048576 + gy
                    local list = grid[key]
                    if not list then list = {}; grid[key] = list end
                    list[#list + 1] = n
                end
            end
        end
    end
    self.P, self.grid, self.n = P, grid, n
    self.stamp, self.mark = {}, 0
    self.enabled = n > 0 or #self.tills > 0
    return self.enabled
end

-- Is a world point inside the shop (its footprint, with a little slack)?
function M:inStore(p)
    local pl, f = self.placement, self.footprint
    if not pl or not p then return false end
    local c, s = math.cos(-pl.yaw * RAD), math.sin(-pl.yaw * RAD)
    local dx, dy = p.x - pl.origin.x, p.y - pl.origin.y
    local x, y, z = dx * c - dy * s, dx * s + dy * c, p.z - pl.origin.z
    return x > f.min[1] - 0.5 and x < f.max[1] + 0.5 and y > f.min[2] - 1.0 and y < f.max[2] + 0.5
        and z > f.min[3] - 1.0 and z < f.max[3] + 1.0
end

-- ---------------------------------------------------------------------------
-- Gaze
-- ---------------------------------------------------------------------------
local function slab(o, d, h, tmin, tmax)
    if d > -1e-9 and d < 1e-9 then
        if o < -h or o > h then return nil end
        return tmin, tmax
    end
    local t1, t2 = (-h - o) / d, (h - o) / d
    if t1 > t2 then t1, t2 = t2, t1 end
    if t1 > tmin then tmin = t1 end
    if t2 < tmax then tmax = t2 end
    if tmin > tmax then return nil end
    return tmin, tmax
end

-- The ray's entry distance into pack i's box (grown by `grow`), or nil.
local function enter(P, i, px, py, pz, fx, fy, fz, grow)
    local dx, dy = px - P.cx[i], py - P.cy[i]
    local c, s = P.c[i], P.s[i]
    local tmin, tmax = slab(dx * c + dy * s, fx * c + fy * s, P.hx[i] + grow, -math.huge, math.huge)
    if not tmin then return nil end
    tmin, tmax = slab(-dx * s + dy * c, -fx * s + fy * c, P.hy[i] + grow, tmin, tmax)
    if not tmin then return nil end
    tmin, tmax = slab(pz - P.cz[i], fz, P.hz[i] + grow, tmin, tmax)
    if not tmin or tmax < 0 then return nil end
    return tmin > 0 and tmin or 0
end

-- The grid cells the ray's shadow crosses on its way to REACH, each once.
function M:cellsAlong(px, py, fx, fy)
    local keys = self.cellKeys
    if not keys then keys = {}; self.cellKeys = keys end
    local dx, dy = fx * REACH, fy * REACH
    local h = CELL / 2 + WALK_EPS
    local n = 0
    for gx = math.floor((math.min(px, px + dx) - WALK_EPS) / CELL), math.floor((math.max(px, px + dx) + WALK_EPS) / CELL) do
        local t0, t1 = slab(px - (gx + 0.5) * CELL, dx, h, 0, 1)
        if t0 then
            for gy = math.floor((math.min(py, py + dy) - WALK_EPS) / CELL), math.floor((math.max(py, py + dy) + WALK_EPS) / CELL) do
                if slab(py - (gy + 0.5) * CELL, dy, h, t0, t1) then
                    n = n + 1
                    keys[n] = gx * 1048576 + gy
                end
            end
        end
    end
    return n
end

-- The pack the camera looks at, or nil.
function M:pick(px, py, pz, fx, fy, fz)
    local P = self.P
    if not P or self.n == 0 then return nil end
    local len = math.sqrt(fx * fx + fy * fy + fz * fz)
    if len < 1e-6 then return nil end
    fx, fy, fz = fx / len, fy / len, fz / len
    self.mark = self.mark + 1
    local mark, stamp = self.mark, self.stamp
    local best, bestT, bestExact = nil, math.huge, false
    local cur = self.sel
    local cells = self:cellsAlong(px, py, fx, fy)
    local keys = self.cellKeys
    for k = 1, cells do
        local list = self.grid[keys[k]]
        if list then
            for _, i in ipairs(list) do
                if stamp[i] ~= mark then
                    stamp[i] = mark
                    local vx, vy, vz = P.cx[i] - px, P.cy[i] - py, P.cz[i] - pz
                    local tc = vx * fx + vy * fy + vz * fz
                    local r = P.r[i]
                    -- cheap first: the ray passes the pack's bounding sphere within reach, and the
                    -- shelf faces the player (rules out the far side of a two-sided shelf)
                    if tc > -r and tc <= REACH + r and vx * vx + vy * vy + vz * vz - tc * tc <= r * r
                        and vx * P.ox[i] + vy * P.oy[i] < 0 then
                        local t = enter(P, i, px, py, pz, fx, fy, fz, ASSIST)
                        if t and t <= REACH and (t <= bestT or not bestExact) then
                            local exact = enter(P, i, px, py, pz, fx, fy, fz, 0) ~= nil
                            if (exact and not bestExact) or (exact == bestExact and (t < bestT or (t == bestT and i < best))) then
                                best, bestT, bestExact = i, t, exact
                            end
                        end
                    end
                end
            end
        end
    end
    if cur and cur ~= best then
        local t = enter(P, cur, px, py, pz, fx, fy, fz, STICK)
        if t and t <= REACH + STICK and not (bestExact and bestT < t - 0.03) then return cur end
    end
    return best
end

-- The till the player stands at and looks towards, or nil (an index into self.tills).
function M:tillAt(px, py, pz, fx, fy, fz)
    local best, bestD = nil, math.huge
    for i, t in ipairs(self.tills or {}) do
        local dx, dy, dz = t.x - px, t.y - py, t.z - pz
        local d2 = dx * dx + dy * dy
        if d2 <= (t.r + TILL_SLACK) ^ 2 and math.abs(dz) < 2.5 then
            local d = math.sqrt(d2 + dz * dz)
            local flen = math.sqrt(fx * fx + fy * fy + fz * fz)
            if d > 1e-3 and flen > 1e-6 and (dx * fx + dy * fy + dz * fz) / (d * flen) >= TILL_COS and d < bestD then
                best, bestD = i, d
            end
        end
    end
    return best
end

-- ---------------------------------------------------------------------------
-- The basket as the server last said it
-- ---------------------------------------------------------------------------
function M:keepBasket(b)
    if type(b) ~= "table" then return end
    local counts = {}
    for _, l in ipairs(b.lines or {}) do counts[l.p] = l.q end
    self.counts, self.items, self.total = counts, b.items or 0, b.total or 0
    if b.rev ~= self.rev then self.receipt = nil end
    self.rev = b.rev or 0
    self.basketView = b
    if self.env.basketChanged then self.env.basketChanged(b) end
end

function M:refreshBasket()
    local res = self.env.call(self.res .. ":basket", CALL_MS)
    if type(res) == "table" and res.ok then self:keepBasket(res.basket) end
end

-- ---------------------------------------------------------------------------
-- Cards
-- ---------------------------------------------------------------------------
function M:keyOf(action)
    local k = self.keys[action]
    if self.env.keyFor then k = self.env.keyFor(action) or k end
    return k or "?"
end

function M:name(pid)
    local p = self.products[pid]
    return p and (text(p.name, self.lang) or pid) or tostring(pid)
end

function M:cardFor(i)
    local pid = self.P.pid[i]
    local p = self.products[pid]
    local label = cut(T(self, "card_price"):format(self:name(pid), p.price), 120)
    local parts = {}
    if self.busy[pid] then
        parts[1] = "…"
    else
        parts[#parts + 1] = T(self, "card_take"):format(self:keyOf("take"))
        local n = self.counts[pid] or 0
        if n > 0 then
            parts[#parts + 1] = T(self, "card_put_back"):format(self:keyOf("putBack"))
            parts[#parts + 1] = T(self, "card_in_basket"):format(n)
        end
    end
    if p.age18 then parts[#parts + 1] = T(self, "card_age") end
    return { label = label, sublabel = cut(table.concat(parts, " · "), 160), key = self:keyOf("take"), color = TEXT,
        accent = p.age18 and COLORS.age or COLORS.normal, background = BG, progress = -1, showDistance = false }
end

local function signature(t)
    return table.concat({ t.label, t.sublabel, t.key, t.accent, string.format("%.3f", t.progress or -1) }, "\1")
end

function M:showCard(i)
    local env, P = self.env, self.P
    local pres = self:cardFor(i)
    local sig = signature(pres) .. "\1" .. i
    if sig == self.cardSig then return end
    self.cardSig = sig
    local pos = { x = P.ax[i], y = P.ay[i], z = P.az[i] }
    if not self.card then
        self.card = env.anchors.create({ position = pos, render = "card", tag = self.res .. ".pack", maxDistance = REACH + 1.5,
            presentation = pres })
    else
        env.anchors.update(self.card, { position = pos, visible = true, presentation = pres })
    end
end

function M:hideCard()
    if self.card and self.cardSig ~= "hidden" then
        self.env.anchors.update(self.card, { visible = false })
        self.cardSig = "hidden"
    end
end

function M:tillCardFor(ti)
    local t = self.tills[ti]
    local now = self.env.now()
    local label, sub, accent, progress = t.name, nil, COLORS.normal, -1
    local result = self.result
    if result and result.till == ti and now < result.untilAt then
        sub, accent = result.text, result.ok and COLORS.ok or COLORS.warn
    elseif self.paying then
        sub = T(self, "till_paying")
    elseif self.items == 0 then
        sub = T(self, "till_empty")
    else
        local r = self.receipt
        if not r or r.till ~= ti then
            sub = T(self, "till_checking")
        else
            label = cut(t.name .. " · " .. T(self, "till_items"):format(r.items) .. " · " .. r.total .. " €$", 120)
            sub = T(self, r.age18 and "till_hold_age" or "till_hold"):format(self:keyOf("confirm"), r.total)
            if r.pending then sub = r.message or T(self, "pending") end
            if r.more then sub = sub .. " · +" .. r.more end
            if self.hold and self.hold.till == ti then
                progress = math.min(1, (now - self.hold.at) * 1000 / self.holdMs)
            end
        end
    end
    return { label = label, sublabel = cut(sub, 190), key = self:keyOf("confirm"), color = TEXT, accent = accent,
        background = BG, progress = progress, showDistance = false }
end

function M:showTill(ti)
    local t = self.tills[ti]
    local pres = self:tillCardFor(ti)
    local sig = signature(pres) .. "\1" .. ti
    if sig == self.tillSig then return end
    self.tillSig = sig
    local pos = { x = t.x, y = t.y, z = t.z + 0.35 }
    if not self.tillCard then
        self.tillCard = self.env.anchors.create({ position = pos, render = "card", tag = self.res .. ".till",
            maxDistance = t.r + 3, presentation = pres })
    else
        self.env.anchors.update(self.tillCard, { position = pos, visible = true, presentation = pres })
    end
end

function M:hideTill()
    if self.tillCard and self.tillSig ~= "hidden" then
        self.env.anchors.update(self.tillCard, { visible = false })
        self.tillSig = "hidden"
    end
end

-- ---------------------------------------------------------------------------
-- Calls (each in its own thread: env.spawn)
-- ---------------------------------------------------------------------------
function M:newOp()
    self.seq = self.seq + 1
    return ("%d-%d"):format(math.floor(self.env.now() * 1000) % 100000000, self.seq)
end

function M:words(res)
    if type(res) ~= "table" then return T(self, "unexpected"):format("no_answer") end
    return res.message or ShopText.reason(self.lang, res.reason) or T(self, "unexpected"):format(tostring(res.reason))
end

function M:take(pid)
    if self.busy[pid] then return end
    self.busy[pid] = true
    local op = self:newOp()
    self.env.spawn(function()
        local res = self.env.call(self.res .. ":take", CALL_MS, pid, op)
        self.busy[pid] = nil
        self.cardSig = nil
        if type(res) == "table" and res.ok then
            self:keepBasket(res.basket)
            self.env.notify(T(self, "toast_added"):format(self:name(pid), self.counts[pid] or 1))
            self.env.trace("take " .. pid .. ": ok")
        else
            self.env.notify(self:words(res))
            self.env.trace("take " .. pid .. ": " .. tostring(type(res) == "table" and res.reason or res))
        end
    end)
end

function M:putBack(pid)
    if self.busy[pid] or (self.counts[pid] or 0) < 1 then return end
    self.busy[pid] = true
    local op = self:newOp()
    self.env.spawn(function()
        local res = self.env.call(self.res .. ":putBack", CALL_MS, pid, op)
        self.busy[pid] = nil
        self.cardSig = nil
        if type(res) == "table" and res.ok then
            self:keepBasket(res.basket)
            self.env.notify(T(self, "toast_removed"):format(self:name(pid)))
        else
            self.env.notify(self:words(res))
        end
    end)
end

-- A receipt for the till the player looks at (asked once per basket and till; kept RECEIPT_AGE s).
function M:wantReceipt(ti)
    if self.asking or self.paying or self.items == 0 then return end
    local r, now = self.receipt, self.env.now()
    if r and r.till == ti and r.rev == self.rev and r.at then
        if r.pending and now - r.at < 5 then return end                -- a payment in doubt: asked every 5 s
        if not r.pending and now - r.at < RECEIPT_AGE then return end
    end
    if r and r.failedAt and now - r.failedAt < 3 then return end
    self.asking = true
    local rev = self.rev
    self.env.spawn(function()
        local res = self.env.call(self.res .. ":checkout", CALL_MS, self.tills[ti].id)
        self.asking = false
        self.tillSig = nil
        if type(res) == "table" and res.ok then
            res.till, res.at, res.rev = ti, self.env.now(), rev
            if res.done then
                -- an order that was in doubt turned out placed
                self:settled(ti, res.done)
                return
            end
            self.receipt = res
        else
            self.receipt = { till = ti, failedAt = self.env.now() }
            if type(res) == "table" and res.reason ~= "basket_empty" then self:showResult(ti, false, self:words(res)) end
        end
    end)
end

function M:showResult(ti, ok, words)
    self.result = { till = ti, ok = ok, text = cut(T(self, ok and "till_done" or "till_failed"):format(words), 190),
        untilAt = self.env.now() + (ok and DONE_SHOW or FAIL_SHOW) }
    self.tillSig = nil
end

function M:settled(ti, res)
    self.receipt = nil
    if res.basket then self:keepBasket(res.basket) end
    self:showResult(ti, true, res.message or T(self, "toast_paid"))
    self.env.notify(res.message or T(self, "toast_paid"))
    self.env.trace("paid: order " .. tostring(res.orderId) .. " ref " .. tostring(res.ref))
end

function M:pay(ti)
    local r = self.receipt
    if not r or r.till ~= ti or self.paying then return end
    self.paying = true
    self.tillSig = nil
    self.env.spawn(function()
        local res
        if r.pending then
            -- the last payment's outcome was not known: the till asks again (the same order, never a new one)
            res = self.env.call(self.res .. ":checkout", CALL_MS, self.tills[ti].id)
            if type(res) == "table" and res.ok and res.done then
                self.paying = false
                return self:settled(ti, res.done)
            end
            if type(res) == "table" and res.ok and res.orderId then r = res end
        end
        res = self.env.call(self.res .. ":confirm", PAY_MS, r.orderId, r.age18 == true)
        self.paying = false
        if type(res) == "table" and res.ok then
            self:settled(ti, res)
        else
            local reason = type(res) == "table" and res.reason or "no_answer"
            if reason == "pending" then
                r.pending, r.message = true, self:words(res)
            else
                self.receipt = nil
            end
            self:showResult(ti, false, self:words(res))
            self.env.notify(self:words(res))
            self.env.trace("pay: " .. tostring(reason))
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Keys and the loop
-- ---------------------------------------------------------------------------
function M:onKey(action, pressed)
    if not self.enabled then return end
    if action == "take" and pressed and self.sel then
        self:take(self.P.pid[self.sel])
    elseif action == "putBack" and pressed and self.sel then
        self:putBack(self.P.pid[self.sel])
    elseif action == "confirm" then
        if pressed and self.till and self.receipt and self.receipt.till == self.till and not self.paying then
            self.hold = { till = self.till, at = self.env.now() }
            self.result = nil
        elseif not pressed then
            self.hold = nil
        end
        self.tillSig = nil
    end
end

-- Does a pack card own the take key now? (client/main.lua suspends this resource's prompts then.)
function M:cardUp() return self.sel ~= nil end

function M:tick()
    if not self.enabled then return end
    local pos, fwd = self.env.view()
    if not pos or not fwd then self:rest(); return end
    local ti = self:tillAt(pos.x, pos.y, pos.z, fwd.x, fwd.y, fwd.z)
    local sel = nil
    if not ti then sel = self:pick(pos.x, pos.y, pos.z, fwd.x, fwd.y, fwd.z) end
    if sel ~= self.sel then
        self.sel = sel
        if self.env.prompts then self.env.prompts(sel == nil) end
    end
    if sel then self:showCard(sel) else self:hideCard() end
    if ti ~= self.till then self.hold = nil end
    self.till = ti
    if ti then
        self:wantReceipt(ti)
        local h = self.hold
        if h and h.till == ti and (self.env.now() - h.at) * 1000 >= self.holdMs then
            self.hold = nil
            self:pay(ti)
        end
        self:showTill(ti)
    else
        self:hideTill()
    end
end

-- Nothing shown (outside the shop, a menu open).
function M:rest()
    if self.sel then
        self.sel = nil
        if self.env.prompts then self.env.prompts(true) end
    end
    self.till, self.hold = nil, nil
    self:hideCard()
    self:hideTill()
end

function M:clear()
    local a = self.env and self.env.anchors
    if a then
        if self.card then pcall(a.remove, self.card) end
        if self.tillCard then pcall(a.remove, self.tillCard) end
    end
    self.card, self.cardSig, self.tillCard, self.tillSig = nil, nil, nil, nil
    self.sel, self.till, self.hold, self.receipt, self.result = nil, nil, nil, nil, nil
end
