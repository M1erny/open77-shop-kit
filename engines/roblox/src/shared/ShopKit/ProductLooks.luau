--!strict
-- A product drawn from plain parts, when its uploaded model is not there (not uploaded yet, still loading,
-- failed): the right size, the pack's shape (bottle, can, box ...), its colour, a label band, and its picture on
-- the front once that is uploaded. The shop never waits for an asset.
--
-- The model stands on its pivot (the middle of its base) with its printed front towards +Z, like the GLBs, so
-- ModelLibrary and ProductLooks are placed by the same CFrame. Parts are anchored, never collide and cast no
-- shadow: a shop has hundreds of them. They stay queryable, so a ray can tell which product a player points at.

local ProductLooks = {}

export type Entry = {
	kind: string?,
	colour: string?,
	band: string?,
	picture: string?, -- a Roblox image asset id ("123456"), or ""
}

local GREY = Color3.fromRGB(208, 212, 218)
local BLUE = Color3.fromRGB(58, 110, 165)
local ROUND = { bottle = true, can = true, cup = true, tub = true, jar = true, tube = true }

function ProductLooks.colour(hex: string?, fallback: Color3): Color3
	if type(hex) ~= "string" then
		return fallback
	end
	local r, g, b = string.match(hex, "^#(%x%x)(%x%x)(%x%x)$")
	if not r then
		return fallback
	end
	return Color3.fromRGB(tonumber(r, 16) :: number, tonumber(g, 16) :: number, tonumber(b, 16) :: number)
end

-- The parts one look is made of (for budgets: ShelfPacking.offsets).
function ProductLooks.partCount(entry: Entry): number
	local kind = entry.kind or "box"
	local picture = if entry.picture and entry.picture ~= "" then 1 else 0
	if kind == "bottle" then
		return 4 + picture
	elseif ROUND[kind] then
		return 3 + picture
	end
	return 3
end

local function part(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Parent = model
	return p
end

-- An upright cylinder (Roblox's runs along X: turned to stand on Y).
local function upright(model: Model, name: string, diameter: number, height: number, bottom: number, color: Color3): Part
	return part(model, name, Vector3.new(height, diameter, diameter), CFrame.new(0, bottom + height / 2, 0) * CFrame.Angles(0, 0, math.rad(90)), color, Enum.PartType.Cylinder)
end

local function picture(model: Model, entry: Entry, width: number, height: number, centreY: number, front: number)
	if not entry.picture or entry.picture == "" then
		return
	end
	local panel = part(model, "Picture", Vector3.new(width, height, 0.02), CFrame.new(0, centreY, front + 0.011), Color3.new(1, 1, 1))
	panel.Transparency = 1
	local decal = Instance.new("Decal")
	decal.Face = Enum.NormalId.Back -- +Z: the printed front
	decal.Texture = "rbxassetid://" .. entry.picture
	decal.Parent = panel
end

-- A Model of `size` studs (width X, height Y, depth Z) standing on its pivot.
function ProductLooks.build(entry: Entry, size: Vector3): Model
	local model = Instance.new("Model")
	model.Name = "Look"
	local pivot = part(model, "Pivot", Vector3.new(0.05, 0.05, 0.05), CFrame.new(0, 0, 0), GREY)
	pivot.Transparency = 1
	pivot.CanQuery = false
	model.PrimaryPart = pivot
	local main = ProductLooks.colour(entry.colour, GREY)
	local band = ProductLooks.colour(entry.band, BLUE)
	local kind = entry.kind or "box"
	local w, h, d = size.X, size.Y, size.Z
	local diameter = math.min(w, d)
	if kind == "bottle" then
		local body = h * 0.7
		upright(model, "Body", diameter, body, 0, main)
		upright(model, "Shoulder", diameter * 0.55, h * 0.18, body, main)
		upright(model, "Cap", diameter * 0.35, h * 0.12, body + h * 0.18, band)
		upright(model, "Label", diameter * 1.02, body * 0.4, body * 0.3, band)
		picture(model, entry, diameter * 0.7, body * 0.4, body * 0.5, diameter / 2)
	elseif ROUND[kind] then
		upright(model, "Body", diameter, h, 0, main)
		upright(model, "Label", diameter * 1.02, h * 0.34, h * 0.33, band)
		picture(model, entry, diameter * 0.7, h * 0.34, h * 0.5, diameter / 2)
	else
		part(model, "Body", Vector3.new(w, h, d), CFrame.new(0, h / 2, 0), main)
		part(model, "Label", Vector3.new(w * 0.84, h * 0.3, 0.02), CFrame.new(0, h * 0.5, d / 2 + 0.01), band)
		if entry.picture and entry.picture ~= "" then
			local decal = Instance.new("Decal")
			decal.Face = Enum.NormalId.Back
			decal.Texture = "rbxassetid://" .. entry.picture
			decal.Parent = model:FindFirstChild("Body")
		end
	end
	return model
end

return ProductLooks
