-- lua5.4 core/provider/lua/open77/resource_test.lua   (from the kit's root)
-- Loads the shopkit_orders resource the way an OPEN//77 server does: its server_script files in manifest
-- order, in one shared environment WITHOUT os, io, require, load or debug (the server sandbox), with a
-- pretend exports registry. Then calls the exports as another resource would.
local ROOT = "core/provider/lua/open77/shopkit_orders/"

local function read(path)
    local fh = assert(io.open(path, "rb"))
    local text = fh:read("a")
    fh:close()
    return text
end

-- The copies in server/ must be the kit's own files (sync.sh).
for _, f in ipairs({ "provider.lua", "mock_provider.lua", "http_provider.lua" }) do
    assert(read(ROOT .. "server/" .. f) == read("core/provider/lua/" .. f), f .. " differs from core/provider/lua: run sync.sh")
end

local registry, commands, logs, caller = {}, {}, {}, nil
local env = {
    -- what the server sandbox has (docs: server-api.md, "What the sandbox provides")
    math = math, string = string, table = table, utf8 = utf8, coroutine = coroutine,
    print = function(...) logs[#logs + 1] = table.concat({ ... }, " ") end,
    pairs = pairs, ipairs = ipairs, next = next, type = type, tostring = tostring, tonumber = tonumber,
    select = select, error = error, assert = assert, pcall = pcall, xpcall = xpcall,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset, rawequal = rawequal,
    json = {},
    Open77 = { time = { unix = function() return 1796932800 end } },
    GetConvar = function(_, default) return default end,
    GetInvokingResource = function() return caller end,
    RegisterCommand = function(name, fn) commands[name] = fn end,
    exports = function(name, fn) registry[name] = fn; return true end,
}
env._G = env

-- The manifest is OPEN//77's own syntax (`auto_start true` is no Lua): read its server_script lines.
local scripts = {}
for line in read(ROOT .. "open77.lua"):gmatch("[^\n]+") do
    local path = line:match('^server_script%s+"([^"]+)"')
    if path then scripts[#scripts + 1] = path end
end
assert(#scripts == 5, "5 server scripts")

for _, path in ipairs(scripts) do
    local chunk = assert(load(read(ROOT .. path), path, "t", env))
    chunk()
end
assert(logs[#logs]:find("mock provider ready"), "ready line")

local function call(from, name, ...)
    caller = from
    return registry[name](...)
end

local alex = { id = "acct-1", consent = true, displayName = "ignored" }
local r = call("someone_else", "search", alex, "water")
assert(not r.ok and r.reason == "caller_denied", "unknown caller refused")
r = call("corner24", "search", alex, "water", 5)
assert(r.ok and #r.value == 1 and r.value[1].sku == "MOCK-1001", "search")
r = call("corner24", "basketAdd", alex, "MOCK-1001", 1)
assert(not r.ok and r.reason == "not_linked", "not linked yet")
r = call("corner24", "link", alex)
assert(r.ok and r.value.url:find("^https://example%.invalid/"), "link")
caller = nil
commands["shopkit.mocklink"](0, { "acct-1" })
r = call("corner24", "basketAdd", alex, "MOCK-1015", 1)
assert(not r.ok and r.reason == "age_confirmation_required", "18+")
r = call("corner24", "basketAdd", { id = "acct-1", consent = true, adultConfirmed = true }, "MOCK-1015", 1)
assert(r.ok and r.value.ageRestricted, "18+ confirmed")
r = call("corner24", "checkoutLink", alex)
assert(r.ok and r.value.expiresAt == "2026-12-10T20:15:00Z", "checkout")
r = call("corner24", "orderStatus", alex, r.value.orderId)
assert(r.ok and r.value.state == "open", "order open")
r = call("corner24", "search", "acct-1", "water")
assert(not r.ok and r.reason == "invalid_argument", "player must be a table")
r = call("corner24", "basketAdd", { id = "acct-2", consent = false }, "MOCK-1001", 1)
assert(not r.ok and r.reason == "consent_required", "consent")
print("shopkit_orders resource: ok (" .. #scripts .. " scripts in a sandbox without os/io/require, " .. #logs .. " log lines)")
