--!nonstrict
-- Set dressing of Sunscar Canyon (the desert map, stage 9m), placed by DecorView:
--   * sandstone bridges over the oasis lake: a paved deck on round piers, crenellated
--     parapets and, at the landward end, two pylons with bronze braziers (the gates of the
--     island);
--   * at the inner end of every gorge, the ruined gate of an old road: two banded pylons
--     against the mesas, the broken lintel fallen between them;
--   * saguaro-like cacti, prickly pears, dry bushes and grass tufts, warm desert flowers;
--   * sandstone boulders and slabs, pale pebbles and bleached deadwood in the dry riverbeds.
-- Part counts stay small (no lights, few shadows) so phones keep their frame rate.

local DesertDecor = {}

local SANDSTONE = Color3.fromRGB(214, 172, 120)
local SANDSTONE_DARK = Color3.fromRGB(174, 124, 84)
local TERRACOTTA = Color3.fromRGB(190, 112, 74)
local BRONZE = Color3.fromRGB(150, 104, 52)
local FLAME = Color3.fromRGB(255, 170, 70)
local CACTUS = Color3.fromRGB(84, 128, 72)
local CACTUS_DARK = Color3.fromRGB(70, 110, 62)
local DRY = Color3.fromRGB(198, 172, 98)
local BLEACHED = Color3.fromRGB(214, 200, 176)

local function rand(i: number, salt: number): number
	local x = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
end

local function newPart(props): BasePart
	local p = Instance.new(props.ClassName or "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		if key ~= "ClassName" then
			p[key] = value
		end
	end
	return p
end

-- A vertical cylinder (Roblox cylinders lie along X).
local function column(parent: Instance, name: string, at: Vector3, height: number, d: number, color, material)
	return newPart({
		Name = name,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, d, d),
		CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color,
		Material = material,
		Parent = parent,
	})
end

-- Bridge over the oasis --------------------------------------------------------------------

function DesertDecor.bridge(parent: Instance, b)
	local model = Instance.new("Model")
	model.Name = "OasisBridge"
	model.Parent = parent
	local look = CFrame.lookAt(Vector3.new(b.x, 0, b.z), Vector3.new(b.x + b.dirX, 0, b.z + b.dirZ))
	local length, width = b.length, b.width
	local function block(name, size, offset, color, material, collide, shadow)
		return newPart({
			Name = name,
			Size = size,
			CFrame = look * offset,
			Color = color or SANDSTONE,
			Material = material or Enum.Material.Sandstone,
			CanCollide = collide == true,
			CastShadow = shadow == true,
			Parent = model,
		})
	end
	-- the deck the commander walks on, a darker kerb along both edges
	block(
		"Deck",
		Vector3.new(width, 0.6, length),
		CFrame.new(0, 0.35, 0),
		SANDSTONE,
		Enum.Material.Cobblestone,
		true,
		true
	)
	block("Under", Vector3.new(width - 0.4, 1.4, length - 1), CFrame.new(0, -0.6, 0), SANDSTONE_DARK)
	-- round piers stand in the water every few studs
	local piers = math.max(2, math.floor(length / 9))
	for k = 1, piers do
		local along = -length / 2 + k * length / (piers + 1)
		for _, side in { -1, 1 } do
			local p = look * CFrame.new(side * (width / 2 - 1.4), -1.6, along)
			column(model, "Pier", p.Position, 3.2, 2.2, SANDSTONE_DARK, Enum.Material.Sandstone)
		end
	end
	for _, side in { -1, 1 } do
		-- parapets with merlons
		block(
			"Parapet",
			Vector3.new(0.9, 1.2, length - 1),
			CFrame.new(side * (width / 2 + 0.05), 1.25, 0),
			SANDSTONE,
			Enum.Material.Sandstone,
			false,
			true
		)
		local merlons = math.floor((length - 2) / 3.2)
		for k = 0, merlons - 1 do
			local along = -(length - 2) / 2 + 0.8 + k * (length - 3.6) / math.max(1, merlons - 1)
			block(
				"Merlon",
				Vector3.new(1.05, 0.7, 1.2),
				CFrame.new(side * (width / 2 + 0.05), 2.2, along),
				SANDSTONE_DARK
			)
		end
	end
	-- the landward end (the one farther from the center) gets two pylons with braziers
	-- (the deck's local -Z is the crossing's direction)
	local outward = if b.x * b.dirX + b.z * b.dirZ > 0 then 1 else -1
	local endAlong = -outward * (length / 2 + 0.8)
	for _, side in { -1, 1 } do
		local across = side * (width / 2 + 1.1)
		block(
			"Pylon",
			Vector3.new(2.2, 5.6, 2.2),
			CFrame.new(across, 2.8, endAlong),
			SANDSTONE,
			Enum.Material.Sandstone,
			false,
			true
		)
		block("Band", Vector3.new(2.4, 0.5, 2.4), CFrame.new(across, 4.2, endAlong), TERRACOTTA)
		block("Cap", Vector3.new(2.7, 0.5, 2.7), CFrame.new(across, 5.85, endAlong), SANDSTONE_DARK)
		block("Brazier", Vector3.new(1.4, 0.7, 1.4), CFrame.new(across, 6.45, endAlong), BRONZE, Enum.Material.Metal)
		block(
			"Flame",
			Vector3.new(0.9, 1.1, 0.9),
			CFrame.new(across, 7.3, endAlong) * CFrame.Angles(0, math.rad(45), 0),
			FLAME,
			Enum.Material.Neon
		)
	end
