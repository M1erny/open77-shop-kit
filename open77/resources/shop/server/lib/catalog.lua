-- =============================================================================
-- shop -- server/lib/catalog.lua: the products of shared/content.lua, indexed
-- =============================================================================
-- Prices are the server's: a client shows the same numbers (it loads the same
-- content.lua), but the till always prices the basket here.
-- =============================================================================

Shop = Shop or {}
local C = {}
local U = Shop.Util

local byId, packsOf = nil, nil

local function content() return ShopContent end

local function index()
    if byId then return end
    byId, packsOf = {}, {}
    for _, p in ipairs(content().catalog.products) do byId[p.id] = p end
    local pm = content().pickmap
    for _, f in ipairs(pm.facings) do
        local pid = pm.products[f[1]]
        local list = packsOf[pid]
        if not list then list = {}; packsOf[pid] = list end
        list[#list + 1] = { x = f[2], y = f[3], z = f[4] }
    end
end

function C.product(id)
    index()
    return type(id) == "string" and byId[id] or nil
end

function C.products()
    return content().catalog.products
end

function C.currency()
    return content().catalog.currency or "eddies"
end

function C.name(id, lang)
    local p = C.product(id)
    return p and U.text(p.name, lang) or tostring(id)
end

function C.price(id)
    local p = C.product(id)
    return p and p.price or nil
end

function C.isAge18(id)
    local p = C.product(id)
    return p ~= nil and p.age18 == true
end

-- Store-frame centres of every pack of a product on the shelves (empty when it stands nowhere).
function C.packs(id)
    index()
    return packsOf[id] or {}
end

-- { lines = { { productId, qty, price, subtotal, name, age18 } }, total, items, age18 } for
-- { [productId] = qty } in the order given (ids not in the catalogue are skipped).
function C.priceLines(order, qty, lang)
    local lines, total, items, age = {}, 0, 0, false
    for _, pid in ipairs(order) do
        local q = qty[pid]
        local p = C.product(pid)
        if p and q and q > 0 then
            lines[#lines + 1] = { productId = pid, qty = q, price = p.price, subtotal = p.price * q,
                name = U.text(p.name, lang), age18 = p.age18 == true or nil }
            total = total + p.price * q
            items = items + q
            if p.age18 then age = true end
        end
    end
    return { lines = lines, total = total, items = items, age18 = age }
end

-- Item definitions for open77_transactions: { [id] = { weightG } }.
function C.transactionDefinitions()
    local defs = {}
    for _, p in ipairs(C.products()) do defs[p.id] = { weightG = math.tointeger(p.weightG) or 0 } end
    return defs
end

function C.reset() byId, packsOf = nil, nil end

Shop.Catalog = C
return C
