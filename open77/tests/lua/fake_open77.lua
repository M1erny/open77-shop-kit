-- =============================================================================
-- A fake OPEN//77 server runtime for offline tests (plain Lua 5.4; io/os are fine
-- here, never in the resource). It provides the natives the shop calls, with the
-- shapes the platform documents and the live game showed:
--
--   scheduler   CreateThread / Wait / SetTimeout on a virtual clock
--   events      AddEventHandler / TriggerEvent / RegisterNetEvent / TriggerClientEvent
--               (recorded) / TriggerCancellableEvent (F.veto names events to veto)
--   callbacks   Open77.net.register, invoked by F.callback as a client would
--   http        Open77.http.request.await -> F.httpServe(request) (a test sets it)
--   players     Open77.players.*, GetPlayerIdentifierByType
--   exports     exports(), Open77.exports.call / callSync; a stand-in for
--               open77_transactions (F.tx) and open77_pedestrians (F.zones)
--   kvp, convars, notifications, chat, json
--
-- THE WIRE: every callback answer and every push is measured as the GAME CLIENT
-- reads it (independently of server/lib/wire.lua: a mistake in one shows in the
-- other). Over 1,024 values or 8 deep, the game drops the frame: here the test
-- fails where it happens. Learned the hard way: an offline suite that did not
-- count hid an answer the live game dropped every time.
-- =============================================================================

local F = {}
F.resourceName = "shop"
F.unix, F.mono = 1793800000.0, 1000.0
F.logs, F.published, F.clientEvents, F.notifications = {}, {}, {}, {}
F.handlers, F.callbacks, F.commands, F.ownExports = {}, {}, {}, {}
F.players, F.convars, F.kvpStore, F.resources = {}, {}, {}, {}
F.resourceStates = { open77_transactions = "running", open77_interactions = "running", open77_notifications = "running",
    open77_pedestrians = "running" }
F.veto = {}
F.errors = {}
F.wireStats = {}

local JSON = dofile(TEST_DIR .. "/json.lua")
_G.json = JSON

