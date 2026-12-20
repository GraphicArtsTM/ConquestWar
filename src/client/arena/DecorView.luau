--!nonstrict
-- Set dressing on top of the terrain, placed by rules rather than scattered at random:
--   * timber bridges where roads cross the creeks (WorldGen.crossings: the terrain keeps
--     water under them);
--   * bushes along forest edges, so woods fade into the meadow instead of a hard line;
--   * flowers in a few meadow patches, never across the whole field;
--   * small stones and mossy boulders around rock outcrops, reeds, lily pads and a few
--     plank jetties along the water;
--   * stumps, fallen logs and mushrooms at the forest edge, a lone boulder or bush in the
--     meadow now and then;
--   * one old ruin per sector as a landmark (WorldGen landmarks), with rubble and ivy.
-- Small pieces are grouped in chunks of the map and hidden while their chunk is far from
-- the camera (level of detail), so phones draw about as many parts as before.
-- The isthmus gets its own pieces from CoastDecor: stone bridges, island forts, the ford's
-- stones, reeds and lilies, a pier and a watch tower per half, driftwood and pebbles on beaches.
-- The desert canyon gets its pieces from DesertDecor: sandstone bridges with braziers, ruined
-- gates in the gorges, cacti, prickly pears, dry bushes and tufts, sandstone boulders, pebbles
-- and deadwood in the dry riverbeds; its ruins are sandstone, with sand drifts instead of ivy.
-- Only bridge decks collide (the commander walks over them); the rest is decoration.
-- Decoration under a new building is removed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local MatchStore = require(script.Parent.MatchStore)
local TerrainView = require(script.Parent.TerrainView)
local CoastDecor = require(script.Parent.CoastDecor)
local DesertDecor = require(script.Parent.DesertDecor)
local GroundHeight = require(script.Parent.GroundHeight)

local DecorView = {}

local CELL = MapConfig.cellSize
local W = MapConfig.gridSize
local byCell: { [number]: { Instance } } = {} -- decoration standing on a cell
local seenBuildings: { [number]: boolean } = {}

local PLANK = Color3.fromRGB(122, 88, 56)
local PLANK_DARK = Color3.fromRGB(92, 66, 44)
local STONE = Color3.fromRGB(150, 144, 134)
local MOSS = Color3.fromRGB(92, 124, 60)
local BARK = Color3.fromRGB(96, 70, 48)
local CUT = Color3.fromRGB(196, 164, 112)
local FLOWERS = {
	Color3.fromRGB(236, 214, 96),
	Color3.fromRGB(240, 240, 232),
	Color3.fromRGB(176, 132, 220),
	Color3.fromRGB(226, 112, 96),
}
local CAPS = { Color3.fromRGB(196, 64, 48), Color3.fromRGB(168, 120, 76), Color3.fromRGB(222, 200, 160) }

-- Level of detail: small decoration hides while its chunk of the map is far from the camera.
local LOD_CHUNK = 64
local LOD_FAR_ON = 240
local LOD_FAR_OFF = 215
local chunks: { [number]: { x: number, z: number, parts: { BasePart }, far: boolean } } = {}
local nextLodCheck = 0

local function rand(i: number, salt: number): number
	local x = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
end

local function noise(cx: number, cz: number, scale: number, salt: number): number
	local gx, gz = cx / scale, cz / scale
	local x0, z0 = math.floor(gx), math.floor(gz)
	local fx, fz = gx - x0, gz - z0
	fx, fz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
	local function at(x: number, z: number): number
		return rand(x * 157 + z * 311, salt)
	end
	local a, b = at(x0, z0), at(x0 + 1, z0)
	local c, d = at(x0, z0 + 1), at(x0 + 1, z0 + 1)
	local top = a + (b - a) * fx
	local bottom = c + (d - c) * fx
	return top + (bottom - top) * fz
end

