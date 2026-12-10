--!strict
-- The shop's product models, loaded once per server with InsertService from the ids in ModelBank
-- (tools/upload.mjs) and sized to the studs the manifest gives, whatever scale the importer chose. A model that
-- is not uploaded, fails to load or comes back in other proportions is simply absent: ShopGoods then draws the
-- product with ProductLooks, so the shop never depends on an asset being available.
--
-- Mesh and picture are separate assets (the kit's convention): the mesh is uploaded as a Model from the GLB, its
-- colour picture as an Image, and the picture is put on the loaded MeshPart (TextureID). Roblox's importer may
-- or may not carry a GLB's embedded texture into an uploaded Model; this way the picture is always the one in
-- the bank, and a picture can be withdrawn after moderation without touching the mesh.
--
-- InsertService:LoadAsset only loads assets owned by the game's creator (user or group): upload with that owner.

local InsertService = game:GetService("InsertService")
local ServerStorage = game:GetService("ServerStorage")

local Library = {}

export type Entry = { mesh: string, picture: string, size: Vector3, kind: string?, colour: string?, band: string? }
export type Bank = { studsPerMetre: number, models: { [string]: Entry } }

local templates: { [string]: MeshPart } = {}
-- Each template's own axes (right, up, back) in the model's frame: whole quarter turns.
local axesOf: { [string]: { Vector3 } } = {}
local bankOf: { [string]: Entry } = {}

-- The importer may scale a model, but only uniformly: a loaded box must keep the modelled
-- proportions (within 4% or 0.06 studs per axis), or it is not the model we placed by.
function Library.fits(loaded: Vector3, want: Vector3): boolean
	local big = math.max(want.X, want.Y, want.Z)
	local axis = if big == want.X then loaded.X elseif big == want.Y then loaded.Y else loaded.Z
	if axis <= 0 then
		return false
	end
	local k = big / axis
	for _, pair in { { loaded.X, want.X }, { loaded.Y, want.Y }, { loaded.Z, want.Z } } do
		if math.abs(pair[1] * k - pair[2]) > 0.04 * pair[2] + 0.06 then
			return false
		end
	end
	return true
end

local function nearestAxis(v: Vector3): Vector3
	local x, y, z = math.abs(v.X), math.abs(v.Y), math.abs(v.Z)
	if x >= y and x >= z then
		return Vector3.new(math.sign(v.X), 0, 0)
	elseif y >= z then
		return Vector3.new(0, math.sign(v.Y), 0)
	end
	return Vector3.new(0, 0, math.sign(v.Z))
end

-- A part's turn (its right and up vectors) squared to whole quarter turns, as its axes
-- { right, up, back }; nil when the two do not square to different axes.
function Library.squareTurn(right: Vector3, up: Vector3): { Vector3 }?
	local r, u = nearestAxis(right), nearestAxis(up)
	local b = r:Cross(u)
	if b:Dot(b) < 0.5 then
		return nil
	end
	return { r, u, b }
end

local function abs(v: Vector3): Vector3
	return Vector3.new(math.abs(v.X), math.abs(v.Y), math.abs(v.Z))
end

-- A part's size (along its own axes) measured along the model's axes, and back.
function Library.worldSize(size: Vector3, axes: { Vector3 }): Vector3
	return abs(axes[1]) * size.X + abs(axes[2]) * size.Y + abs(axes[3]) * size.Z
end

function Library.partSize(size: Vector3, axes: { Vector3 }): Vector3
	return Vector3.new(abs(axes[1]):Dot(size), abs(axes[2]):Dot(size), abs(axes[3]):Dot(size))
end

local function loadOne(key: string, entry: Entry, folder: Folder): MeshPart?
	local ok, asset = pcall(function()
		return InsertService:LoadAsset(tonumber(entry.mesh) :: number)
	end)
	if not ok or not asset then
		warn(string.format("[ShopKit] model %s (%s) did not load: %s", key, entry.mesh, tostring(asset)))
		return nil
	end
	local mesh = asset:FindFirstChildWhichIsA("MeshPart", true)
	if not mesh then
		warn(string.format("[ShopKit] model %s (%s) has no MeshPart", key, entry.mesh))
		asset:Destroy()
		return nil
	end
	local axes = Library.squareTurn(mesh.CFrame.RightVector, mesh.CFrame.UpVector)
	if not axes or not Library.fits(Library.worldSize(mesh.Size, axes), entry.size) then
		warn(string.format("[ShopKit] model %s loaded as %s, the manifest says %s: skipped", key, tostring(mesh.Size), tostring(entry.size)))
		asset:Destroy()
		return nil
	end
	axesOf[key] = axes
	mesh.Parent = nil
	asset:Destroy()
	mesh.Name = key
	mesh.Anchored = true
	mesh.CanCollide = false
	mesh.CanTouch = false
	mesh.CastShadow = false
	mesh.Size = Library.partSize(entry.size, axes)
	mesh.Color = Color3.new(1, 1, 1)
	if entry.picture ~= "" then
		local okPicture = pcall(function()
			mesh.TextureID = "rbxassetid://" .. entry.picture
		end)
		if not okPicture then
			warn(string.format("[ShopKit] model %s: its picture %s could not be set", key, entry.picture))
		end
	end
	mesh.Parent = folder
	return mesh
end

-- Loads every uploaded model in parallel; yields until all are in or `timeout` seconds pass. Returns how many.
function Library.load(bank: Bank, timeout: number?): number
	local folder = ServerStorage:FindFirstChild("ShopKitModels") or Instance.new("Folder")
	folder.Name = "ShopKitModels"
	folder.Parent = ServerStorage
	local pending = 0
	for key, entry in bank.models do
		bankOf[key] = entry
		if entry.mesh ~= "" and not templates[key] then
			pending += 1
			task.spawn(function()
				templates[key] = loadOne(key, entry, folder :: Folder) :: MeshPart
				pending -= 1
			end)
		end
	end
	local deadline = os.clock() + (timeout or 10)
	while pending > 0 and os.clock() < deadline do
		task.wait(0.1)
	end
	local count = 0
	for _ in templates do
		count += 1
	end
	return count
end

function Library.has(key: string): boolean
	return templates[key] ~= nil
end

-- A copy of model `key` with its pivot (the middle of its base) at `origin`, its printed front along origin's +Z.
-- Returns nil while the model is not loaded.
function Library.place(key: string, origin: CFrame, parent: Instance): MeshPart?
	local template = templates[key]
	local entry = bankOf[key]
	if not template or not entry then
		return nil
	end
	local axes = axesOf[key]
	local part = template:Clone()
	part.Size = Library.partSize(entry.size, axes)
	part.CFrame = origin * CFrame.new(0, entry.size.Y / 2, 0) * CFrame.fromMatrix(Vector3.zero, axes[1], axes[2], axes[3])
	part.Parent = parent
	return part
end

return Library
