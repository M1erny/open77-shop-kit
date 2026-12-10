-- =============================================================================
-- shop -- server/providers/webhook.lua: hand the order to your own service
-- =============================================================================
-- At the till, after the hold, the server POSTs one JSON document to
-- ShopConfig.providers.webhook.url:
--
--   POST <url>
--   Authorization: Bearer <convar <res>_webhook_token>
--   Content-Type: application/json
--   Idempotency-Key: <opId>
--   { "type": "order.place", "opId": "...", "orderId": "...", "account": "<hash>",
--     "currency": "eddies", "total": 12, "items": 3, "age18": false, "store": "<res>",
--     "lines": [ { "productId": "cola_soda", "qty": 2, "price": 4 }, ... ] }
--
-- Your service answers 200 with { "ok": true, "ref": "A-1001", "message": "optional words" }
-- or { "ok": false, "reason": "out_of_stock", "message": "words for the player" }.
-- A 5xx, a timeout or a lost answer leaves the order "in doubt": the next hold
-- sends the SAME opId again, so your service must answer a known opId with the
-- order it already made (never a second one). "account" is a stable hash of the
-- player's OPEN//77 account, not the account itself.
--
-- The game server needs the "http.request" permission (open77.lua) and the host
-- in http.allowedHosts (server.jsonc). Keep the store's real API keys in YOUR
-- service: the game server only holds the bearer token, in a convar set from the
-- environment, never in a file (OP77_CONFIG__CONVARS__<RES>_WEBHOOK_TOKEN).
-- =============================================================================

local R = Shop.Runtime
local U = Shop.Util
local RES = R.RESOURCE

local H = {}

local function cfg() return (ShopConfig.providers or {}).webhook or {} end
local function token() return R.convar("webhook_token", "") end

-- A short stable hash of the account key: enough to tell players apart in your service, without
-- sending the license itself.
local function accountHash(account) return U.hash(account) end

function H.ready()
    local url = cfg().url
    if type(url) ~= "string" or not url:match("^https?://") then return nil, "webhook_not_configured" end
    if not url:match("^https://") and not url:match("^http://127%.0%.0%.1[:/]") and not url:match("^http://localhost[:/]") then
        return nil, "webhook_needs_https"
    end
    if token() == "" then return nil, "webhook_token_missing" end
    if not (Open77.http and Open77.http.request) then return nil, "http_unavailable" end
    return true
end

local function post(body)
    local req = Open77.http.request
    local headers = { ["Content-Type"] = "application/json", ["Authorization"] = "Bearer " .. token(),
        ["Idempotency-Key"] = body.opId }
    local text = json.encode(body)
    if type(req) == "table" and type(req.await) == "function" then
        local ok, r, e = pcall(req.await, { url = cfg().url, method = "POST", headers = headers, body = text,
            timeout = cfg().timeoutMs or 10000, responseType = "text" })
        if not ok then return nil, "http_raised" end
        if not r then return nil, e or "request_failed" end
        return r
    end
    -- the callback form of older server builds
    local box = {}
    local ok, accepted, why = pcall(req, cfg().url, function(status, b, h, err)
        box.done, box.status, box.body, box.err = true, status, b, err
    end, "POST", text, headers)
    if not ok then return nil, "http_raised" end
    if accepted == false then return nil, why or "request_refused" end
    local deadline = R.mono() + (cfg().timeoutMs or 10000) / 1000 + 5
    while not box.done do
        if R.mono() > deadline then return nil, "timeout" end
        Wait(50)
    end
    if (box.status or 0) == 0 then return nil, box.err or "request_failed" end
    return { status = box.status, body = box.body }
end

function H.place(ctx, order)
    local ok, why = H.ready()
    if not ok then return { ok = false, reason = why, retryable = true } end
    local lines = {}
    for i, l in ipairs(order.lines) do lines[i] = { productId = l.productId, qty = l.qty, price = l.price } end
    local r, err = post({ type = "order.place", opId = order.opId, orderId = order.id, account = accountHash(ctx.account),
        currency = order.currency, total = order.total, items = order.items, age18 = order.age18 == true,
        store = RES, lines = lines })
    if not r then
        -- nothing came back: the service may or may not have made the order
        R.warn(("webhook: order %s: %s; the next hold sends the same opId"):format(order.id, tostring(err)))
        return { ok = false, reason = "in_doubt", inDoubt = true }
    end
    local status = tonumber(r.status) or 0
    if status >= 500 then return { ok = false, reason = "in_doubt", inDoubt = true } end
    local okDecode, answer = pcall(json.decode, r.body or "")
    if not okDecode or type(answer) ~= "table" then
        R.warn(("webhook: order %s: HTTP %d with a body that is not JSON"):format(order.id, status))
        return { ok = false, reason = status >= 400 and "webhook_refused" or "in_doubt", inDoubt = status < 400 }
    end
    if status >= 200 and status < 300 and answer.ok == true then
        return { ok = true, ref = U.truncateUtf8(tostring(answer.ref or order.id), 64),
            message = type(answer.message) == "string" and U.truncateUtf8(answer.message, 200) or nil }
    end
    return { ok = false, reason = U.cleanId(answer.reason, 48) or ("http_" .. status),
        message = type(answer.message) == "string" and U.truncateUtf8(answer.message, 200) or nil }
end

Shop.Providers.register("webhook", H)
return H
