--!nocheck
-- Dumps a match's world headless (stage 8y), so the map can be looked at without Studio:
--   lune run scripts/ui/world.luau <out.json> [map] [seed] [ticks]
-- The client's own TerrainView, WorldView and DecorView build the world in the sandbox; the
-- Roblox Terrain is caught (its voxels, fills and material colours), and with a match of four
-- bots played for `ticks` the Town Halls, buildings, beacons, camps and squads stand on it too.
-- scripts/ui/world3d.js paints the dump (top view or the RTS camera over a spot).

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Sandbox = require("./sandbox")
Sandbox.mountProject(process.cwd)
Sandbox.mountServer(process.cwd) -- the server's ArenaBuilder: plazas, beacons, the crystal
local env = Sandbox.env
local Workspace = env.workspace

local out = process.args[1] or "world.json"
local mapKey = process.args[2] or "valley"
local seed = tonumber(process.args[3]) or 1
local ticks = tonumber(process.args[4]) or 0

local function enumName(value): string
	local s = tostring(value)
	return string.match(s, "([^%.]+)$") or s
end

-- The Roblox Terrain, caught: what the views write is kept for the painter.
local colors = {}
local voxels = nil
local fills = {}
local terrain = {
	ClassName = "Terrain",
	Name = "Terrain",
	WaterColor = nil,
}
function terrain:SetMaterialColor(material, color)
	colors[enumName(material)] = { color.R, color.G, color.B }
end
function terrain:GetMaterialColor(material)
	local c = colors[enumName(material)]
	return if c then env.Color3.new(c[1], c[2], c[3]) else env.Color3.new(0.5, 0.5, 0.5)
end
function terrain:WriteVoxels(region, resolution, materials, occupancy)
	local min = region.CFrame.Position - region.Size / 2
	local mats, occ = {}, {}
	for x, plane in materials do
		mats[x], occ[x] = {}, {}
		for y, row in plane do
			mats[x][y], occ[x][y] = {}, {}
			for z, m in row do
				mats[x][y][z] = enumName(m)
				occ[x][y][z] = occupancy[x][y][z]
			end
		end
	end
	voxels = { min = { min.X, min.Y, min.Z }, res = resolution, mats = mats, occ = occ }
end
function terrain:FillBlock(cf, size, material)
	local p = cf.Position
	table.insert(
		fills,
		{ kind = "block", at = { p.X, p.Y, p.Z }, size = { size.X, size.Y, size.Z }, mat = enumName(material) }
	)
end
function terrain:FillBall(center, radius, material)
	table.insert(fills, { kind = "ball", at = { center.X, center.Y, center.Z }, r = radius, mat = enumName(material) })
end
function terrain:FillCylinder(cf, height, radius, material)
	local p = cf.Position
	table.insert(fills, { kind = "cyl", at = { p.X, p.Y, p.Z }, h = height, r = radius, mat = enumName(material) })
end
function terrain:FillWedge() end
function terrain:Clear()
	voxels, fills = nil, {}
end
function terrain:ReadVoxels()
	return {}, {}
end
setmetatable(terrain, {
	__index = function(_, key)
		return function() end
	end,
})
Workspace.Terrain = terrain

-- Raycasts down hit the caught voxels (GroundHeight stands props and figures on the ground
-- that way): the surface of a column is its top layer's base plus its occupancy.
local function surfaceAt(x: number, z: number): (number?, string?)
	if not voxels then
		return nil, nil
	end
	local res = voxels.res
	local vx = math.floor((x - voxels.min[1]) / res) + 1
	local vz = math.floor((z - voxels.min[3]) / res) + 1
	local column = voxels.mats[vx]
	if not column then
		return nil, nil
	end
	for y = #column, 1, -1 do
		local m = column[y][vz]
		local o = voxels.occ[vx][y][vz]
		if m and m ~= "Air" and o and o > 0 then
			return voxels.min[2] + (y - 1) * res + o * res, m
		end
	end
	return nil, nil
