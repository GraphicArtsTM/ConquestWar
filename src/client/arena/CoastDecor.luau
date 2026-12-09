--!nonstrict
-- Set dressing of the isthmus (the duel map), placed by DecorView:
--   * stone bridges over the river channels round the islands: an arched span on piers,
--     parapets with cap stones and a lantern post at each end;
--   * on each island, the broken ring wall of an old fort round the beacon, open where the
--     bridges land;
--   * the shallow water of the ford (thin translucent sheets over the sandy bed, so avatars
--     wade through it), stepping stones along the road and reeds along its edge;
--   * a fishing pier with a moored rowboat, crates and a net rack on the west beach of each
--     half, and a stone watch tower on a rocky headland;
--   * driftwood and pebbles on the beaches.
-- Part counts are kept small (about 300 in all) so phones keep their frame rate: no lights,
-- few shadows, merged water sheets.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local CoastDecor = {}

local CELL = MapConfig.cellSize
local W = MapConfig.gridSize

local STONE = Color3.fromRGB(162, 154, 140)
local STONE_DARK = Color3.fromRGB(120, 114, 104)
local PLANK = Color3.fromRGB(118, 86, 58)
local PLANK_DARK = Color3.fromRGB(84, 62, 42)
local SHALLOW = Color3.fromRGB(70, 150, 160)
local LANTERN = Color3.fromRGB(255, 196, 110)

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

-- Stone bridge -----------------------------------------------------------------------------

function CoastDecor.stoneBridge(parent: Instance, b)
	local model = Instance.new("Model")
	model.Name = "StoneBridge"
	model.Parent = parent
	local look = CFrame.lookAt(Vector3.new(b.x, 0, b.z), Vector3.new(b.x + b.dirX, 0, b.z + b.dirZ))
	local length, width = b.length, b.width
	local function block(name, size, offset, color, material, collide, shadow)
		return newPart({
			Name = name,
			Size = size,
			CFrame = look * offset,
			Color = color or STONE,
			Material = material or Enum.Material.Cobblestone,
			CanCollide = collide == true,
			CastShadow = shadow == true,
			Parent = model,
		})
	end
	-- the deck the commander walks on
	block("Deck", Vector3.new(width, 0.6, length), CFrame.new(0, 0.35, 0), STONE, Enum.Material.Cobblestone, true, true)
	-- the arch ring under the deck
	block("Arch", Vector3.new(width - 0.6, 1.2, length - 4), CFrame.new(0, -0.55, 0), STONE_DARK, Enum.Material.Slate)
	for _, side in { -1, 1 } do
		-- piers in the water at both banks
		block(
			"Pier",
			Vector3.new(width + 0.8, 4, 2.2),
			CFrame.new(0, -1.6, side * (length / 2 - 1.6)),
			STONE_DARK,
			Enum.Material.Slate
		)
		-- parapets with cap stones
		block(
			"Parapet",
			Vector3.new(0.8, 1.4, length - 1),
			CFrame.new(side * (width / 2 + 0.1), 1.35, 0),
			STONE,
			Enum.Material.Brick,
			false,
			true
		)
		block("Cap", Vector3.new(1.1, 0.3, length - 0.6), CFrame.new(side * (width / 2 + 0.1), 2.2, 0), STONE_DARK)
		-- a lantern post at each end, on alternate sides
		local along = side * (length / 2 - 0.4)
		local across = side * (width / 2 + 0.1)
		block("LanternPost", Vector3.new(0.5, 3.4, 0.5), CFrame.new(across, 3.1, along), PLANK_DARK, Enum.Material.Wood)
		block("Lantern", Vector3.new(0.8, 0.8, 0.8), CFrame.new(across, 5.1, along), LANTERN, Enum.Material.Neon)
	end
end

-- Island fort ruins ---------------------------------------------------------------------------