end

-- The gate at the inner end of a gorge ------------------------------------------------------

function DesertDecor.gate(parent: Instance, lm)
	local model = Instance.new("Model")
	model.Name = "GorgeGate"
	model.Parent = parent
	local base = CFrame.new(lm.x, 0, lm.z) * CFrame.Angles(0, lm.yaw, 0)
	local function block(name, size, offset, color, material, shadow)
		return newPart({
			Name = name,
			Size = size,
			CFrame = base * offset,
			Color = color or SANDSTONE,
			Material = material or Enum.Material.Sandstone,
			CastShadow = shadow ~= false,
			Parent = model,
		})
	end
	for _, side in { -1, 1 } do
		local x = side * 18
		local h = if side < 0 then 13 else 9.5 -- one pylon broke lower
		block("Plinth", Vector3.new(5.4, 1.2, 5.4), CFrame.new(x, 0.6, 0), SANDSTONE_DARK)
		block("Pylon", Vector3.new(4.2, h, 4.2), CFrame.new(x, 1.2 + h / 2, 0))
		block("Band", Vector3.new(4.5, 0.8, 4.5), CFrame.new(x, 1.2 + h * 0.35, 0), TERRACOTTA)
		block("Band", Vector3.new(4.5, 0.5, 4.5), CFrame.new(x, 1.2 + h * 0.7, 0), Color3.fromRGB(232, 204, 160))
		if side < 0 then
			block("Cap", Vector3.new(5, 1, 5), CFrame.new(x, 1.7 + h, 0), SANDSTONE_DARK)
		else
			block(
				"Break",
				Vector3.new(3.4, 1.2, 3.4),
				CFrame.new(x, 1.5 + h, 0) * CFrame.Angles(0.3, 0.5, 0.2),
				SANDSTONE_DARK
			)
		end
	end
	-- the lintel fell and broke in two; rubble lies about
	block("Lintel", Vector3.new(14, 2.2, 3), CFrame.new(-5.5, 1.1, 2.6) * CFrame.Angles(0, 0.18, 0.06))
	block(
		"Lintel",
		Vector3.new(9, 2.2, 3),
		CFrame.new(8.5, 1.0, -2.8) * CFrame.Angles(0.1, -0.35, -0.12),
		SANDSTONE_DARK
	)
	for k = 1, 4 do
		local s = 0.9 + (k % 3) * 0.5
		block(
			"Rubble",
			Vector3.new(s * 1.3, s * 0.8, s),
			CFrame.new((k - 2.5) * 6.5, s * 0.35, (if k % 2 == 0 then 4.5 else -4.2)) * CFrame.Angles(k, k * 0.7, 0),
			if k % 2 == 0 then SANDSTONE_DARK else SANDSTONE,
			Enum.Material.Sandstone,
			false
		)
	end
end

-- Small pieces -------------------------------------------------------------------------------

