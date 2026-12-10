-- =============================================================================
-- Offline test harness (plain Lua 5.4, outside the game sandbox)
-- =============================================================================
--   local T = dofile(TEST_DIR .. "/harness.lua")
--   T.test("name", function() T.eq(1, 1) end)
--   return T.finish()
-- RESOURCE_ROOT (set by run.lua) is the shop resource's folder.
-- =============================================================================

local T = {}
T.passed, T.failed, T.failures = 0, 0, {}

local function show(v, depth)
    depth = depth or 0
    if type(v) == "string" then return string.format("%q", v) end
    if type(v) ~= "table" then return tostring(v) end
    if depth > 3 then return "{...}" end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. show(v[k], depth + 1) end
    return "{" .. table.concat(parts, ", ") .. "}"
end
T.show = show

local function deepEq(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for k, v in pairs(a) do if not deepEq(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local function fail(msg) error({ assertion = true, msg = msg }, 0) end

function T.ok(cond, msg)
    if not cond then fail(msg or "expected a truthy value") end
    T.passed = T.passed + 1
end

function T.eq(actual, expected, msg)
    if not deepEq(actual, expected) then
        fail((msg and (msg .. ": ") or "") .. "expected " .. show(expected) .. ", got " .. show(actual))
    end
    T.passed = T.passed + 1
end

function T.match(s, pattern, msg)
    if type(s) ~= "string" or not s:find(pattern) then
        fail((msg and (msg .. ": ") or "") .. "expected " .. show(s) .. " to match " .. pattern)
    end
    T.passed = T.passed + 1
end

function T.test(name, fn)
    local ok, err = xpcall(fn, function(e)
        if type(e) == "table" and e.assertion then return e.msg end
        return tostring(e) .. "\n" .. debug.traceback("", 2)
    end)
    if ok then
        io.write("  ok   ", name, "\n")
    else
        T.failed = T.failed + 1
        T.failures[#T.failures + 1] = name
        io.write("  FAIL ", name, "\n    ", (tostring(err):gsub("\n", "\n    ")), "\n")
    end
end

function T.path(rel) return RESOURCE_ROOT .. "/" .. rel end

function T.readFile(path)
    local f = assert(io.open(path, "rb"))
    local s = f:read("a")
    f:close()
    return s
end

-- The manifest's script lines of one kind ("server_script", "client_script", "shared_script"), in order.
function T.manifest(kind)
    local list = {}
    for line in T.readFile(T.path("open77.lua")):gmatch("[^\n]+") do
        local s = line:match("^%s*" .. kind .. '%s+"([^"]+)"')
        if s then list[#list + 1] = s end
    end
    return list
end

function T.finish()
    io.write(string.format("  -- %d checks passed, %d tests failed\n", T.passed, T.failed))
    return T.failed == 0
end

return T
