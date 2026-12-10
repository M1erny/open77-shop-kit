-- =============================================================================
-- Offline test runner:  lua5.4 open77/tests/lua/run.lua [pattern]
-- Runs every test_*.lua here (optionally only those whose name contains the
-- pattern), each in fresh globals, and exits non-zero on any failure.
-- =============================================================================

local here = arg[0]:match("^(.*)/[^/]+$") or "."
local root = os.getenv("SHOP_RESOURCE") or (here .. "/../../resources/shop")
local filter = arg[1]

local files = {}
local p = io.popen('ls "' .. here .. '"')
for name in p:lines() do
    if name:match("^test_.*%.lua$") and (not filter or name:find(filter, 1, true)) then files[#files + 1] = name end
end
p:close()
table.sort(files)

local baseG = {}
for k, v in pairs(_G) do baseG[k] = v end

local failed = {}
for _, name in ipairs(files) do
    for k in pairs(_G) do if baseG[k] == nil then _G[k] = nil end end
    for k, v in pairs(baseG) do _G[k] = v end
    RESOURCE_ROOT, TEST_DIR = root, here
    math.randomseed(77)
    io.write("== ", name, "\n")
    local chunk, err = loadfile(here .. "/" .. name)
    local ok, result
    if chunk then
        ok, result = xpcall(chunk, function(e) return tostring(e) .. "\n" .. debug.traceback() end)
    else
        ok, result = false, err
    end
    if not ok then io.write("  ERROR ", tostring(result), "\n") end
    if not ok or result ~= true then failed[#failed + 1] = name end
end

io.write(string.format("\n%d test files, %d failed%s\n", #files, #failed,
    #failed > 0 and (": " .. table.concat(failed, ", ")) or ""))
os.exit(#failed == 0 and 0 or 1)
