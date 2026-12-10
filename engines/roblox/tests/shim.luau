-- Just enough of Roblox's Vector3 and Color3 for the pure functions under test (luau CLI, no Roblox).
local Vector3
do
	local V = {}
	V.__index = V
	local function new(x: number?, y: number?, z: number?)
		return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V)
	end
	V.__add = function(a, b) return new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
	V.__sub = function(a, b) return new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
	V.__unm = function(a) return new(-a.X, -a.Y, -a.Z) end
	V.__mul = function(a, b)
		if type(a) == "number" then a, b = b, a end
		if type(b) == "number" then return new(a.X * b, a.Y * b, a.Z * b) end
		return new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
	end
	V.__div = function(a, b) return new(a.X / b, a.Y / b, a.Z / b) end
	V.__eq = function(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
	V.__tostring = function(a) return string.format("%g, %g, %g", a.X, a.Y, a.Z) end
	function V.Dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
	function V.Cross(a, b) return new(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X) end
	Vector3 = { new = new, zero = new(0, 0, 0), one = new(1, 1, 1) }
end
local Color3 = {
	fromRGB = function(r, g, b) return { R = r / 255, G = g / 255, B = b / 255 } end,
	new = function(r, g, b) return { R = r, G = g, B = b } end,
}
local passed, failed = 0, 0
local function check(name: string, ok: boolean, detail: string?)
	if ok then passed += 1 else failed += 1; print("FAIL " .. name .. (if detail then ": " .. detail else "")) end
end
local function near(a: number, b: number, tol: number?): boolean return math.abs(a - b) <= (tol or 1e-6) end
local function finish(name: string)
	print(string.format("%s: %d passed, %d failed", name, passed, failed))
	if failed > 0 then error("failed") end
end
