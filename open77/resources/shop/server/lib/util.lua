-- =============================================================================
-- shop -- server/lib/util.lua: small pure helpers
-- =============================================================================
-- The server sandbox has no require: every file publishes into the global Shop
-- table for the files after it (the manifest's server_script order).
-- =============================================================================

Shop = Shop or {}
local U = {}

-- A player id as the natives want it: a positive integer, or nil.
function U.validPlayerId(v)
    if type(v) == "string" then v = tonumber(v) end
    if type(v) ~= "number" then return nil end
    local i = math.tointeger(v)
    if not i or i < 1 then return nil end
    return i
end

-- Cuts a UTF-8 string to at most maxBytes without splitting a character.
function U.truncateUtf8(s, maxBytes, ellipsis)
    s = tostring(s or "")
    if #s <= maxBytes then return s end
    local cut = maxBytes - (ellipsis and #ellipsis or 0)
    while cut > 0 and (s:byte(cut + 1) or 0) >= 0x80 and (s:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
    return s:sub(1, cut) .. (ellipsis or "")
end

-- ASCII only (the ledger writes memos and ids raw into SQL tables: on a database that is not
-- utf8mb4 one "Ż" fails the whole commit with SQL 1366). Other bytes become "?".
function U.ascii(s, maxBytes)
    s = tostring(s or ""):gsub("[\128-\255]+", "?"):gsub("[%c]", " ")
    return maxBytes and s:sub(1, maxBytes) or s
end

function U.contains(list, value)
    for _, v in ipairs(list or {}) do if v == value then return true end end
    return false
end

function U.count(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

function U.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- A product id or a press id as the client may send it: a short plain string, or nil.
function U.cleanId(v, maxLen)
    if type(v) ~= "string" or #v == 0 or #v > (maxLen or 48) or not v:match("^[%w_%-%.:]+$") then return nil end
    return v
end

-- "x,y,z" -> { x, y, z } (a convar), or nil.
function U.parseVec3(s)
    if type(s) ~= "string" then return nil end
    local x, y, z = s:match("^%s*([-%d%.eE+]+)%s*,%s*([-%d%.eE+]+)%s*,%s*([-%d%.eE+]+)%s*$")
    x, y, z = tonumber(x), tonumber(y), tonumber(z)
    if not (x and y and z) then return nil end
    return { x = x, y = y, z = z }
end

-- Random hex (ids that only need to be unique on this server, not secret).
function U.hex(bytes)
    local out = {}
    for i = 1, bytes do out[i] = string.format("%02x", math.random(0, 255)) end
    return table.concat(out)
end

-- A short stable hash (FNV-1a 64-bit, 16 hex digits): an account key in an operation id or in a
-- webhook, without the key itself. Not a secret, not a signature.
function U.hash(s)
    local h = 0xcbf29ce484222325
    s = tostring(s)
    for i = 1, #s do h = (h ~ s:byte(i)) * 0x100000001b3 end
    return ("%016x"):format(h)
end

-- A copy of plain data (no functions, no metatables), depth-capped.
function U.copy(v, depth)
    depth = depth or 0
    if type(v) ~= "table" then return v end
    if depth > 16 then return nil end
    local out = {}
    for k, x in pairs(v) do out[k] = U.copy(x, depth + 1) end
    return out
end

-- A localized text: { en = "...", pl = "..." } or a bare string.
function U.text(t, lang)
    if type(t) == "string" then return t end
    if type(t) ~= "table" then return nil end
    return t[lang] or t.en or select(2, next(t))
end

Shop.Util = U
return U
