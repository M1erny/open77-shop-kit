-- The client scripts in a sandbox shaped like the game's: no os, io, debug, package, require, load,
-- setmetatable / getmetatable, coroutine.create / resume / wrap or string.dump (a call to one of them
-- passes offline and raises in game). Then client/main.lua runs against the fake server: start,
-- setup, keys, a take through a key press, and a page payload with a metatable reaching the server.
local T = dofile(TEST_DIR .. "/harness.lua")
local F = dofile(TEST_DIR .. "/fake_open77.lua")

-- ---------------------------------------------------------------------------
-- 1. Static: nothing the client sandbox removes is called
-- ---------------------------------------------------------------------------
local function codeOnly(src)
    local out, i, n = {}, 1, #src
    local function blank(s) return (s:gsub("[^\n]", " ")) end
    while i <= n do
        local c = src:sub(i, i)
        if src:sub(i, i + 1) == "--" then
            local eq = src:match("^%[(=*)%[", i + 2)
            local stop
            if eq then stop = select(2, src:find("]" .. eq .. "]", i + 4 + #eq, true)) or n
            else stop = (src:find("\n", i, true) or n + 1) - 1 end
            out[#out + 1] = blank(src:sub(i, stop)); i = stop + 1
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then j = j + 2 elseif d == c or d == "\n" then break else j = j + 1 end
            end
            out[#out + 1] = c .. blank(src:sub(i + 1, j - 1)) .. c; i = j + 1
        elseif c == "[" and src:match("^%[=*%[", i) then
            local eq = src:match("^%[(=*)%[", i)
            local stop = select(2, src:find("]" .. eq .. "]", i + 2 + #eq, true)) or n
            out[#out + 1] = blank(src:sub(i, stop)); i = stop + 1
        else
            out[#out + 1] = c; i = i + 1
        end
    end
    return table.concat(out)
end

local FORBIDDEN = {
    { "%f[%w_]([%a_][%w_]*)%s*[%.%[]", { os = true, io = true, debug = true, package = true } },
    { "%f[%w_]([%a_][%w_]*)%s*%(", { require = true, load = true, loadfile = true, dofile = true, collectgarbage = true,
        setmetatable = true, getmetatable = true } },
    { "%f[%w_](coroutine%s*%.%s*[%a_]+)%s*%(", { ["coroutine.create"] = true, ["coroutine.resume"] = true, ["coroutine.wrap"] = true } },
    { "%f[%w_](string%s*%.%s*dump)%s*%(", { ["string.dump"] = true } },
}

T.test("every client and shared script calls nothing the client sandbox removes", function()
    local scripts = {}
    for _, s in ipairs(T.manifest("shared_script")) do scripts[#scripts + 1] = s end
    for _, s in ipairs(T.manifest("client_script")) do scripts[#scripts + 1] = s end
    T.ok(#scripts >= 4, "the manifest lists them")
    local found = {}
    for _, rel in ipairs(scripts) do
        local code = codeOnly(T.readFile(T.path(rel)))
        for _, rule in ipairs(FORBIDDEN) do
            for at, name in code:gmatch("()" .. rule[1]) do
                local key = name:gsub("%s", "")
                if rule[2][key] and not code:sub(math.max(1, at - 40), at - 1):match("[%.:]%s*$") then
                    found[#found + 1] = ("%s:%d %s"):format(rel, select(2, code:sub(1, at):gsub("\n", "")) + 1, key)
                end
            end
        end
    end
    T.eq(table.concat(found, "\n"), "", "calls the client sandbox does not have")
end)

-- ---------------------------------------------------------------------------
-- 2. client/main.lua against the fake server
-- ---------------------------------------------------------------------------
F.convars.shop_origin = "300.0,-200.0,10.0"
F.convars.shop_yaw = "90"
F.addPlayer(1, {})
F.loadResource(RESOURCE_ROOT)

local C = { threads = {}, handlers = {}, keys = {}, anchors = {}, toasts = {}, prompts = {}, blips = {}, page = nil }
local view = { position = { x = 0, y = 0, z = 0 }, forward = { x = 0, y = 1, z = 0 } }

local env = {}
for _, name in ipairs({ "string", "table", "math", "utf8", "pairs", "ipairs", "next", "type", "tostring", "tonumber",
    "pcall", "xpcall", "error", "assert", "select", "rawget", "rawset", "rawequal", "rawlen" }) do env[name] = _G[name] end
env.coroutine = { yield = coroutine.yield, running = coroutine.running, isyieldable = coroutine.isyieldable, status = coroutine.status }
env.print = function(...) C.printed = (C.printed or "") .. table.concat({ ... }, " ") .. "\n" end
env.GetCurrentResourceName = function() return "shop" end
env.GetGameTimer = function() return math.floor(F.mono * 1000) end
env.CreateThread = function(fn) C.threads[#C.threads + 1] = { co = coroutine.create(fn), wake = F.mono } end
env.Wait = function(ms) coroutine.yield(ms or 0) end
env.AddEventHandler = function(name, fn) C.handlers[name] = C.handlers[name] or {}; table.insert(C.handlers[name], fn) end
env.RegisterNetEvent = function(name, fn) env.AddEventHandler(name, fn) end

local function emit(name, ...)
    for _, fn in ipairs(C.handlers[name] or {}) do
        local args = table.pack(...)
        env.CreateThread(function() fn(table.unpack(args, 1, args.n)) end)
    end
end

-- runs the client's threads for `seconds` of game time in 33 ms frames
local function run(seconds)
    local untilAt = F.mono + seconds
    while F.mono < untilAt do
        local list = C.threads
        C.threads = {}
        for _, t in ipairs(list) do
            if t.wake <= F.mono then
                local ok, ms = coroutine.resume(t.co)
                if not ok then error("client thread: " .. tostring(ms)) end
                if coroutine.status(t.co) == "suspended" then t.wake = F.mono + (ms or 0) / 1000; C.threads[#C.threads + 1] = t end
            else
                C.threads[#C.threads + 1] = t
            end
        end
        F.advance(0.033)
    end
end

local nextId = 0
local function id() nextId = nextId + 1; return nextId end
local pageHandlers, pageSent, pageReplies = {}, {}, {}
env.Open77 = {
    time = { monotonic = function() return F.mono end },
    net = {
        callAwait = function(opts, ...)
            assert(type(opts) == "table" and type(opts.name) == "string", "callAwait({ name, timeout }, ...)")
            -- what the client sends must be plain data: the fake counts it and refuses functions
            return F.callback(1, opts.name, ...)
        end,
    },
    camera = { view = function() return view end },
    anchors = {
        create = function(o) local i = id(); C.anchors[i] = o; return i end,
        update = function(i, patch) for k, v in pairs(patch) do C.anchors[i][k] = v end end,
        remove = function(i) C.anchors[i] = nil end,
    },
    input = {
        registerKeyMapping = function(spec) C.keys[spec.id] = spec; return true end,
        keyFor = function() return nil end,
    },
    hud = { notify = function(text) C.toasts[#C.toasts + 1] = text; return true end },
    exports = {
        call = function(resource, method, def)
            return { await = function()
                if resource == "open77_interactions" and method == "create" then C.prompts[#C.prompts + 1] = def end
                return { ok = true, handle = id() }
            end }
        end,
    },
    blips = { create = function(o) C.blips[#C.blips + 1] = o; return id() end, remove = function() return true end },
    webui = {
        create = function(opts)
            local page = { opts = opts }
            function page:on(name, fn) pageHandlers[name] = fn end
            function page:send(name, payload) pageSent[#pageSent + 1] = { name = name, payload = payload } end
            function page:reply(requestId, res) pageReplies[requestId] = res end
            function page:setFocus() end
            function page:destroy() end
            C.page = page
            return page
        end,
    },
    character = { state = function() return { attached = true } end },
}

for _, rel in ipairs({ "shared/content.lua", "shared/i18n.lua", "client/immersive.lua", "client/main.lua" }) do
    assert(loadfile(T.path(rel), "t", env))()
end

local PL = Shop.World.placement
local function lookAt(storeEye, storeTarget)
    local G = Shop.Geometry
    local e, t = G.toWorld(PL, storeEye), G.toWorld(PL, storeTarget)
    local dx, dy, dz = t.x - e.x, t.y - e.y, t.z - e.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    view = { position = e, forward = { x = dx / len, y = dy / len, z = dz / len } }
    F.players[1].pos = { x = e.x, y = e.y, z = e.z - 1.65, bucket = 0 }
end

T.test("on start the client asks the setup and builds: keys, the basket prompt, the blip, the page", function()
    emit("onClientResourceStart", "shop")
    run(1)
    T.ok(C.keys.shop_take and C.keys.shop_putBack and C.keys.shop_confirm, "three key mappings")
    T.eq(C.keys.shop_take.key, "E")
    T.eq(C.keys.shop_confirm.hold, true, "the confirm key is a hold")
    T.eq(#C.prompts, 1, "one basket prompt (one till)")
    T.eq(C.prompts[1].event, "shop:i:basket")
    T.eq(#C.blips, 1)
    T.ok(C.page and C.page.opts.entry == "webui/index.html", "the basket page")
end)

T.test("walking up to a pack shows its card; the key press takes it at the server", function()
    local pm = ShopContent.pickmap
    local f
    for _, g in ipairs(pm.facings) do if pm.products[g[1]] == "iced_coffee" then f = g; break end end
    local o = ({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } })[f[9]]
    lookAt({ f[2] + o[1] * 0.9, f[3] + o[2] * 0.9, 1.65 }, { f[2], f[3], f[4] })
    run(0.2)
    local card
    for _, a in pairs(C.anchors) do if a.tag == "shop.pack" then card = a end end
    T.ok(card and card.visible ~= false, "a pack card")
    T.eq(card.presentation.label, "Iced Coffee · 7 €$")
    C.keys.shop_take.onPressed()
    run(0.2)
    T.eq(C.toasts[#C.toasts], "Added: Iced Coffee (1 in basket)")
end)

T.test("the basket page's payload is copied before it goes to the server (no metatables reach Open77.net)", function()
    pageHandlers.ready()
    emit("shop:i:basket")               -- E on the prompt while a pack card is up: the card owns E
    run(0.3)
    T.eq(#pageSent, 0, "no page while a pack card is up")
    local t = ShopContent.store.tills[1]
    lookAt({ t.at[1] + 1.0, t.at[2], 1.65 }, t.at)
    run(0.2)
    emit("shop:i:basket")
    run(0.3)
    local view1 = pageSent[#pageSent]
    T.eq(view1.name, "view")
    T.eq(view1.payload.lines[1].name, "Iced Coffee")
    -- the page's args as the bridge decodes them: an array marker metatable and a stray function
    local args = setmetatable({ productId = "iced_coffee", op = "page-1", extra = print }, { __jsontype = "object" })
    pageHandlers.shop({ op = "putBack", args = args }, 7)
    run(0.3)
    T.eq(pageReplies[7].ok, true)
    T.eq(pageReplies[7].model.items, 0)
end)

T.test("nothing raised, nothing printed but trace lines", function()
    T.eq(F.errors, {})
    T.ok(not (C.printed or ""):find("failed"), C.printed)
end)

return T.finish()
