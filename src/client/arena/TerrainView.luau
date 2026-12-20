--!nonstrict
-- Paints the generated map into Roblox Terrain on this client: smooth grass with darker
-- forest floor, dirt roads and lighter trails, water with muddy banks (and under bridges),
-- rock outcrops as smooth mounds, a cliff along the arena wall and mountains beyond it.
-- Flat objects stand on paving or packed earth, never on grass, so the terrain's grass
-- blades do not poke through them: cobblestone under the beacon plazas and the ruins,
-- a trodden yard around each Town Hall and bare earth under every new building.
-- The terrain is only a picture: the simulation still works on the 4-stud cell grid, and
-- WorldView adds invisible walls where water and rock block the commander.
--
-- The isthmus (duel map) adds: the sea on both sides with a sandy floor near the shore and a
-- dark one further out, sandy beaches, sea cliffs on the rocky headlands, the shallow ford
-- (a sandy bed; DecorView lays the shallow water over it, so avatars wade, not swim), and its
-- own late-autumn palette. Outside the arena: the sea on the west and east, hills, rocky
-- islets and mountains to the north and south.
--
-- Sunscar Canyon (stage 9m) is a desert: pale sand with patches of dry grass and red earth,
-- green grass round the oasis lake (a turquoise lake over a sandy bed), dry riverbeds of
-- cracked salt and sand, and tall rock: flat-topped mesas and the canyon wall in layers of
-- terracotta sandstone with pale and dark bands. Outside: a rim of sandstone round the arena,
-- the desert beyond it with dunes and tall buttes.
--
-- One voxel is one cell (4 studs), so the arena is a 128 x 4 x 128 voxel block (the canyon's
-- is 12 voxels tall: its mesas and walls rise up to 40 studs).
--   layer 1 (y -8..-4): bed      layer 2 (y -4..0): surface
--   layer 3 (y 0..4):   mounds   layer 4 (y 4..8):  cliffs

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local GroundHeight = require(script.Parent.GroundHeight)

local TerrainView = {}

local W = MapConfig.gridSize
local HALF = MapConfig.halfSize
local LAYERS = 4
local M = Enum.Material

