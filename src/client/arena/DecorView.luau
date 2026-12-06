--!nonstrict
-- Pure decoration of the generated map, built on the client from the match seed:
--   * dirt roads along the generator's paths, with wooden bridges where they cross creeks;
--   * patches of darker and drier grass;
--   * bushes, flowers, tall grass, small stones, reeds by the water and old ruins.
-- Nothing here collides or blocks orders: the simulation only knows the cell terrain.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local MatchStore = require(script.Parent.MatchStore)

local DecorView = {}

local CELL = MapConfig.cellSize
local byCell: { [number]: Instance } = {} -- decoration standing on a cell
local seenBuildings: { [number]: boolean } = {}

local ROAD = Color3.fromRGB(184, 156, 110)
local ROAD_EDGE = Color3.fromRGB(160, 136, 96)
local PLANK = Color3.fromRGB(128, 92, 58)
local PATCHES = {
	Color3.fromRGB(104, 152, 80),
	Color3.fromRGB(134, 176, 96),
	Color3.fromRGB(150, 168, 92),
	Color3.fromRGB(96, 140, 74),
}
local FLOWERS = {
	Color3.fromRGB(240, 120, 160),
	Color3.fromRGB(250, 220, 90),
	Color3.fromRGB(245, 245, 240),
	Color3.fromRGB(170, 120, 230),
	Color3.fromRGB(240, 110, 80),
}

local function rand(i: number, salt: number): number
	local x = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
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

-- A flat strip from (ax, az) to (bx, bz).
local function strip(parent, ax, az, bx, bz, width, y, thick, color, material)
	local len = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
	if len < 0.1 then
		return
	end
	local mid = Vector3.new((ax + bx) / 2, y, (az + bz) / 2)
	newPart({
		Name = "Road",
		Size = Vector3.new(width, thick, len),
		CFrame = CFrame.lookAt(mid, mid + Vector3.new(bx - ax, 0, bz - az)),
		Color = color,
		Material = material,
		Parent = parent,
	})
end

local function disc(parent, x, z, r, y, thick, color, material)
	newPart({
		Name = "RoadJoint",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(thick, r * 2, r * 2),
		CFrame = CFrame.new(x, y, z) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color,
		Material = material,
		Parent = parent,
	})
end

-- Where segment p1-p2 crosses segment p3-p4 (or nil).
local function intersect(p1, p2, p3, p4): (number?, number?)
	local d = (p2.x - p1.x) * (p4.z - p3.z) - (p2.z - p1.z) * (p4.x - p3.x)
	if math.abs(d) < 1e-6 then
		return nil, nil
	end
	local t = ((p3.x - p1.x) * (p4.z - p3.z) - (p3.z - p1.z) * (p4.x - p3.x)) / d
	local u = ((p3.x - p1.x) * (p2.z - p1.z) - (p3.z - p1.z) * (p2.x - p1.x)) / d
	if t < 0 or t > 1 or u < 0 or u > 1 then
		return nil, nil
	end
	return p1.x + (p2.x - p1.x) * t, p1.z + (p2.z - p1.z) * t
end

local function bridge(parent, x, z, dirX, dirZ, length, width)
	local model = Instance.new("Model")
	model.Name = "Bridge"
	model.Parent = parent
	local look = CFrame.lookAt(Vector3.new(x, 0.45, z), Vector3.new(x + dirX, 0.45, z + dirZ))
	newPart({
		Name = "Deck",
		Size = Vector3.new(width, 0.5, length),
		CFrame = look,
		Color = PLANK,
		Material = Enum.Material.WoodPlanks,
		Parent = model,
	})
	for _, side in { -1, 1 } do
		newPart({
			Name = "Rail",
			Size = Vector3.new(0.35, 0.35, length),
			CFrame = look * CFrame.new(side * (width / 2 - 0.2), 1.6, 0),
			Color = PLANK,
			Material = Enum.Material.Wood,
			Parent = model,
		})
		for _, along in { -1, 0, 1 } do
			newPart({
				Name = "Post",
				Size = Vector3.new(0.4, 1.5, 0.4),
				CFrame = look * CFrame.new(side * (width / 2 - 0.2), 0.95, along * (length / 2 - 0.3)),
				Color = PLANK,
				Material = Enum.Material.Wood,
				Parent = model,
			})
		end
	end
end

