--!strict
-- Every pack of the pick map on its shelf: the uploaded model where it loaded (ModelLibrary), else a plain look
-- (ProductLooks). Each pack carries the attribute "Product" (the catalogue id), so a click or a ray tells the
-- shop which product a player chose.
--
--   local Bank = require(ReplicatedStorage.ShopKit.ModelBank)
--   ModelLibrary.load(Bank, 10)
--   ShopGoods.build(require(ReplicatedStorage.ShopKit.ShopPickmap), Bank, shopOrigin, workspace)
--
-- shopOrigin is where the shop's store-local origin stands (the middle of the door, on the floor), turned so
-- that its -Z looks into the shop.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModelLibrary = require(script.Parent.ModelLibrary)
local Pickmap = require(ReplicatedStorage.ShopKit.Pickmap)
local ProductLooks = require(ReplicatedStorage.ShopKit.ProductLooks)

local ShopGoods = {}

export type PickmapData = { products: { string }, models: { string }?, facings: { { number } } }

-- Answers the folder of packs and how many were drawn as models and as plain looks.
function ShopGoods.build(pickmap: PickmapData, bank: ModelLibrary.Bank, origin: CFrame, parent: Instance): (Folder, number, number)
	local folder = Instance.new("Folder")
	folder.Name = "ShopGoods"
	local modelsOf = pickmap.models or pickmap.products
	local asModel, asLook = 0, 0
	for n, facing in pickmap.facings do
		local spot = Pickmap.spot(facing, bank.studsPerMetre)
		local key = modelsOf[spot.product]
		local product = pickmap.products[spot.product]
		local at = origin * CFrame.new(spot.base) * CFrame.Angles(0, spot.yaw, 0)
		local placed: Instance? = ModelLibrary.place(key, at, folder)
		if placed then
			asModel += 1
		else
			local look = ProductLooks.build(bank.models[key] or { kind = "box" }, spot.size)
			look:PivotTo(at)
			look.Parent = folder
			placed = look
			asLook += 1
		end
		local pack = placed :: Instance
		pack.Name = string.format("%s_%03d", product, n)
		pack:SetAttribute("Product", product)
	end
	folder.Parent = parent
	return folder, asModel, asLook
end

return ShopGoods
