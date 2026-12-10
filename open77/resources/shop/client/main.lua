-- =============================================================================
-- shop -- client/main.lua  (the platform for client/immersive.lua; decides nothing)
-- =============================================================================
-- * Asks the server for the setup (where the shop stands, the keys) and builds the
--   shelves from shared/content.lua: no product list travels over the network.
-- * Gives client/immersive.lua the camera (Open77.camera.view), native world
--   anchors (cards), key mappings, toasts and server calls, and ticks it every
--   ~33 ms while the player is inside.
-- * A map blip, and a "Basket" prompt at each till (open77_interactions) that
--   opens the WebUI basket page. Page payloads are COPIED before they go to the
--   server (ShopImm.plain): tables decoded from the page's JSON carry the bridge's
--   own markers, and Open77.net refuses them ("callback_arguments_not_serializable").
-- * `<res>.trace on` on the server: what this side does goes to the game's log
--   (Cyberpunk 2077/red4ext/logs/open77-*.log).
-- =============================================================================

local RES = GetCurrentResourceName()
local LOG = "[" .. RES .. "] "

local setup = nil
local imm = nil
local announced, built = false, nil
local keysRegistered = false
local handles, blipId = {}, nil
local page, pageReady, pageOpen = nil, false, false

local function trace(text)
    if setup and setup.trace then print(LOG .. "trace " .. text) end
end

local function now() return Open77.time and Open77.time.monotonic and Open77.time.monotonic() or (GetGameTimer() / 1000) end

local function lang() return setup and setup.lang or "en" end

-- A server callback, answered as a table: the answer, or { ok = false, reason } when the call itself
-- failed (callback_timeout, ...). Failures are traced with how long they took.
local function ask(name, timeoutMs, ...)
    local started = now()
    local res = table.pack(pcall(Open77.net.callAwait, { name = name, timeout = timeoutMs or 10000 }, ...))
    local took = math.floor((now() - started) * 1000 + 0.5)
    if not res[1] then
        trace(("ask %s failed: client_error (%s) after %d ms"):format(name, tostring(res[2]), took))
        return { ok = false, reason = "client_error" }
    end
    local value, why = res[2], res[3]
    if value == nil then
        trace(("ask %s failed: %s after %d ms"):format(name, tostring(why or "no_answer"), took))
        return { ok = false, reason = why or "no_answer" }
    end
    if type(value) == "table" and value.ok == false then trace(("ask %s refused: %s after %d ms"):format(name, tostring(value.reason), took)) end
    return value
end

