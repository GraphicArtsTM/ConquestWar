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
-- One voxel is one cell (4 studs), so the arena is a 128 x 4 x 128 voxel block.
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

local outskirtsBuilt = false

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

local function setLook(terrain: Terrain)
	pcall(function()
		terrain:SetMaterialColor(M.Grass, Color3.fromRGB(110, 150, 76))
		terrain:SetMaterialColor(M.LeafyGrass, Color3.fromRGB(84, 122, 60))
		terrain:SetMaterialColor(M.Ground, Color3.fromRGB(150, 122, 86))
		terrain:SetMaterialColor(M.Sand, Color3.fromRGB(178, 158, 118))
		terrain:SetMaterialColor(M.Cobblestone, Color3.fromRGB(150, 144, 132))
		terrain:SetMaterialColor(M.Mud, Color3.fromRGB(104, 88, 66))
		terrain:SetMaterialColor(M.Rock, Color3.fromRGB(132, 128, 122))
		terrain:SetMaterialColor(M.Slate, Color3.fromRGB(110, 108, 104))
		terrain.WaterColor = Color3.fromRGB(46, 112, 140)
		terrain.WaterTransparency = 0.55
		terrain.WaterReflectance = 0.35
		terrain.WaterWaveSize = 0.06
		terrain.WaterWaveSpeed = 6
		-- short blades: tall decoration grass hid the figures' legs
		terrain.GrassLength = 0.35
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
	local th = MapConfig.townHallCell
	for k = 0, 3 do
		local cx, cz = MapConfig.rotateRect(th.cx, th.cz, MapConfig.townHallSize, k)
		local x, z = MapConfig.rectCenter(cx, cz, MapConfig.townHallSize)
		disc(x, z, 15, "yard", 8)
	end
	return cells
end

local function buildArena(terrain: Terrain, world)
	local layout = WorldGen.layout(world.seed)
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
			if t == 3 or bridges[i] then
				bed, top = M.Mud, M.Water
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

-- Ground beyond the arena and a ring of mountains (same for every match). The lobby
-- platform keeps a clear spot.
local function buildOutskirts(terrain: Terrain)
	local outer = HALF + 220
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

-- Bare earth under a new building (and a cell around it), so no grass grows through its floor.
function TerrainView.paintFootprint(cx: number, cz: number, size: number)
	local x, z = MapConfig.rectCenter(cx, cz, size)
	local side = (size + 2) * MapConfig.cellSize
	pcall(function()
		Workspace.Terrain:FillBlock(CFrame.new(x, -2, z), Vector3.new(side, 4, side), M.Ground)
	end)
	GroundHeight.invalidate(x, z, side)
end

-- Mountains and hills around the arena, built once at start so the lobby looks finished.
function TerrainView.prepare()
	if outskirtsBuilt then
		return
	end
	local terrain = Workspace.Terrain
	local ok, err = pcall(function()
		setLook(terrain)
		buildOutskirts(terrain)
	end)
	outskirtsBuilt = true
	if not ok then
		warn("[FourBanners] terrain outskirts: " .. tostring(err))
	end
end

-- Paints the world. Returns true on success (the plain ground part can then be hidden).
function TerrainView.build(world): boolean
	local terrain = Workspace.Terrain
	local ok, err = pcall(function()
		setLook(terrain)
		if not outskirtsBuilt then
			buildOutskirts(terrain)
			outskirtsBuilt = true
		end
		buildArena(terrain, world)
	end)
	if not ok then
		warn("[FourBanners] terrain: " .. tostring(err))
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