local function buildRoads(parent, layout)
	for _, p in layout.paths do
		local pts = p.pts
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			strip(parent, a.x, a.z, b.x, b.z, p.width * 2 + 1.2, 0.05, 0.1, ROAD_EDGE, Enum.Material.Ground)
			strip(parent, a.x, a.z, b.x, b.z, p.width * 2 - 1.5, 0.07, 0.12, ROAD, Enum.Material.Ground)
		end
		for i = 2, #pts - 1 do
			disc(parent, pts[i].x, pts[i].z, p.width + 0.6, 0.05, 0.1, ROAD_EDGE, Enum.Material.Ground)
			disc(parent, pts[i].x, pts[i].z, p.width - 0.75, 0.07, 0.12, ROAD, Enum.Material.Ground)
		end
	end
	-- Bridges where a road crosses a creek.
	for _, s in layout.streams do
		for i = 1, #s.pts - 1 do
			local s1, s2 = s.pts[i], s.pts[i + 1]
			for _, p in layout.paths do
				for j = 1, #p.pts - 1 do
					local p1, p2 = p.pts[j], p.pts[j + 1]
					local x, z = intersect(p1, p2, s1, s2)
					if x and z then
						local dx, dz = p2.x - p1.x, p2.z - p1.z
						local len = math.sqrt(dx * dx + dz * dz)
						bridge(parent, x, z, dx / len, dz / len, s.width * 2 + 7, math.min(p.width * 1.4, 9))
					end
				end
			end
		end
	end
end

