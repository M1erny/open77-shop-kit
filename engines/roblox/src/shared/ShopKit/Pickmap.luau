--!strict
-- The kit's pick map (core/schemas/pickmap.schema.json) in Roblox's terms. Store-local metres (+X right seen
-- from the street, +Y into the shop, +Z up) become studs with Y up: (x, y, z) -> (x, z, -y) * studsPerMetre.
-- That turn is a plain rotation (no mirror), so a pack's yaw stays the same angle about Roblox's +Y: a GLB's
-- printed front (+Z) faces store-local -Y at yaw 0, as the pick map says.
-- Pure functions: tested by tests/Pickmap.spec.luau with the luau CLI.
local Pickmap = {}

-- Roblox's own scale: a stud is 0.28 m (a character is about 5.5 studs, 1.6 m to the eyes).
Pickmap.StudsPerMetre = 1 / 0.28

export type Facing = { number } -- product, x, y, z, hx, hy, hz, yaw, out
export type Spot = { product: number, base: Vector3, yaw: number, size: Vector3 }

-- Where one facing stands, relative to the shop's origin: the middle of the pack's base (a model's pivot), its
-- yaw in radians about +Y, and its size in studs (width, height, depth).
function Pickmap.spot(facing: Facing, studsPerMetre: number?): Spot
	local k = studsPerMetre or Pickmap.StudsPerMetre
	local x, y, z, hx, hy, hz, yaw = facing[2], facing[3], facing[4], facing[5], facing[6], facing[7], facing[8]
	return {
		product = facing[1],
		base = Vector3.new(x * k, (z - hz) * k, -y * k),
		yaw = math.rad(yaw),
		size = Vector3.new(2 * hx * k, 2 * hz * k, 2 * hy * k),
	}
end

-- A store-local point (metres) in studs relative to the shop's origin.
function Pickmap.point(x: number, y: number, z: number, studsPerMetre: number?): Vector3
	local k = studsPerMetre or Pickmap.StudsPerMetre
	return Vector3.new(x * k, z * k, -y * k)
end

return Pickmap