local outskirtsKey: string? = nil -- the map the ground outside the arena was built for
local tallArena = false -- the last arena rose above the usual 4 layers (the canyon's mesas)

-- Smooth value noise in [0, 1) on a coarse lattice (`scale` cells), for organic patches.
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

-- Palettes: the valley in summer, the isthmus in late autumn by the sea.
local LOOKS = {
	valley = {
		grass = Color3.fromRGB(110, 150, 76),
		leafy = Color3.fromRGB(84, 122, 60),
		ground = Color3.fromRGB(150, 122, 86),
		sand = Color3.fromRGB(178, 158, 118),
		mud = Color3.fromRGB(104, 88, 66),
		rock = Color3.fromRGB(132, 128, 122),
		water = Color3.fromRGB(46, 112, 140),
		waves = 0.06,
	},
	isthmus = {
		grass = Color3.fromRGB(134, 146, 74),
		leafy = Color3.fromRGB(104, 112, 60),
		ground = Color3.fromRGB(140, 110, 78),
		sand = Color3.fromRGB(214, 198, 152),
		mud = Color3.fromRGB(96, 84, 66),
		rock = Color3.fromRGB(124, 122, 120),
		water = Color3.fromRGB(36, 108, 126),
		waves = 0.12,
	},
	-- Sunscar Canyon (stage 9m): green oasis grass, dry golden grass, red earth roads, pale sand,
	-- terracotta rock, turquoise water
	canyon = {
		grass = Color3.fromRGB(118, 150, 64),
		leafy = Color3.fromRGB(184, 164, 92),
		ground = Color3.fromRGB(170, 104, 66),
		sand = Color3.fromRGB(228, 196, 140),
		mud = Color3.fromRGB(128, 96, 66),
		rock = Color3.fromRGB(132, 70, 50),
		water = Color3.fromRGB(32, 150, 160),
		waves = 0.05,
	},
	-- the Frost Vale (stage 7u): white meadows, a frosted forest floor, trodden brown roads
	-- (they stay readable), dark cold water
	frost = {
		grass = Color3.fromRGB(226, 233, 240),
		leafy = Color3.fromRGB(196, 210, 214),
		ground = Color3.fromRGB(138, 118, 98),
		sand = Color3.fromRGB(206, 204, 196),
		mud = Color3.fromRGB(112, 104, 96),
		rock = Color3.fromRGB(146, 148, 154),
		water = Color3.fromRGB(34, 78, 104),
		waves = 0.04,
	},
}

local function setLook(terrain: Terrain)
	local look = LOOKS[MapConfig.key] or LOOKS.valley
	local winter = MapConfig.current.winter == true
	pcall(function()
		terrain:SetMaterialColor(M.Grass, look.grass)
		terrain:SetMaterialColor(M.LeafyGrass, look.leafy)
		terrain:SetMaterialColor(M.Ground, look.ground)
		terrain:SetMaterialColor(M.Sand, look.sand)
		local desert = MapConfig.current.desert == true
		terrain:SetMaterialColor(
			M.Cobblestone,
			if desert then Color3.fromRGB(204, 170, 124) else Color3.fromRGB(150, 144, 132)
		)
		-- the canyon's rock: terracotta sandstone with pale and dark bands, salt in dry beds
		terrain:SetMaterialColor(M.Sandstone, Color3.fromRGB(196, 112, 72))
		terrain:SetMaterialColor(M.Limestone, Color3.fromRGB(230, 200, 156))
		terrain:SetMaterialColor(M.Salt, Color3.fromRGB(238, 228, 206))
		terrain:SetMaterialColor(M.Mud, look.mud)
		terrain:SetMaterialColor(M.Rock, look.rock)
		terrain:SetMaterialColor(M.Slate, Color3.fromRGB(110, 108, 104))
		terrain:SetMaterialColor(M.Glacier, Color3.fromRGB(170, 212, 232)) -- ice (stage 7u)
		terrain:SetMaterialColor(M.Snow, Color3.fromRGB(236, 242, 248))
		terrain.WaterColor = look.water
		terrain.WaterTransparency = 0.55
		terrain.WaterReflectance = 0.35
		terrain.WaterWaveSize = look.waves
		terrain.WaterWaveSpeed = 6
		-- short blades: tall decoration grass hid the figures' legs
		terrain.GrassLength = if winter then 0.1 else 0.35
	end)
end

-- Cells in the footprint of a bridge (water stays visible under the deck).
local function bridgeCells(layout): { [number]: boolean }
	local cells = {}
	for _, b in WorldGen.crossings(layout) do
		local reach = math.ceil(math.max(b.length, b.width) / MapConfig.cellSize) + 1
		local ccx, ccz = MapConfig.cellOf(b.x, b.z)
		for dz = -reach, reach do
			for dx = -reach, reach do
				local cx, cz = ccx + dx, ccz + dz
				if MapConfig.inGrid(cx, cz) then
					local x, z = MapConfig.cellCenter(cx, cz)
					local along = (x - b.x) * b.dirX + (z - b.z) * b.dirZ
					local across = -(x - b.x) * b.dirZ + (z - b.z) * b.dirX
					if math.abs(along) <= b.length / 2 - 2 and math.abs(across) <= b.width / 2 then
						cells[MapConfig.index(cx, cz)] = true
					end
				end
			end
		end
	end
	return cells
end

-- Road kind ("main" or "trail") of every cell inside a road's visible width.
local function roadKinds(layout): { [number]: string }
	local kinds = {}
	for _, p in layout.paths do
		-- trails get a little extra so they read as a continuous track, not a dotted line
		local inner = if p.kind == "trail" then p.width + 0.2 else p.width - 0.2
		local pts = p.pts
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			local minX, maxX = math.min(a.x, b.x) - inner - 4, math.max(a.x, b.x) + inner + 4
			local minZ, maxZ = math.min(a.z, b.z) - inner - 4, math.max(a.z, b.z) + inner + 4
			local c0x, c0z = MapConfig.cellOf(minX, minZ)
			local c1x, c1z = MapConfig.cellOf(maxX, maxZ)
			local abx, abz = b.x - a.x, b.z - a.z
			local len2 = math.max(1e-6, abx * abx + abz * abz)
			for cz = c0z, c1z do
				for cx = c0x, c1x do
					local x, z = MapConfig.cellCenter(cx, cz)
					local t = math.clamp(((x - a.x) * abx + (z - a.z) * abz) / len2, 0, 1)
					local d = math.sqrt((x - a.x - abx * t) ^ 2 + (z - a.z - abz * t) ^ 2)
					if d <= inner then
						local idx = MapConfig.index(cx, cz)
						if kinds[idx] ~= "main" then
							kinds[idx] = p.kind or "main"
						end
					end
				end
			end
		end
	end
	return kinds
end

local function countAround(world, cx: number, cz: number, value: number, r: number): (number, number)
	local hit, total = 0, 0
	for dz = -r, r do
		for dx = -r, r do
			local x, z = cx + dx, cz + dz
			total += 1
			if x < 0 or z < 0 or x >= W or z >= W then
				if value == 2 then
					hit += 1 -- beyond the wall counts as rock
				end
			elseif world.terrain[MapConfig.index(x, z)] == value then
				hit += 1
			end
		end
	end
	return hit, total
end

-- Hard ground under flat objects: "paved" (cobblestone) or "yard" (packed earth).
local function groundCells(layout): { [number]: string }
	local cells = {}
	local function disc(x: number, z: number, r: number, kind: string, ragged: number)
		local c0x, c0z = MapConfig.cellOf(x - r - 4, z - r - 4)
		local c1x, c1z = MapConfig.cellOf(x + r + 4, z + r + 4)
		for cz = c0z, c1z do
			for cx = c0x, c1x do
				if MapConfig.inGrid(cx, cz) then
					local px, pz = MapConfig.cellCenter(cx, cz)
					local d = math.sqrt((px - x) ^ 2 + (pz - z) ^ 2)
					if d <= r + (noise(cx, cz, 2, 13) - 0.5) * ragged then
						local i = MapConfig.index(cx, cz)
						if cells[i] ~= "paved" then
							cells[i] = kind
						end
					end
				end
			end
		end
	end
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		disc(node.x, node.z, node.radius + (if id == "C" then 3 else 2), "paved", 0)
	end
	for _, lm in layout.landmarks do
		disc(lm.x, lm.z, 9, "paved", 4)
	end
	for _, th in MapConfig.townHalls do
		local x, z = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
		disc(x, z, 15, "yard", 8)
	end
	return cells
end

-- Sunscar Canyon --------------------------------------------------------------------------------

local CANYON_LAYERS = 12 -- y -8..40

-- Distance (in cells, 8 neighbours) from every rock cell to the nearest cell that is not rock.
local function rockDepth(world): { [number]: number }
	local depth: { [number]: number } = {}
	local queue = {}
	for i = 1, W * W do
		if world.terrain[i] ~= 2 then
			depth[i] = 0
			table.insert(queue, i)
		end
	end
	local head = 1
	while head <= #queue do
		local i = queue[head]
		head += 1
		local d = depth[i]
		if d < 8 then
			local cx, cz = MapConfig.cellOfIndex(i)
			for dz = -1, 1 do
				for dx = -1, 1 do
					local nx, nz = cx + dx, cz + dz
					if MapConfig.inGrid(nx, nz) then
						local j = MapConfig.index(nx, nz)
						if depth[j] == nil then
							depth[j] = d + 1
							table.insert(queue, j)
						end
					end
				end
			end
		end
	end
	return depth
end

-- Material of the rock at height y: terracotta sandstone with a pale band and a dark one.
local function stratum(y: number): Enum.Material
	if y >= 8 and y < 12 then
		return M.Limestone
	elseif y >= 20 and y < 24 then
		return M.Rock
	elseif y >= 32 and y < 36 then
		return M.Limestone
	end
	return M.Sandstone
end

local function buildCanyonArena(terrain: Terrain, world, layout, roads, bridges, hard, mineCell)
	local canyon = layout.canyon
	local lake = canyon.lake
	local depth = rockDepth(world)
	local materials, occupancy = {}, {}
	for x = 1, W do
		local mx, ox = {}, {}
		materials[x], occupancy[x] = mx, ox
		for y = 1, CANYON_LAYERS do
			mx[y], ox[y] = table.create(W, M.Air), table.create(W, 0)
		end
	end
	-- the mesa a rock cell belongs to (its top height), if any
	local function mesaTop(x: number, z: number, cx: number, cz: number): number?
		for k, m in canyon.mesas do
			local r = m.r * 1.2
			if (x - m.x) ^ 2 + (z - m.z) ^ 2 <= r * r then
				local base = if m.r >= 20 then 30 elseif m.r >= 12 then 23 else 17
				return base + (rand(k, 91) - 0.5) * 4 + noise(cx, cz, 2, 93) * 1.2
			end
		end
		return nil
	end

	for cz = 0, W - 1 do
		for cx = 0, W - 1 do
			local i = MapConfig.index(cx, cz)
			local t = world.terrain[i]
			local vx, vz = cx + 1, cz + 1
			local x, z = MapConfig.cellCenter(cx, cz)
			local bed, top, topOcc = M.Sandstone, M.Sand, 1
			local height = 0 -- rock rises to this height above the ground
			local border = cx == 0 or cz == 0 or cx == W - 1 or cz == W - 1
			local lakeDepth = WorldGen.lakeDepth(lake, x, z)
			if t == 3 or bridges[i] then
				-- the oasis: turquoise water over a sandy bed, darker where it is deep
				top = M.Water
				bed = if lakeDepth < 6 + noise(cx, cz, 3, 17) * 6 then M.Sand else M.Mud
			elseif world.slow[i] then
				-- a dry riverbed: cracked salt down the middle, sand at its sides, a little sunk
				local d = WorldGen.pathDistance(canyon.wadis, x, z)
				if d < -2 - noise(cx, cz, 2, 43) * 2 then
					top, topOcc = M.Salt, 0.7
				else
					top, topOcc = M.Sand, 0.8
				end
			elseif t == 2 then
				top = M.Sandstone
				local d = depth[i] or 8
				local mesa = mesaTop(x, z, cx, cz)
				local edge = HALF - math.max(math.abs(x), math.abs(z))
				if border then
					height = 19 + noise(cx, cz, 3, 7) * 5 -- the canyon wall meets the rim
				elseif mesa then
					-- steep walls, a flat top: a talus at the foot, the cliff, the table
					height = if d <= 1 then mesa * 0.42 elseif d == 2 then mesa * 0.86 else mesa
				elseif edge < layout.edgeBand + 14 then
					-- the canyon wall climbs towards the rim in ledges
					height = math.min(19, 4 + (d - 1) * 6) + noise(cx, cz, 2, 9) * 3
				else
					-- a boulder field: low rounded rock
					height = math.min(9, 2.5 + d * 2.5) + noise(cx, cz, 2, 11) * 1.5
				end
			elseif mineCell[i] then
				top = M.Sandstone
				height = 2.2
			elseif hard[i] == "paved" then
				top = M.Cobblestone
			elseif roads[i] or hard[i] then
				top = M.Ground
			elseif countAround(world, cx, cz, 3, 1) > 0 then
				top, topOcc = M.Sand, 0.75 -- the beach sinks towards the water
			elseif lakeDepth > -14 - noise(cx, cz, 4, 23) * 8 then
				top = if t == 1 or noise(cx, cz, 3, 25) > 0.25 then M.Grass else M.Sand -- the oasis
			elseif WorldGen.pathDistance(canyon.wadis, x, z) < 5 and noise(cx, cz, 3, 27) > 0.45 then
				top = M.Grass -- green along the dry riverbed
			elseif t == 1 then
				top = if noise(cx, cz, 5, 29) > 0.3 then M.LeafyGrass else M.Ground
			else
				-- the canyon floor: sand with patches of dry grass, red earth and bare slabs
				local n = noise(cx, cz, 9, 3)
				if n > 0.64 then
					top = M.LeafyGrass
				elseif noise(cx, cz, 6, 31) > 0.72 then
					top = M.Ground
				elseif noise(cx, cz, 3, 37) > 0.84 then
					top = M.Sandstone
				else
					top, topOcc = M.Sand, 0.86 + 0.14 * noise(cx, cz, 4, 39) -- ripples
				end
			end
			materials[vx][1][vz], occupancy[vx][1][vz] = bed, 1
			materials[vx][2][vz], occupancy[vx][2][vz] = top, topOcc
			if height > 0 then
				for layer = 3, CANYON_LAYERS do
					local y0 = (layer - 3) * 4
					local fill = math.clamp((height - y0) / 4, 0, 1)
					if fill > 0.02 then
						-- the top of a mesa: bare rock with a few patches of windblown sand
						local material = stratum(y0)
						if height - y0 <= 4 and height > 12 and noise(cx, cz, 2, 95) > 0.7 then
							material = M.Sand
						end
						if mineCell[i] then
							material = M.Sandstone
						end
						materials[vx][layer][vz], occupancy[vx][layer][vz] = material, math.max(fill, 0.08)
					end
				end
			end
		end
	end
	local region = Region3.new(Vector3.new(-HALF, -8, -HALF), Vector3.new(HALF, -8 + CANYON_LAYERS * 4, HALF))
	terrain:WriteVoxels(region:ExpandToGrid(4), 4, materials, occupancy)
end

local function buildArena(terrain: Terrain, world)
	local layout = WorldGen.layout(world.seed)
	local shape = layout.shape -- the isthmus: coasts and the sea
	local roads = roadKinds(layout)
	local bridges = bridgeCells(layout)
	local hard = groundCells(layout)
	local mineCell: { [number]: boolean } = {}
	for _, mine in world.mines do
		for dz = 0, mine.size - 1 do
			for dx = 0, mine.size - 1 do
				mineCell[MapConfig.index(mine.cx + dx, mine.cz + dz)] = true
			end
		end
	end

	if layout.canyon then
		buildCanyonArena(terrain, world, layout, roads, bridges, hard, mineCell)
		tallArena = true
		return
	end
	if tallArena then
		-- the canyon's mesas stood higher than this map's voxel block reaches
		tallArena = false
		terrain:FillBlock(CFrame.new(0, 26, 0), Vector3.new(HALF * 2, 36, HALF * 2), M.Air)
	end

	local ice = world.ice or {}
	local frozen = next(ice) ~= nil -- frozen water (stage 7u): bridges stand over ice too

	local materials, occupancy = {}, {}
	for x = 1, W do
		local mx, ox = {}, {}
		materials[x], occupancy[x] = mx, ox
		for y = 1, LAYERS do
			mx[y], ox[y] = table.create(W, M.Air), table.create(W, 0)
		end
	end

	for cz = 0, W - 1 do
		for cx = 0, W - 1 do
			local i = MapConfig.index(cx, cz)
			local t = world.terrain[i]
			local vx, vz = cx + 1, cz + 1
			local bed, top, topOcc = M.Ground, M.Grass, 1
			local mound, moundOcc, cliff, cliffOcc = M.Air, 0, M.Air, 0
			local border = cx == 0 or cz == 0 or cx == W - 1 or cz == W - 1
			local shore = math.huge
			if shape then
				local px, pz = MapConfig.cellCenter(cx, cz)
				shore = WorldGen.shore(shape, px, pz)
			end
			if ice[i] or (frozen and bridges[i] and t ~= 3) then
				-- frozen water: clear blue ice with drifts of snow, level with the banks
				bed = M.Mud
				top = if noise(cx, cz, 3, 53) > 0.62 then M.Snow else M.Glacier
			elseif t == 3 or bridges[i] then
				bed, top = M.Mud, M.Water
				if shore < 0 then
					-- the sea: a sandy floor by the shore, dark deep water further out
					bed = if shore > -14 - noise(cx, cz, 3, 17) * 8 then M.Sand else M.Mud
				end
			elseif world.slow[i] then
				-- the ford: clear shallow water over sand along the river's line, a ragged strip
				-- of wet sand beside it, then trodden meadow
				bed = M.Sand
				local edge = if shape then WorldGen.riverEdge(shape, MapConfig.cellCenter(cx, cz)) else 0
				local wobble = noise(cx, cz, 3, 41)
				if edge < 1 + wobble * 3 then
					top = M.Water
				elseif edge < 5 + wobble * 5 then
					top, topOcc = M.Sand, 0.8
				elseif wobble > 0.55 then
					top, topOcc = M.Mud, 0.85
				else
					top, topOcc = M.LeafyGrass, 0.9
				end
			elseif t == 2 and shore < 14 then
				-- sea cliffs on the headlands, stacks of rock out at sea
				top = M.Rock
				mound, moundOcc = M.Rock, 1
				cliff, cliffOcc = M.Rock, 0.35 + 0.6 * noise(cx, cz, 2, 19)
				if shore < 0 then
					bed = M.Sand
				end
			elseif t == 2 then
				top = M.Rock
				local rocks, total = countAround(world, cx, cz, 2, 1)
				mound, moundOcc = M.Rock, 0.25 + 0.75 * rocks / total
				if border then
					cliff, cliffOcc = M.Rock, 0.45 + 0.5 * noise(cx, cz, 3, 7)
					mound, moundOcc = M.Rock, 1
				elseif rocks == total then
					cliff, cliffOcc = M.Rock, 0.2 + 0.4 * noise(cx, cz, 2, 9)
				end
			elseif mineCell[i] then
				top = M.Rock
				mound, moundOcc = M.Rock, 0.55
			elseif hard[i] == "paved" then
				top = M.Cobblestone
			elseif roads[i] or hard[i] then
				top = if roads[i] == "trail" and not hard[i] then M.Sand else M.Ground
			elseif t == 0 and shore < 13 + noise(cx, cz, 4, 23) * 6 then
				top = M.Sand -- the beach
			elseif t == 1 then
				top = M.LeafyGrass
			else
				local wet = countAround(world, cx, cz, 3, 1)
				if wet > 0 then
					top, topOcc = M.Mud, 0.7 -- banks sink a little towards the water
				elseif noise(cx, cz, 9, 3) > 0.68 then
					top = M.LeafyGrass
				end
			end
			materials[vx][1][vz], occupancy[vx][1][vz] = bed, 1
			materials[vx][2][vz], occupancy[vx][2][vz] = top, topOcc
			materials[vx][3][vz], occupancy[vx][3][vz] = mound, moundOcc
			materials[vx][4][vz], occupancy[vx][4][vz] = cliff, cliffOcc
		end
	end
	local region = Region3.new(Vector3.new(-HALF, -8, -HALF), Vector3.new(HALF, 8, HALF)):ExpandToGrid(4)
	terrain:WriteVoxels(region, 4, materials, occupancy)
end

local OUTER = HALF + 220

-- Empties everything outside the arena (before the other map's outskirts are built).
local function clearOutskirts(terrain: Terrain)
	local far = OUTER + 60
	local slabs = {
		{ x = 0, z = -(HALF + far) / 2, sx = far * 2, sz = far - HALF },
		{ x = 0, z = (HALF + far) / 2, sx = far * 2, sz = far - HALF },
		{ x = -(HALF + far) / 2, z = 0, sx = far - HALF, sz = HALF * 2 },
		{ x = (HALF + far) / 2, z = 0, sx = far - HALF, sz = HALF * 2 },
	}
	for _, s in slabs do
		terrain:FillBlock(CFrame.new(s.x, 60, s.z), Vector3.new(s.sx, 160, s.sz), M.Air)
	end
end

-- Isthmus: the sea on the west and east (with rocky islets), land with hills and mountains
-- to the north and south only. The lobby platform keeps a clear spot.
local function buildSeaOutskirts(terrain: Terrain)
	local outer = OUTER
	local land = HALF - 40 -- land beyond the north and south edges reaches this far sideways
	-- sea floor everywhere, water on top of it
	local floors = {
		{ x = 0, z = -(HALF + outer) / 2, sx = outer * 2, sz = outer - HALF },
		{ x = 0, z = (HALF + outer) / 2, sx = outer * 2, sz = outer - HALF },
		{ x = -(HALF + outer) / 2, z = 0, sx = outer - HALF, sz = HALF * 2 },
		{ x = (HALF + outer) / 2, z = 0, sx = outer - HALF, sz = HALF * 2 },
	}
	for _, s in floors do
		terrain:FillBlock(CFrame.new(s.x, -10, s.z), Vector3.new(s.sx, 8, s.sz), M.Mud)
		terrain:FillBlock(CFrame.new(s.x, -3, s.z), Vector3.new(s.sx, 6, s.sz), M.Water)
	end
	-- the land north and south, its coast frayed by grassy and sandy blobs
	for _, sign in { -1, 1 } do
		local z = sign * (HALF + outer) / 2
		terrain:FillBlock(CFrame.new(0, -6, z), Vector3.new(land * 2, 12, outer - HALF), M.Grass)
		for k = 0, 9 do
			local bz = sign * (HALF + 10 + k * (outer - HALF) / 10)
			for _, side in { -1, 1 } do
				local r = 14 + rand(k * 2 + (side + 1) / 2, 61 + sign) * 16
				local bx = side * (land + rand(k, 62 + sign) * 10)
				-- flat discs: balls here rose into sand domes taller than the land behind them
				terrain:FillCylinder(CFrame.new(bx, -3.5, bz), 8, r + 4, M.Sand)
				terrain:FillCylinder(CFrame.new(bx - side * 6, -3, bz), 6, r, M.Grass)
			end
		end
	end
	local lobby = MapConfig.lobby
	local function nearLobby(x: number, z: number, margin: number): boolean
		return math.abs(x - lobby.x) < 50 + margin and math.abs(z - lobby.z) < 40 + margin
	end
	-- hills at the foot of the north and south edges, mountains beyond them
	for k = 0, 23 do
		for _, sign in { -1, 1 } do
			local x = -land + 20 + k * (land * 2 - 40) / 23
			local n1, n2 = rand(k, 41 + sign), rand(k, 42 + sign)
			local hz = sign * (HALF + 24)
			if not nearLobby(x, hz, 30) then
				terrain:FillBall(Vector3.new(x, -4, hz), 14 + n1 * 10, M.Grass)
			end
			local mz = sign * (HALF + 80 + n2 * 50)
			if not nearLobby(x, mz, 60) and math.abs(x) < land - 30 then
				local r = 30 + n1 * 24
				terrain:FillBall(Vector3.new(x, -r * 0.35, mz), r, M.Grass)
				terrain:FillBall(Vector3.new(x, r * 0.25, mz), r * 0.55, if n2 > 0.5 then M.Rock else M.Slate)
			end
		end
	end
	-- rocky islets out at sea
	for k = 0, 13 do
		local side = if k % 2 == 0 then -1 else 1
		local x = side * (HALF + 30 + rand(k, 71) * 150)
		local z = (rand(k, 72) - 0.5) * (HALF * 2 + 200)
		local r = 5 + rand(k, 73) * 12
		terrain:FillBall(Vector3.new(x, -3, z), r, M.Rock)
		if r > 11 then
			terrain:FillBall(Vector3.new(x + r * 0.3, r * 0.2, z), r * 0.55, M.Grass)
		end
	end
	terrain:FillBlock(CFrame.new(lobby.x, 2, lobby.z), Vector3.new(112, 28, 88), M.Air)
	terrain:FillBlock(CFrame.new(lobby.x, -10, lobby.z), Vector3.new(112, 4, 88), M.Ground)
end

-- Ground beyond the arena and a ring of mountains (the valley). The lobby
-- platform keeps a clear spot.
local function buildValleyOutskirts(terrain: Terrain)
	local outer = OUTER
	local slabs = {
		{ x = 0, z = -(HALF + outer) / 2, sx = outer * 2, sz = outer - HALF },
		{ x = 0, z = (HALF + outer) / 2, sx = outer * 2, sz = outer - HALF },
		{ x = -(HALF + outer) / 2, z = 0, sx = outer - HALF, sz = HALF * 2 },
		{ x = (HALF + outer) / 2, z = 0, sx = outer - HALF, sz = HALF * 2 },
	}
	for _, s in slabs do
		terrain:FillBlock(CFrame.new(s.x, -6, s.z), Vector3.new(s.sx, 12, s.sz), M.Grass)
	end
	local lobby = MapConfig.lobby
	local function nearLobby(x: number, z: number, margin: number): boolean
		return math.abs(x - lobby.x) < 50 + margin and math.abs(z - lobby.z) < 40 + margin
	end
	-- Rolling hills at the wall's foot, mountains further out.
	local steps = 72
	for k = 0, steps - 1 do
		local a = k / steps * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local square = 1 / math.max(math.abs(dx), math.abs(dz)) -- distance to the square's edge
		local n1, n2 = rand(k, 41), rand(k, 42)
		local hx, hz = dx * square * (HALF + 26), dz * square * (HALF + 26)
		if not nearLobby(hx, hz, 30) then
			terrain:FillBall(Vector3.new(hx, -4, hz), 16 + n1 * 10, M.Grass)
		end
		local mx, mz = dx * square * (HALF + 70 + n2 * 40), dz * square * (HALF + 70 + n2 * 40)
		if not nearLobby(mx, mz, 60) then
			local r = 34 + n1 * 26
			terrain:FillBall(Vector3.new(mx, -r * 0.35, mz), r, M.Grass)
			terrain:FillBall(Vector3.new(mx, r * 0.25, mz), r * 0.55, if n2 > 0.5 then M.Rock else M.Slate)
		end
	end
	-- Keep the lobby platform free of terrain.
	terrain:FillBlock(CFrame.new(lobby.x, 2, lobby.z), Vector3.new(112, 28, 88), M.Air)
	terrain:FillBlock(CFrame.new(lobby.x, -10, lobby.z), Vector3.new(112, 4, 88), M.Ground)
end

-- Canyon: a rim of layered sandstone round the arena (the canyon's top), the desert beyond it
-- with low dunes and tall buttes, a few flat mesas on the horizon. The lobby keeps a clear spot.
local RIM = 40 -- width of the rim round the arena
local RIM_TOP = 20

local function buildCanyonOutskirts(terrain: Terrain)
	local outer = OUTER
	local function slabs(from: number, to: number): { { x: number, z: number, sx: number, sz: number } }
		return {
			{ x = 0, z = -(from + to) / 2, sx = to * 2, sz = to - from },
			{ x = 0, z = (from + to) / 2, sx = to * 2, sz = to - from },
			{ x = -(from + to) / 2, z = 0, sx = to - from, sz = from * 2 },
			{ x = (from + to) / 2, z = 0, sx = to - from, sz = from * 2 },
		}
	end
	-- the desert floor
	for _, s in slabs(HALF, outer) do
		terrain:FillBlock(CFrame.new(s.x, -6, s.z), Vector3.new(s.sx, 12, s.sz), M.Sand)
	end
	-- the rim: bands of rock, a sandy crust on top
	local bands = {
		{ y0 = -4, y1 = 8, m = M.Sandstone },
		{ y0 = 8, y1 = 12, m = M.Limestone },
		{ y0 = 12, y1 = 16, m = M.Sandstone },
		{ y0 = 16, y1 = RIM_TOP, m = M.Sand },
	}
	for _, b in bands do
		for _, s in slabs(HALF, HALF + RIM) do
			terrain:FillBlock(CFrame.new(s.x, (b.y0 + b.y1) / 2, s.z), Vector3.new(s.sx, b.y1 - b.y0, s.sz), b.m)
		end
	end
	local lobby = MapConfig.lobby
	local function nearLobby(x: number, z: number, margin: number): boolean
		return math.abs(x - lobby.x) < 50 + margin and math.abs(z - lobby.z) < 40 + margin
	end
	-- the rim's outer edge is frayed: rounded spurs of rock step down to the desert
	local steps = 64
	for k = 0, steps - 1 do
		local a = k / steps * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local square = 1 / math.max(math.abs(dx), math.abs(dz))
		local d = HALF + RIM + rand(k, 81) * 6
		local px, pz = dx * square * d, dz * square * d
		if not nearLobby(px, pz, 20) then
			local r = 10 + rand(k, 82) * 10
			terrain:FillCylinder(CFrame.new(px, (RIM_TOP - 8) / 2 - 2, pz), RIM_TOP - 4, r, M.Sandstone)
			terrain:FillCylinder(CFrame.new(px, RIM_TOP - 6, pz), 4, r * 0.9, M.Sand)
		end
	end
	-- low dunes between the rim and the buttes
	for k = 0, 39 do
		local a = rand(k, 83) * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local square = 1 / math.max(math.abs(dx), math.abs(dz))
		local d = HALF + RIM + 30 + rand(k, 84) * 140
		local px, pz = dx * square * d, dz * square * d
		if not nearLobby(px, pz, 30) then
			local r = 22 + rand(k, 85) * 26
			terrain:FillBall(Vector3.new(px, -r * 0.8, pz), r, M.Sand)
		end
	end
	-- buttes: tall towers of banded rock on aprons of sand
	for k = 0, 21 do
		local a = (k + rand(k, 86) * 0.6) / 22 * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local square = 1 / math.max(math.abs(dx), math.abs(dz))
		local d = HALF + RIM + 60 + rand(k, 87) * 110
		local px, pz = dx * square * d, dz * square * d
		if not nearLobby(px, pz, 70) then
			local r = 12 + rand(k, 88) * 18
			local h = 40 + rand(k, 89) * 60
			terrain:FillCylinder(CFrame.new(px, 3, pz), 10, r * 1.7, M.Sand)
			terrain:FillCylinder(CFrame.new(px, h / 2, pz), h, r, M.Sandstone)
			terrain:FillCylinder(CFrame.new(px, h * 0.45, pz), 5, r + 0.6, M.Limestone)
			terrain:FillCylinder(CFrame.new(px, h * 0.78, pz), 4, r + 0.4, M.Rock)
			terrain:FillCylinder(CFrame.new(px, h + 1, pz), 3, r * 0.96, M.Sand)
		end
	end
	terrain:FillBlock(CFrame.new(lobby.x, 2, lobby.z), Vector3.new(112, 28, 88), M.Air)
	terrain:FillBlock(CFrame.new(lobby.x, -10, lobby.z), Vector3.new(112, 4, 88), M.Ground)
end

-- Bare earth under a new building (and a cell around it), so no grass grows through its floor.
function TerrainView.paintFootprint(cx: number, cz: number, size: number)
	local x, z = MapConfig.rectCenter(cx, cz, size)
	local side = (size + 2) * MapConfig.cellSize
	pcall(function()
		Workspace.Terrain:FillBlock(CFrame.new(x, -2, z), Vector3.new(side, 4, side), M.Ground)
	end)
	GroundHeight.invalidate(x, z, side)
end

-- The ground outside the arena for the active map (rebuilt when the map changes).
local function buildOutskirts(terrain: Terrain)
	if outskirtsKey == MapConfig.key then
		return
	end
	if outskirtsKey ~= nil then
		clearOutskirts(terrain)
	end
	outskirtsKey = MapConfig.key
	if MapConfig.key == "isthmus" then
		buildSeaOutskirts(terrain)
	elseif MapConfig.current.desert then
		buildCanyonOutskirts(terrain)
	else
		buildValleyOutskirts(terrain)
	end
end

-- Mountains and hills around the arena, built once at start so the lobby looks finished.
function TerrainView.prepare()
	if outskirtsKey ~= nil then
		return
	end
	local terrain = Workspace.Terrain
	local ok, err = pcall(function()
		setLook(terrain)
		buildOutskirts(terrain)
	end)
	if not ok then
		warn("[GeneralsConquest] terrain outskirts: " .. tostring(err))
	end
end

-- Paints the world. Returns true on success (the plain ground part can then be hidden).
function TerrainView.build(world): boolean
	local terrain = Workspace.Terrain
	local ok, err = pcall(function()
		setLook(terrain)
		buildOutskirts(terrain)
		buildArena(terrain, world)
	end)
	if not ok then
		warn("[GeneralsConquest] terrain: " .. tostring(err))
	end
	-- The server's flat ground stays as a safety floor, hidden under the terrain.
	local arena = Workspace:FindFirstChild("Arena")
	local ground = arena and arena:FindFirstChild("Ground")
	if ground and ground:IsA("BasePart") then
		ground.Transparency = if ok then 1 else 0
	end
	return ok
end

return TerrainView
