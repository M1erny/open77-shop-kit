-- =============================================================================
-- shop -- server/services/till.lua: the receipt, the hold, the order
-- =============================================================================
--   checkout(tillId)   the player looks at a till: the basket is priced (the
--                      provider's quote, else the catalogue) and kept as an order
--                      with an id and an opId; the answer is a short receipt
--   confirm(orderId)   after the hold: reach, expiry, an unchanged basket, the age
--                      rule, then the provider's place() with the order's opId.
--                      Placed: the basket is emptied, "<res>:orderPlaced" is
--                      published. In doubt: the order is kept, and the next hold
--                      asks the provider's status() before placing it again with
--                      the SAME opId (never a second order for the same goods).
-- =============================================================================

Shop = Shop or {}
local T = { orders = {}, unsettled = {}, count = 0 }
local R, U, C, W, B, P = Shop.Runtime, Shop.Util, Shop.Catalog, Shop.World, Shop.Basket, Shop.Providers
local RES = R.RESOURCE

local function cfg() return ShopConfig.till or {} end
local refuse = B.refuse

local function ctxOf(id, account)
    return { playerId = id, account = account, lang = R.language(id), resource = RES }
end

-- The till within reach of the player (the one asked for first), or nil.
function T.near(playerId, tillId)
    local p = W.localOf(playerId)
    if not p then return nil end
    local reach = cfg().reach or 2.6
    local best, bestD = nil, math.huge
    for _, t in ipairs(ShopContent.store.tills) do
        local dx, dy = t.at[1] - p.x, t.at[2] - p.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= reach and math.abs(t.at[3] - p.z) <= 3 then
            if t.id == tillId then return t end
            if d < bestD then best, bestD = t, d end
        end
    end
    return best
end

local function safe(s) return (U.ascii(s):gsub("[^%w_.:@%-]", "_")) end

local function newOrder(account, playerId, priced, quote, till, rev)
    local id = "o" .. U.hex(6)
    local acct = U.hash(account):sub(1, 12)
    return {
        id = id, opId = (safe(RES) .. ":" .. acct .. ":" .. id):sub(1, 96), account = account, playerId = playerId,
        lines = quote.lines or priced.lines, total = quote.total or priced.total, currency = quote.currency or C.currency(),
        items = priced.items, age18 = priced.age18, tillId = till.id, rev = rev, createdAt = R.now(),
        expiresAt = R.mono() + (cfg().quoteSeconds or 300), state = "quoted",
    }
end

-- Keeps the table of orders small: finished and expired quotes go after a while.
local function prune()
    T.count = T.count + 1
    if T.count % 50 ~= 0 then return end
    local now = R.mono()
    for id, o in pairs(T.orders) do
        if (o.state == "quoted" and now > o.expiresAt + 600) or ((o.state == "placed" or o.state == "failed")
            and now > (o.finishedAt or 0) + 3600) then
            T.orders[id] = nil
        end
    end
end

-- The short receipt a client shows (names cut, at most till.receiptLines lines).
function T.receipt(order, lang, extra)
    local lines = {}
    for i, l in ipairs(order.lines) do
        lines[i] = { n = U.truncateUtf8(l.name or C.name(l.productId, lang), 40, "…"), q = l.qty, s = l.subtotal }
    end
    local keep = math.min(#lines, cfg().receiptLines or 10)
    local shown, more = Shop.Wire.fit({ table.unpack(lines, 1, keep) }, 400)
    more = more + (#lines - keep)
    local out = { ok = true, orderId = order.id, total = order.total, currency = order.currency, items = order.items,
        age18 = order.age18 or nil, lines = shown, more = more > 0 and more or nil, state = order.state,
        provider = P.chosen() }
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end

local function finish(order, res, lang)
    order.state, order.ref, order.finishedAt = "placed", res.ref, R.mono()
    T.unsettled[order.account] = nil
    local b = B.get(order.account, false)
    if b and b.rev == order.rev then B.clear(order.account) end
    R.info(("order %s placed: %d %s, %d item(s), provider %s, ref %s"):format(order.id, order.total, order.currency,
        order.items, P.chosen(), tostring(res.ref)))
    R.publish(RES .. ":orderPlaced", { orderId = order.id, ref = res.ref, total = order.total, currency = order.currency,
        items = order.items, provider = P.chosen(), playerId = order.playerId, tillId = order.tillId })
    return { ok = true, orderId = order.id, ref = res.ref, total = order.total, replay = res.replay or nil,
        message = res.message or ShopText.get(lang, "toast_paid"), basket = B.view(order.account) }
end

-- An order whose place() was in doubt: the provider's status() settles it if it can.
local function settle(order, ctx)
    local st = P.invoke("status", ctx, order)
    if type(st) ~= "table" then return "unknown" end
    if st.state == "placed" then return "placed", st end
    if st.state == "failed" then return "failed", st end
    return "unknown"
end

function T.checkout(playerId, tillId)
    local id = U.validPlayerId(playerId)
    if not id then return refuse(playerId, "invalid_request") end
    if not W.isPlaced() then return refuse(id, "not_placed") end
    local account, why = R.accountKey(id)
    if not account then return refuse(id, why) end
    local lang = R.language(id)
    local till = T.near(id, type(tillId) == "string" and tillId or nil)
    if not till then return refuse(id, "too_far_till") end
    prune()
    -- an order still in doubt is answered first: never a second order for the same goods
    local doubtful = T.orders[T.unsettled[account] or ""]
    if doubtful then
        local state, st = settle(doubtful, ctxOf(id, account))
        if state == "placed" then
            return T.receipt(doubtful, lang, { state = "placed", ref = st.ref, done = finish(doubtful, st, lang) })
        elseif state == "failed" then
            doubtful.state, doubtful.finishedAt = "failed", R.mono()
            T.unsettled[account] = nil
        else
            return T.receipt(doubtful, lang, { pending = true, message = ShopText.get(lang, "pending") })
        end
    end
    local priced, rev = B.priced(account, lang)
    if priced.items == 0 then return refuse(id, "basket_empty") end
    local ready, rwhy = P.ready()
    if not ready then
        R.warn(("till: provider %s not ready: %s"):format(P.chosen(), tostring(rwhy)))
        return refuse(id, "provider_unavailable", { detail = rwhy })
    end
    local quote = P.invoke("quote", ctxOf(id, account), priced) or { ok = true }
    if not quote.ok then return refuse(id, quote.reason or "provider_unavailable", { message = quote.message }) end
    local order = newOrder(account, id, priced, quote, till, rev)
    T.orders[order.id] = order
    return T.receipt(order, lang)
end

-- The age rule of an order; true, or nil, reason.
local function ageAllowed(id, order, confirmed)
    if not order.age18 then return true end
    local mode = (ShopConfig.age or {}).mode or "confirm"
    if mode == "off" then return true end
    if mode == "deny" then return nil, "age_denied" end
    if confirmed ~= true then return nil, "age_restricted" end
    if mode == "hook" and TriggerCancellableEvent then
        local ids = {}
        for _, l in ipairs(order.lines) do if l.age18 then ids[#ids + 1] = l.productId end end
        local ok, verdict = pcall(TriggerCancellableEvent, RES .. ":ageCheck", id, ids)
        if ok and verdict then
            local okAwait, cancelled = pcall(verdict.await, verdict)
            if okAwait and cancelled == true then return nil, "age_denied" end
        end
    end
    return true
end

function T.confirm(playerId, orderId, ageConfirmed)
    local id = U.validPlayerId(playerId)
    if not id then return refuse(playerId, "invalid_request") end
    local account, why = R.accountKey(id)
    if not account then return refuse(id, why) end
    local lang = R.language(id)
    local order = type(orderId) == "string" and T.orders[orderId] or nil
    if not order or order.account ~= account then return refuse(id, "unknown_order") end
    if order.state == "placed" then
        return { ok = true, orderId = order.id, ref = order.ref, total = order.total, replay = true,
            message = ShopText.get(lang, "toast_paid"), basket = B.view(account) }
    end
    if order.state == "failed" then return refuse(id, "unknown_order") end
    if order.busy then return refuse(id, "busy") end
    if not T.near(id, order.tillId) then return refuse(id, "too_far_till") end
    if order.state == "quoted" then
        if R.mono() > order.expiresAt then return refuse(id, "quote_expired") end
        local b = B.get(account, false)
        if not b or b.rev ~= order.rev then return refuse(id, "basket_changed") end
    end
    local allowed, awhy = ageAllowed(id, order, ageConfirmed == true)
    if not allowed then return refuse(id, awhy) end
    local ctx = ctxOf(id, account)
    order.busy = true
    local ok, res = pcall(function()
        if order.state == "doubt" then
            local state, st = settle(order, ctx)
            if state == "placed" then return { ok = true, ref = st.ref } end
            if state == "failed" then return { ok = false, reason = st.reason or "failed" } end
        end
        return P.invoke("place", ctx, order)
    end)
    order.busy = nil
    if not ok then
        R.error("till: place failed: " .. tostring(res))
        res = { ok = false, reason = "internal_error" }
    end
    if res.ok then return finish(order, res, lang) end
    if res.inDoubt or res.reason == "in_doubt" then
        order.state = "doubt"
        T.unsettled[account] = order.id
        R.warn(("order %s: the outcome is not known yet (provider %s); kept for the next hold"):format(order.id, P.chosen()))
        return refuse(id, "pending")
    end
    if not res.retryable then order.state, order.finishedAt = "failed", R.mono() end
    R.info(("order %s not placed: %s"):format(order.id, tostring(res.reason)))
    return refuse(id, res.reason or "internal_error", { message = res.message or ShopText.reason(lang, res.reason) })
end

function T.order(orderId)
    local o = T.orders[orderId]
    if not o then return nil end
    return { id = o.id, state = o.state, ref = o.ref, total = o.total, currency = o.currency, items = o.items }
end

Shop.Till = T
return T
