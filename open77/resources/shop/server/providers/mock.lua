-- =============================================================================
-- shop -- server/providers/mock.lua: an order provider with no money and no network
-- =============================================================================
-- Keeps orders in memory and answers like a real provider would, so the whole
-- shelf -> basket -> till -> order path can be built and tested before any money
-- or store API is involved. ShopConfig.providers.mock.outcome tries the error paths:
--   "ok"     every order is placed
--   "fail"   every order is refused (reason "mock_refused")
--   "doubt"  the first place() of an order loses its answer (in doubt); status()
--            then says it was placed, as a real provider often would
-- =============================================================================

local P = Shop.Providers

local M = { orders = {}, seq = 0 }

local function cfg() return (ShopConfig.providers or {}).mock or {} end

function M.ready() return true end

function M.place(ctx, order)
    local known = M.orders[order.opId]
    if known then return { ok = true, ref = known.ref, replay = true } end
    local outcome = cfg().outcome or "ok"
    if outcome == "fail" then
        return { ok = false, reason = "mock_refused",
            message = "The mock provider refused the order (providers.mock.outcome = \"fail\")." }
    end
    M.seq = M.seq + 1
    local ref = ("MOCK-%04d"):format(M.seq)
    M.orders[order.opId] = { ref = ref, account = ctx.account, total = order.total, items = order.items }
    if outcome == "doubt" and not M.doubted then
        M.doubted = true
        return { ok = false, reason = "in_doubt", inDoubt = true }
    end
    return { ok = true, ref = ref, message = ("Order %s: %d €$ (mock provider, nothing was charged)."):format(ref, order.total) }
end

function M.status(_ctx, order)
    local known = M.orders[order.opId]
    if known then return { state = "placed", ref = known.ref } end
    return { state = "unknown" }
end

P.register("mock", M)
return M
