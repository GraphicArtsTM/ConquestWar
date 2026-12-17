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

local outskirtsKey: string? = nil -- the map the ground outside the arena was built for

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
		terrain:SetMaterialColor(M.Cobblestone, Color3.fromRGB(150, 144, 132))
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
