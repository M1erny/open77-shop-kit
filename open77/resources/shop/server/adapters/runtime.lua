-- =============================================================================
-- shop -- server/adapters/runtime.lua: thin wrappers over the OPEN//77 natives
-- =============================================================================
-- Logging (and the trace switch), clocks, player reads guarded against bad ids,
-- toasts, exports with `nil, reason` semantics, convars. Everything else talks to
-- the platform through here, so the offline fake runtime (open77/tests/lua/
-- fake_open77.lua) only has to provide these natives.
-- =============================================================================

Shop = Shop or {}
local R = {}
local U = Shop.Util

R.RESOURCE = GetCurrentResourceName and GetCurrentResourceName() or "shop"
local RES = R.RESOURCE

-- ---------------------------------------------------------------------------
-- Logging. `<res>.trace on` (or the convar <res>_trace "on") logs every callback
-- and how it ended; the clients print their side into the game's own log.
-- ---------------------------------------------------------------------------
local function emit(level, ...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    local line = table.concat(parts, " ")
    local log = Open77 and Open77.log
    if log and log[level] then log[level](line) else print(("[%s] %s"):format(level, line)) end
end

function R.info(...) emit("info", ...) end
function R.warn(...) emit("warn", ...) end
function R.error(...) emit("error", ...) end
function R.debug(...) if R.tracing() then emit("debug", ...) end end

R.traceOn = nil   -- nil: follow the convar / config; true / false: set by the console command
function R.tracing()
    if R.traceOn ~= nil then return R.traceOn end
    return ShopConfig.trace == true or R.convar("trace", "") == "on"
end
function R.trace(...) if R.tracing() then emit("info", "trace", ...) end end

-- ---------------------------------------------------------------------------
-- Convars: <res>_<name>
-- ---------------------------------------------------------------------------
function R.convar(name, default)
    local get = (Open77 and Open77.convars and Open77.convars.get) or GetConvar
    if type(get) ~= "function" then return default end
    local ok, v = pcall(get, RES .. "_" .. name, default)
    if ok and v ~= nil then return v end
    return default
end

-- ---------------------------------------------------------------------------
-- Clocks
-- ---------------------------------------------------------------------------
function R.now()
    if Open77 and Open77.time and Open77.time.unix then return Open77.time.unix() end
    return 0
end

function R.mono()
    if Open77 and Open77.time and Open77.time.monotonic then return Open77.time.monotonic() end
    return R.now()
end

-- ---------------------------------------------------------------------------
-- Players (ids are validated first: several natives raise on a bad id)
-- ---------------------------------------------------------------------------
function R.isOnline(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return false end
    local ok, name = pcall(Open77.players.name, id)
    return ok and name ~= nil
end

-- The durable key a basket and an order are kept under: the OPEN//77 license (permanent account),
-- else the installation identity. Never the session id (it changes at every connect).
function R.accountKey(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return nil, "invalid_player" end
    if GetPlayerIdentifierByType then
        local ok, lic = pcall(GetPlayerIdentifierByType, id, "license")
        if ok and type(lic) == "string" and lic:match("^[%w%-]+$") and #lic <= 64 then return "license:" .. lic end
    end
    local ok, uid = pcall(Open77.players.identifier, id)
    if ok and type(uid) == "string" and uid ~= "" and #uid <= 64 then
        return "open77:" .. uid:gsub("[^%w%-]", "")
    end
    return nil, "identity_unavailable"
end

-- { x, y, z, bucket } or nil.
function R.position(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return nil end
    local ok, pos = pcall(Open77.players.position, id)
    if ok and type(pos) == "table" and type(pos.x) == "number" then return pos end
    return nil
end

-- Heading in degrees (players.life.read), or nil.
function R.heading(playerId)
    local id = U.validPlayerId(playerId)
    if not id or not (Open77.players and Open77.players.get) then return nil end
    local ok, read = pcall(Open77.players.get, id)
    if ok and type(read) == "table" then return tonumber(read.heading or read.yaw) end
    return nil
end

function R.isDead(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return nil end
    local ok, dead = pcall(Open77.players.isDead, id)
    if ok and type(dead) == "boolean" then return dead end
    return nil
end

function R.language(_playerId)
    return ShopConfig.language or "en"
end

-- ---------------------------------------------------------------------------
-- Toasts (open77_notifications relay through Open77.notifications)
-- ---------------------------------------------------------------------------
function R.notify(playerId, kind, message, title)
    local id = U.validPlayerId(playerId)
    if not id or not (Open77.notifications and Open77.notifications.send) then return end
    pcall(Open77.notifications.send, id, {
        type = kind or "info",
        title = title or U.text(ShopContent.store.name, R.language(id)) or RES,
        message = U.truncateUtf8(tostring(message), 380, "…"),
        durationMs = kind == "error" and 7000 or 4500,
        position = "middle_left",
    })
end

-- ---------------------------------------------------------------------------
-- Other resources
-- ---------------------------------------------------------------------------
function R.resourceRunning(name)
    local state
    if Open77.resource and Open77.resource.state then
        local ok, s = pcall(Open77.resource.state, name)
        state = ok and s or nil
    elseif GetResourceState then
        local ok, s = pcall(GetResourceState, name)
        state = ok and s or nil
    end
    return state == "running", state
end

-- An asynchronous export, awaited in the current coroutine: its values, or nil, reason. Never raises.
function R.call(resource, name, ...)
    local ok, promise, why = pcall(Open77.exports.call, resource, name, ...)
    if not ok then return nil, "export_call_failed", { detail = tostring(promise) } end
    if not promise then return nil, why or "export_unavailable" end
    local res = table.pack(pcall(promise.await, promise))
    if not res[1] then return nil, "export_await_failed", { detail = tostring(res[2]) } end
    return table.unpack(res, 2, res.n)
end

-- A synchronous export (the callee must not yield): its values, or nil, reason.
function R.callSync(resource, name, ...)
    if not (Open77.exports and Open77.exports.callSync) then return nil, "callsync_unavailable" end
    local res = table.pack(pcall(Open77.exports.callSync, resource, name, ...))
    if not res[1] then return nil, "export_raised", { detail = tostring(res[2]) } end
    return table.unpack(res, 2, res.n)
end

-- A host-wide event for other resources (never with secrets or personal data).
function R.publish(event, ...)
    if TriggerEvent then
        local ok, sent, why = pcall(TriggerEvent, event, ...)
        if not ok or sent == false then R.debug("event " .. event .. " not published: " .. tostring(why or sent)) end
    end
end

-- Open77.kvp (a small JSON store in the resource's data/ folder; no permission).
function R.kvpGet(key)
    if not (Open77.kvp and Open77.kvp.get) then return nil end
    local ok, v = pcall(Open77.kvp.get, RES .. ":" .. key)
    return ok and v or nil
end

function R.kvpSet(key, value)
    if not (Open77.kvp and Open77.kvp.set) then return false end
    local ok, done = pcall(value == nil and Open77.kvp.delete or Open77.kvp.set, RES .. ":" .. key, value)
    return ok and done ~= false
end

Shop.Runtime = R
return R