-- Broken ring wall round a beacon island, with gaps where the bridges land.
function CoastDecor.islandRuins(parent: Instance, node, bridges)
	local model = Instance.new("Model")
	model.Name = "IslandFort"
	model.Parent = parent
	local gaps = {}
	for _, b in bridges do
		local dx, dz = b.x - node.x, b.z - node.z
		if dx * dx + dz * dz < 45 * 45 then
			table.insert(gaps, math.atan2(dz, dx))
		end
	end
	local radius = node.radius + 1.8
	local count = 14
	local seed = math.floor(node.x * 7 + node.z * 13)
	for k = 0, count - 1 do
		local a = k / count * math.pi * 2
		local open = false
		for _, g in gaps do
			local d = math.abs((a - g + math.pi) % (math.pi * 2) - math.pi)
			if d < 0.5 then
				open = true
			end
		end
		-- some stretches have fallen altogether
		if not open and rand(seed + k, 3) > 0.22 then
			local h = 1 + rand(seed + k, 4) * 2.6
			local len = radius * math.pi * 2 / count * (0.7 + rand(seed + k, 5) * 0.25)
			local cf = CFrame.new(node.x + math.cos(a) * radius, h / 2 - 0.2, node.z + math.sin(a) * radius)
				* CFrame.Angles(0, -a + math.pi / 2, 0)
			newPart({
				Name = "Wall",
				Size = Vector3.new(len, h, 1.4),
				CFrame = cf,
				Color = if rand(seed + k, 6) > 0.5 then STONE else STONE_DARK,
				Material = Enum.Material.Brick,
				CastShadow = true,
				Parent = model,
			})
			if h > 2.6 then
				-- a merlon still standing on the tallest stretches
				newPart({
					Name = "Merlon",
					Size = Vector3.new(1.2, 1, 1.4),
					CFrame = cf * CFrame.new(len * 0.25, h / 2 + 0.5, 0),
					Color = STONE,
					Material = Enum.Material.Brick,
					Parent = model,
				})
			end
		elseif not open and rand(seed + k, 7) > 0.5 then
			-- rubble where the wall fell
			newPart({
				Name = "Rubble",
				Size = Vector3.new(1.8, 0.9, 1.4),
				CFrame = CFrame.new(node.x + math.cos(a) * (radius + 1.5), 0.3, node.z + math.sin(a) * (radius + 1.5))
					* CFrame.Angles(0.2, a, 0.15),
				Color = STONE_DARK,
				Material = Enum.Material.Slate,
				Parent = model,
			})
		end
	end
end

-- The ford ----------------------------------------------------------------------------------