local queue = {}
local function log(level, line) F.logs[#F.logs + 1] = { level = level, line = line } end

-- ---------------------------------------------------------------------------
-- Scheduler
-- ---------------------------------------------------------------------------
local function spawn(fn, label, ...)
    local args = table.pack(...)
    local co = coroutine.create(function() return fn(table.unpack(args, 1, args.n)) end)
    queue[#queue + 1] = { co = co, wake = F.mono, label = label or "thread" }
    return co
end

function F.step()
    if #queue == 0 then return false end
    table.sort(queue, function(a, b) return a.wake < b.wake end)
    local item = table.remove(queue, 1)
    if item.wake > F.mono then
        F.unix = F.unix + (item.wake - F.mono)
        F.mono = item.wake
    end
    local ok, res = coroutine.resume(item.co)
    if not ok then
        F.errors[#F.errors + 1] = tostring(res) .. "\n" .. debug.traceback(item.co)
        io.write("  [fake runtime] thread error: ", tostring(res), "\n")
    elseif coroutine.status(item.co) == "suspended" then
        local ms = type(res) == "number" and res or 0
        queue[#queue + 1] = { co = item.co, wake = F.mono + math.max(ms, 1) / 1000, label = item.label }
    end
    return true
end

function F.run(maxSteps)
    local n = 0
    while F.step() do
        n = n + 1
        if n > (maxSteps or 100000) then error("scheduler did not settle") end
    end
end

function F.advance(seconds) F.mono = F.mono + seconds; F.unix = F.unix + seconds end

function F.inThread(fn, ...)
    local box, args = {}, table.pack(...)
    spawn(function() box.r = table.pack(fn(table.unpack(args, 1, args.n))); box.done = true end, "inThread")
    F.run()
    assert(box.done, "thread did not finish")
    return table.unpack(box.r, 1, box.r.n)
end

_G.CreateThread = function(fn) spawn(fn, "CreateThread") end
_G.Wait = function(ms) coroutine.yield(ms or 0) end
_G.SetTimeout = function(ms, fn) spawn(function() Wait(ms); fn() end, "timeout") return #queue end
_G.GetGameTimer = function() return math.floor(F.mono * 1000) end
_G.GetCurrentResourceName = function() return F.resourceName end
_G.GetResourceState = function(name) return F.resourceStates[name] or "missing" end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------
_G.AddEventHandler = function(name, fn)
    F.handlers[name] = F.handlers[name] or {}
    table.insert(F.handlers[name], fn)
    return #F.handlers[name]
end
_G.RegisterNetEvent = function(name, fn) if fn then AddEventHandler(name, fn) end return true end
_G.TriggerEvent = function(name, ...)
    F.published[#F.published + 1] = { name = name, args = table.pack(...) }
    for _, fn in ipairs(F.handlers[name] or {}) do spawn(fn, "event:" .. name, ...) end
    return true
end
_G.TriggerClientEvent = function(name, target, ...)
    local args = table.pack(...)
    F.wireCheck("push", name, args)
    F.clientEvents[#F.clientEvents + 1] = { name = name, target = target, args = args }
    return true
end
_G.TriggerCancellableEvent = function(name, ...)
    F.published[#F.published + 1] = { name = name, args = table.pack(...) }
    local cancelled = F.veto[name] == true
    return { await = function() return cancelled end }
end
_G.RegisterCommand = function(name, fn, restricted) F.commands[name] = { fn = fn, restricted = restricted } return true end
_G.GetConvar = function(name, default) local v = F.convars[name]; if v == nil then return default end return v end
_G.exports = setmetatable({}, {
    __call = function(_, name, fn) F.ownExports[name] = fn; return true end,
})

-- ---------------------------------------------------------------------------
-- Players
-- ---------------------------------------------------------------------------
function F.addPlayer(id, p)
    p.id = id
    p.pos = p.pos or { x = 0, y = 0, z = 0, bucket = 0 }
    p.license = p.license or ("lic" .. id)
    F.players[id] = p
    return p
end

local function player(id)
    if math.type(id) ~= "integer" then id = math.tointeger(tonumber(id)) end
    if not id or id < 1 then error("id must be positive", 0) end      -- the real native raises too
    return F.players[id]
end

_G.GetPlayerIdentifierByType = function(id, kind)
    local p = player(id)
    if not p then return nil, "player_not_found" end
    if kind == "license" then return p.license end
    return p.userId
end

-- ---------------------------------------------------------------------------
-- open77_transactions stand-in (the documented export surface; ASCII-only, see ledgerAscii)
-- ---------------------------------------------------------------------------
local TX = { defs = {}, accounts = {}, ops = {}, faults = {}, mintRules = {} }
F.tx = TX

-- NOT the platform's rule: the shop's own. The coordinator writes ids, kinds and memos raw into SQL
-- tables; on a database that is not utf8mb4 one non-ASCII letter fails the commit (SQL 1366). The
-- memory stand-in would never notice, so any byte above ASCII handed to the ledger fails the test.
function F.ledgerAscii(what, ...)
    local function walk(v, path, depth)
        if type(v) == "string" then
            local at = v:find("[\128-\255]")
            if at then
                local msg = ("non-ASCII byte given to the ledger: %s %s = %q"):format(what, path, v)
                F.errors[#F.errors + 1] = msg
                error(msg, 0)
            end
        elseif type(v) == "table" and depth < 8 then
            for k, x in pairs(v) do walk(k, path .. ".<key>", depth + 1); walk(x, path .. "." .. tostring(k), depth + 1) end
        end
    end
    local args = table.pack(...)
    for i = 1, args.n do walk(args[i], "#" .. i, 0) end
end

function TX.seedWallet(id, balance) TX.accounts[id] = { kind = "wallet", balance = balance } end

local function weight(a)
    local g = 0
    for item, n in pairs(a.items) do g = g + (TX.defs[item] and TX.defs[item].weightG or 0) * n end
    return g
end

local function checkLines(lines)
    local money = {}
    for _, l in ipairs(lines) do
        if l.money then
            if not l.from:match("^sys:") then
                local a = TX.accounts[l.from]
                if not a then return nil, "insufficient_funds" end
                money[l.from] = (money[l.from] or 0) + l.money
                if (a.balance or 0) < money[l.from] then return nil, "insufficient_funds" end
            elseif not TX.mintRules[l.from] then
                return nil, "mint_denied"
            end
        else
            if not TX.defs[l.item] then return nil, "unknown_item" end
            if l.from:match("^sys:") and not TX.mintRules[l.from] then return nil, "mint_denied" end
            local b = TX.accounts[l.to]
            if not b then return nil, "unknown_account" end
            if b.capacityG and weight(b) + (TX.defs[l.item].weightG or 0) * l.count > b.capacityG then return nil, "capacity_exceeded" end
        end
    end
    return true
end

local function applyLines(lines)
    for _, l in ipairs(lines) do
        if l.money then
            if not l.from:match("^sys:") then TX.accounts[l.from].balance = TX.accounts[l.from].balance - l.money end
            TX.accounts[l.to] = TX.accounts[l.to] or { kind = "wallet", balance = 0 }
            TX.accounts[l.to].balance = (TX.accounts[l.to].balance or 0) + l.money
        else
            local b = TX.accounts[l.to]
            b.items[l.item] = (b.items[l.item] or 0) + l.count
        end
    end
end

local fakeTx = {}
function fakeTx.health() return { ready = true, phase = "ready" } end
function fakeTx.define(items)
    F.ledgerAscii("define", items)
    local n = 0
    for id, d in pairs(items) do TX.defs[id] = d; n = n + 1 end
    return n, 0, {}
end
function fakeTx.account(playerId, ns)
    local p = F.players[math.tointeger(tonumber(playerId)) or -1]
    if not p then return nil, "invalid_player" end
    return ns .. ":u" .. p.license
end
function fakeTx.read(id)
    Wait(1)
    local a = TX.accounts[id]
    if not a then return nil, "unknown_account" end
    if a.kind == "wallet" then return { id = id, balance = a.balance } end
    local items = {}
    for k, v in pairs(a.items) do items[k] = v end
    return { id = id, items = items, capacityG = a.capacityG }
end
function fakeTx.open(id, props)
    F.ledgerAscii("open", id, props)
    Wait(1)
    TX.accounts[id] = TX.accounts[id] or { kind = "container", items = {}, capacityG = props.capacityG }
    return { id = id }
end
function fakeTx.reserve(spec)
    F.ledgerAscii("reserve", spec)
    Wait(1)
    local op = TX.ops[spec.opId]
    if op and op.state == "committed" then return nil, "already_committed", { receipt = op.receipt } end
    if op and op.state == "reserved" then return { opId = spec.opId, state = "reserved" } end
    local ok, why = checkLines(spec.lines)
    if not ok then return nil, why end
    TX.ops[spec.opId] = { state = "reserved", spec = spec }
    TX.lastSpec = spec
    return { opId = spec.opId, state = "reserved" }
end
function fakeTx.commit(opId)
    F.ledgerAscii("commit", opId)
    Wait(1)
    local op = TX.ops[opId]
    if not op then return nil, "unknown_operation" end
    if op.state == "committed" then return { opId = opId, replay = true } end
    if op.state ~= "reserved" then return nil, op.state end
    local ok, why = checkLines(op.spec.lines)
    if not ok then op.state = "failed"; return nil, why end
    applyLines(op.spec.lines)
    op.state, op.receipt = "committed", { opId = opId }
    TX.commits = (TX.commits or 0) + 1
    if TX.faults[1] == "in_doubt_after_apply" then
        table.remove(TX.faults, 1)
        return nil, "in_doubt"
    end
    return op.receipt
end
function fakeTx.cancel(opId, reason)
    F.ledgerAscii("cancel", opId, reason)
    local op = TX.ops[opId]
    if op and op.state == "reserved" then op.state = "cancelled"; return true end
    return nil, "unknown_operation"
end
function fakeTx.status(opId)
    Wait(1)
    local op = TX.ops[opId]
    if not op then return { state = "unknown" } end
    if TX.statusHeld then return { state = "in_doubt" } end
    return { state = op.state, receipt = op.receipt }
end
function fakeTx.transfer(spec)
    local held, why = fakeTx.reserve(spec)
    if not held then return nil, why end
    return fakeTx.commit(spec.opId)
end
F.resources.open77_transactions = fakeTx

F.zones = {}
F.resources.open77_pedestrians = {
    exclude = function(key, zone) F.zones[key] = zone; return true end,
    unexclude = function(key) F.zones[key] = nil; return true end,
}

-- ---------------------------------------------------------------------------
-- The Open77 namespace (server side)
-- ---------------------------------------------------------------------------
_G.Open77 = {
    log = {
        debug = function(l) log("debug", l) end, info = function(l) log("info", l) end,
        warn = function(l) log("warn", l) end, error = function(l) log("error", l) end,
    },
    time = { unix = function() return F.unix end, monotonic = function() return F.mono end },
    resource = { state = function(name) return F.resourceStates[name] or "missing" end },
    convars = { get = function(name, default) return GetConvar(name, default) end },
    exports = {
        call = function(resource, name, ...)
            local args = table.pack(...)
            local res = F.resources[resource]
            if not res or F.resourceStates[resource] ~= "running" then return nil, "export_resource_unavailable" end
            if not res[name] then return nil, "export_not_found" end
            return { await = function() return res[name](table.unpack(args, 1, args.n)) end }
        end,
        callSync = function(resource, name, ...)
            local res = F.resources[resource]
            if not res or F.resourceStates[resource] ~= "running" then error("export_resource_unavailable") end
            if not res[name] then error("export_not_found") end
            return res[name](...)
        end,
    },
    net = { register = function(name, fn) F.callbacks[name] = fn; return true end },
    http = {
        request = {
            await = function(opts)
                F.httpRequests = F.httpRequests or {}
                F.httpRequests[#F.httpRequests + 1] = opts
                Wait(5)
                if not F.httpServe then return nil, "connection_failed" end
                return F.httpServe(opts)
            end,
        },
    },
    players = {
        all = function() local ids = {}; for id in pairs(F.players) do ids[#ids + 1] = id end; table.sort(ids); return ids end,
        name = function(id) local p = player(id); return p and (p.name or ("player" .. id)) end,
        identifier = function(id) local p = player(id); return p and p.userId end,
        position = function(id) local p = player(id); if not p then return nil end
            return { x = p.pos.x, y = p.pos.y, z = p.pos.z, bucket = p.pos.bucket or 0 } end,
        isDead = function(id) local p = player(id); if not p then return nil, "player_not_found" end return p.dead == true end,
        get = function(id) local p = player(id); if not p then return nil, "player_not_found" end
            return { playerId = id, heading = p.heading or 0, position = p.pos } end,
    },
    notifications = { send = function(id, def) F.notifications[#F.notifications + 1] = { target = id, def = def }; return true end },
    kvp = {
        get = function(k, d) local v = F.kvpStore[k]; if v == nil then return d end return v end,
        set = function(k, v) F.kvpStore[k] = v; return true end,
        delete = function(k) F.kvpStore[k] = nil; return true end,
    },
    chat = { send = function(id, msg) F.chat = F.chat or {}; F.chat[#F.chat + 1] = { target = id, msg = msg }; return true end },
}

-- ---------------------------------------------------------------------------
-- The wire, counted as the game client counts it (no exemptions)
-- ---------------------------------------------------------------------------
F.WIRE = { args = 29, client = { values = 1024, overhead = 8, depth = 8, bytes = 48 * 1024, string = 16 * 1024 } }

local function stringBytes(v)
    local n = 2
    for i = 1, #v do
        local b = v:byte(i)
        if b == 0x22 or b == 0x5C or b == 8 or b == 9 or b == 10 or b == 12 or b == 13 then n = n + 2
        elseif b < 0x20 then n = n + 6 else n = n + 1 end
    end
    return n
end

local function size(v, depth, c)
    c.values = c.values + 1
    if depth > c.depth then c.depth = depth end
    local t = type(v)
    if t == "nil" then return 4 end
    if t == "boolean" then return v and 4 or 5 end
    if t == "number" then
        assert(v == v and v ~= math.huge and v ~= -math.huge, "not serializable: a number that is not finite")
        return #string.format(math.type(v) == "integer" and "%d" or "%.14g", v)
    end
    if t == "string" then if #v > c.string then c.string = #v end return stringBytes(v) end
    assert(t == "table", "not serializable: a " .. t)
    assert(depth <= 64, "not serializable: nested deeper than 64 (a cycle?)")
    local n, entries, array = 2, 0, #v > 0
    for k, x in pairs(v) do
        entries = entries + 1
        if not array then n = n + stringBytes(tostring(k)) + 1 end
        n = n + size(x, depth + 1, c)
    end
    return n + math.max(0, entries - 1)
end

function F.wireMeasure(values)
    local c, bytes = { values = 0, depth = 0, string = 0 }, 2
    for i = 1, values.n do bytes = bytes + size(values[i], 1, c) + (i > 1 and 1 or 0) end
    return { values = c.values, depth = c.depth, bytes = bytes, string = c.string }
end

function F.wireCheck(what, name, values)
    local m = F.wireMeasure(values)
    if what == "arguments" then
        assert(values.n <= F.WIRE.args, ("arguments of %s: %d values, a callback carries %d"):format(name, values.n, F.WIRE.args))
    else
        local C = F.WIRE.client
        assert(m.values + C.overhead <= C.values, ("%s of %s: %d values: the game client drops a frame over %d"):format(
            what, name, m.values, C.values - C.overhead))
        assert(m.depth <= C.depth, ("%s of %s: nested %d deep: the game client drops a frame deeper than %d"):format(what, name, m.depth, C.depth))
        assert(m.bytes <= C.bytes, ("%s of %s: %d bytes: the server refuses a frame over %d"):format(what, name, m.bytes, C.bytes))
    end
    local key = what .. " " .. name
    local s = F.wireStats[key] or { values = 0, depth = 0, bytes = 0, calls = 0 }
    F.wireStats[key] = s
    s.calls = s.calls + 1
    for _, k in ipairs({ "values", "depth", "bytes" }) do if m[k] > s[k] then s[k] = m[k] end end
    return m
end

-- Invokes a server callback as the client of `playerId` would, with the wire checked both ways.
function F.callback(playerId, name, ...)
    local fn = assert(F.callbacks[name], "no callback " .. name)
    F.wireCheck("arguments", name, table.pack(...))
    local answer = table.pack(F.inThread(fn, playerId, ...))
    F.wireCheck("answer", name, answer)
    return table.unpack(answer, 1, answer.n)
end

-- Runs a console command (source 0) or a player's (source = id).
function F.command(name, source, args)
    local c = assert(F.commands[name], "no command " .. name)
    c.fn(source or 0, args or {}, name)
    F.run()
end

-- Loads the manifest's shared scripts, then its server scripts, in order; then starts the resource.
function F.loadResource(root, start)
    local text = assert(io.open(root .. "/open77.lua")):read("a")
    for _, kind in ipairs({ "shared_script", "server_script" }) do
        for line in text:gmatch("[^\n]+") do
            local s = line:match("^%s*" .. kind .. '%s+"([^"]+)"')
            if s then assert(loadfile(root .. "/" .. s))() end
        end
    end
    if start ~= false then
        TriggerEvent("onResourceStart", F.resourceName)
        F.run()
    end
end

function F.logged(pattern)
    for _, l in ipairs(F.logs) do if l.line:find(pattern) then return l end end
    return nil
end

-- A player standing at a store-frame point (the placement applied), looking along store-frame `look`.
function F.standAt(id, placement, x, y, z)
    local G = Shop.Geometry
    local w = G.toWorld(placement, { x, y, z or 0 })
    F.players[id].pos = { x = w.x, y = w.y, z = w.z, bucket = 0 }
    return w
end

return F
