-- =============================================================================
-- shop -- server/main.lua: wiring
-- =============================================================================
-- Lifecycle, the network callbacks (the client asks, the server answers),
-- console commands and the exports other resources can call.
--
-- Callbacks are named "<res>:<what>" (<res> = this folder's name), so two copies
-- of the kit under different names run side by side on one server.
-- `source` is the authenticated player: every handler validates it and decides
-- reach, ownership and prices again on the server.
-- =============================================================================

local R, U, W, B, T, P = Shop.Runtime, Shop.Util, Shop.World, Shop.Basket, Shop.Till, Shop.Providers
local Wire = Shop.Wire
local RES = R.RESOURCE

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------
local started = false

AddEventHandler("onResourceStart", function(name)
    if name ~= RES or started then return end
    started = true
    if not Wire.guardPushes() then R.warn("TriggerClientEvent is missing: pushes to clients are not measured") end
    CreateThread(function()
        W.load()
        P.startAll()
        W.pushSetupAll()
        local ready, why = P.ready()
        R.info(("ready: %d products, %d packs on the shelves, %d till(s), provider %s (%s), content %s"):format(
            #ShopContent.catalog.products, #ShopContent.pickmap.facings, #ShopContent.store.tills, P.chosen(),
            ready and "ready" or ("not ready: " .. tostring(why)), ShopContent.version))
    end)
end)

AddEventHandler("onPlayerReady", function(playerId)
    local id = U.validPlayerId(playerId)
    if id then W.pushSetup(id) end
    if Shop.Pedestrians then CreateThread(Shop.Pedestrians.sync) end
end)

AddEventHandler("onPlayerDisconnected", function(playerId)
    local id = U.validPlayerId(playerId)
    if id then B.forget(id) end
end)

-- ---------------------------------------------------------------------------
-- Network callbacks
-- ---------------------------------------------------------------------------
-- Every answer is measured as the game client counts it (server/lib/wire.lua). Over 1,024 JSON
-- values or 8 deep, the client drops the frame and nobody tells this side: the player's call waits
-- for its timeout. Such an answer is replaced here by an immediate refusal, answer_too_large, and
-- the log names the callback and its counts. The handler HAS run (an order may be placed): only
-- its answer is withheld. Over this resource's budget (75 %), it still goes, with one warning.
local reported = {}

local function outcome(out)
    if type(out) ~= "table" then return type(out) end
    if out.ok ~= false then return "ok" end
    return "refused: " .. tostring(out.reason)
end

local function register(what, fn)
    local name = RES .. ":" .. what
    local ok, why = Open77.net.register(name, function(source, ...)
        local id = U.validPlayerId(source)
        if not id then return { ok = false, reason = "invalid_request" } end
        local res = table.pack(pcall(fn, id, ...))
        local out = res[2]
        if not res[1] then
            R.error("callback " .. name .. " failed: " .. tostring(out))
            out = { ok = false, reason = "internal_error", message = ShopText.reason(R.language(id), "internal_error") }
        end
        local m = Wire.measure(out)
        Wire.note("answer", name, m)
        local verdict, limit = Wire.judge(m)
        if verdict == "over" then
            R.error(("callback %s answers %s, over the %s limit: %s. The handler ran; its answer is withheld as "
                .. "answer_too_large"):format(name, Wire.describe(m), limit, Wire.limitsText()))
            out = { ok = false, reason = "answer_too_large", message = ShopText.reason(R.language(id), "answer_too_large") }
        elseif verdict == "budget" and not reported[name] then
            reported[name] = true
            R.warn(("callback %s answers %s, over this resource's budget (%s): it still arrives, make it smaller")
                :format(name, Wire.describe(m), limit))
        end
        R.trace(("%s player=%d -> %s (%d bytes, %d values, depth %d)"):format(name, id, outcome(out), m.bytes, m.values, m.depth))
        return out
    end)
    if not ok then R.error("cannot register callback " .. name .. ": " .. tostring(why)) end
end

register("setup", function(id) return W.setupFor(id) end)
register("basket", function(id) return B.answer(id) end)
register("take", function(id, productId, opId) return B.take(id, productId, opId) end)
register("putBack", function(id, productId, opId) return B.putBack(id, productId, opId) end)
register("checkout", function(id, tillId) return T.checkout(id, tillId) end)
register("confirm", function(id, orderId, ageConfirmed) return T.confirm(id, orderId, ageConfirmed == true) end)

-- ---------------------------------------------------------------------------
-- Console and admin commands (restricted: ACL command.<name>)
-- ---------------------------------------------------------------------------
local function reply(source, text)
    if source == 0 or not U.validPlayerId(source) then return print(text) end
    if Open77.chat and Open77.chat.send then
        pcall(Open77.chat.send, source, { author = RES, text = text })
    else
        R.notify(source, "info", text)
    end
end

-- /<res>.place: stand on the street at the entrance, facing into the shop. Prints the four numbers
-- for the convars and for ncwe-headless --at. From the console: <res>.place <playerId>.
RegisterCommand(RES .. ".place", function(source, args)
    local id = U.validPlayerId(source) or U.validPlayerId(args and args[1])
    if not id then return reply(source, RES .. ".place <playerId> (console), or /" .. RES .. ".place in game") end
    CreateThread(function()
        local placed, why = W.adminPlace(id)
        if not placed then return reply(source, RES .. ".place: " .. tostring(why)) end
        local o = placed.origin
        reply(source, ("%s.place: origin %.2f,%.2f,%.2f yaw %.1f  (convars %s_origin \"%.2f,%.2f,%.2f\" %s_yaw \"%.1f\"; "
            .. "store.env STORE_X=%.2f STORE_Y=%.2f STORE_Z=%.2f STORE_YAW=%.1f)"):format(RES, o.x, o.y, o.z, placed.yaw,
            RES, o.x, o.y, o.z, RES, placed.yaw, o.x, o.y, o.z, placed.yaw))
    end)
end, true)

RegisterCommand(RES .. ".unplace", function(source)
    CreateThread(function() W.adminUnplace(); reply(source, RES .. ".unplace: done") end)
end, true)

RegisterCommand(RES .. ".status", function(source)
    CreateThread(function()
        local ready, why = P.ready()
        local pl = W.placement
        local lines = {
            ("placement: %s"):format(pl and ("%s %.2f,%.2f,%.2f yaw %.1f"):format(pl.source, pl.origin.x, pl.origin.y,
                pl.origin.z, pl.yaw) or "NOT PLACED"),
            ("content %s: %d products, %d packs, %d till(s)"):format(ShopContent.version, #ShopContent.catalog.products,
                #ShopContent.pickmap.facings, #ShopContent.store.tills),
            ("provider: %s (%s); available: %s"):format(P.chosen(), ready and "ready" or ("NOT READY: " .. tostring(why)),
                table.concat(P.names(), ", ")),
            ("baskets: %d, orders: %d, trace %s"):format(U.count(B.baskets), U.count(T.orders), R.tracing() and "on" or "off"),
        }
        for _, l in ipairs(lines) do reply(source, RES .. ".status " .. l) end
    end)
end, true)

-- <res>.trace on|off: every callback and how it ended in the server log; the clients print their
-- side into the game's log (red4ext/logs/open77-*.log). Console only.
RegisterCommand(RES .. ".trace", function(source, args)
    if U.validPlayerId(source) then return reply(source, RES .. ".trace: console only") end
    R.traceOn = (args and args[1]) ~= "off"
    W.pushSetupAll()
    reply(source, RES .. ".trace: " .. (R.traceOn and "on" or "off"))
end, true)

-- <res>.wire: the biggest answer of each callback and push since the start, against the client's limits.
RegisterCommand(RES .. ".wire", function(source)
    local C, Bd = Wire.CLIENT, Wire.BUDGET
    local keys = {}
    for k in pairs(Wire.seen) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return Wire.seen[a].values > Wire.seen[b].values end)
    reply(source, ("%s.wire: the client drops a frame over %d values or %d deep; this resource's budget is %d values, depth %d, %d bytes")
        :format(RES, C.values, C.depth, Bd.values, Bd.depth, Bd.bytes))
    for _, k in ipairs(keys) do
        local s = Wire.seen[k]
        reply(source, ("  %-28s %5d values  depth %d  %6d bytes  %4d calls  %s%s"):format(k, s.values, s.depth, s.bytes,
            s.calls, Wire.judge(s) or "ok", s.over > 0 and (" (" .. s.over .. " refused)") or ""))
    end
end, true)

-- <res>.eddies <playerId> <amount>: test money (eddies provider only; needs the testfunds mint rule).
RegisterCommand(RES .. ".eddies", function(source, args)
    local id, amount
    if U.validPlayerId(source) then id, amount = source, tonumber(args and args[1])
    else id, amount = U.validPlayerId(args and args[1]), tonumber(args and args[2]) end
    amount = amount and math.tointeger(math.floor(amount)) or nil
    if not id or not amount or amount < 1 or amount > 100000 then
        return reply(source, RES .. ".eddies <playerId> <1..100000>")
    end
    if not Shop.Eddies then return reply(source, RES .. ".eddies: the eddies provider is not loaded") end
    CreateThread(function()
        local receipt, why = Shop.Eddies.fund(id, amount)
        if not receipt then
            return reply(source, ("%s.eddies: refused (%s)%s"):format(RES, tostring(why), why == "mint_denied" and
                (" -- add: tunable.set open77_transactions mint2 %s sys:%s.testfunds money 100000"):format(RES, RES) or ""))
        end
        R.notify(id, "info", ("+%d €$ (test)"):format(amount))
        reply(source, ("%s.eddies: %d to player %d"):format(RES, amount, id))
    end)
end, true)

-- ---------------------------------------------------------------------------
-- Exports (server to server)
-- ---------------------------------------------------------------------------
-- The catalogue: { products = { { id, name, price, category, age18 } }, currency }. Never yields.
exports("getCatalog", function(lang)
    local out = {}
    for _, p in ipairs(ShopContent.catalog.products) do
        out[#out + 1] = { id = p.id, name = U.text(p.name, lang or ShopConfig.language), price = p.price,
            category = p.category, age18 = p.age18 == true }
    end
    return { products = out, currency = ShopContent.catalog.currency }
end)

-- A till in world space: { position, radius }, or nil, reason.
exports("getTill", function(tillId)
    local t = W.till(tillId or ShopContent.store.tills[1].id)
    if not t then return nil, "unknown_till" end
    if not W.isPlaced() then return nil, "not_placed" end
    return { position = W.toWorld(t.at), radius = t.radius }
end)

exports("isPlaced", function() return W.isPlaced() end)

-- An order summary (no account, no personal data): { id, state, ref, total, currency, items }.
exports("getOrder", function(orderId)
    if type(orderId) ~= "string" then return nil, "invalid_order" end
    local o = T.order(orderId)
    if not o then return nil, "unknown_order" end
    return o
end)
