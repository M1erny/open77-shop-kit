-- =============================================================================
-- shop -- server/services/basket.lua: take from the shelf, put back
-- =============================================================================
-- The client picks the pack the player looks at and asks; everything that
-- matters is decided here again: the product exists and stands on a shelf, a
-- pack of it is within reach of the player (the pick map, server side), the age
-- rule, the basket's size. A press carries its own id (opId): an answer lost on
-- the way and the same press asked again changes nothing twice.
--
-- A basket belongs to the player's durable account, not to the session: a
-- reconnect finds it again (for ShopConfig.shelves.basketMinutes).
-- =============================================================================

Shop = Shop or {}
local B = { baskets = {}, rate = {} }
local R, U, C, W = Shop.Runtime, Shop.Util, Shop.Catalog, Shop.World

local function cfg() return ShopConfig.shelves or {} end

local function refuse(id, reason, extra)
    local out = { ok = false, reason = reason, message = ShopText.reason(R.language(id), reason) }
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end
B.refuse = refuse

function B.get(account, create)
    local b = B.baskets[account]
    if b and R.mono() - b.at > (cfg().basketMinutes or 120) * 60 then b = nil; B.baskets[account] = nil end
    if not b and create then
        b = { qty = {}, order = {}, rev = 0, at = R.mono(), ops = {}, opOrder = {} }
        B.baskets[account] = b
    end
    return b
end

function B.items(b)
    local n = 0
    for _, q in pairs(b and b.qty or {}) do n = n + q end
    return n
end

-- What a client is told about a basket: product ids and counts (it has the names and prices).
-- About 3 JSON values per line: a full basket of 25 different products is ~85 values.
function B.view(account)
    local b = B.get(account, false)
    local lines, items, total = {}, 0, 0
    for _, pid in ipairs(b and b.order or {}) do
        local q = b.qty[pid]
        if q and q > 0 then
            lines[#lines + 1] = { p = pid, q = q }
            items = items + q
            total = total + (C.price(pid) or 0) * q
        end
    end
    return { rev = b and b.rev or 0, items = items, total = total, lines = lines }
end

-- Price lines for the till: { lines, total, items, age18 }.
function B.priced(account, lang)
    local b = B.get(account, false)
    if not b then return C.priceLines({}, {}, lang), 0 end
    return C.priceLines(b.order, b.qty, lang), b.rev
end

function B.clear(account)
    B.baskets[account] = nil
end

-- A few presses a second per player are plenty; a client stuck in a loop is not.
local function limited(id)
    local now = R.mono()
    local r = B.rate[id]
    if not r or now - r.at >= 1 then r = { at = now, n = 0 }; B.rate[id] = r end
    r.n = r.n + 1
    return r.n > 10
end

-- The same press (opId) answers what it answered the first time.
local function remember(b, opId, answer)
    if not opId then return answer end
    b.ops[opId] = answer
    b.opOrder[#b.opOrder + 1] = opId
    if #b.opOrder > 32 then b.ops[table.remove(b.opOrder, 1)] = nil end
    return answer
end

-- Is a pack of `pid` within reach of the player? Horizontal distance feet -> pack centre.
function B.near(playerId, pid)
    local p = W.localOf(playerId)
    if not p then return false end
    local reach = cfg().reach or 2.4
    for _, c in ipairs(C.packs(pid)) do
        local dx, dy = c.x - p.x, c.y - p.y
        if dx * dx + dy * dy <= reach * reach and math.abs(c.z - p.z) <= 2.6 then return true end
    end
    return false
end

local function guard(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return nil, "invalid_request" end
    if not W.isPlaced() then return nil, "not_placed" end
    if R.isDead(id) == true then return nil, "dead" end
    local account, why = R.accountKey(id)
    if not account then return nil, why end
    if limited(id) then return nil, "rate_limited" end
    return id, account
end

function B.take(playerId, productId, opId)
    local id, account = guard(playerId)
    if not id then return refuse(playerId, account) end
    local pid = U.cleanId(productId)
    if not pid or not C.product(pid) or #C.packs(pid) == 0 then return refuse(id, "unknown_product") end
    opId = U.cleanId(opId, 64)
    local b = B.get(account, true)
    if opId and b.ops[opId] then return b.ops[opId] end
    if not B.near(id, pid) then return refuse(id, "too_far") end
    if C.isAge18(pid) and (ShopConfig.age or {}).mode == "deny" then return refuse(id, "age_denied") end
    if B.items(b) >= (cfg().maxItems or 25) then return refuse(id, "basket_full") end
    if not b.qty[pid] then b.order[#b.order + 1] = pid end
    b.qty[pid] = (b.qty[pid] or 0) + 1
    b.rev, b.at = b.rev + 1, R.mono()
    R.debug(("take %s by player %d: %d in basket"):format(pid, id, b.qty[pid]))
    return remember(b, opId, { ok = true, productId = pid, basket = B.view(account) })
end

function B.putBack(playerId, productId, opId)
    local id, account = guard(playerId)
    if not id then return refuse(playerId, account) end
    local pid = U.cleanId(productId)
    if not pid or not C.product(pid) then return refuse(id, "unknown_product") end
    opId = U.cleanId(opId, 64)
    local b = B.get(account, false)
    if b and opId and b.ops[opId] then return b.ops[opId] end
    if not W.inStore(id, 1.0) then return refuse(id, "not_in_store") end
    if not b or (b.qty[pid] or 0) < 1 then return refuse(id, "not_in_basket") end
    b.qty[pid] = b.qty[pid] - 1
    if b.qty[pid] == 0 then
        b.qty[pid] = nil
        for i, x in ipairs(b.order) do if x == pid then table.remove(b.order, i); break end end
    end
    b.rev, b.at = b.rev + 1, R.mono()
    return remember(b, opId, { ok = true, productId = pid, basket = B.view(account) })
end

function B.answer(playerId)
    local id = U.validPlayerId(playerId)
    if not id then return refuse(playerId, "invalid_request") end
    local account, why = R.accountKey(id)
    if not account then return refuse(id, why) end
    return { ok = true, basket = B.view(account) }
end

function B.forget(playerId)
    B.rate[playerId] = nil
end

Shop.Basket = B
return B
