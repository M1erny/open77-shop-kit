-- =============================================================================
-- shop -- server/services/pedestrians.lua: keep the crowd out of the shop
-- =============================================================================
-- A world mod has collision but no navmesh: the game's pedestrian lanes still
-- run where your shop now stands, and walkers walk through its walls.
-- open77_pedestrians exports exclude(key, { x, y, z, radius, height }) and
-- unexclude(key): no pedestrian spawns, sits or visits a crowd spot inside a
-- zone, and a walker that walks into one is removed (on its next pass, 250 ms).
-- The zones are content/store.json "pedestrians" (store frame), moved with the
-- placement. exclude replaces a zone under the same key, so this runs again
-- whenever the placement changes, open77_pedestrians starts or a player is ready.
--
-- A walker is removed only once it is INSIDE a zone: make the zone reach a few
-- metres past the walls on the sides where lanes come in, or people step in
-- through the glass before they vanish. The server convar
-- open77_pedestrians_exclusions ("x,y,z,radius,height") does the same for one
-- circle without this resource (dev/local_stack.sh sync writes it too).
-- =============================================================================

Shop = Shop or {}
local P = { applied = {} }
local R = Shop.Runtime
local RESOURCE = "open77_pedestrians"
local PREFIX = R.RESOURCE .. ":store:"

function P.zones()
    local out = {}
    local W = Shop.World
    if not (W and W.placement) or ((ShopConfig.pedestrians or {}).enabled == false) then return out end
    for _, z in ipairs(ShopContent.store.pedestrians or {}) do
        local w = W.toWorld(z.at)
        if w then out[PREFIX .. z.id] = { x = w.x, y = w.y, z = w.z, radius = z.radius, height = z.height } end
    end
    return out
end

function P.sync()
    if not R.resourceRunning(RESOURCE) then
        P.applied = {}
        return nil, "pedestrians_not_running"
    end
    local zones, n, failed = P.zones(), 0, nil
    for key, zone in pairs(zones) do
        local ok, why = R.callSync(RESOURCE, "exclude", key, zone)
        if ok then n = n + 1; P.applied[key] = zone else failed = failed or tostring(why) end
    end
    for key in pairs(P.applied) do
        if not zones[key] then R.callSync(RESOURCE, "unexclude", key); P.applied[key] = nil end
    end
    if failed then
        R.warn("pedestrian exclusions: " .. RESOURCE .. ".exclude refused a zone (" .. failed .. "): walkers may walk through the walls")
        return nil, failed
    end
    if n > 0 then R.debug(("pedestrian exclusions: %d zone(s)"):format(n)) end
    return n
end

if AddEventHandler then
    AddEventHandler("onResourceStart", function(name)
        if name == RESOURCE then CreateThread(function() Wait(500); P.sync() end) end
    end)
end

Shop.Pedestrians = P
return P
