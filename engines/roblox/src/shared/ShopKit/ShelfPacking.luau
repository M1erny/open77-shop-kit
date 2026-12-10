--!strict
-- How many copies of one product a shelf slot shows, and where. X runs across the slot, Z out from its back
-- (studs). Fewer, bigger packs read better than a row of small copies; a second row only hides behind the first.
-- Pure functions: tested by tests/ShelfPacking.spec.luau with the luau CLI.
local Packing = {}

Packing.SlimWidth = 1.5 -- narrower than this (a bottle, a can): three across instead of two

-- Facings of one product in its slot. `parts` is how many parts one copy is built from: a part budget keeps a
-- full store light (curated slots near the door may spend more).
function Packing.offsets(size: Vector3, width: number, parts: number, curated: boolean?): { Vector3 }
	local budget = if curated then 60 else 24
	local across = if size.X < Packing.SlimWidth then 3 else 2
	local maxCopies = math.clamp(math.floor(budget / math.max(1, parts)), 1, across)
	if not curated and parts > 7 then
		maxCopies = 1
	end
	local count = math.clamp(math.floor((width + 0.28) / (size.X + 0.28)), 1, maxCopies)
	local offsets = {}
	for i = 1, count do
		table.insert(offsets, Vector3.new((i - (count + 1) / 2) * (size.X + 0.28), 0, 0))
	end
	return offsets
end

-- A market crate looks full: up to three across and two rows deep, each turned a little (fixed per position,
-- so a restock looks the same), within a part budget per crate.
Packing.CrateBudget = 120
Packing.CrateRow = 1.45 -- the back row sits this far behind the front one
export type CrateSpot = { x: number, z: number, yaw: number }
function Packing.crate(size: Vector3, width: number, parts: number): { CrateSpot }
	local pitch = size.X + 0.08
	local columns = math.clamp(math.floor((width + 0.08) / pitch), 1, 3)
	local rows = 2
	while columns * rows * parts > Packing.CrateBudget and columns > 1 do
		columns -= 1
	end
	if columns * rows * parts > Packing.CrateBudget then
		rows = 1
	end
	local turns = { 0.18, -0.22, 0.09, -0.12, 0.25, -0.06 }
	local spots = {}
	for row = 0, rows - 1 do
		for column = 1, columns do
			-- The back row sits a little to one side, so the crate does not read as a grid.
			local shift = if row == 1 and columns > 1 then math.min(pitch * 0.18, (width - columns * pitch) / 2 + 0.04) else 0
			table.insert(spots, { x = (column - (columns + 1) / 2) * pitch + shift, z = row * Packing.CrateRow, yaw = turns[#spots + 1] })
		end
	end
	return spots
end

return Packing
