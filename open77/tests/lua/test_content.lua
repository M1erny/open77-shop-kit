-- The content: shared/content.lua is what content/*.json makes, and it holds together.
local T = dofile(TEST_DIR .. "/harness.lua")

T.test("shared/content.lua is fresh (open77/tools/gen_content.py --check)", function()
    local tool = TEST_DIR .. "/../../tools/gen_content.py"
    local ok = os.execute(("python3 -I '%s' --resource '%s' --check >/dev/null"):format(tool, RESOURCE_ROOT))
    T.ok(ok == true, "content.lua is stale: run python3 open77/tools/gen_content.py")
end)

dofile(T.path("shared/content.lua"))
dofile(T.path("shared/i18n.lua"))
local C = ShopContent

T.test("every pack on a shelf is a product of the catalogue, with a price", function()
    local ids = {}
    for _, p in ipairs(C.catalog.products) do ids[p.id] = p end
    for _, pid in ipairs(C.pickmap.products) do
        T.ok(ids[pid] ~= nil, pid .. " stands on a shelf but is not in the catalogue")
        T.ok(math.type(ids[pid].price) == "integer", pid .. " has a whole price")
    end
    T.ok(#C.pickmap.facings > 0, "packs on the shelves")
end)

T.test("packs stand inside the footprint, and a till is inside too", function()
    local f = C.store.footprint
    for _, fc in ipairs(C.pickmap.facings) do
        T.ok(fc[2] >= f.min[1] and fc[2] <= f.max[1] and fc[3] >= f.min[2] and fc[3] <= f.max[2], "pack inside")
    end
    for _, t in ipairs(C.store.tills) do
        T.ok(t.at[1] >= f.min[1] and t.at[1] <= f.max[1] and t.at[2] >= f.min[2] and t.at[2] <= f.max[2], t.id .. " inside")
    end
end)

T.test("every word a player reads exists in English, and the cards keep to safe characters", function()
    for key, s in pairs(ShopText.en) do
        T.ok(type(s) == "string" and #s > 0, key)
        -- the card font is the client plugin's own: Latin letters, digits, punctuation, € $ · …
        local rest = s:gsub("€", ""):gsub("·", ""):gsub("…", ""):gsub("×", ""):gsub("−", "")
        T.ok(not rest:find("[\128-\255]"), key .. " has a character a world card may not draw: " .. s)
    end
end)

return T.finish()