-- A tall cactus with one or two arms and a pale flower on top now and then.
function DesertDecor.cactus(parent: Instance, x: number, z: number, i: number)
	local h = 3.2 + rand(i, 121) * 2.4
	local d = 0.9 + rand(i, 122) * 0.3
	local color = if rand(i, 123) > 0.5 then CACTUS else CACTUS_DARK
	column(parent, "Cactus", Vector3.new(x, h / 2, z), h, d, color, Enum.Material.Grass)
	newPart({
		Name = "Top",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(d, d, d),
		CFrame = CFrame.new(x, h, z),
		Color = color,
		Material = Enum.Material.Grass,
		Parent = parent,
	})
	local yaw = rand(i, 124) * math.pi * 2
	local arms = if rand(i, 125) > 0.45 then 2 else 1
	for k = 1, arms do
		local side = if k == 1 then 1 else -1
		local at = h * (0.38 + rand(i, 126 + k) * 0.2)
		local up = 1.1 + rand(i, 128 + k) * 0.9
		local frame = CFrame.new(x, 0, z) * CFrame.Angles(0, yaw, 0)
		local outPos = (frame * CFrame.new(side * 0.9, at, 0)).Position
		newPart({
			Name = "Arm",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1.2, d * 0.7, d * 0.7),
			CFrame = CFrame.new(outPos) * CFrame.Angles(0, yaw, 0),
			Color = color,
			Material = Enum.Material.Grass,
			Parent = parent,
		})
		local upPos = (frame * CFrame.new(side * 1.45, at + up / 2, 0)).Position
		column(parent, "Arm", upPos, up + 0.3, d * 0.7, color, Enum.Material.Grass)
	end
	if rand(i, 131) > 0.7 then
		newPart({
			Name = "Flower",
			Size = Vector3.new(0.5, 0.3, 0.5),
			CFrame = CFrame.new(x, h + d * 0.45, z),
			Color = Color3.fromRGB(246, 222, 150),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

-- A prickly pear: flat oval pads at angles, a few red fruits on the rims.
function DesertDecor.pricklyPear(parent: Instance, x: number, z: number, i: number)
	for k = 1, 4 do
		local yaw = rand(i, 141 + k) * math.pi
		local s = 1.3 + rand(i, 145 + k) * 0.6
		local ox, oz = (rand(i, 149 + k) - 0.5) * 1.6, (rand(i, 153 + k) - 0.5) * 1.6
		local y = if k <= 2 then s * 0.45 else s * 1.1
		newPart({
			Name = "Pad",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(s, s * 1.15, 0.35),
			CFrame = CFrame.new(x + ox, y, z + oz) * CFrame.Angles(0, yaw, (rand(i, 157 + k) - 0.5) * 0.6),
			Color = if k % 2 == 0 then CACTUS else Color3.fromRGB(104, 140, 76),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
		if k >= 3 then
			newPart({
				Name = "Fruit",
				Shape = Enum.PartType.Ball,
				Size = Vector3.new(0.4, 0.5, 0.4),
				CFrame = CFrame.new(x + ox, y + s * 0.62, z + oz),
				Color = Color3.fromRGB(200, 56, 86),
				Material = Enum.Material.SmoothPlastic,
				Parent = parent,
			})
		end
	end
end

-- A dry, olive-brown bush.
function DesertDecor.dryBush(parent: Instance, x: number, z: number, i: number)
	local s = 1.8 + rand(i, 161) * 1.2
	for k = 0, 1 do
		local ox, oz = (rand(i, 162 + k) - 0.5) * 1.6, (rand(i, 164 + k) - 0.5) * 1.6
		local size = s * (1 - k * 0.3)
		newPart({
			Name = "Bush",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(size, size * 0.7, size),
			CFrame = CFrame.new(x + ox, size * 0.25, z + oz),
			Color = if k == 0 then Color3.fromRGB(128, 122, 66) else Color3.fromRGB(150, 136, 76),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
end

-- A tuft of dry golden grass.
function DesertDecor.tuft(parent: Instance, x: number, z: number, i: number)
	for k = 1, 5 do
		local a = k / 5 * math.pi * 2 + rand(i, 171) * 2
		local h = 0.9 + rand(i, 171 + k) * 0.8
		newPart({
			Name = "Blade",
			Size = Vector3.new(0.18, h, 0.18),
			CFrame = CFrame.new(x + math.cos(a) * 0.35, h * 0.45, z + math.sin(a) * 0.35)
				* CFrame.Angles(math.sin(a) * 0.4, 0, -math.cos(a) * 0.4),
			Color = DRY:Lerp(Color3.fromRGB(170, 150, 84), rand(i, 177 + k)),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
end

-- A sandstone boulder with a flat slab beside it.
function DesertDecor.boulder(parent: Instance, x: number, z: number, i: number)
	local s = 2.2 + rand(i, 181) * 1.8
	local turn = CFrame.Angles(rand(i, 182) * 0.25, rand(i, 183) * 3, rand(i, 184) * 0.2)
	newPart({
		Name = "Boulder",
		Size = Vector3.new(s * 1.25, s * 0.75, s),
		CFrame = CFrame.new(x, s * 0.28, z) * turn,
		Color = if rand(i, 185) > 0.5 then TERRACOTTA else SANDSTONE_DARK,
		Material = Enum.Material.Sandstone,
		CastShadow = true,
		Parent = parent,
	})
	newPart({
		Name = "Slab",
		Size = Vector3.new(s * 0.9, s * 0.3, s * 0.7),
		CFrame = CFrame.new(x + s * 0.8, s * 0.12, z - s * 0.4) * turn,
		Color = SANDSTONE,
		Material = Enum.Material.Sandstone,
		Parent = parent,
	})
end

-- A loose sandstone stone (by the rocks).
function DesertDecor.stone(parent: Instance, x: number, z: number, i: number)
	local s = 0.9 + rand(i, 191) * 1.2
	newPart({
		Name = "Stone",
		Size = Vector3.new(s * 1.3, s * 0.65, s),
		CFrame = CFrame.new(x, s * 0.2, z) * CFrame.Angles(rand(i, 192) * 0.4, rand(i, 193) * 3, 0),
		Color = if rand(i, 194) > 0.5 then TERRACOTTA else SANDSTONE,
		Material = Enum.Material.Sandstone,
		Parent = parent,
	})
end

-- Pale, rounded pebbles (the dry riverbeds).
function DesertDecor.pebbles(parent: Instance, x: number, z: number, i: number)
	for k = 1, 3 do
		local s = 0.5 + rand(i, 201 + k) * 0.7
		local warm = rand(i, 204 + k)
		newPart({
			Name = "Pebble",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(s, s * 0.55, s * 0.85),
			CFrame = CFrame.new(x + (rand(i, 207 + k) - 0.5) * 2.6, 0.08, z + (rand(i, 210 + k) - 0.5) * 2.6),
			Color = BLEACHED:Lerp(TERRACOTTA, warm * 0.5),
			Material = Enum.Material.Slate,
			Parent = parent,
		})
	end
end

-- Bleached deadwood: a forked dry branch.
function DesertDecor.deadwood(parent: Instance, x: number, z: number, i: number)
	local len = 3 + rand(i, 221) * 2.5
	local yaw = rand(i, 222) * math.pi
	local base = CFrame.new(x, 0.3, z) * CFrame.Angles(0, yaw, 0.04)
	newPart({
		Name = "Deadwood",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(len, 0.55, 0.55),
		CFrame = base,
		Color = BLEACHED,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
	newPart({
		Name = "Fork",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(len * 0.45, 0.35, 0.35),
		CFrame = base * CFrame.new(len * 0.3, 0.05, 0) * CFrame.Angles(0, 0.6, 0) * CFrame.new(len * 0.2, 0, 0),
		Color = BLEACHED,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
end

-- Desert flowers: low warm-coloured blooms among the sand.
local BLOOMS = {
	Color3.fromRGB(244, 196, 64),
	Color3.fromRGB(236, 132, 60),
	Color3.fromRGB(226, 98, 120),
	Color3.fromRGB(246, 232, 200),
}
function DesertDecor.flowers(parent: Instance, x: number, z: number, i: number)
	local color = BLOOMS[1 + math.floor(rand(i, 231) * #BLOOMS) % #BLOOMS]
	for k = 1, 4 do
		local ox, oz = (rand(i, 232 + k) - 0.5) * 3, (rand(i, 236 + k) - 0.5) * 3
		newPart({
			Name = "Leaves",
			Size = Vector3.new(0.7, 0.25, 0.7),
			CFrame = CFrame.new(x + ox, 0.15, z + oz) * CFrame.Angles(0, k, 0),
			Color = Color3.fromRGB(112, 132, 70),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
		newPart({
			Name = "Bloom",
			Size = Vector3.new(0.45, 0.35, 0.45),
			CFrame = CFrame.new(x + ox, 0.45, z + oz) * CFrame.Angles(0, k + 0.7, 0),
			Color = if k == 4 then BLOOMS[1] else color,
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

return DesertDecor