local function patch(parent, x, z, i)
	local size = 12 + rand(i, 31) * 12
	newPart({
		Name = "Patch",
		Size = Vector3.new(size, 0.06, size * (0.6 + rand(i, 32) * 0.6)),
		CFrame = CFrame.new(x, 0.03, z) * CFrame.Angles(0, rand(i, 33) * math.pi, 0),
		Color = PATCHES[1 + math.floor(rand(i, 34) * #PATCHES) % #PATCHES],
		Material = Enum.Material.Grass,
		Parent = parent,
	})
end

local function bush(parent, x, z, i)
	local s = 1.8 + rand(i, 41) * 1.6
	for k = 0, 1 do
		local ox, oz = (rand(i, 42 + k) - 0.5) * 1.6, (rand(i, 44 + k) - 0.5) * 1.6
		newPart({
			Name = "Bush",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(s, s * 0.8, s) * (1 - k * 0.3),
			CFrame = CFrame.new(x + ox, s * 0.3, z + oz),
			Color = Color3.fromRGB(58 + rand(i, 46) * 30, 112 + rand(i, 47) * 30, 56),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
	if rand(i, 48) < 0.35 then
		-- berries
		newPart({
			Name = "Berries",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(0.5, 0.5, 0.5),
			CFrame = CFrame.new(x + 0.4, s * 0.55, z - 0.3),
			Color = Color3.fromRGB(200, 40, 60),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

local function flowers(parent, x, z, i)
	local color = FLOWERS[1 + math.floor(rand(i, 51) * #FLOWERS) % #FLOWERS]
	for k = 1, 4 do
		local ox, oz = (rand(i, 52 + k) - 0.5) * 3, (rand(i, 57 + k) - 0.5) * 3
		newPart({
			Name = "Stem",
			Size = Vector3.new(0.12, 0.6, 0.12),
			CFrame = CFrame.new(x + ox, 0.3, z + oz),
			Color = Color3.fromRGB(70, 130, 60),
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
		newPart({
			Name = "Flower",
			Size = Vector3.new(0.45, 0.2, 0.45),
			CFrame = CFrame.new(x + ox, 0.65, z + oz) * CFrame.Angles(0, k, 0),
			Color = color,
			Material = Enum.Material.SmoothPlastic,
			Parent = parent,
		})
	end
end

local function tuft(parent, x, z, i)
	for k = 1, 3 do
		local h = 0.8 + rand(i, 61 + k) * 0.9
		newPart({
			Name = "Grass",
			Size = Vector3.new(0.2, h, 0.5),
			CFrame = CFrame.new(x + (k - 2) * 0.35, h / 2, z) * CFrame.Angles(0, rand(i, 64 + k) * 3, (k - 2) * 0.3),
			Color = Color3.fromRGB(96, 150, 70),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
	end
end

local function stone(parent, x, z, i)
	local s = 0.8 + rand(i, 71) * 1.4
	newPart({
		Name = "Stone",
		Size = Vector3.new(s * 1.3, s * 0.7, s),
		CFrame = CFrame.new(x, s * 0.25, z) * CFrame.Angles(rand(i, 72) * 0.4, rand(i, 73) * 3, 0),
		Color = Color3.fromRGB(140, 136, 128),
		Material = Enum.Material.Slate,
		Parent = parent,
	})
end

local function reeds(parent, x, z, i)
	for k = 1, 4 do
		local h = 1.6 + rand(i, 81 + k) * 1.4
		local ox, oz = (rand(i, 85 + k) - 0.5) * 2.4, (rand(i, 89 + k) - 0.5) * 2.4
		newPart({
			Name = "Reed",
			Size = Vector3.new(0.15, h, 0.15),
			CFrame = CFrame.new(x + ox, h / 2, z + oz) * CFrame.Angles(ox * 0.08, 0, oz * 0.08),
			Color = Color3.fromRGB(110, 140, 70),
			Material = Enum.Material.Grass,
			Parent = parent,
		})
		if k == 1 then
			newPart({
				Name = "Cattail",
				Size = Vector3.new(0.3, 0.6, 0.3),
				CFrame = CFrame.new(x + ox, h, z + oz),
				Color = Color3.fromRGB(110, 70, 40),
				Material = Enum.Material.SmoothPlastic,
				Parent = parent,
			})
		end
	end
end

local function ruin(parent, x, z, i)
	local model = Instance.new("Model")
	model.Name = "Ruin"
	model.Parent = parent
	local yaw = rand(i, 91) * math.pi
	local base = CFrame.new(x, 0, z) * CFrame.Angles(0, yaw, 0)
	newPart({
		Name = "Floor",
		Size = Vector3.new(9, 0.3, 7),
		CFrame = base * CFrame.new(0, 0.15, 0),
		Color = Color3.fromRGB(168, 160, 146),
		Material = Enum.Material.Cobblestone,
		Parent = model,
	})
	for k = 0, 2 do
		local h = 2 + rand(i, 92 + k) * 4
		newPart({
			Name = "Column",
			Size = Vector3.new(1.2, h, 1.2),
			CFrame = base * CFrame.new(-3.5 + k * 3.5, h / 2, -2.6),
			Color = Color3.fromRGB(190, 184, 170),
			Material = Enum.Material.Marble,
			Parent = model,
		})
	end
	-- a fallen column and a broken wall
	newPart({
		Name = "Fallen",
		Size = Vector3.new(1.1, 1.1, 4.5),
		CFrame = base * CFrame.new(1.5, 0.55, 1.8) * CFrame.Angles(0, 1.1, 0),
		Color = Color3.fromRGB(184, 178, 164),
		Material = Enum.Material.Marble,
		Parent = model,
	})
	newPart({
		Name = "Wall",
		Size = Vector3.new(0.9, 1.6 + rand(i, 96) * 1.2, 5),
		CFrame = base * CFrame.new(4.2, 1, 0.5),
		Color = Color3.fromRGB(150, 144, 132),
		Material = Enum.Material.Brick,
		Parent = model,
	})
end

local function nearWater(world, cx: number, cz: number): boolean
	local w = world.w
	for dz = -1, 1 do
		for dx = -1, 1 do
			local x, z = cx + dx, cz + dz
			if x >= 0 and z >= 0 and x < w and z < w and world.terrain[MapConfig.index(x, z)] == 3 then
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
	local roads = Instance.new("Folder")
	roads.Name = "Roads"
	roads.Parent = parent
	buildRoads(roads, layout)

	local decor = Instance.new("Folder")
	decor.Name = "Decor"
	decor.Parent = parent
	local halls = {}
	for _, th in MapConfig.townHalls do
		local x, z = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
		table.insert(halls, { x = x, z = z })
	end
	local function hallDistance(x: number, z: number): number
		local best = math.huge
		for _, h in halls do
			best = math.min(best, math.sqrt((x - h.x) ^ 2 + (z - h.z) ^ 2))
		end
		return best
	end
	local function free(i: number): boolean
		return world.terrain[i] == 0 and (world.occ[i] or 0) == 0
	end

	-- Grass patches on a coarse grid (4 x 4 cells).
	local made = 0
	for bz = 0, world.w - 1, 4 do
		for bx = 0, world.w - 1, 4 do
			local i = MapConfig.index(bx + 2, bz + 2)
			if free(i) and rand(i, 30) < 0.5 then
				local x, z = MapConfig.cellCenter(bx + 2, bz + 2)
				patch(decor, x, z, i)
				made += 1
			end
		end
	end
	RunService.Heartbeat:Wait()

	for i = 1, world.w * world.w do
		if not alive() then
			return
		end
		if free(i) then
			local cx, cz = MapConfig.cellOfIndex(i)
			local x, z = MapConfig.cellCenter(cx, cz)
			x += (rand(i, 20) - 0.5) * CELL * 0.6
			z += (rand(i, 21) - 0.5) * CELL * 0.6
			local r = rand(i, 22)
			local item = nil
			if nearWater(world, cx, cz) then
				if r < 0.35 then
					item = reeds
				end
			elseif r < 0.09 and WorldGen.pathDistance(layout.paths, x, z) > 1.5 then
				local home = hallDistance(x, z)
				if r < 0.03 then
					item = if home > 40 then bush else flowers
				elseif r < 0.055 then
					item = flowers
				elseif r < 0.07 then
					item = if home > 40 then tuft else nil
				elseif r < 0.085 then
					item = stone
				elseif r >= 0.0875 and home > 80 then
					item = ruin
				end
			end
			if item then
				local holder = Instance.new("Model")
				holder.Name = "D"
				holder.Parent = decor
				item(holder, x, z, i)
				byCell[i] = holder
				made += 1
				if made % 120 == 0 then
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
			for cz = b.cz - 1, b.cz + size do
				for cx = b.cx - 1, b.cx + size do
					if cx >= 0 and cz >= 0 and cx < MapConfig.gridSize and cz < MapConfig.gridSize then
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
