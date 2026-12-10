-- The demo: the shop's goods on their shelves when the server starts. Put a part named "ShopOrigin" where the
-- shop's door is (on the floor, its front looking into the shop); without one the goods stand at the world's origin.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Bank = require(ReplicatedStorage.ShopKit.ModelBank)
local ModelLibrary = require(script.Parent.ModelLibrary)
local ShopGoods = require(script.Parent.ShopGoods)

local marker = workspace:FindFirstChild("ShopOrigin")
-- The store-local frame looks into the shop along +Y, which Pickmap turns into Roblox's -Z: the marker's own
-- look vector, so a marker turned towards the shop turns the whole shop with it.
local origin = if marker and marker:IsA("BasePart") then CFrame.new(marker.Position - Vector3.new(0, marker.Size.Y / 2, 0)) * marker.CFrame.Rotation else CFrame.new()

local loaded = ModelLibrary.load(Bank, 15)
local _, asModel, asLook = ShopGoods.build(require(ReplicatedStorage.ShopKit.ShopPickmap), Bank, origin, workspace)
print(string.format("[ShopKit] %d models loaded; %d packs as models, %d as plain looks", loaded, asModel, asLook))
