--!nonstrict
-- Set dressing on top of the terrain, placed by rules rather than scattered at random:
--   * timber bridges where roads cross the creeks (WorldGen.crossings: the terrain keeps
--     water under them);
--   * bushes along forest edges, so woods fade into the meadow instead of a hard line;
--   * flowers in a few meadow patches, never across the whole field;
--   * small stones around rock outcrops, reeds along the water;
--   * one old ruin per sector as a landmark (WorldGen landmarks).
-- The isthmus gets its own pieces from CoastDecor: stone bridges, island forts, the ford's
-- shallow water, a pier and a watch tower per half, driftwood and pebbles on the beaches.
-- Only bridge decks collide (the commander walks over them); the rest is decoration.
-- Decoration under a new building is removed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local MatchStore = require(script.Parent.MatchStore)
local TerrainView = require(script.Parent.TerrainView)
local CoastDecor = require(script.Parent.CoastDecor)

local DecorView = {}

local CELL = MapConfig.cellSize
local W = MapConfig.gridSize
local byCell: { [number]: Instance } = {} -- decoration standing on a cell
local seenBuildings: { [number]: boolean } = {}

local PLANK = Color3.fromRGB(122, 88, 56)
local PLANK_DARK = Color3.fromRGB(92, 66, 44)
local STONE = Color3.fromRGB(150, 144, 134)
local FLOWERS = {
	Color3.fromRGB(236, 214, 96),
	Color3.fromRGB(240, 240, 232),
	Color3.fromRGB(176, 132, 220),
}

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
	for k = 1, 3 do
		local ox, oz = (rand(i, 52 + k) - 0.5) * 3, (rand(i, 57 + k) - 0.5) * 3
		newPart({
			Name = "Flower",
			Size = Vector3.new(0.5, 0.5, 0.5),
			CFrame = CFrame.new(x + ox, 0.35, z + oz) * CFrame.Angles(0, k, 0),
			Color = color,
			Material = Enum.Material.SmoothPlastic,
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
local function ruin(parent, lm)
	local model = Instance.new("Model")
	model.Name = "Ruin"
	model.Parent = parent
	local base = CFrame.new(lm.x, 0, lm.z) * CFrame.Angles(0, lm.yaw, 0)
	local stone = Color3.fromRGB(170, 162, 148)
	local dark = Color3.fromRGB(138, 130, 116)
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
	block("Block", Vector3.new(1.8, 1.2, 1.8), CFrame.new(9.6, 0.6, 2.2) * CFrame.Angles(0.2, 0.9, 0), stone)
	block("Block", Vector3.new(2.6, 1.3, 1.6), CFrame.new(-4, 0.65, 8.2) * CFrame.Angles(0, -0.5, 0.15), dark)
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
	seenBuildings = {}
	local layout = WorldGen.layout(world.seed)

	local shape = layout.shape -- the isthmus
	local bridges = Instance.new("Folder")
	bridges.Name = "Bridges"
	bridges.Parent = parent
	local crossings = WorldGen.crossings(layout)
	for _, b in crossings do
		if shape then
			CoastDecor.stoneBridge(bridges, b)
		else
			bridge(bridges, b)
		end
	end
	local landmarks = Instance.new("Folder")
	landmarks.Name = "Landmarks"
	landmarks.Parent = parent
	for _, lm in layout.landmarks do
		ruin(landmarks, lm)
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
		return false
	end

	local made = 0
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
				item = nil -- the ford: CoastDecor dressed it
			elseif not nearHome(x, z) and not nearLandmark(x, z) and WorldGen.pathDistance(layout.paths, x, z) > 1 then
				if shore < 12 then
					-- the beach: driftwood and pebbles, now and then
					if r < 0.03 then
						item = CoastDecor.driftwood
					elseif r < 0.07 then
						item = CoastDecor.pebbles
					end
				elseif around(world, cx, cz, 3) then
					if r < 0.4 then
						item = reeds
					end
				elseif around(world, cx, cz, 2) then
					if r < 0.35 then
						item = stone
					end
				elseif around(world, cx, cz, 1) then
					if r < 0.2 then
						item = bush
					end
				elseif noise(cx, cz, 6, 31) > 0.74 then
					if r < (if shape then 0.12 else 0.3) then -- late autumn: few flowers
						item = flowers
						arg = FLOWERS[1 + math.floor(noise(cx, cz, 14, 32) * #FLOWERS) % #FLOWERS]
					end
				end
			end
			if item then
				local holder = Instance.new("Model")
				holder.Name = "D"
				holder.Parent = decor
				item(holder, x, z, i, arg)
				byCell[i] = holder
				made += 1
				if made % 150 == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end
	end
end

-- Removes the decoration under buildings that appeared since the last call.
function DecorView.update()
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
						local holder = byCell[i]
						if holder then
							byCell[i] = nil
							holder:Destroy()
						end
					end
				end
			end
		end
	end
end

return DecorView