-- Shallow water over the ford cells (one sheet per row run), stepping stones, reeds.
function CoastDecor.ford(parent: Instance, world, layout)
	local model = Instance.new("Model")
	model.Name = "Ford"
	model.Parent = parent
	local half = MapConfig.halfSize
	for cz = 0, W - 1 do
		local start = nil
		for cx = 0, W do
			local wet = cx < W and world.slow[MapConfig.index(cx, cz)] == true
			if wet and not start then
				start = cx
			elseif not wet and start then
				local x0, x1 = -half + start * CELL, -half + cx * CELL
				local _, z = MapConfig.cellCenter(0, cz)
				newPart({
					Name = "Shallows",
					Size = Vector3.new(x1 - x0 + 1.5, 0.2, CELL + 0.02),
					CFrame = CFrame.new((x0 + x1) / 2, 0.05, z),
					Color = SHALLOW,
					Material = Enum.Material.SmoothPlastic,
					Reflectance = 0.12,
					Transparency = 0.38,
					Parent = model,
				})
				start = nil
			end
		end
	end
	-- stepping stones beside the line of the main road, through the water to the islet
	local stones = 0
	for _, p in layout.paths do
		if p.kind == "main" then
			local last = p.pts[#p.pts]
			if WorldGen.inFord(last.x, last.z * 0.8) then
				local dir = if last.z < 0 then 1 else -1
				for k = 0, 4 do
					local z = last.z + dir * (3 + k * 3.2)
					local x = last.x + (if k % 2 == 0 then -2.6 else 2.6) + (rand(k + stones, 9) - 0.5)
					local s = 1.6 + rand(k + stones, 10) * 0.8
					newPart({
						Name = "SteppingStone",
						Size = Vector3.new(s, 0.7, s * 0.85),
						CFrame = CFrame.new(x, 0.15, z) * CFrame.Angles(0, rand(k + stones, 11) * 3, 0),
						Color = STONE_DARK,
						Material = Enum.Material.Slate,
						Parent = model,
					})
				end
				stones += 5
			end
		end
	end
	-- reeds where the ford meets the dry bank
	local made = 0
	for i in world.slow do
		local cx, cz = MapConfig.cellOfIndex(i)
		local edge = false
		for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
			local nx, nz = cx + d[1], cz + d[2]
			if MapConfig.inGrid(nx, nz) then
				local j = MapConfig.index(nx, nz)
				if not world.slow[j] and world.terrain[j] == 0 then
					edge = true
				end
			end
		end
		if edge and rand(i, 31) < 0.35 and made < 24 then
			made += 1
			local x, z = MapConfig.cellCenter(cx, cz)
			for k = 1, 3 do
				local h = 1.8 + rand(i, 32 + k) * 1.3
				local ox, oz = (rand(i, 35 + k) - 0.5) * 2.6, (rand(i, 38 + k) - 0.5) * 2.6
				newPart({
					Name = "Reed",
					Size = Vector3.new(0.15, h, 0.15),
					CFrame = CFrame.new(x + ox, h / 2, z + oz) * CFrame.Angles(ox * 0.08, 0, oz * 0.08),
					Color = Color3.fromRGB(150, 140, 78),
					Material = Enum.Material.Grass,
					Parent = model,
				})
			end
		end
	end
end

-- Pier and boat ------------------------------------------------------------------------------

-- A fishing pier from the beach out to sea (the sea lies along the prop's local -X).
function CoastDecor.pier(parent: Instance, lm)
	local model = Instance.new("Model")
	model.Name = "Pier"
	model.Parent = parent
	local base = CFrame.new(lm.x, 0, lm.z) * CFrame.Angles(0, lm.yaw, 0)
	local function part(name, size, offset, color, material, shadow, class)
		return newPart({
			ClassName = class,
			Name = name,
			Size = size,
			CFrame = base * offset,
			Color = color,
			Material = material,
			CastShadow = shadow == true,
			Parent = model,
		})
	end
	part("Deck", Vector3.new(22, 0.35, 4.2), CFrame.new(-8, 0.9, 0), PLANK, Enum.Material.WoodPlanks, true)
	for k = 0, 5 do
		local x = 2 - k * 4
		for _, side in { -1, 1 } do
			part("Post", Vector3.new(0.5, 3.4, 0.5), CFrame.new(x, -0.6, side * 2), PLANK_DARK, Enum.Material.Wood)
		end
	end
	-- a bollard and a coil of rope at the far end
	part("Bollard", Vector3.new(0.7, 1.2, 0.7), CFrame.new(-17.5, 1.6, 1.6), PLANK_DARK, Enum.Material.Wood)
	newPart({
		Name = "Rope",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.4, 1.2, 1.2),
		CFrame = base * CFrame.new(-16.4, 1.25, -1.2) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(196, 176, 130),
		Material = Enum.Material.Fabric,
		Parent = model,
	})
	-- the moored rowboat beside the end of the pier
	local boat = CFrame.new(-14, 0.15, 4.4) * CFrame.Angles(0, 0.08, 0)
	part("Hull", Vector3.new(7, 0.9, 2.4), boat, PLANK_DARK, Enum.Material.WoodPlanks, true)
	part(
		"Bow",
		Vector3.new(2.4, 0.9, 1.8),
		boat * CFrame.new(-4.3, 0, 0) * CFrame.Angles(0, math.rad(-90), 0),
		PLANK_DARK,
		Enum.Material.WoodPlanks,
		false,
		"WedgePart"
	)
	part("Seat", Vector3.new(0.5, 0.2, 2.2), boat * CFrame.new(0.6, 0.45, 0), PLANK, Enum.Material.Wood)
	part(
		"Oar",
		Vector3.new(4.2, 0.15, 0.3),
		boat * CFrame.new(0.4, 0.6, 0.6) * CFrame.Angles(0, 0.25, 0.1),
		PLANK,
		Enum.Material.Wood
	)
	-- crates and a barrel at the landward end, a net drying on two posts on the beach
	part(
		"Crate",
		Vector3.new(1.6, 1.6, 1.6),
		CFrame.new(0.5, 1.9, 1) * CFrame.Angles(0, 0.3, 0),
		PLANK,
		Enum.Material.WoodPlanks,
		true
	)
	part(
		"Crate",
		Vector3.new(1.2, 1.2, 1.2),
		CFrame.new(-0.9, 1.7, 1.3) * CFrame.Angles(0, -0.2, 0),
		PLANK_DARK,
		Enum.Material.WoodPlanks
	)
	newPart({
		Name = "Barrel",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.8, 1.3, 1.3),
		CFrame = base * CFrame.new(-0.6, 1.97, -1.2) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(108, 76, 48),
		Material = Enum.Material.Wood,
		CastShadow = true,
		Parent = model,
	})
	for _, side in { -1, 1 } do
		part("NetPost", Vector3.new(0.35, 3, 0.35), CFrame.new(7, 1.5, 5 + side * 2.2), PLANK_DARK, Enum.Material.Wood)
	end
	local net = part(
		"Net",
		Vector3.new(0.1, 2, 4.2),
		CFrame.new(7, 1.9, 5),
		Color3.fromRGB(200, 190, 160),
		Enum.Material.Fabric
	)
	net.Transparency = 0.45
end

-- Watch tower --------------------------------------------------------------------------------