local function newPart(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for key, value in props do
		p[key] = value
	end
	return p
end

-- A timber bridge: deck of planks on two beams, rails on posts.
local function bridge(parent, b)
	local model = Instance.new("Model")
	model.Name = "Bridge"
	model.Parent = parent
	local look = CFrame.lookAt(Vector3.new(b.x, 0, b.z), Vector3.new(b.x + b.dirX, 0, b.z + b.dirZ))
	local length, width = b.length, b.width
	newPart({
		Name = "Deck",
		Size = Vector3.new(width, 0.4, length),
		CFrame = look * CFrame.new(0, 0.25, 0),
		Color = PLANK,
		Material = Enum.Material.WoodPlanks,
		CanCollide = true,
		CastShadow = true,
		Parent = model,
	})
	for _, side in { -1, 1 } do
		newPart({
			Name = "Beam",
			Size = Vector3.new(0.6, 0.6, length + 1),
			CFrame = look * CFrame.new(side * (width / 2 - 0.5), -0.1, 0),
			Color = PLANK_DARK,
			Material = Enum.Material.Wood,
			Parent = model,
		})
		newPart({
			Name = "Rail",
			Size = Vector3.new(0.3, 0.3, length - 0.6),
			CFrame = look * CFrame.new(side * (width / 2 - 0.2), 1.5, 0),
			Color = PLANK,
			Material = Enum.Material.Wood,
			CastShadow = true,
			Parent = model,
		})
		local posts = math.max(2, math.floor(length / 4) + 1)
		for k = 0, posts - 1 do
			local along = -length / 2 + 0.4 + k * (length - 0.8) / (posts - 1)
			newPart({
				Name = "Post",
				Size = Vector3.new(0.4, 1.6, 0.4),
				CFrame = look * CFrame.new(side * (width / 2 - 0.2), 0.8, along),
				Color = PLANK_DARK,
				Material = Enum.Material.Wood,
				Parent = model,
			})
		end
	end
end

local function bush(parent, x, z, i)
	local s = 2 + rand(i, 41) * 1.4
	local green = Color3.fromRGB(64 + rand(i, 46) * 16, 112 + rand(i, 47) * 18, 56)
	for k = 0, 1 do
		local ox, oz = (rand(i, 42 + k) - 0.5) * 1.8, (rand(i, 44 + k) - 0.5) * 1.8
		local size = s * (1 - k * 0.3)
		newPart({
			Name = "Bush",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(size, size, size),
			CFrame = CFrame.new(x + ox, size * 0.3, z + oz),
			Color = green,
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
end

local function flowers(parent, x, z, i, color)
	for k = 1, 5 do
		local ox, oz = (rand(i, 52 + k) - 0.5) * 3.4, (rand(i, 57 + k) - 0.5) * 3.4
		newPart({
			Name = "Flower",
			Size = Vector3.new(0.55, 0.45, 0.55),
			CFrame = CFrame.new(x + ox, 0.4, z + oz) * CFrame.Angles(0, k, 0),
			Color = if k == 5 then FLOWERS[1 + (i % #FLOWERS)] else color,
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

-- Frost Vale: a low snowdrift where the summer maps grow flowers.
local SNOW = Color3.fromRGB(236, 242, 250)
local function snowdrift(parent, x, z, i)
	for k = 0, 1 do
		local ox, oz = (rand(i, 52 + k) - 0.5) * 2.4, (rand(i, 57 + k) - 0.5) * 2.4
		local w = 2.4 + rand(i, 54 + k) * 1.6 - k * 0.8
		newPart({
			Name = "Drift",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(w, w * 0.32, w * 0.8),
			CFrame = CFrame.new(x + ox, 0.1, z + oz) * CFrame.Angles(0, rand(i, 59 + k) * 3, 0),
			Color = SNOW,
			Material = Enum.Material.Snow,
			CastShadow = false,
			Parent = parent,
		})
	end
end

-- Living green under snow on a winter map (bushes, moss, reeds' leaves).
local function frost(holder: Instance)
	for _, p in holder:GetDescendants() do
		if p:IsA("BasePart") and (p.Material == Enum.Material.Grass or p.Material == Enum.Material.LeafyGrass) then
			p.Color = p.Color:Lerp(SNOW, 0.55)
			p.Material = Enum.Material.Snow
		end
	end
end

-- A tree stump: bark, a pale cut top, a root.
local function stump(parent, x, z, i)
	local h = 0.8 + rand(i, 61) * 0.6
	local d = 1.1 + rand(i, 62) * 0.5
	newPart({
		Name = "Stump",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(h, d, d),
		CFrame = CFrame.new(x, h / 2, z) * CFrame.Angles(0, 0, math.rad(90)),
		Color = BARK,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
	newPart({
		Name = "Cut",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.1, d - 0.2, d - 0.2),
		CFrame = CFrame.new(x, h + 0.03, z) * CFrame.Angles(0, 0, math.rad(90)),
		Color = CUT,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
end

-- A fallen log with moss along its back and a broken branch.
local function fallenLog(parent, x, z, i)
	local len = 4 + rand(i, 63) * 2.5
	local yaw = rand(i, 64) * math.pi
	local base = CFrame.new(x, 0.45, z) * CFrame.Angles(0, yaw, 0)
	newPart({
		Name = "Log",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(len, 0.95, 0.95),
		CFrame = base,
		Color = BARK,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
	newPart({
		Name = "Moss",
		Size = Vector3.new(len * 0.6, 0.2, 0.6),
		CFrame = base * CFrame.new(-len * 0.1, 0.45, 0),
		Color = MOSS,
		Material = Enum.Material.Grass,
		Parent = parent,
	})
	newPart({
		Name = "Branch",
		Size = Vector3.new(0.25, 1.3, 0.25),
		CFrame = base * CFrame.new(len * 0.25, 0.7, 0) * CFrame.Angles(0.5, 0, 0.3),
		Color = BARK,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
end

-- Two or three mushrooms: pale stems under round caps.
local function mushrooms(parent, x, z, i)
	local cap = CAPS[1 + math.floor(rand(i, 65) * #CAPS)]
	for k = 1, 2 + math.floor(rand(i, 66) * 2) do
		local ox, oz = (rand(i, 66 + k) - 0.5) * 1.6, (rand(i, 69 + k) - 0.5) * 1.6
		local s = 0.5 + rand(i, 72 + k) * 0.4
		newPart({
			Name = "Stem",
			Size = Vector3.new(0.22, s, 0.22),
			CFrame = CFrame.new(x + ox, s / 2, z + oz),
			Color = Color3.fromRGB(232, 222, 200),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
		newPart({
			Name = "Cap",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(s * 1.3, s * 0.6, s * 1.3),
			CFrame = CFrame.new(x + ox, s, z + oz),
			Color = cap,
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

-- A big boulder with a cushion of moss on top.
local function boulder(parent, x, z, i)
	local s = 2.4 + rand(i, 75) * 1.8
	local turn = CFrame.Angles(rand(i, 76) * 0.3, rand(i, 77) * 3, rand(i, 78) * 0.2)
	newPart({
		Name = "Boulder",
		Size = Vector3.new(s * 1.2, s * 0.8, s),
		CFrame = CFrame.new(x, s * 0.3, z) * turn,
		Color = Color3.fromRGB(132, 128, 120),
		Material = Enum.Material.Slate,
		CastShadow = true,
		Parent = parent,
	})
	newPart({
		Name = "Moss",
		Size = Vector3.new(s * 0.8, 0.3, s * 0.65),
		CFrame = CFrame.new(x, s * 0.7, z) * turn,
		Color = MOSS,
		Material = Enum.Material.Grass,
		Parent = parent,
	})
	newPart({
		Name = "Pebble",
		Size = Vector3.new(s * 0.35, s * 0.25, s * 0.3),
		CFrame = CFrame.new(x + s * 0.7, s * 0.08, z + s * 0.3) * turn,
		Color = STONE,
		Material = Enum.Material.Slate,
		Parent = parent,
	})
end

-- Lily pads on the water, `dir` points from the bank into the water.
local function lilies(parent, x, z, i, dir)
	for k = 1, 3 do
		local s = 0.9 + rand(i, 101 + k) * 0.7
		local reach = 3 + rand(i, 104 + k) * 3
		newPart({
			Name = "LilyPad",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(0.08, s, s),
			CFrame = CFrame.new(
				x + dir.X * reach + (rand(i, 107 + k) - 0.5) * 2.5,
				0.05,
				z + dir.Z * reach + (rand(i, 110 + k) - 0.5) * 2.5
			) * CFrame.Angles(0, 0, math.rad(90)),
			Color = Color3.fromRGB(84, 132, 64),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
	if rand(i, 113) < 0.5 then
		newPart({
			Name = "Lily",
			Size = Vector3.new(0.45, 0.3, 0.45),
			CFrame = CFrame.new(x + dir.X * 4, 0.2, z + dir.Z * 4) * CFrame.Angles(0, math.rad(45), 0),
			Color = Color3.fromRGB(240, 214, 224),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

-- A short plank jetty from the bank out over the water (`dir` points into the water).
local function jetty(parent, x, z, i, dir)
	local base = CFrame.lookAt(Vector3.new(x, 0, z), Vector3.new(x + dir.X, 0, z + dir.Z))
	newPart({
		Name = "Jetty",
		Size = Vector3.new(2.6, 0.3, 7),
		CFrame = base * CFrame.new(0, 0.55, -3.2),
		Color = PLANK,
		Material = Enum.Material.WoodPlanks,
		CastShadow = true,
		Parent = parent,
	})
	for _, sx in { -1.15, 1.15 } do
		for _, sz in { -2, -6.4 } do
			newPart({
				Name = "Post",
				Size = Vector3.new(0.4, 3, 0.4),
				CFrame = base * CFrame.new(sx, -0.6, sz),
				Color = PLANK_DARK,
				Material = Enum.Material.Wood,
				Parent = parent,
			})
		end
	end
	newPart({
		Name = "Bollard",
		Size = Vector3.new(0.5, 1.2, 0.5),
		CFrame = base * CFrame.new(1, 1.2, -6.4),
		Color = PLANK_DARK,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
	if rand(i, 115) < 0.6 then
		newPart({
			Name = "Basket",
			Size = Vector3.new(0.9, 0.7, 0.9),
			CFrame = base * CFrame.new(-0.6, 1.05, -4.6),
			Color = Color3.fromRGB(176, 140, 88),
			Material = Enum.Material.Fabric,
			Parent = parent,
		})
	end
end

local function stone(parent, x, z, i)
	local s = 0.9 + rand(i, 71) * 1.3
	newPart({
		Name = "Stone",
		Size = Vector3.new(s * 1.3, s * 0.7, s),
		CFrame = CFrame.new(x, s * 0.2, z) * CFrame.Angles(rand(i, 72) * 0.4, rand(i, 73) * 3, 0),
		Color = STONE,
		Material = Enum.Material.Slate,
		Parent = parent,
	})
end

local function reeds(parent, x, z, i)
	for k = 1, 4 do
		local h = 1.6 + rand(i, 81 + k) * 1.2
		local ox, oz = (rand(i, 85 + k) - 0.5) * 2.4, (rand(i, 89 + k) - 0.5) * 2.4
		newPart({
			Name = "Reed",
			Size = Vector3.new(0.15, h, 0.15),
			CFrame = CFrame.new(x + ox, h / 2, z + oz) * CFrame.Angles(ox * 0.08, 0, oz * 0.08),
			Color = Color3.fromRGB(112, 140, 72),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
end

-- The landmark ruin: a broken colonnade on a cobbled floor, a fallen column, a wall stub.
-- An old temple: a stepped stone platform, two rows of thick columns (plinth, shaft, capital)
-- broken at different heights, one lintel still in place, a crumbling back wall and blocks
-- scattered around. Warm weathered stone, so it reads as a landmark from the camera.
local function ruin(parent, lm, desert: boolean)
	local model = Instance.new("Model")
	model.Name = "Ruin"
	model.Parent = parent
	local base = CFrame.new(lm.x, 0, lm.z) * CFrame.Angles(0, lm.yaw, 0)
	local stone = if desert then Color3.fromRGB(216, 178, 126) else Color3.fromRGB(170, 162, 148)
	local dark = if desert then Color3.fromRGB(178, 130, 88) else Color3.fromRGB(138, 130, 116)
	local function block(name, size, offset, color, material, shadow)
		return newPart({
			Name = name,
			Size = size,
			CFrame = base * offset,
			Color = color or stone,
			Material = material or Enum.Material.Limestone,
			CastShadow = shadow ~= false,
			Parent = model,
		})
	end
	-- stepped platform
	block("Step", Vector3.new(18, 0.6, 13), CFrame.new(0, 0.1, 0), dark, Enum.Material.Cobblestone, false)
	block("Floor", Vector3.new(15.5, 0.6, 10.5), CFrame.new(0, 0.6, 0), stone, Enum.Material.Cobblestone, false)
	local top = 0.9
	local heights = { 8.5, 8.5, 4.2, 2.4, 6, 8.5 }
	for k = 1, 6 do
		local row = if k <= 3 then -3.6 else 3.6
		local col = ((k - 1) % 3 - 1) * 5.4
		local h = heights[k]
		block("Plinth", Vector3.new(3, 0.8, 3), CFrame.new(col, top + 0.4, row))
		newPart({
			Name = "Column",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(h, 2.2, 2.2),
			CFrame = base * CFrame.new(col, top + 0.8 + h / 2, row) * CFrame.Angles(0, 0, math.rad(90)),
			Color = stone,
			Material = Enum.Material.Limestone,
			CastShadow = true,
			Parent = model,
		})
		if h > 7 then
			block("Capital", Vector3.new(2.9, 0.7, 2.9), CFrame.new(col, top + 0.8 + h + 0.35, row))
		else
			-- broken top: a tilted stub
			block(
				"Break",
				Vector3.new(1.8, 0.6, 1.8),
				CFrame.new(col, top + 0.8 + h + 0.1, row) * CFrame.Angles(0.35, 0.6, 0.2),
				dark
			)
		end
	end
	-- the lintel that still bridges the two standing columns of the front row
	block("Lintel", Vector3.new(8.6, 1.3, 2.6), CFrame.new(-2.7, top + 0.8 + 8.5 + 0.7 + 0.65, -3.6))
	-- crumbling back wall
	block("Wall", Vector3.new(1.4, 4.2, 9), CFrame.new(-8.6, 2.1, 0), dark, Enum.Material.Brick)
	block("Wall", Vector3.new(1.4, 2.4, 3.2), CFrame.new(-8.6, 1.2, -6), dark, Enum.Material.Brick)
	-- fallen column and scattered blocks
	newPart({
		Name = "Fallen",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(7, 2, 2),
		CFrame = base * CFrame.new(1.5, 1, -8.6) * CFrame.Angles(0, 0.35, 0),
		Color = stone,
		Material = Enum.Material.Limestone,
		CastShadow = true,
		Parent = model,
	})
	block("Block", Vector3.new(2.4, 1.6, 2.4), CFrame.new(7.8, 0.8, -6.6) * CFrame.Angles(0, 0.4, 0.1), dark)
	block("Block", Vector3.new(2.6, 1.3, 1.6), CFrame.new(-4, 0.65, 8.2) * CFrame.Angles(0, -0.5, 0.15), dark)
	-- rubble, ivy on the wall and moss on the fallen stones
	-- (none on the east side: the bandit camp's fire and tents stand there)
	for k = 1, 4 do
		local a = 1.5 + k * 0.9
		local s = 0.6 + (k % 3) * 0.3
		block(
			"Rubble",
			Vector3.new(s * 1.3, s * 0.7, s),
			CFrame.new(math.cos(a) * 9.5, s * 0.3, math.sin(a) * 7.2) * CFrame.Angles(a, a * 0.7, 0),
			if k % 2 == 0 then dark else stone,
			Enum.Material.Slate,
			false
		)
	end
	if desert then
		-- no ivy in the desert: sand has drifted against the wall and the fallen stones
		local sand = Color3.fromRGB(228, 196, 140)
		for _, d in { { -7.2, 0, 1.2, 4.5, 6 }, { 2, -1, -7.4, 4, 2.6 }, { 8.4, 0, -5.2, 3, 2.4 } } do
			local drift = block(
				"Drift",
				Vector3.new(d[4], d[4] * 0.32, d[5]),
				CFrame.new(d[1], 0.25, d[3]) * CFrame.Angles(0, d[2], 0),
				sand,
				Enum.Material.Sand,
				false
			)
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = drift
		end
		return
	end
	local ivy = Color3.fromRGB(78, 116, 56)
	block("Ivy", Vector3.new(0.2, 3, 4.6), CFrame.new(-7.85, 2.3, 1.2), ivy, Enum.Material.Grass, false)
	block("Ivy", Vector3.new(0.2, 1.6, 2.2), CFrame.new(-7.85, 3.1, -2.6), ivy, Enum.Material.Grass, false)
	block(
		"Moss",
		Vector3.new(2, 0.2, 1.8),
		CFrame.new(7.8, 1.65, -6.6) * CFrame.Angles(0, 0.4, 0.1),
		MOSS,
		Enum.Material.Grass,
		false
	)
	block(
		"Moss",
		Vector3.new(3, 0.2, 1),
		CFrame.new(1.5, 2.02, -8.6) * CFrame.Angles(0, 0.35, 0),
		MOSS,
		Enum.Material.Grass,
		false
	)
end

-- Registers a piece of decoration: on its cell (removed under a new building) and, if it is
-- small trim, in its chunk for the level of detail.
local function track(holder: Instance, i: number, x: number, z: number, small: boolean)
	local list = byCell[i]
	if not list then
		list = {}
		byCell[i] = list
	end
	table.insert(list, holder)
	if small then
		local kx, kz = math.floor(x / LOD_CHUNK), math.floor(z / LOD_CHUNK)
		local key = kx * 1000 + kz
		local chunk = chunks[key]
		if not chunk then
			chunk = { x = (kx + 0.5) * LOD_CHUNK, z = (kz + 0.5) * LOD_CHUNK, parts = {}, far = false }
			chunks[key] = chunk
		end
		for _, d in holder:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(chunk.parts, d)
			end
		end
	end
end

-- The neighbour cell of water (terrain 3) next to (cx, cz): a unit vector into the water.
local function waterSide(world, cx: number, cz: number): Vector3?
	for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		local nx, nz = cx + d[1], cz + d[2]
		if nx >= 0 and nz >= 0 and nx < W and nz < W and world.terrain[MapConfig.index(nx, nz)] == 3 then
			local fx, fz = cx - d[1], cz - d[2] -- and dry land behind
			if fx >= 0 and fz >= 0 and fx < W and fz < W and world.terrain[MapConfig.index(fx, fz)] == 0 then
				return Vector3.new(d[1], 0, d[2])
			end
		end
	end
	return nil
end

local function around(world, cx: number, cz: number, value: number): boolean
	for dz = -1, 1 do
		for dx = -1, 1 do
			local x, z = cx + dx, cz + dz
			if x >= 0 and z >= 0 and x < W and z < W and world.terrain[MapConfig.index(x, z)] == value then
				return true
			end
		end
	end
	return false
end

-- Builds every decoration into `parent`. `alive()` returns false once the world was rebuilt.
function DecorView.build(parent: Instance, world, alive: () -> boolean)
	byCell = {}
	chunks = {}
	seenBuildings = {}
	local layout = WorldGen.layout(world.seed)

	local shape = layout.shape -- the isthmus
	local canyon = layout.canyon -- the desert canyon
	local desert = canyon ~= nil
	local bridges = Instance.new("Folder")
	bridges.Name = "Bridges"
	bridges.Parent = parent
	local crossings = WorldGen.crossings(layout)
	for _, b in crossings do
		if shape then
			CoastDecor.stoneBridge(bridges, b)
		elseif desert then
			DesertDecor.bridge(bridges, b)
		else
			bridge(bridges, b)
		end
	end
	local landmarks = Instance.new("Folder")
	landmarks.Name = "Landmarks"
	landmarks.Parent = parent
	for _, lm in layout.landmarks do
		ruin(landmarks, lm, desert)
	end
	if desert then
		for _, prop in layout.props do
			if prop.kind == "Gate" then
				DesertDecor.gate(landmarks, prop)
			end
		end
	end
	if MapConfig.current.winter then
		frost(landmarks) -- ivy and moss on the ruins under snow
	end
	if shape then
		for _, id in MapConfig.beaconIds do
			local node = MapConfig.node(id)
			if node.kind == "Beacon" then
				CoastDecor.islandRuins(landmarks, node, crossings)
			end
		end
		CoastDecor.ford(landmarks, world, layout)
		for _, prop in layout.props do
			if prop.kind == "Pier" then
				CoastDecor.pier(landmarks, prop)
			elseif prop.kind == "Watchtower" then
				CoastDecor.watchtower(landmarks, prop)
			end
		end
	end

	local decor = Instance.new("Folder")
	decor.Name = "Decor"
	decor.Parent = parent
	local halls = {}
	for _, th in MapConfig.townHalls do
		local x, z = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
		table.insert(halls, { x = x, z = z })
	end
	local function nearHome(x: number, z: number): boolean
		for _, h in halls do
			if (x - h.x) ^ 2 + (z - h.z) ^ 2 < 32 * 32 then
				return true
			end
		end
		return false
	end
	local function nearLandmark(x: number, z: number): boolean
		for _, lm in layout.landmarks do
			if (x - lm.x) ^ 2 + (z - lm.z) ^ 2 < 18 * 18 then
				return true
			end
		end
		for _, prop in layout.props do
			if (x - prop.x) ^ 2 + (z - prop.z) ^ 2 < 16 * 16 then
				return true
			end
		end
		-- keep a mine's mouth, rails and cart clear
		for _, mine in world.mines or {} do
			if (x - mine.x) ^ 2 + (z - mine.z) ^ 2 < 15 * 15 then
				return true
			end
		end
		return false
	end

	-- the capture plazas stay clean stone: no flowers or bushes on the cobbles
	local plazas = {}
	for _, node in MapConfig.nodes do
		if node.kind == "Beacon" or node.kind == "Center" then
			table.insert(plazas, { x = node.x, z = node.z, r = node.radius + 7 })
		end
	end
	local function onPlaza(x: number, z: number): boolean
		for _, p in plazas do
			if (x - p.x) ^ 2 + (z - p.z) ^ 2 < p.r * p.r then
				return true
			end
		end
		return false
	end

	local winter = MapConfig.current.winter == true
	local made = 0
	local jetties = 0
	for i = 1, W * W do
		if not alive() then
			return
		end
		if world.terrain[i] == 0 and (world.occ[i] or 0) == 0 then
			local cx, cz = MapConfig.cellOfIndex(i)
			local x, z = MapConfig.cellCenter(cx, cz)
			x += (rand(i, 20) - 0.5) * CELL * 0.5
			z += (rand(i, 21) - 0.5) * CELL * 0.5
			local r = rand(i, 22)
			local item, arg = nil, nil
			local shore = if shape then WorldGen.shore(shape, x, z) else math.huge
			if world.slow[i] then
				-- the ford: CoastDecor dressed it; a dry riverbed: pebbles and deadwood
				if desert and not onPlaza(x, z) and WorldGen.pathDistance(layout.paths, x, z) > 1 then
					if r < 0.1 then
						item = DesertDecor.pebbles
					elseif r < 0.13 then
						item = DesertDecor.deadwood
					end
				end
			elseif desert then
				if
					not nearHome(x, z)
					and not nearLandmark(x, z)
					and not onPlaza(x, z)
					and WorldGen.pathDistance(layout.paths, x, z) > 1
				then
					if around(world, cx, cz, 3) then
						-- the oasis shore: reeds and lilies, a jetty or two
						local side = waterSide(world, cx, cz)
						if r < 0.3 then
							item = reeds
						elseif r < 0.37 and side then
							item, arg = lilies, side
						elseif r < 0.38 and side and jetties < 4 then
							jetties += 1
							item, arg = jetty, side
							x, z = MapConfig.cellCenter(cx, cz)
						end
					elseif around(world, cx, cz, 2) then
						if r < 0.26 then
							item = DesertDecor.stone
						elseif r < 0.36 then
							item = DesertDecor.boulder
						elseif r < 0.42 then
							item = DesertDecor.tuft
						end
					elseif around(world, cx, cz, 1) then
						if r < 0.14 then
							item = DesertDecor.dryBush
						elseif r < 0.2 then
							item = DesertDecor.tuft
						elseif r < 0.22 then
							item = stump
						elseif r < 0.24 then
							item = DesertDecor.deadwood
						end
					elseif noise(cx, cz, 6, 31) > 0.72 then
						-- a patch of desert life: cacti, prickly pears, blooms, dry grass
						if r < 0.07 then
							item = DesertDecor.cactus
						elseif r < 0.13 then
							item = DesertDecor.pricklyPear
						elseif r < 0.23 then
							item = DesertDecor.flowers
						elseif r < 0.33 then
							item = DesertDecor.tuft
						end
					elseif r < 0.006 then
						item = DesertDecor.boulder
					elseif r < 0.014 then
						item = DesertDecor.cactus
					elseif r < 0.024 then
						item = DesertDecor.tuft
					elseif r < 0.028 then
						item = DesertDecor.dryBush
					end
				end
			elseif
				not nearHome(x, z)
				and not nearLandmark(x, z)
				and not onPlaza(x, z)
				and WorldGen.pathDistance(layout.paths, x, z) > 1
			then
				if shore < 12 then
					-- the beach: driftwood and pebbles, now and then
					if r < 0.03 then
						item = CoastDecor.driftwood
					elseif r < 0.07 then
						item = CoastDecor.pebbles
					end
				elseif around(world, cx, cz, 3) then
					local side = waterSide(world, cx, cz)
					if r < 0.36 then
						item = reeds
					elseif r < 0.44 and side and not winter then -- no lily pads on the ice
						item, arg = lilies, side
					elseif r < 0.452 and side and jetties < 4 then
						jetties += 1
						item, arg = jetty, side
						x, z = MapConfig.cellCenter(cx, cz)
					end
				elseif around(world, cx, cz, 2) then
					if r < 0.3 then
						item = stone
					elseif r < 0.4 then
						item = boulder
					end
				elseif around(world, cx, cz, 1) then
					if r < 0.18 then
						item = bush
					elseif r < 0.21 then
						item = stump
					elseif r < 0.23 then
						item = fallenLog
					elseif r < 0.255 then
						item = mushrooms
					end
				elseif noise(cx, cz, 6, 31) > 0.74 then
					if winter then
						if r < 0.1 then
							item = snowdrift -- deep winter: drifts, no flowers
						end
					elseif r < (if shape then 0.12 else 0.3) then -- late autumn: few flowers
						item = flowers
						arg = FLOWERS[1 + math.floor(noise(cx, cz, 14, 32) * #FLOWERS) % #FLOWERS]
					end
				elseif r < 0.005 then
					item = boulder
				elseif r < 0.011 then
					item = bush
				elseif r < 0.015 then
					item = stump
				end
			end
			if item then
				local holder = Instance.new("Model")
				holder.Name = "D"
				holder.Parent = decor
				item(holder, x, z, i, arg)
				if winter then
					frost(holder)
				end
				if item ~= lilies and item ~= jetty then
					-- pieces are built for ground at 0: set them on the real surface
					local gy = GroundHeight.at(x, z)
					if math.abs(gy) > 0.05 then
						holder:PivotTo(holder:GetPivot() + Vector3.new(0, gy, 0))
					end
				end
				local big = item == bush
					or item == boulder
					or item == fallenLog
					or item == jetty
					or item == DesertDecor.cactus
					or item == DesertDecor.boulder
					or item == DesertDecor.dryBush
				track(holder, i, x, z, not big)
				made += 1
				if made % 150 == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end
	end
end

-- Level of detail: a few times a second, chunks far from the camera hide their small trim.
local function updateLod()
	local now = os.clock()
	if now < nextLodCheck then
		return
	end
	nextLodCheck = now + 0.3
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local cam = camera.CFrame.Position
	for _, chunk in chunks do
		local dist = math.sqrt((cam.X - chunk.x) ^ 2 + cam.Y ^ 2 + (cam.Z - chunk.z) ^ 2)
		local far = if chunk.far then dist > LOD_FAR_OFF else dist > LOD_FAR_ON
		if far ~= chunk.far then
			chunk.far = far
			for _, part in chunk.parts do
				part.LocalTransparencyModifier = if far then 1 else 0
			end
		end
	end
end

-- Removes the decoration under buildings that appeared since the last call.
function DecorView.update()
	updateLod()
	local state = MatchStore.state
	if not state or not state.buildings then
		return
	end
	for _, b in state.buildings do
		if not seenBuildings[b.id] then
			seenBuildings[b.id] = true
			local stats = RulesConfig.buildings[b.btype]
			local size = if stats then stats.size else 3
			TerrainView.paintFootprint(b.cx, b.cz, size)
			for cz = b.cz - 1, b.cz + size do
				for cx = b.cx - 1, b.cx + size do
					if cx >= 0 and cz >= 0 and cx < W and cz < W then
						local i = MapConfig.index(cx, cz)
						local list = byCell[i]
						if list then
							byCell[i] = nil
							for _, holder in list do
								holder:Destroy()
							end
						end
					end
				end
			end
		end
	end
end

return DecorView
