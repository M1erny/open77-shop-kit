-- =============================================================================
-- shop -- server/lib/geometry.lua: the store frame <-> the world
-- =============================================================================
-- The store frame: metres, +X right when you stand on the street facing the
-- shop, +Y into the shop, +Z up, origin on the floor in the middle of the door.
-- A placement { origin = {x,y,z}, yaw } turns it by `yaw` degrees about +Z
-- (counter-clockwise seen from above; 0 = the shop's +Y on the world's +Y) and
-- moves it to `origin`. ncwe-headless --at x,y,z,yaw uses the same convention,
-- so the 3D store and the resource line up when both get the same four numbers.
-- =============================================================================

Shop = Shop or {}
local G = {}

local RAD = math.pi / 180

function G.normalizeYaw(deg)
    deg = (deg or 0) % 360
    if deg > 180 then deg = deg - 360 end
    return deg
end

function G.vec(t)
    if type(t) ~= "table" then return nil end
    local x, y, z = t.x or t[1], t.y or t[2], t.z or t[3]
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    return { x = x, y = y, z = type(z) == "number" and z or 0.0 }
end

function G.toWorld(placement, p)
    p = G.vec(p)
    local o = G.vec(placement and placement.origin)
    if not p or not o then return nil end
    local c, s = math.cos((placement.yaw or 0) * RAD), math.sin((placement.yaw or 0) * RAD)
    return { x = o.x + p.x * c - p.y * s, y = o.y + p.x * s + p.y * c, z = o.z + p.z }
end

function G.toLocal(placement, w)
    w = G.vec(w)
    local o = G.vec(placement and placement.origin)
    if not w or not o then return nil end
    local c, s = math.cos(-(placement.yaw or 0) * RAD), math.sin(-(placement.yaw or 0) * RAD)
    local dx, dy = w.x - o.x, w.y - o.y
    return { x = dx * c - dy * s, y = dx * s + dy * c, z = w.z - o.z }
end

function G.distance2D(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return math.sqrt(dx * dx + dy * dy)
end

Shop.Geometry = G
return G