-- Native toasts (the game's own popup); the notifications resource only when that is refused.
local function notify(text)
    if Open77.hud and type(Open77.hud.notify) == "function" then
        local ran, ok = pcall(Open77.hud.notify, text, { replace = true })
        if ran and ok ~= false then return end
    end
    pcall(Open77.exports.call, "open77_notifications", "show", { type = "info", title = setup and setup.blip and setup.blip.title or RES,
        message = text, durationMs = 3000 })
end

local function vec3(v)
    if type(v) ~= "table" then return nil end
    local x, y, z = v.x or v[1], v.y or v[2], v.z or v[3]
    if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil end
    return { x = x, y = y, z = z }
end

-- Open77.camera.view() answers ONE table { position, forward } (not two values).
local viewFailed = false
local function cameraView()
    local ok, v = pcall(Open77.camera.view)
    local pos, fwd = ok and type(v) == "table" and vec3(v.position), ok and type(v) == "table" and vec3(v.forward)
    if pos and fwd then return pos, fwd end
    if not viewFailed then
        viewFailed = true
        print(LOG .. "camera view unavailable: " .. (ok and ("unexpected answer " .. type(v)) or tostring(v)))
    end
    return nil
end

local function interactions(method, ...)
    local ok, promise, why = pcall(Open77.exports.call, "open77_interactions", method, ...)
    if not ok or not promise then return nil, why end
    return promise:await()
end

-- While a pack card is up it owns E: this resource's prompts step aside (setEnabled only touches
-- the caller's own prompts). One worker applies the latest wish, so a quick off/on keeps its order.
local promptsWanted, promptsApplied, promptsBusy = true, nil, false
local function setPrompts(on)
    promptsWanted = on == true
    if promptsBusy or promptsWanted == promptsApplied then return end
    promptsBusy = true
    CreateThread(function()
        local tries = 0
        while promptsWanted ~= promptsApplied and tries < 3 do
            local want = promptsWanted
            local res = interactions("setEnabled", want)
            if type(res) == "table" and res.ok then promptsApplied = want else tries = tries + 1; Wait(200) end
        end
        promptsBusy = false
    end)
end

-- ---------------------------------------------------------------------------
-- The WebUI basket page
-- ---------------------------------------------------------------------------
local function pageModel(basket)
    local lines, items, total, age = {}, 0, 0, false
    local byId = {}
    for _, p in ipairs(ShopContent.catalog.products) do byId[p.id] = p end
    for _, l in ipairs((basket or {}).lines or {}) do
        local p = byId[l.p]
        if p then
            local name = type(p.name) == "table" and (p.name[lang()] or p.name.en) or tostring(p.name)
            lines[#lines + 1] = { id = l.p, name = name, qty = l.q, price = p.price, subtotal = p.price * l.q, age18 = p.age18 == true }
            items, total = items + l.q, total + p.price * l.q
            if p.age18 then age = true end
        end
    end
    local t = ShopText[lang()] or ShopText.en
    return { lines = lines, items = items, total = total, age18 = age, currency = ShopContent.catalog.currency,
        store = setup and setup.blip and setup.blip.title or RES, words = t }
end

local function closePage(reason)
    if not page then return end
    if pageOpen then trace("basket page closed (" .. tostring(reason) .. ")") end
    pageOpen = false
    pcall(page.setFocus, page, false, false)
    pcall(page.send, page, "close", {})
end

-- page op -> the callback and its arguments (every argument comes out of ShopImm.plain)
local OPS = {
    basket = { "basket", 10000, function() end },
    putBack = { "putBack", 10000, function(a) return a.productId, a.op end },
    checkout = { "checkout", 10000, function(a) return a.tillId end },
    confirm = { "confirm", 60000, function(a) return a.orderId, a.ageConfirmed == true end },
}

local function createPage()
    if page then return end
    local surface, reason = Open77.webui.create({ entry = "webui/index.html", layer = "menu", transparent = true, visible = true,
        width = 1920, height = 1080 })
    if not surface then print(LOG .. "WebUI not created: " .. tostring(reason)); return end
    page = surface
    local function ready()
        pageReady = true
        if pageOpen then pcall(page.send, page, "view", pageModel(imm and imm.basketView)) end
    end
    page:on("ready", ready)
    page:on("close", function() closePage("page") end)
    page:on(RES, function(payload, requestId)
        CreateThread(function()
            if type(payload) ~= "table" or type(payload.op) ~= "string" or not OPS[payload.op] or not pageOpen then
                return page:reply(requestId, { ok = false, reason = "invalid_request" }, true)
            end
            local spec = OPS[payload.op]
            local args = type(payload.args) == "table" and ShopImm.plain(payload.args) or {}
            local res = ask(RES .. ":" .. spec[1], spec[2], spec[3](args))
            if type(res) ~= "table" then res = { ok = false, reason = "bad_answer" } end
            if res.basket and imm then imm:keepBasket(res.basket) end
            if res.basket then res.model = pageModel(res.basket) end
            page:reply(requestId, res, true)
        end)
    end)
end

local function openPage()
    if not page or not pageReady then return notify(ShopText.get(lang(), "unexpected"):format("page_not_ready")) end
    CreateThread(function()
        local res = ask(RES .. ":basket", 10000)
        if type(res) ~= "table" or not res.ok then return notify(ShopText.reason(lang(), res and res.reason) or "…") end
        if imm then imm:keepBasket(res.basket) end
        pageOpen = true
        page:setFocus(false, true)          -- the cursor only: chat and movement keep the keyboard
        local model = pageModel(res.basket)
        model.tillId = imm and imm.till and imm.tills[imm.till] and imm.tills[imm.till].id or nil
        page:send("view", model)
        trace("basket page opened")
    end)
end

-- ---------------------------------------------------------------------------
-- Building the shop from the setup
-- ---------------------------------------------------------------------------
local immEnv = {
    res = RES,
    view = cameraView,
    anchors = {
        create = function(opts) return Open77.anchors.create(opts) end,
        update = function(id, patch) Open77.anchors.update(id, patch) end,
        remove = function(id) Open77.anchors.remove(id) end,
    },
    call = ask,
    spawn = function(fn) CreateThread(fn) end,
    now = now,
    notify = notify,
    trace = trace,
    prompts = setPrompts,
    keyFor = function(action)
        local ok, key = pcall(Open77.input.keyFor, RES .. "_" .. action)
        return ok and key or nil
    end,
    basketChanged = function(b) if pageOpen and page then pcall(page.send, page, "view", pageModel(b)) end end,
}

local function registerKeys(keys)
    if keysRegistered or not (Open77.input and Open77.input.registerKeyMapping) then return end
    keysRegistered = true
    local names = { take = "key_take", putBack = "key_put_back", confirm = "key_confirm" }
    for action, word in pairs(names) do
        local spec = { id = RES .. "_" .. action, name = ShopText.get(lang(), word), key = (keys or {})[action] or "E",
            onPressed = function()
                trace("key " .. action)
                if imm and not pageOpen then imm:onKey(action, true) end
            end }
        if action == "confirm" then
            spec.hold = true
            spec.onReleased = function() if imm then imm:onKey(action, false) end end
        end
        local ok, why = Open77.input.registerKeyMapping(spec)
        if not ok then print(LOG .. "key mapping " .. action .. " refused: " .. tostring(why)) end
    end
end

local function teardown()
    pcall(interactions, "clear")
    handles = {}
    if blipId then pcall(Open77.blips.remove, blipId); blipId = nil end
end

local function build()
    if not setup or not setup.placed then
        teardown()
        if imm then imm:clear(); imm.enabled = false end
        return
    end
    if setup.version ~= ShopContent.version then
        print(LOG .. ("content differs: server %s, this client %s (restart the resource on both)"):format(
            tostring(setup.version), tostring(ShopContent.version)))
    end
    local sig = ("%s|%s|%s|%s|%s"):format(setup.placement.origin.x, setup.placement.origin.y, setup.placement.yaw,
        setup.lang, tostring(setup.trace))
    if sig == built then return end
    built = sig
    teardown()
    imm = imm or ShopImm.new(immEnv)
    if not imm:setup(ShopContent, setup) then print(LOG .. "nothing to show: empty pick map and no till") end
    registerKeys(setup.keys)
    -- the basket prompt at each till
    if setup.webBasket then
        for _, t in ipairs(imm.tills or {}) do
            local res, why = interactions("create", { id = RES .. "_basket_" .. t.id, position = { x = t.x, y = t.y, z = t.z },
                distance = t.r + 0.5, markerDistance = 10, marker = "shop", requireLookAt = false, priority = 15,
                label = ShopText.get(lang(), "prompt_basket"), description = ShopText.get(lang(), "prompt_basket_desc"),
                key = "E", event = RES .. ":i:basket" })
            if type(res) == "table" and res.ok then handles[#handles + 1] = res.handle
            else print(LOG .. "basket prompt refused: " .. tostring(why or (res and res.error))) end
        end
    end
    if setup.blip and setup.blip.position then
        local id, why = Open77.blips.create({ position = setup.blip.position, sprite = setup.blip.sprite or "food",
            title = setup.blip.title, description = setup.blip.description })
        if id then blipId = id else print(LOG .. "blip refused: " .. tostring(why)) end
    end
    CreateThread(function() if imm then imm:refreshBasket() end end)
    trace(("built: %d packs, %d till(s)"):format(imm.n or 0, #(imm.tills or {})))
end

-- ---------------------------------------------------------------------------
-- The loop: ~30 ticks a second inside, slow outside
-- ---------------------------------------------------------------------------
CreateThread(function()
    local inside, tickError = false, nil
    while true do
        if imm and imm.enabled and not pageOpen then
            local pos = cameraView()
            if pos and imm:inStore(pos) then
                if not inside then inside = true; trace("in the shop") end
                local ran, err = pcall(imm.tick, imm)
                if not ran and err ~= tickError then tickError = err; print(LOG .. "tick failed: " .. tostring(err)) end
                Wait(33)
            else
                if inside then inside = false; imm:rest(); trace("left the shop") end
                Wait(400)
            end
        else
            if imm and pageOpen then imm:rest() end
            Wait(250)
        end
    end
end)

-- ---------------------------------------------------------------------------
-- Events and lifecycle (worldReady does not fire after a hot reload: both are handled)
-- ---------------------------------------------------------------------------
RegisterNetEvent(RES .. ":setup", function(data)
    if type(data) ~= "table" then return end
    setup = data
    if announced then CreateThread(build) end
end)

-- E on a till's "Basket" prompt (open77_interactions emits the prompt's event on this client)
AddEventHandler(RES .. ":i:basket", function() if not (imm and imm:cardUp()) then openPage() end end)

AddEventHandler("open77:worldReady", function()
    if announced then return end
    announced = true
    CreateThread(function()
        if not setup then setup = ask(RES .. ":setup", 10000) end
        build()
    end)
end)

AddEventHandler("onClientResourceStart", function(name)
    if name ~= RES then return end
    createPage()
    CreateThread(function()
        Wait(500)
        if announced then return end
        local ok, state = pcall(Open77.character.state)
        if not ok or not state or not state.attached then return end
        announced = true
        setup = ask(RES .. ":setup", 10000)
        build()
    end)
end)

AddEventHandler("onClientResourceStop", function(name)
    if name ~= RES then return end
    teardown()
    if imm then imm:clear(); imm = nil end
    if page then pcall(page.setFocus, page, false, false); pcall(page.destroy, page); page = nil end
end)

AddEventHandler("open77:pauseKey", function() if pageOpen then closePage("escape") end end)
AddEventHandler("open77:session:ended", function() closePage("session_ended") end)
