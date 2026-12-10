local k = Pickmap.StudsPerMetre
-- a pack 1 m right, 2 m in, its centre 0.5 m up, 0.1 x 0.04 x 0.2 m, facing -Y (yaw 0)
local s = Pickmap.spot({ 3, 1, 2, 0.5, 0.05, 0.02, 0.1, 0, 4 })
check("store +X is Roblox +X", near(s.base.X, k))
check("store +Y (into the shop) is Roblox -Z", near(s.base.Z, -2 * k))
check("the base, not the centre", near(s.base.Y, 0.4 * k))
check("size: width, height, depth in studs", near(s.size.X, 0.1 * k) and near(s.size.Y, 0.2 * k) and near(s.size.Z, 0.04 * k))
check("product index", s.product == 3)
-- yaw: a GLB's front is +Z. Rotating +Z by `yaw` about +Y gives (sin, 0, cos); store-local front at yaw t is
-- (sin t, -cos t, 0) -> Roblox (sin t, 0, cos t). The same angle.
for _, deg in { 0, 90, -90, 180, 30 } do
	local t = math.rad(deg)
	local storeFront = { math.sin(t), -math.cos(t) }
	local roblox = Pickmap.point(storeFront[1], storeFront[2], 0, 1)
	local yaw = Pickmap.spot({ 1, 0, 0, 0, 0.1, 0.1, 0.1, deg, 1 }).yaw
	check("yaw " .. deg, near(math.sin(yaw), roblox.X) and near(math.cos(yaw), roblox.Z))
end
-- the generated demo pick map loads and every facing has a product
local ok = true
for _, f in Pickmap_Data.facings do
	if not Pickmap_Data.products[f[1]] or #f ~= 9 then ok = false end
end
check("demo pick map: " .. #Pickmap_Data.facings .. " facings", ok and #Pickmap_Data.facings > 0)
finish("Pickmap")
