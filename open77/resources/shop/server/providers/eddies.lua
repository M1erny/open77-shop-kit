-- =============================================================================
-- shop -- server/providers/eddies.lua: pay in eddies through open77_transactions
-- =============================================================================
-- One operation moves the money and the goods, exactly once (transactions.md):
--
--   reserve { opId, lines = { goods  sys:<res>.store -> the player's pockets (char:<subject>),
--                             money  the player's cash wallet -> sys:<res>.till } }
--   commit(opId)  -> receipt (replay = true when it had committed already)
--   in_doubt/busy -> status(opId) with the SAME id, never a new one
--   a refusal after reserve -> cancel(opId): nothing moved
--
-- open77_transactions is server-only, so it is NOT a manifest dependency of this
-- resource (a client would refuse the manifest, missing_dependency): it is reached
-- through exports, and whether it runs is checked at call time.
--
-- The server needs, at every start (server.jsonc startup.commands):
--   ensure open77_transactions
--   tunable.set open77_transactions mint1 <res> sys:<res>.store * 5000
-- and, for /<res>.eddies test money:
--   tunable.set open77_transactions mint2 <res> sys:<res>.testfunds money 100000
--
-- Everything handed to the ledger is ASCII (ids, kinds, memos): the coordinator
-- writes them raw into SQL tables, and on a database created without utf8mb4 one
-- non-ASCII letter fails the whole commit (SQL 1366, the payment is lost). Create
-- the database utf8mb4 anyway (dev/local_stack.sh does).
-- =============================================================================

local R = Shop.Runtime
local U = Shop.Util
local TX = "open77_transactions"
local RES = R.RESOURCE

local E = {}

local function cfg() return (ShopConfig.providers or {}).eddies or {} end
local function storeAccount() return cfg().storeAccount or ("sys:" .. RES .. ".store") end
local function tillAccount() return cfg().tillAccount or ("sys:" .. RES .. ".till") end
local function fundsAccount() return cfg().testFundsAccount or ("sys:" .. RES .. ".testfunds") end
local function memo() return U.ascii(cfg().memo or RES, 64) end

local RETRY = { busy = true, in_doubt = true, store_unavailable = true, conflict = true, timeout = true,
    export_timeout = true, export_target_busy = true }

local function wait(ms) if Wait then Wait(ms) end end

function E.ready()
    if not R.resourceRunning(TX) then return nil, "coordinator_unavailable" end
    local info = R.callSync(TX, "health")
    if type(info) == "table" and info.ready == false then return nil, "store_unavailable" end
    if not E.defined then return nil, "items_not_defined" end
    return true
end

-- Item definitions live in the coordinator's memory: declared at start and again on its ready event.
function E.defineItems()
    if not R.resourceRunning(TX) then return nil, "coordinator_unavailable" end
    local registered, rejected, collisions = R.callSync(TX, "define", Shop.Catalog.transactionDefinitions())
    if registered == nil then return nil, rejected end
    E.defined = true
    R.info(("eddies: %s items defined in open77_transactions, %s rejected"):format(tostring(registered), tostring(rejected)))
    if type(collisions) == "table" and #collisions > 0 then
        R.warn("open77_transactions: ids already defined by another resource: " .. table.concat(collisions, ","))
    end
    return true
end

function E.start()
    CreateThread(function()
        for attempt = 1, 10 do
            if E.defineItems() then return end
            Wait(math.min(1000 * attempt, 10000))
        end
        R.warn("eddies: items not defined yet (open77_transactions not ready); retried on its ready event")
    end)
end

if AddEventHandler then
    AddEventHandler("open77_transactions:ready", function()
        if Shop.Providers.chosen() == "eddies" then CreateThread(E.defineItems) end
    end)
end

local function account(playerId, namespace)
    local acct, why = R.callSync(TX, "account", playerId, namespace)
    if type(acct) ~= "string" then return nil, why or "account_unavailable" end
    return acct
end

local function ensurePockets(acct)
    local snap, why = R.call(TX, "read", acct)
    if snap then return true end
    if why ~= "unknown_account" then return nil, why end
    local ok, owhy = R.call(TX, "open", acct, { capacityG = cfg().pocketsCapacityG or 30000 })
    if not ok then return nil, owhy end
    return true
end

local function pollStatus(opId)
    for i = 1, cfg().statusPolls or 6 do
        local st = R.call(TX, "status", opId)
        if type(st) == "table" then
            if st.state == "committed" then return "committed", st.receipt end
            if st.state == "failed" or st.state == "aborted" or st.state == "cancelled" or st.state == "expired"
                or st.state == "unknown" then
                return "failed", st.reason or st.state
            end
        end
        wait(math.min(500 * (2 ^ (i - 1)), 8000))
    end
    return "in_doubt"
end

local WORDS = {
    insufficient_funds = "Not enough eddies in your wallet. Nothing was charged.",
    capacity_exceeded = "Your pockets are full. Nothing was charged.",
    mint_denied = "The shop is not set up to sell yet (mint rule missing). Nothing was charged.",
    coordinator_unavailable = "Payments are offline right now. Nothing was charged.",
    store_unavailable = "Payments are unavailable right now. Nothing was charged.",
}

local function refused(reason, extra)
    local out = { ok = false, reason = tostring(reason), message = WORDS[reason] }
    for k, v in pairs(extra or {}) do out[k] = v end
    return out
end

function E.place(ctx, order)
    local ready, why = E.ready()
    if not ready and not (why == "items_not_defined" and E.defineItems()) then return refused(why, { retryable = true }) end
    local pockets, pwhy = account(ctx.playerId, "char")
    if not pockets then return refused(pwhy) end
    local wallet, wwhy = account(ctx.playerId, "cash")
    if not wallet then return refused(wwhy) end
    local okp, ewhy = ensurePockets(pockets)
    if not okp then return refused(ewhy) end
    local lines = {}
    for _, l in ipairs(order.lines) do
        lines[#lines + 1] = { item = l.productId, count = l.qty, from = storeAccount(), to = pockets }
    end
    if order.total > 0 then
        lines[#lines + 1] = { money = order.total, from = wallet, to = tillAccount(), reason = U.ascii(RES, 64) }
    end
    local spec = { opId = order.opId, kind = U.ascii(RES .. ".sale", 64), actor = pockets, reason = memo(),
        ttlMs = cfg().reservationTtlMs or 30000, lines = lines }
    -- 1. reserve (an order that committed already answers its receipt)
    local held, rwhy, info
    for attempt = 1, 4 do
        held, rwhy, info = R.call(TX, "reserve", spec)
        if held then break end
        if rwhy == "already_committed" then
            local receipt = type(info) == "table" and info.receipt or {}
            return { ok = true, ref = order.opId, replay = true, receipt = receipt.opId }
        end
        if not RETRY[rwhy] then return refused(rwhy) end
        wait(400 * attempt)
    end
    if not held then return refused(rwhy, { retryable = true }) end
    -- 2. commit with the same id until the outcome is known
    local receipt, cwhy
    for attempt = 1, 4 do
        receipt, cwhy = R.call(TX, "commit", order.opId)
        if receipt then
            return { ok = true, ref = order.opId, replay = receipt.replay == true,
                message = ("Paid %d €$. The goods are in your pockets."):format(order.total) }
        end
        if cwhy == "in_doubt" or cwhy == "busy" then
            local state, detail = pollStatus(order.opId)
            if state == "committed" then return { ok = true, ref = order.opId } end
            if state == "failed" then return refused(detail) end
            return { ok = false, reason = "in_doubt", inDoubt = true }
        end
        if not RETRY[cwhy] then break end
        wait(500 * attempt)
    end
    if cwhy ~= "expired" and cwhy ~= "cancelled" and cwhy ~= "unknown_operation" and cwhy ~= "aborted" then
        R.callSync(TX, "cancel", order.opId, U.ascii(RES .. ":" .. tostring(cwhy), 60))
    end
    if cwhy == "aborted" then
        R.warn(("eddies: operation %s aborted by the ledger; nothing was charged. If the server log shows "
            .. "SQL 1366 just above, the database is not utf8mb4 (dev/local_stack.sh db-utf8)"):format(order.opId))
        return refused("store_unavailable")
    end
    return refused(cwhy)
end

function E.status(_ctx, order)
    local st = R.call(TX, "status", order.opId)
    if type(st) ~= "table" then return { state = "unknown" } end
    if st.state == "committed" then return { state = "placed", ref = order.opId } end
    if st.state == "failed" or st.state == "aborted" or st.state == "cancelled" or st.state == "expired" then
        return { state = "failed", reason = st.reason or st.state }
    end
    return { state = "unknown" }
end

-- Test money into a player's cash wallet (/<res>.eddies). Needs its own mint rule (header).
function E.fund(playerId, amount)
    local cash, why = account(playerId, "cash")
    if not cash then return nil, why end
    local opId = U.ascii(RES .. ":funds:" .. U.hex(8), 96)
    return R.call(TX, "transfer", { opId = opId, kind = U.ascii(RES .. ".testfunds", 64), actor = cash,
        lines = { { money = amount, from = fundsAccount(), to = cash } } })
end

Shop.Providers.register("eddies", E)
Shop.Eddies = E
return E
