-- =============================================================================
-- shop -- server/services/world.lua: where the store stands, and what a client needs
-- =============================================================================
-- The placement (origin + yaw) comes from, first found wins:
--   1. the convars <res>_origin "x,y,z" and <res>_yaw (dev/local_stack.sh sync writes them)
--   2. ShopConfig.store.origin / yaw
--   3. /<res>.place in game (kept in Open77.kvp, survives restarts)
-- Use the SAME four numbers for ncwe-headless --at x,y,z,yaw (world/build_world.sh):
-- then the 3D store and the shelves the resource knows line up exactly.
--
-- setupFor(id) is the one message a client builds the shop from (the products and
-- the pick map it has already: shared/content.lua). It is small on purpose.
-- =============================================================================

Shop = Shop or {}
local W = { placement = nil, revision = 0 }
local R, U, G = Shop.Runtime, Shop.Util, Shop.Geometry
local RES = R.RESOURCE

local function content() return ShopContent end

function W.load()
    local origin = U.parseVec3(R.convar("origin", ""))
    local cfg = ShopConfig.store or {}
    if origin then
        W.placement = { origin = origin, yaw = tonumber(R.convar("yaw", "0")) or 0,
            bucket = math.tointeger(tonumber(R.convar("bucket", "0"))) or 0, source = "convar" }
    elseif G.vec(cfg.origin) then
        W.placement = { origin = G.vec(cfg.origin), yaw = tonumber(cfg.yaw) or 0, bucket = math.tointeger(cfg.bucket) or 0,
            source = "config" }
    elseif cfg.allowAdminPlacement ~= false then
        local saved = R.kvpGet("placement")
        if type(saved) == "table" and G.vec(saved.origin) then
            W.placement = { origin = G.vec(saved.origin), yaw = tonumber(saved.yaw) or 0,
                bucket = math.tointeger(saved.bucket) or 0, source = "admin" }
        end
    end
    W.revision = W.revision + 1
    if W.placement then
        local o = W.placement.origin
        R.info(("placed (%s) at %.2f, %.2f, %.2f yaw %.1f"):format(W.placement.source, o.x, o.y, o.z, W.placement.yaw))
    else
        R.warn(("not placed: set the convars %s_origin and %s_yaw, ShopConfig.store.origin, or stand at the "
            .. "entrance facing in and run /%s.place"):format(RES, RES, RES))
    end
    if Shop.Pedestrians then Shop.Pedestrians.sync() end
end

function W.isPlaced() return W.placement ~= nil end

-- The player's position in the store frame, or nil, reason.
function W.localOf(playerId)
    local P = W.placement
    if not P then return nil, "not_placed" end
    local pos = R.position(playerId)
    if not pos then return nil, "position_unknown" end
    if (pos.bucket or 0) ~= (P.bucket or 0) then return nil, "not_in_store" end
    return G.toLocal(P, pos)
end

-- In the footprint (plus slack)?
function W.inStore(playerId, slack)
    local p, why = W.localOf(playerId)
    if not p then return nil, why end
    local f = content().store.footprint
    slack = slack or 0.6
    if p.x < f.min[1] - slack or p.x > f.max[1] + slack or p.y < f.min[2] - slack or p.y > f.max[2] + slack
        or p.z < f.min[3] - 1.0 or p.z > f.max[3] + 0.5 then
        return nil, "not_in_store"
    end
    return p
end

function W.till(id)
    for _, t in ipairs(content().store.tills) do if t.id == id then return t end end
    return nil
end

function W.toWorld(p) return W.placement and G.toWorld(W.placement, p) or nil end

-- The message a client builds the shop from.
function W.setupFor(playerId)
    local lang = R.language(playerId)
    local out = { ok = true, placed = W.placement ~= nil, version = content().version, lang = lang,
        trace = R.tracing() or nil }
    if not W.placement then return out end
    local o = W.placement.origin
    out.placement = { origin = { x = o.x, y = o.y, z = o.z }, yaw = W.placement.yaw }
    out.keys = ShopConfig.keys
    out.holdMs = (ShopConfig.till or {}).holdMs or 1500
    out.webBasket = ShopConfig.webBasket ~= false or nil
    out.age = (ShopConfig.age or {}).mode or "confirm"
    local b = content().store.blip
    if b and (ShopConfig.blip or {}).enabled ~= false then
        out.blip = { position = W.toWorld(b.at), sprite = b.sprite, title = U.text(b.title, lang),
            description = U.text(b.description, lang) }
    end
    return out
end

function W.pushSetup(playerId)
    TriggerClientEvent(RES .. ":setup", playerId, W.setupFor(playerId))
end

function W.pushSetupAll()
    if not (Open77.players and Open77.players.all) then return end
    local ok, ids = pcall(Open77.players.all)
    if not ok or type(ids) ~= "table" then return end
    for _, id in ipairs(ids) do W.pushSetup(id) end
end

-- /<res>.place: the store's origin at the player's feet, its +Y the way they face.
function W.adminPlace(playerId)
    local cfg = ShopConfig.store or {}
    if U.parseVec3(R.convar("origin", "")) then return nil, "placed_by_convar (" .. RES .. "_origin)" end
    if G.vec(cfg.origin) then return nil, "placed_by_config (ShopConfig.store.origin)" end
    if cfg.allowAdminPlacement == false then return nil, "admin_placement_disabled" end
    local pos = R.position(playerId)
    if not pos then return nil, "position_unknown" end
    local placement = { origin = { x = pos.x, y = pos.y, z = pos.z }, yaw = G.normalizeYaw(R.heading(playerId) or 0),
        bucket = pos.bucket or 0 }
    R.kvpSet("placement", placement)
    W.load()
    W.pushSetupAll()
    return W.placement
end

function W.adminUnplace()
    R.kvpSet("placement", nil)
    W.placement = nil
    W.load()
    W.pushSetupAll()
    return true
end

Shop.World = W
return W
