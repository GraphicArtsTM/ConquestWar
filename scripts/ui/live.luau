--!nocheck
-- Plays a match of bots through the client's views headless (stage 9a) and reports every
-- runtime error they throw: lune run scripts/ui/live.luau [map] [seed] [ticks] [mode]
-- Each tick the sim steps, its events go to Fx, the HUD and the views as the bootstrap feeds
-- them, the state is applied as a snapshot, and every view updates. Ends with a count of the
-- events seen and the errors; exits with an error if any view threw.

local process = require("@lune/process")

local Sandbox = require("./sandbox")
Sandbox.mountProject(process.cwd)
Sandbox.mountServer(process.cwd) -- the server's ArenaBuilder: plazas, beacons, the crystal
local env = Sandbox.env
local Workspace = env.workspace

local mapKey = process.args[1] or "valley"
local seed = tonumber(process.args[2]) or 1
local ticks = tonumber(process.args[3]) or 6000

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
-- attachments go under the Terrain (Fx signs, Sfx world voices): it needs a sandbox body
rawset(terrain, "__", rawget(env.Instance.new("Folder"), "__"))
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

local seatCount = MapConfig.current.seats
local list = {}
for i = 1, seatCount do
	table.insert(list, { mode = "Bot", name = "Bot " .. i, side = i })
end
local mode = process.args[4] or (if seatCount == 2 then "ranked_duel" else "quick_ffa")
local sim = MatchSim.new({ matchId = "live", seed = seed, seats = list, mode = mode, map = mapKey })
local brains = {}
for i = 1, seatCount do
	brains[i] = BotBrain.new(i, if i % 2 == 0 then "Rush" else "Boom", seed + i, 0)
end
local function snapshot()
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
end
snapshot()
pcall(function()
	Sandbox.require("Server.Arena.ArenaBuilder").build()
end)
WorldView.rebuild(sim.world)

local errors = {}
local function try(name: string, fn, ...)
	local ok, err = xpcall(fn, function(e)
		-- the first line of our own code in the trace says where it threw
		local trace = debug.traceback(tostring(e), 2)
		local at = string.match(trace, "(src/[%w/_]+%.luau?:%d+)")
			or string.match(trace, "Script '([^']*src[^']*)', Line (%d+)")
		return tostring(e) .. (if at then " @ " .. at else "\n" .. trace)
	end, ...)
	if not ok then
		local key = name .. ": " .. tostring(err)
		if not errors[key] then
			print("ERROR (first) " .. key) -- at once: a long run may be stopped before its summary
		end
		errors[key] = (errors[key] or 0) + 1
	end
end
local views = {}
for _, name in
	{
		"BuildingView",
		"BeaconView",
		"CampView",
		"SquadView",
		"WorkerView",
		"CargoView",
		"HeroView",
		"Fx",
		"AttackMarks", -- stage 9u: target locks (flashed on enemy buildings and squads below)
		"Hud",
		"MapPanel",
		"SocialView",
		"Ambience",
		"WorldView",
		"ResultsScreen", -- the real result of the sim in the window (stage 9c)
		"Music", -- the bar-line change at the last minute (stage 9d)
	}
do
	local ok, view = pcall(Sandbox.require, "Arena." .. name)
	if ok and type(view) == "table" then
		if view.start then
			try(name .. ".start", view.start, function() end)
		end
		views[name] = view
	else
		errors[name .. " require: " .. tostring(view)] = 1
	end
end

local kinds = {}
local dt = 0.1 -- ten ticks a second, as the server sends them
-- LIVE_FROM=6300: the sim alone up to that tick, then the client joins the running match (as a
-- player who comes back does) and plays on: the last minute and the results in minutes (9e)
local from = tonumber(process.env.LIVE_FROM) or 0
for tick = 1, ticks do
	for i = 1, seatCount do
		BotBrain.think(brains[i], sim)
	end
	MatchSim.step(sim)
	local events = MatchSim.drainEvents(sim)
	for _, e in events do
		kinds[e.kind] = (kinds[e.kind] or 0) + 1
	end
	if tick < from then
		if tick % 600 == 0 then
			print(string.format("tick %d (sim only)", tick))
		end
		if sim.finished then
			break
		end
		continue
	end
	snapshot()
	try("MatchStore.applyEvents", MatchStore.applyEvents, events) -- trees fall, the ambience listens
	for _, name in { "SquadView", "BuildingView", "Fx", "Hud", "SocialView" } do
		local view = views[name]
		if view and view.onEvents then
			try(name .. ".onEvents", view.onEvents, events)
		end
	end
	-- stage 9u: every few seconds an attack order's target lock on an enemy building and squad
	if tick % 97 == 0 and views.AttackMarks and MatchStore.state then
		local mine = MatchStore.mySeat()
		for _, b in MatchStore.state.buildings or {} do
			if b.seat ~= mine then
				try("AttackMarks.flash", views.AttackMarks.flash, "B" .. b.id)
				break
			end
		end
		for _, sq in MatchStore.state.squads or {} do
			if sq.seat ~= mine then
				try("AttackMarks.flash", views.AttackMarks.flash, "U" .. sq.id)
				try("AttackMarks.setHover", views.AttackMarks.setHover, "U" .. sq.id)
				break
			end
		end
	end
	if tick % 2 == 0 then
		Sandbox.advance(dt * 2)
		for name, view in views do
			if view.update then
				try(name .. ".update", view.update, dt * 2)
			end
		end
	end
	if tick % 300 == 0 then
		print(string.format("tick %d", tick))
	end
	if sim.finished then
		break
	end
end

-- the finale (stage 9b): results arrive, fireworks rise, the camera glides to the winner
do
	-- (a short run has no result yet: rank the seats as they stand, as the sim would at the end)
	local Ranking = Sandbox.require("Shared.Sim.Ranking")
	local ModeConfig = Sandbox.require("Shared.ModeConfig")
	local result = sim.result or Ranking.compute(sim.seats, sim.tick, ModeConfig.hasTeams(sim.mode))
	try("MatchStore.applyResults", MatchStore.applyResults, {
		matchId = sim.matchId,
		yourSeat = 1,
		mode = mode,
		map = mapKey,
		result = result,
	})
	for _ = 1, 20 do
		Sandbox.advance(0.2)
		for name, view in views do
			if view.update then
				try(name .. ".update", view.update, 0.2)
			end
		end
	end
end

local seen = {}
for kind, n in kinds do
	table.insert(seen, kind .. "=" .. n)
end
table.sort(seen)
print("events: " .. table.concat(seen, " "))
local count = 0
for key, n in errors do
	count += 1
	print(string.format("ERROR x%d %s", n, key))
end
for _, w in Sandbox.warnings do
	print("warning: " .. tostring(w))
end
print(string.format("%s seed %d: %d ticks, %d errors", mapKey, seed, sim.tick, count))
if count > 0 then
	error("views threw")
end
