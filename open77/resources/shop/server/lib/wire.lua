-- =============================================================================
-- shop -- server/lib/wire.lua: what one frame to a game client may carry
-- =============================================================================
-- Every callback answer (server/main.lua) and every server -> client event
-- (W.guardPushes, below) is measured here before it leaves the server.
--
-- THE LIMITS THAT BIND ARE THE GAME CLIENT'S, NOT THE DOCUMENTED ONES
-- (measured on client 2.50 / server 2.50.0+op77.261, December 2026):
--
--   * more than 1,024 JSON values in one frame, or nesting deeper than 8:
--     the client DROPS the frame ("dropped a malformed callback frame" in the
--     game's log only). Nobody tells the server; the caller waits for its timeout.
--     EVERY value counts (tables, arrays, strings, numbers, booleans, null),
--     object keys do not. The frame's own root array and header take about 8.
--   * over 49,152 bytes of JSON (48 KiB): the server refuses the frame
--     (callback_payload_too_large); a string over 16 KiB is cut.
--
-- The documented "4,096 nodes, depth 16, 48 KiB" (callbacks.md, server-api.md)
-- are the server's own caps, looser than the client's. A 31 KB answer with
-- 1,579 values was dropped by the game every time.
--
-- Counting here: values = every value, keys excluded; depth with the answer at
-- 1; bytes = the JSON text as the server writes it (UTF-8 as is, only '"', '\\'
-- and control characters escaped).
--
-- This resource keeps its own budget at about 75 % of each limit, so growth
-- fails an offline test (open77/tests/lua/test_wire_budget.lua) long before the
-- game drops a frame.
-- =============================================================================

Shop = Shop or {}
local W = {}

W.CLIENT = { values = 1024, depth = 8, bytes = 48 * 1024, string = 16 * 1024, overhead = 8, overheadBytes = 96 }
W.BUDGET = { values = 768, depth = 7, bytes = 36 * 1024, string = 12 * 1024 }

local STOP_VALUES = 16 * W.CLIENT.values
local STOP_DEPTH = 64

local function stringBytes(s)
    local _, quoted = s:gsub('["\\]', "")
    local _, short = s:gsub("[\8\9\10\12\13]", "")
    local _, controls = s:gsub("[\0-\31]", "")
    return #s + 2 + quoted + short + 5 * (controls - short)
end

local function numberBytes(v)
    if math.type(v) == "integer" then return #string.format("%d", v) end
    if v == math.floor(v) and math.abs(v) < 2 ^ 53 then return #string.format("%d", math.tointeger(v)) + 2 end
    for digits = 15, 16 do
        local s = string.format("%." .. digits .. "g", v)
        if tonumber(s) == v then return #s end
    end
    return #string.format("%.17g", v)
end

local function isArray(t)
    local n = #t
    if n == 0 then return false end
    local count = 0
    for k in pairs(t) do
        if math.type(k) ~= "integer" or k < 1 or k > n then return false end
        count = count + 1
    end
    return count == n
end

local function walk(v, depth, m)
    m.values = m.values + 1
    if depth > m.depth then m.depth = depth end
    if m.values > STOP_VALUES then m.stopped = true; return 0 end
    local t = type(v)
    if t == "string" then
        if #v > m.string then m.string = #v end
        return stringBytes(v)
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then m.invalid = m.invalid or "a number that is not finite"; return 4 end
        return numberBytes(v)
    elseif t == "boolean" then
        return v and 4 or 5
    elseif t == "nil" then
        return 4
    elseif t == "table" then
        if depth >= STOP_DEPTH then m.stopped = true; return 2 end
        local n, entries = 2, 0
        local array = isArray(v)
        for k, x in pairs(v) do
            entries = entries + 1
            if not array then n = n + stringBytes(tostring(k)) + 1 end
            n = n + walk(x, depth + 1, m)
            if m.stopped then return n end
        end
        return n + math.max(0, entries - 1)
    end
    m.invalid = m.invalid or ("a " .. t)
    return 4
end

-- Measures one answer, or the arguments of one event: W.measure(a, b, ...).
-- Answers { values, depth, bytes, string, n [, stopped] [, invalid] }; each argument sits at depth 1.
function W.measure(...)
    local m = { values = 0, depth = 0, bytes = 2, string = 0, n = select("#", ...) }
    for i = 1, m.n do
        m.bytes = m.bytes + walk((select(i, ...)), 1, m) + (i > 1 and 1 or 0)
        if m.stopped then break end
    end
    return m
end

-- "over" (the game would drop it, or the server refuse or cut it), "budget" (it arrives, but this
-- resource's ceiling is crossed), or nil; and which limit.
function W.judge(m)
    local C, B = W.CLIENT, W.BUDGET
    if m.invalid then return "over", "unserializable (" .. m.invalid .. ")" end
    if m.values + C.overhead > C.values then return "over", "values" end
    if m.depth > C.depth then return "over", "depth" end
    if m.stopped then return "over", "size" end
    if m.bytes + C.overheadBytes > C.bytes then return "over", "bytes" end
    if m.string > C.string then return "over", "string" end
    if m.values > B.values then return "budget", "values" end
    if m.depth > B.depth then return "budget", "depth" end
    if m.bytes > B.bytes then return "budget", "bytes" end
    if m.string > B.string then return "budget", "string" end
    return nil
end

function W.describe(m)
    return ("%s%d values, depth %d, %d bytes"):format(m.stopped and "over " or "", m.values, m.depth, m.bytes)
end

function W.limitsText()
    local C = W.CLIENT
    return ("the game client drops a frame over %d values or %d deep; the server refuses one over %d bytes and cuts a string over %d")
        :format(C.values, C.depth, C.bytes, C.string)
end

-- The leading part of `list` whose items fit in `maxValues` JSON values (each item measured as it
-- would travel), and how many items were left out. For answers with a list that can grow: a
-- receipt, a page of search results. W.fit(list, 300) -> part, leftOut
function W.fit(list, maxValues)
    local part, used = {}, 0
    for i, item in ipairs(list) do
        local m = W.measure(item)
        if used + m.values > maxValues then return part, #list - i + 1 end
        used = used + m.values
        part[i] = item
    end
    return part, 0
end

-- Pages of a list: page `n` (1-based) of items, each page within `maxValues`.
-- Answers the page, its number, and how many pages there are.
function W.page(list, n, maxValues)
    local pages, current, used = { {} }, 1, 0
    for _, item in ipairs(list) do
        local v = W.measure(item).values
        if used + v > maxValues and #pages[current] > 0 then
            current = current + 1; pages[current] = {}; used = 0
        end
        local p = pages[current]
        p[#p + 1] = item
        used = used + v
    end
    n = math.max(1, math.min(tonumber(n) or 1, #pages))
    return pages[n], n, #pages
end

-- The biggest of each answer and push since the resource started:
-- seen["answer shop:basket"] = { values, depth, bytes, string, calls, over }.
W.seen = {}
function W.note(kind, name, m)
    local key = kind .. " " .. tostring(name)
    local s = W.seen[key]
    if not s then s = { values = 0, depth = 0, bytes = 0, string = 0, calls = 0, over = 0 }; W.seen[key] = s end
    s.calls = s.calls + 1
    if m.values > s.values then s.values = m.values end
    if m.depth > s.depth then s.depth = m.depth end
    if m.bytes > s.bytes then s.bytes = m.bytes end
    if m.string > s.string then s.string = m.string end
    if W.judge(m) == "over" then s.over = s.over + 1 end
end

-- ---------------------------------------------------------------------------
-- Pushes: every server -> client event passes here
-- ---------------------------------------------------------------------------
-- The client's event reader has the same caps and drops an event over them in silence. Wrapping
-- the global TriggerClientEvent once measures every push of this resource: one over the client's
-- limits is not sent (the log names it; the call answers false, "payload_too_large").
local warnedPush = {}

local function log(level, text)
    local R = Shop.Runtime
    if R and R[level] then return R[level](text) end
    print(("[%s] %s"):format(level, text))
end

function W.guardPushes()
    if W.rawPush then return true end
    local raw = TriggerClientEvent
    if type(raw) ~= "function" then return false end
    W.rawPush = raw
    TriggerClientEvent = function(name, target, ...)
        local m = W.measure(...)
        W.note("push", name, m)
        local verdict, limit = W.judge(m)
        if verdict == "over" then
            log("error", ("event %s to %s carries %s, over the %s limit: %s. Not sent")
                :format(tostring(name), tostring(target), W.describe(m), limit, W.limitsText()))
            return false, "payload_too_large"
        elseif verdict == "budget" and not warnedPush[name] then
            warnedPush[name] = true
            log("warn", ("event %s carries %s, over this resource's budget (%s): it still arrives, make it smaller")
                :format(tostring(name), W.describe(m), limit))
        end
        return raw(name, target, ...)
    end
    return true
end

W.guardPushes()

Shop.Wire = W
return W