-- A round stone tower on a rocky headland, with a shingle cone roof and a pennant.
function CoastDecor.watchtower(parent: Instance, lm)
	local model = Instance.new("Model")
	model.Name = "Watchtower"
	model.Parent = parent
	local base = CFrame.new(lm.x, 0, lm.z) * CFrame.Angles(0, lm.yaw, 0)
	local upright = CFrame.Angles(0, 0, math.rad(90)) -- a Cylinder's axis is X
	local function cyl(name, height, diameter, y, color, material, shadow)
		return newPart({
			Name = name,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(height, diameter, diameter),
			CFrame = base * CFrame.new(0, y, 0) * upright,
			Color = color,
			Material = material,
			CastShadow = shadow == true,
			Parent = model,
		})
	end
	-- footing sunk into the rock, then the shaft and a corbelled gallery
	cyl("Footing", 6, 10, 2, STONE_DARK, Enum.Material.Slate)
	cyl("Shaft", 13, 7, 11, STONE, Enum.Material.Cobblestone, true)
	cyl("Gallery", 1.2, 8.6, 18, STONE_DARK, Enum.Material.Slate)
	for k = 0, 7 do
		local a = k / 8 * math.pi * 2
		newPart({
			Name = "Crenel",
			Size = Vector3.new(1.6, 1.4, 1),
			CFrame = base
				* CFrame.new(math.cos(a) * 3.8, 19.3, math.sin(a) * 3.8)
				* CFrame.Angles(0, -a + math.pi / 2, 0),
			Color = STONE,
			Material = Enum.Material.Cobblestone,
			Parent = model,
		})
	end
	-- the roof: shrinking discs read as a cone from the RTS camera
	cyl("Roof", 1.4, 7.6, 20.6, Color3.fromRGB(96, 60, 44), Enum.Material.WoodPlanks, true)
	cyl("Roof", 1.4, 5.4, 21.9, Color3.fromRGB(110, 70, 50), Enum.Material.WoodPlanks)
	cyl("Roof", 1.4, 3.2, 23.2, Color3.fromRGB(96, 60, 44), Enum.Material.WoodPlanks)
	cyl("Roof", 1.4, 1.2, 24.5, Color3.fromRGB(110, 70, 50), Enum.Material.WoodPlanks)
	newPart({
		Name = "Mast",
		Size = Vector3.new(0.3, 4, 0.3),
		CFrame = base * CFrame.new(0, 27, 0),
		Color = PLANK_DARK,
		Material = Enum.Material.Wood,
		Parent = model,
	})
	newPart({
		Name = "Pennant",
		Size = Vector3.new(2.6, 1, 0.1),
		CFrame = base * CFrame.new(1.4, 28.4, 0),
		Color = Color3.fromRGB(176, 52, 44),
		Material = Enum.Material.Fabric,
		Parent = model,
	})
	-- door and arrow slits facing inland
	newPart({
		Name = "Door",
		Size = Vector3.new(0.4, 3, 2),
		CFrame = base * CFrame.new(-3.45, 6.4, 0),
		Color = PLANK_DARK,
		Material = Enum.Material.WoodPlanks,
		Parent = model,
	})
	for _, y in { 11, 15 } do
		newPart({
			Name = "Slit",
			Size = Vector3.new(0.4, 1.4, 0.4),
			CFrame = base * CFrame.new(-3.45, y, 0),
			Color = Color3.fromRGB(30, 28, 26),
			Material = Enum.Material.SmoothPlastic,
			Parent = model,
		})
	end
end

-- Beach litter: a bleached log of driftwood or a few pebbles.
function CoastDecor.driftwood(parent: Instance, x: number, z: number, i: number)
	local len = 3 + rand(i, 91) * 3
	local log = newPart({
		Name = "Driftwood",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(len, 0.6, 0.6),
		CFrame = CFrame.new(x, 0.2, z) * CFrame.Angles(0, rand(i, 92) * math.pi, 0.05),
		Color = Color3.fromRGB(176, 160, 136),
		Material = Enum.Material.Wood,
		Parent = parent,
	})
	return log
end

function CoastDecor.pebbles(parent: Instance, x: number, z: number, i: number)
	for k = 1, 3 do
		local s = 0.5 + rand(i, 93 + k) * 0.6
		newPart({
			Name = "Pebble",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(s, s * 0.6, s),
			CFrame = CFrame.new(x + (rand(i, 96 + k) - 0.5) * 2.4, 0.1, z + (rand(i, 99 + k) - 0.5) * 2.4),
			Color = Color3.fromRGB(150 + rand(i, k) * 40, 146 + rand(i, k) * 36, 136 + rand(i, k) * 30),
			Material = Enum.Material.Slate,
			Parent = parent,
		})
	end
end

return CoastDecor