end
Workspace.Raycast = function(_, origin, direction)
	if direction.Y >= 0 or math.abs(direction.X) + math.abs(direction.Z) > 1e-6 then
		return nil
	end
	local y, m = surfaceAt(origin.X, origin.Z)
	if not y or y > origin.Y or y < origin.Y + direction.Y then
		return nil
	end
	return {
		Position = env.Vector3.new(origin.X, y, origin.Z),
		Material = env.Enum.Material[m],
		Normal = env.Vector3.new(0, 1, 0),
	}
end

local MapConfig = Sandbox.require("Shared.MapConfig")
MapConfig.use(mapKey)
local MatchSim = Sandbox.require("Shared.Sim.MatchSim")
local BotBrain = Sandbox.require("Shared.Sim.BotBrain")
local MatchStore = Sandbox.require("Arena.MatchStore")
local WorldView = Sandbox.require("Arena.WorldView")

-- A match of bots (four, or two on the duel map) gives the world its camps and armies.
local seatCount = MapConfig.current.seats
local list = {}
for i = 1, seatCount do
	table.insert(list, { mode = "Bot", name = "Bot " .. i, side = i })
end
local mode = if seatCount == 2 then "ranked_duel" else "quick_ffa"
local sim = MatchSim.new({ matchId = "world", seed = seed, seats = list, mode = mode, map = mapKey })
local brains = {}
for i = 1, seatCount do
	brains[i] = BotBrain.new(i, "Boom", seed, 0)
end
for _ = 1, ticks do
	for i = 1, seatCount do
		BotBrain.think(brains[i], sim)
	end
	MatchSim.step(sim)
	MatchSim.drainEvents(sim)
end
MatchStore.applySnapshot({
	matchId = sim.matchId,
	protocol = 2,
	seed = sim.seed,
	yourSeat = 1,
	countdownEndsAt = 0,
	timeScale = 1,
	humansAtStart = 0,
	mode = mode,
	map = mapKey,
	goneTrees = {},
	state = MatchSim.toNetState(sim),
})

local okArena, arenaErr = pcall(function()
	Sandbox.require("Server.Arena.ArenaBuilder").build()
end)
if not okArena then
	Sandbox.warn("ArenaBuilder: " .. tostring(arenaErr))
end
WorldView.rebuild(sim.world)
-- the views that draw what stands on the world, as the bootstrap starts them
local started = {}
for _, name in { "BuildingView", "BeaconView", "CampView", "SquadView", "WorkerView", "CargoView", "HeroView" } do
	local ok, view = pcall(Sandbox.require, "Arena." .. name)
	if ok and type(view) == "table" and view.start then
		local okStart, err = pcall(view.start, function() end)
		if okStart then
			started[name] = view
		else
			Sandbox.warn(name .. ".start: " .. tostring(err))
		end
	end
end
for _ = 1, 20 do
	Sandbox.advance(0.25)
	for name, view in started do
		if view.update then
			local ok, err = pcall(view.update, 0.25)
			if not ok then
				Sandbox.warn(name .. ".update: " .. tostring(err))
				started[name] = nil
			end
		end
	end
end

local parts = {}
for _, p in Workspace:GetDescendants() do
	if p:IsA("BasePart") and (p.Transparency or 0) < 1 then
		local cf = p.CFrame
		table.insert(parts, {
			class = p.ClassName,
			size = { p.Size.X, p.Size.Y, p.Size.Z },
			cf = { cf:GetComponents() },
			color = { p.Color.R, p.Color.G, p.Color.B },
			material = enumName(p.Material),
			shape = if p:IsA("Part") then enumName(p.Shape) else "Block",
			transparency = p.Transparency or 0,
			path = p:GetFullName(),
		})
	end
end
fs.writeFile(
	out,
	serde.encode("json", {
		map = mapKey,
		seed = seed,
		half = MapConfig.halfSize,
		colors = colors,
		voxels = voxels,
		fills = fills,
		parts = parts,
	})
)
print(string.format("%s seed %d: %d parts, %d fills -> %s", mapKey, seed, #parts, #fills, out))
