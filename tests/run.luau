--!strict
-- Headless tests for the pure match logic. Run from the repository root:
--   luau tests/run.luau
-- They need only the Luau CLI (https://github.com/luau-lang/luau/releases).

local Types = require("../src/shared/Types")
local RulesConfig = require("../src/shared/RulesConfig")
local MapConfig = require("../src/shared/MapConfig")
local Grid = require("../src/shared/Sim/Grid")
local WorldGen = require("../src/shared/Sim/WorldGen")
local Placement = require("../src/shared/Sim/Placement")
local MatchSim = require("../src/shared/Sim/MatchSim")
local BotBrain = require("../src/shared/Sim/BotBrain")
local Ranking = require("../src/shared/Sim/Ranking")
local NetCodec = require("../src/shared/NetCodec")
local Locale = require("../src/shared/Locale")
local ModeConfig = require("../src/shared/ModeConfig")
local BotNames = require("../src/shared/BotNames")
local Matchmaking = require("../src/shared/Matchmaking")
local PlaceConfig = require("../src/shared/PlaceConfig")
local Progress = require("../src/shared/Progress")
local Boxes = require("../src/shared/Boxes")
local Pass = require("../src/shared/Pass")
local Catalog = require("../src/shared/Catalog")
local Armies = require("../src/shared/Armies")
local Products = require("../src/shared/Products")
local Elo = require("../src/shared/Elo")
local Achievements = require("../src/shared/Achievements")
local Mastery = require("../src/shared/Mastery")
local Collection = require("../src/shared/Collection")
local Events = require("../src/shared/Events")
local Profile = require("../src/shared/Profile")
local Tips = require("../src/shared/Tips")
local Quests = require("../src/shared/Quests")
local Reports = require("../src/shared/Reports")
local Protocol = require("../src/shared/Protocol")
local Rng = require("../src/shared/Sim/Rng")

type Sim = MatchSim.Sim

local passed, failed = 0, 0
local failures: { string } = {}

local only = require("@lune/process").env.TEST_ONLY
local function test(name: string, fn: () -> ())
	if only and not string.find(name, only, 1, true) then
		return
	end
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok   " .. name)
	else
		failed += 1
		table.insert(failures, name .. ": " .. tostring(err))
		print("  FAIL " .. name .. "\n       " .. tostring(err))
	end
end

local function eq(actual: any, expected: any, label: string?)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", label or "value", tostring(expected), tostring(actual)), 2)
	end
end

local function truthy(value: any, label: string?)
	if not value then
		error((label or "condition") .. " is false", 2)
	end
end

local function seats(count: number?): { Types.SeatInit }
	local list: { Types.SeatInit } = {}
	for i = 1, count or 4 do
		-- no heroes unless a test asks for one (driveHero, or seats with heroes)
		table.insert(list, { mode = "Bot", userId = nil, name = "Seat " .. i, side = i, hero = false })
	end
	return list
end

-- A human seat whose player drives the hero (setCommander moves it).
local function driveHero(sim: Sim, seatId: number)
	MatchSim.setSeatMode(sim, seatId, "Human")
	sim.seats[seatId].hasHero = true
	MatchSim.setHeroAuto(sim, seatId, false)
end

local function newSim(seed: number?): Sim
	return MatchSim.new({ matchId = "test", seed = seed or 1, seats = seats() })
end

-- 2 v 2: seats 1 + 2 (north, east) against 3 + 4 (south, west).
local function teamSim(seed: number?): Sim
	return MatchSim.new({ matchId = "team", seed = seed or 1, seats = seats(), mode = "quick_2v2" })
end

-- A ranked duel: two seats on the isthmus (north and south shore).
local function duelSim(seed: number?): Sim
	return MatchSim.new({ matchId = "duel", seed = seed or 1, seats = seats(2), mode = "ranked_duel" })
end

-- Runs fn with another map active, then puts the valley back (the other tests expect it).
local function withMap(key: string, fn: () -> ())
	MapConfig.use(key)
	local ok, err = pcall(fn)
	MapConfig.use("valley")
	if not ok then
		error(err, 0)
	end
end

local function stepN(sim: Sim, n: number)
	for _ = 1, n do
		MatchSim.step(sim)
	end
end

local function townHall(sim: Sim, seatId: number): Types.Building
	for _, b in sim.buildings do
		if b.seat == seatId and b.btype == "TownHall" and b.alive then
			return b
		end
	end
	error("no town hall for seat " .. seatId)
end

local function unitsOf(sim: Sim, seatId: number): { Types.Unit }
	local list = {}
	for _, u in sim.units do
		if u.seat == seatId and u.alive then
			table.insert(list, u)
		end
	end
	return list
end

local function workersOf(sim: Sim, seatId: number): { Types.Worker }
	local list = {}
	for _, w in sim.workers do
		if w.seat == seatId and w.alive then
			table.insert(list, w)
		end
	end
	return list
end

local requestCounter = 0
local function rid(): string
	requestCounter += 1
	return "r" .. requestCounter
end

-- Builds a building next to the seat's Town Hall and finishes it.
local function buildNear(sim: Sim, seatId: number, btype: Types.BuildingType): Types.Building
	local seat = sim.seats[seatId]
	seat.gold += 1000
	seat.wood += 1000
	local hall = townHall(sim, seatId)
	local cx, cz = Placement.findSpot(sim.world, sim.buildings, seatId, btype, hall.x, hall.z, 14)
	truthy(cx and cz, "spot for " .. btype)
	local ok, err, id = MatchSim.build(sim, seatId, btype, cx :: number, cz :: number, rid())
	truthy(ok, "build " .. btype .. ": " .. tostring(err))
	local b = sim.buildingById[id :: number]
	stepN(sim, b.buildTicks + 1)
	truthy(b.built, btype .. " finished")
	return b
end

-- World ------------------------------------------------------------------------------------------

test("world: same seed -> same world, another seed -> another world", function()
	local a, b, c = WorldGen.generate(5), WorldGen.generate(5), WorldGen.generate(6)
	local same, diff = true, false
	for i = 1, #a.terrain do
		if a.terrain[i] ~= b.terrain[i] then
			same = false
		end
		if a.terrain[i] ~= c.terrain[i] then
			diff = true
		end
	end
	truthy(same, "deterministic")
	truthy(diff, "seeds differ")
	truthy(a.treeCount > 1500, "a real forest: " .. a.treeCount .. " trees")
end)

test("world: four-fold rotational symmetry of terrain and mines", function()
	for _, seed in { 1, 77, 1234 } do
		local world = WorldGen.generate(seed)
		local W = world.w
		for cz = 0, W - 1 do
			for cx = 0, W - 1 do
				local rx, rz = MapConfig.rotateCell(cx, cz, 1)
				local a = world.terrain[MapConfig.index(cx, cz)]
				local b = world.terrain[MapConfig.index(rx, rz)]
				if a ~= b then
					error(string.format("seed %d: cell %d,%d (%d) vs rotated (%d)", seed, cx, cz, a, b))
				end
			end
		end
		eq(#world.mines, 12, "four base mines, four expansions, four rich veins")
	end
end)

test("world: creeks make water, every gold mine can be reached from a camp", function()
	for _, seed in { 5, 64, 2024 } do
		local world = WorldGen.generate(seed)
		local water = 0
		for i = 1, #world.terrain do
			if world.terrain[i] == 3 then
				water += 1
			end
		end
		truthy(water > 120, string.format("seed %d: creeks and ponds (%d water cells)", seed, water))
		local base = MapConfig.node(MapConfig.baseIdBySeat[1])
		local fx, fz = MapConfig.forwardOfSeat(1)
		local sx, sz = base.x + fx * 14, base.z + fz * 14
		for _, mine in world.mines do
			local path = Grid.searchFrom(world, sx, sz, function(cell: number): boolean
				return Grid.touchesOcc(world, cell, mine.id)
			end, 60000)
			truthy(path, string.format("seed %d: mine %d reachable", seed, mine.id))
		end
	end
end)

test("world: bridges stand on roads over creeks, never overlap; ruins in clearings", function()
	for _, seed in { 5, 64, 2024 } do
		local world = WorldGen.generate(seed)
		local layout = WorldGen.layout(seed)
		local crossings = WorldGen.crossings(layout)
		truthy(#crossings >= 4 and #crossings % 4 == 0, string.format("seed %d: %d bridges", seed, #crossings))
		for _, b in crossings do
			local cx, cz = MapConfig.cellOf(b.x, b.z)
			eq(world.terrain[MapConfig.index(cx, cz)], 0, "a bridge carries a walkable road")
		end
		for i, a in crossings do
			for j = i + 1, #crossings do
				local b = crossings[j]
				truthy((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 > 14 * 14, "bridges never overlap")
			end
		end
		eq(#layout.landmarks, 4, "one ruin per sector")
		for _, lm in layout.landmarks do
			local cx, cz = MapConfig.cellOf(lm.x, lm.z)
			eq(world.terrain[MapConfig.index(cx, cz)], 0, "a ruin stands in a clearing")
		end
	end
end)

test("world: every camp reaches the center and every other camp", function()
	for _, seed in { 3, 42, 999 } do
		local world = WorldGen.generate(seed)
		local center = MapConfig.node("C")
		for seatId = 1, 4 do
			local base = MapConfig.node(MapConfig.baseIdBySeat[seatId])
			-- start in front of the Town Hall (its footprint is not walkable)
			local fx, fz = MapConfig.forwardOfSeat(seatId)
			local sx, sz = base.x + fx * 14, base.z + fz * 14
			local _, found = Grid.findPath(world, sx, sz, center.x, center.z, 60000)
			truthy(found, string.format("seed %d seat %d -> center", seed, seatId))
			local other = MapConfig.node(MapConfig.baseIdBySeat[seatId % 4 + 1])
			local ofx, ofz = MapConfig.forwardOfSeat(seatId % 4 + 1)
			local _, found2 = Grid.findPath(world, sx, sz, other.x + ofx * 14, other.z + ofz * 14, 60000)
			truthy(found2, string.format("seed %d seat %d -> next camp", seed, seatId))
		end
	end
end)

-- The isthmus (duel map) ----------------------------------------------------------------------------

test("isthmus: 180-degree symmetry of terrain, ford and mines; two seats, three beacons", function()
	withMap("isthmus", function()
		eq(MapConfig.key, "isthmus")
		eq(MapConfig.seats, 2, "two seats")
		eq(MapConfig.centerOpenTick, 90 * RulesConfig.ticksPerSecond, "the center opens at 1:30")
		truthy(MapConfig.isBeacon("O_W") and MapConfig.isBeacon("O_E") and MapConfig.isBeacon("C"), "beacons")
		eq(MapConfig.isBeacon("O_NE"), false, "no valley beacons here")
		for _, seed in { 1, 77, 1234 } do
			local world = WorldGen.generate(seed)
			eq(world.map, "isthmus")
			local W = world.w
			local fordCells = 0
			for cz = 0, W - 1 do
				for cx = 0, W - 1 do
					local i = MapConfig.index(cx, cz)
					local rx, rz = MapConfig.rotateCell(cx, cz, 2)
					local j = MapConfig.index(rx, rz)
					if world.terrain[i] ~= world.terrain[j] or (world.slow[i] == true) ~= (world.slow[j] == true) then
						error(string.format("seed %d: cell %d,%d differs from its turned twin", seed, cx, cz))
					end
					if world.slow[i] then
						fordCells += 1
						eq(world.terrain[i], 0, "the ford is walkable ground")
					end
				end
			end
			truthy(fordCells > 40, string.format("seed %d: a real ford (%d cells)", seed, fordCells))
			eq(#world.mines, 6, "base mine, vein and expansion per shore")
		end
	end)
end)

test("isthmus: four stone bridges and a ford join the shores; mines and camps reachable", function()
	withMap("isthmus", function()
		for _, seed in { 5, 64, 2024 } do
			local world = WorldGen.generate(seed)
			local layout = WorldGen.layout(seed)
			eq(layout.kind, "isthmus")
			local crossings = WorldGen.crossings(layout)
			eq(#crossings, 4, string.format("seed %d: bridges", seed))
			for _, b in crossings do
				local cx, cz = MapConfig.cellOf(b.x, b.z)
				eq(world.terrain[MapConfig.index(cx, cz)], 0, "a bridge carries a walkable road")
				eq(WorldGen.inFord(b.x, b.z), false, "no bridge over the ford")
			end
			eq(#layout.landmarks, 2, "one ruin per shore")
			local kinds: { [string]: number } = {}
			for _, p in layout.props do
				kinds[p.kind] = (kinds[p.kind] or 0) + 1
			end
			eq(kinds.Pier, 2, "a pier per shore")
			eq(kinds.Watchtower, 2, "a watchtower per shore")
			local center = MapConfig.node("C")
			local starts = {}
			for seatId = 1, 2 do
				local base = MapConfig.node(MapConfig.baseIdBySeat[seatId])
				local fx, fz = MapConfig.forwardOfSeat(seatId)
				starts[seatId] = { x = base.x + fx * 14, z = base.z + fz * 14 }
			end
			local s1, s2 = starts[1], starts[2]
			-- reaches a cell within 3 cells of (x, z)
			local function reaches(x: number, z: number): boolean
				local tx, tz = MapConfig.cellOf(x, z)
				return Grid.searchFrom(world, s1.x, s1.z, function(cell: number): boolean
					local cx, cz = MapConfig.cellOfIndex(cell)
					return math.abs(cx - tx) <= 3 and math.abs(cz - tz) <= 3
				end, 60000) ~= nil
			end
			truthy(reaches(center.x, center.z), string.format("seed %d: north -> center", seed))
			truthy(reaches(s2.x, s2.z), string.format("seed %d: north -> south camp", seed))
			for _, mine in world.mines do
				local path = Grid.searchFrom(world, s1.x, s1.z, function(cell: number): boolean
					return Grid.touchesOcc(world, cell, mine.id)
				end, 60000)
				truthy(path, string.format("seed %d: mine %d reachable", seed, mine.id))
			end
			for _, id in { "O_W", "O_E" } do
				local node = MapConfig.node(id)
				truthy(reaches(node.x, node.z), string.format("seed %d: island beacon %s reachable", seed, id))
			end
		end
	end)
	eq(MapConfig.key, "valley", "the valley is back")
end)

-- Start and economy ------------------------------------------------------------------------------

test("start: Town Hall, workers, a guard, resources and population", function()
	local sim = newSim()
	for seatId = 1, 4 do
		local seat = sim.seats[seatId]
		townHall(sim, seatId)
		eq(#workersOf(sim, seatId), RulesConfig.startWorkers, "workers")
		eq(#unitsOf(sim, seatId), 1, "guard")
		eq(seat.gold, RulesConfig.startGold)
		eq(seat.wood, RulesConfig.startWood)
		eq(seat.popCap, RulesConfig.buildings.TownHall.popCap)
		eq(seat.pop, RulesConfig.startWorkers * RulesConfig.workerPop + RulesConfig.units.Guard.pop, "pop")
	end
end)

test("economy: workers gather gold and wood, trees fall", function()
	local sim = newSim(11)
	stepN(sim, 900) -- 90 s
	for seatId = 1, 4 do
		local seat = sim.seats[seatId]
		truthy(seat.gold > RulesConfig.startGold, "gold grows for seat " .. seatId .. ": " .. seat.gold)
		truthy(seat.wood > RulesConfig.startWood, "wood grows for seat " .. seatId .. ": " .. seat.wood)
	end
	truthy(#sim.goneTrees > 4, "trees were cut: " .. #sim.goneTrees)
	-- Equal camps by symmetry: incomes are close.
	local lo, hi = math.huge, 0
	for _, seat in sim.seats do
		lo = math.min(lo, seat.stats.gathered)
		hi = math.max(hi, seat.stats.gathered)
	end
	truthy(hi - lo <= hi * 0.25 + 20, string.format("fair start: gathered %d..%d", lo, hi))
end)

test("economy: gold / wood split follows the setting", function()
	local sim = newSim()
	local ok = MatchSim.setGoldWorkers(sim, 1, 4)
	truthy(ok, "set")
	stepN(sim, 5)
	local gold = 0
	for _, w in workersOf(sim, 1) do
		if w.job == "Gold" then
			gold += 1
		end
	end
	eq(gold, 4, "all four on gold")
	MatchSim.setGoldWorkers(sim, 1, 0)
	stepN(sim, 5)
	for _, w in workersOf(sim, 1) do
		eq(w.job, "Wood", "all on wood")
	end
end)

test("economy: worker training costs gold, needs population", function()
	local sim = newSim()
	local seat = sim.seats[1]
	local hall = townHall(sim, 1)
	local before = #workersOf(sim, 1)
	local gold = seat.gold
	local ok = MatchSim.train(sim, 1, hall.id, "Worker", rid())
	truthy(ok, "train worker")
	eq(seat.gold, gold - RulesConfig.workerGold)
	stepN(sim, RulesConfig.workerTrainTicks + 2)
	eq(#workersOf(sim, 1), before + 1, "new worker")
	-- Queue workers until the population is full: the next one is refused with "pop".
	seat.gold = 1000
	local ok2, err2 = true, nil
	for _ = 1, RulesConfig.queueLimit + 1 do
		ok2, err2 = MatchSim.train(sim, 1, hall.id, "Worker", rid())
		if not ok2 then
			break
		end
	end
	eq(ok2, false)
	eq(err2, "pop")
	eq(seat.pop, seat.popCap, "queued items count towards the population")
end)

-- Construction --------------------------------------------------------------------------------------

test("build: zone, blocked cells, beacons; storehouse away from enemies", function()
	local sim = newSim(2)
	local hall = townHall(sim, 1)
	-- Inside the Town Hall: blocked.
	local ok, err = MatchSim.canPlace(sim, 1, "House", hall.cx, hall.cz)
	eq(ok, false)
	eq(err, "blocked")
	-- Far away in the open: outside the build zone.
	local center = MapConfig.node("C")
	local ccx, ccz = MapConfig.cellOf(center.x + 60, center.z + 60)
	local okFar, errFar = MatchSim.canPlace(sim, 1, "House", ccx, ccz)
	eq(okFar, false)
	truthy(errFar == "zone" or errFar == "blocked", "far house: " .. tostring(errFar))
	-- Next to an enemy Town Hall a storehouse is refused.
	local enemy = townHall(sim, 3)
	local sx, sz = Placement.findSpot(sim.world, sim.buildings, 3, "Storehouse", enemy.x, enemy.z, 12)
	truthy(sx and sz, "a spot near the enemy hall")
	local okS, errS = MatchSim.canPlace(sim, 1, "Storehouse", sx :: number, sz :: number)
	eq(okS, false)
	eq(errS, "enemyNear")
	-- Requirements: a stable needs finished barracks (the spot is found for barracks, the
	-- same size: findSpot itself never offers a building whose requirement is missing).
	local hx, hz = Placement.findSpot(sim.world, sim.buildings, 1, "Barracks", hall.x, hall.z, 14)
	truthy(hx and hz, "a spot for a building the size of a stable")
	local okR, errR = MatchSim.canPlace(sim, 1, "Stable", hx :: number, hz :: number)
	eq(okR, false)
	eq(errR, "requires")
end)

test("build: cost, construction time, house adds population, idempotent request", function()
	local sim = newSim(4)
	local seat = sim.seats[1]
	seat.wood = 500
	local hall = townHall(sim, 1)
	local cx, cz = Placement.findSpot(sim.world, sim.buildings, 1, "House", hall.x, hall.z, 14)
	local request = rid()
	local ok, _, id = MatchSim.build(sim, 1, "House", cx :: number, cz :: number, request)
	truthy(ok, "placed")
	eq(seat.wood, 500 - RulesConfig.buildings.House.wood, "paid once")
	local ok2, _, id2 = MatchSim.build(sim, 1, "House", cx :: number, cz :: number, request)
	truthy(ok2, "same request answers the same")
	eq(id2, id, "same building")
	eq(seat.wood, 500 - RulesConfig.buildings.House.wood, "still paid once")
	local house = sim.buildingById[id :: number]
	eq(house.built, false)
	local cap = seat.popCap
	stepN(sim, RulesConfig.buildings.House.buildTicks - 5)
	eq(house.built, false, "not yet")
	stepN(sim, 10)
	eq(house.built, true, "finished")
	eq(seat.popCap, cap + RulesConfig.buildings.House.popCap, "pop cap")
	-- The same cells are now taken.
	local okAgain, errAgain = MatchSim.canPlace(sim, 1, "House", cx :: number, cz :: number)
	eq(okAgain, false)
	eq(errAgain, "blocked")
end)

test("placement: client check equals the server check", function()
	local sim = newSim(9)
	local hall = townHall(sim, 2)
	for dz = -12, 12, 3 do
		for dx = -12, 12, 3 do
			local cx, cz = MapConfig.cellOf(hall.x + dx * 4, hall.z + dz * 4)
			local a, ea = MatchSim.canPlace(sim, 2, "Tower", cx, cz)
			local b, eb = Placement.check(sim.world, sim.buildings, 2, "Tower", cx, cz)
			eq(a, b, "ok at " .. cx .. "," .. cz)
			eq(ea, eb, "error at " .. cx .. "," .. cz)
		end
	end
end)

-- Army ------------------------------------------------------------------------------------------------

test("train: barracks train guards, queue limit, cancel refunds", function()
	local sim = newSim(5)
	local seat = sim.seats[1]
	local barracks = buildNear(sim, 1, "Barracks")
	-- Room for five guard squads: two houses.
	buildNear(sim, 1, "House")
	buildNear(sim, 1, "House")
	seat.gold, seat.wood = 1000, 1000
	local before = #unitsOf(sim, 1)
	for _ = 1, RulesConfig.queueLimit do
		truthy(MatchSim.train(sim, 1, barracks.id, "Guard", rid()), "queued")
	end
	local ok, err = MatchSim.train(sim, 1, barracks.id, "Guard", rid())
	eq(ok, false)
	eq(err, "queueFull")
	local gold = seat.gold
	truthy(MatchSim.cancelTrain(sim, 1, barracks.id), "cancel")
	eq(seat.gold, gold + RulesConfig.units.Guard.gold, "refund")
	local wrong, wrongErr = MatchSim.train(sim, 1, barracks.id, "Rider", rid())
	eq(wrong, false)
	eq(wrongErr, "badKind", "riders come from the stable")
	stepN(sim, RulesConfig.units.Guard.trainTicks + 2)
	eq(#unitsOf(sim, 1), before + 1, "one guard out")
end)

test("research: axes speed up wood, cannot research twice", function()
	local sim = newSim(6)
	local seat = sim.seats[1]
	seat.gold, seat.wood = 1000, 1000
	local hall = townHall(sim, 1)
	truthy(MatchSim.research(sim, 1, hall.id, "Axes", rid()), "start")
	local again, err = MatchSim.research(sim, 1, hall.id, "Axes", rid())
	eq(again, false)
	truthy(err == "busy" or err == "done", "refused: " .. tostring(err))
	stepN(sim, RulesConfig.researches.Axes.ticks + 2)
	truthy(seat.upgrades.Axes, "upgrade owned")
	local done, doneErr = MatchSim.research(sim, 1, hall.id, "Axes", rid())
	eq(done, false)
	eq(doneErr, "done")
end)

test("combat: guards raze an enemy house on an attack order", function()
	local sim = newSim(7)
	local house = buildNear(sim, 2, "House")
	local seat1 = sim.seats[1]
	seat1.gold, seat1.wood = 2000, 2000
	local guard = unitsOf(sim, 1)[1]
	-- Put the guard next to the house; enemy defenders are kept away.
	for _, u in unitsOf(sim, 2) do
		u.hp = 0
	end
	guard.x, guard.z = house.x + 8, house.z
	guard.path = {}
	guard.hp = guard.maxHp * 10 -- survive the Town Hall's arrows nearby
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "Attack", { building = house.id }), "attack order")
	local razed = false
	for _ = 1, 1200 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "razed" and event.a == house.id then
				razed = true
			end
		end
		if razed or not guard.alive then
			break
		end
	end
	truthy(razed, "house razed")
	eq(house.alive, false)
	truthy(sim.seats[1].stats.razed >= 1, "razed counted")
end)

test("safety: workers run from soldiers, a camp without workers gets one back", function()
	local sim = newSim(4)
	local worker = workersOf(sim, 1)[1]
	local raider = unitsOf(sim, 2)[1]
	raider.x, raider.z = worker.x + 5, worker.z
	raider.path = {}
	stepN(sim, 6)
	truthy(worker.fleeUntil > sim.tick, "the worker hides")
	-- Send the raider home and lose every worker of seat 1.
	raider.x, raider.z = townHall(sim, 2).x + 14, townHall(sim, 2).z
	for _, w in workersOf(sim, 1) do
		w.hp = 0
	end
	stepN(sim, 2)
	eq(#workersOf(sim, 1), 0, "no workers left")
	stepN(sim, RulesConfig.freeWorkerTicks + 1)
	eq(#workersOf(sim, 1), 1, "a free worker arrived")
end)

test("hero: fights like a squad, towers shoot squads first, a lone hero falls and returns", function()
	local sim = newSim(9)
	driveHero(sim, 1)
	local hero = sim.seats[1].hero
	-- A duel in the middle of the map.
	local enemy = unitsOf(sim, 2)[1]
	enemy.x, enemy.z, enemy.path = 0, 0, {}
	MatchSim.setCommander(sim, 1, 4, 0)
	stepN(sim, 3)
	truthy(enemy.hp < enemy.maxHp, "the hero hits the enemy squad")
	truthy(hero.hp < hero.maxHp, "the squad hits the hero")
	enemy.hp = 0
	stepN(sim, 1)

	-- Under the enemy Town Hall together with a squad: the arrows go to the squad.
	hero.hp = hero.maxHp
	local hall = townHall(sim, 2)
	local fx, fz = MapConfig.forwardOfSeat(2)
	local px, pz = hall.x + fx * 22, hall.z + fz * 22
	local guard = unitsOf(sim, 1)[1]
	guard.x, guard.z, guard.path = px, pz, {}
	guard.goalX, guard.goalZ, guard.arrived = px, pz, true
	guard.hp = guard.maxHp * 10
	MatchSim.setCommander(sim, 1, px + fz * 3, pz - fx * 3)
	stepN(sim, 12)
	truthy(guard.hp < guard.maxHp * 10, "the Town Hall shoots the squad")
	eq(hero.hp, hero.maxHp, "the hero is spared while the squad is there")

	-- Alone: the Town Hall turns on the hero and kills it quickly.
	guard.hp = 0
	local fell = false
	for _ = 1, 150 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "heroDeath" and event.seat == 1 then
				fell = true
			end
		end
		if fell then
			break
		end
	end
	truthy(fell, "a lone hero falls to the Town Hall")
	eq(hero.alive, false)
	MatchSim.setCommander(sim, 1, townHall(sim, 1).x, townHall(sim, 1).z)
	stepN(sim, RulesConfig.hero.respawnTicks + 1)
	truthy(hero.alive, "the hero rises again")
	eq(hero.hp, hero.maxHp, "at full health")
end)

test("hero: upgrades raise damage, armor and health; a seat without a hero sends none", function()
	local sim = newSim(10)
	local seat = sim.seats[1]
	driveHero(sim, 1)
	local hall = townHall(sim, 1)
	seat.gold, seat.wood = 2000, 2000
	for _, research in { "HeroVitality1", "HeroSword1" } :: { Types.ResearchId } do
		local ok, err = MatchSim.research(sim, 1, hall.id, research, rid())
		truthy(ok, research .. ": " .. tostring(err))
		stepN(sim, RulesConfig.researches[research].ticks + 1)
		truthy(seat.upgrades[research], research .. " done")
	end
	eq(seat.hero.maxHp, RulesConfig.hero.maxHp * RulesConfig.effects.heroVitality1, "more health")
	local state = MatchSim.toNetState(sim)
	truthy(state.seats[1].hero, "a human seat sends its hero")
	eq(state.seats[2].hero, nil, "a seat without a hero sends none")
	truthy(table.find(state.seats[1].upgrades, "HeroSword1"), "upgrade listed")
end)

test("elimination: a fallen Town Hall knocks the seat out", function()
	local sim = newSim(8)
	local hall = townHall(sim, 3)
	local guard = unitsOf(sim, 1)[1]
	hall.hp = 5
	for _, u in unitsOf(sim, 3) do
		u.hp = 0
	end
	guard.x, guard.z = hall.x + 14, hall.z
	guard.path = {}
	guard.hp = guard.maxHp * 10 -- survive the Town Hall's arrows
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "Attack", { building = hall.id }), "attack")
	local out = false
	for _ = 1, 600 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "eliminated" and event.seat == 3 then
				out = true
			end
		end
		if out then
			break
		end
	end
	truthy(out, "eliminated event")
	truthy(sim.seats[1].score >= RulesConfig.trophies.TownHall, "a trophy for the Town Hall")
	local seat = sim.seats[3]
	eq(seat.alive, false)
	truthy(seat.eliminatedTick, "tick stored")
	stepN(sim, 2)
	eq(#workersOf(sim, 3), 0, "workers gone")
	for _, b in sim.buildings do
		truthy(not (b.seat == 3 and b.alive), "no buildings left")
	end
	local ok, err = MatchSim.issueOrder(sim, 3, {}, "MoveTo", { x = 0, z = 0 })
	eq(ok, false)
	eq(err, "eliminated")
end)

test("paths: automatic re-planning is spread over ticks; a group shares one route", function()
	local sim = newSim(21)
	local units = unitsOf(sim, 1)
	truthy(#units >= 1, "seat 1 has squads")
	-- Everyone needs a new path at once (as after a camp is razed): at most the budget per tick.
	local hall = townHall(sim, 3)
	for _, u in sim.units do
		u.goalX, u.goalZ = hall.x * 0.5, hall.z * 0.5
		u.path = {}
		u.pathRev = -1
		u.engage = nil
	end
	MatchSim.step(sim)
	truthy(sim.searches >= 0, "never over the budget")
	eq(sim.searches <= RulesConfig.searchesPerTick, true)
	stepN(sim, 20)
	for _, u in sim.units do
		truthy(u.pathRev ~= -1 or u.engage ~= nil, "squad " .. u.id .. " re-planned within a few ticks")
	end
	-- A group order: every squad gets its own end point.
	local ids = {}
	for _, u in units do
		table.insert(ids, u.id)
	end
	truthy(MatchSim.issueOrder(sim, 1, ids, "MoveTo", { x = 0, z = 0 }), "group order")
	local ends: { [string]: boolean } = {}
	for _, u in unitsOf(sim, 1) do
		truthy(u.engage ~= nil or #u.path > 0 or u.arrived, "path for " .. u.id)
		local key = string.format("%d:%d", math.floor(u.goalX), math.floor(u.goalZ))
		truthy(not ends[key], "own spot in the group")
		ends[key] = true
	end
end)

test("beacons: a fight freezes the capture, an abandoned one fades slowly, a hero captures", function()
	local sim = newSim(31)
	driveHero(sim, 1)
	local beacon = nil
	for _, b in sim.beaconList do
		if not b.isCenter then
			beacon = b
			break
		end
	end
	truthy(beacon, "a side beacon")
	local node = MapConfig.node(beacon.id)
	local a, b = unitsOf(sim, 1)[1], unitsOf(sim, 2)[1]
	for _, u in sim.units do
		if u ~= a and u ~= b then
			u.hp = 0
		end
	end
	MatchSim.step(sim)
	local function put(u, x: number, z: number)
		u.x, u.z, u.goalX, u.goalZ, u.path, u.arrived = x, z, x, z, {}, true
		u.hp, u.maxHp = 100000, 100000
	end
	local hall1, hall2 = townHall(sim, 1), townHall(sim, 2)
	MatchSim.setCommander(sim, 1, hall1.x, hall1.z)
	put(a, node.x, node.z)
	put(b, hall2.x, hall2.z)
	stepN(sim, 20)
	eq(beacon.progressSeat, 1, "seat 1 captures")
	local progress = beacon.progress
	truthy(progress >= 18, "progress grows")
	put(b, node.x + 1, node.z)
	stepN(sim, 10)
	eq(beacon.status, "Contested")
	eq(beacon.progress, progress, "a fight freezes the capture")
	put(a, hall1.x, hall1.z)
	put(b, hall2.x, hall2.z)
	stepN(sim, 3)
	eq(beacon.progress, progress - 3 * RulesConfig.captureDecayPerTick, "fades back slowly")
	eq(beacon.progressSeat, 1, "still seat 1's capture")
	MatchSim.setCommander(sim, 1, node.x, node.z)
	stepN(sim, beacon.captureTicks + 2)
	eq(beacon.owner, 1, "the hero alone captured the beacon")
end)

test("levels: the town hall opens levels; towers grow stronger; barracks train better squads", function()
	local sim = newSim(41)
	driveHero(sim, 1)
	local seat = sim.seats[1]
	local hall = townHall(sim, 1)
	local tower = buildNear(sim, 1, "Tower")
	local barracks = buildNear(sim, 1, "Barracks")
	seat.gold, seat.wood = 5000, 5000
	local ok, err = MatchSim.upgrade(sim, 1, tower.id, rid())
	eq(ok, false)
	eq(err, "hallLevel", "the Town Hall goes first")
	eq(select(2, MatchSim.upgrade(sim, 2, hall.id, rid())), "notOwner")
	local capBefore = seat.popCap
	local goldBefore = seat.gold
	truthy(MatchSim.upgrade(sim, 1, hall.id, rid()), "hall upgrade starts")
	eq(seat.gold, goldBefore - RulesConfig.levels.TownHall[1].gold, "upgrade is paid")
	eq(select(2, MatchSim.upgrade(sim, 1, hall.id, rid())), "busy")
	stepN(sim, RulesConfig.levels.TownHall[1].ticks + 1)
	eq(hall.level, 2, "hall at level 2")
	truthy(math.abs(hall.maxHp - RulesConfig.buildings.TownHall.maxHp * 1.3) < 0.01, "hall health grows")
	eq(seat.popCap - capBefore, RulesConfig.levelEffects.hallPop, "hall gives population")
	-- Tower: keeps its share of health, hits harder and further.
	truthy(MatchSim.upgrade(sim, 1, tower.id, rid()), "tower upgrade starts")
	tower.hp = tower.maxHp / 2
	stepN(sim, RulesConfig.levels.Tower[1].ticks + 1)
	eq(tower.level, 2, "tower at level 2")
	truthy(math.abs(tower.hp / tower.maxHp - 0.5) < 0.02, "health share kept")
	local attack = RulesConfig.buildings.Tower.attack :: RulesConfig.AttackStats
	local enemy = unitsOf(sim, 2)[1]
	for _, u in sim.units do
		if u ~= enemy then
			u.hp = 0
		end
	end
	MatchSim.step(sim)
	MatchSim.drainEvents(sim)
	local reach = attack.range + tower.size * MapConfig.cellSize / 2 + RulesConfig.levelEffects.range[2]
	enemy.x, enemy.z, enemy.path, enemy.hp, enemy.maxHp = tower.x + reach - 2, tower.z, {}, 100000, 100000
	enemy.goalX, enemy.goalZ, enemy.mode = enemy.x, enemy.z, "Hold"
	tower.cooldown = 0
	MatchSim.step(sim)
	local hitAmount = nil
	for _, event in MatchSim.drainEvents(sim) do
		if event.kind == "attack" and event.a == tower.id then
			hitAmount = event.amount
		end
	end
	truthy(hitAmount, "the level 2 tower reaches further")
	truthy(math.abs((hitAmount :: number) - attack.damage * 1.35) < 0.01, "and hits harder")
	-- Barracks at level 2: squads come out with more health.
	truthy(MatchSim.upgrade(sim, 1, barracks.id, rid()), "barracks upgrade starts")
	stepN(sim, RulesConfig.levels.Barracks[1].ticks + 1)
	eq(barracks.level, 2)
	seat.gold, seat.wood = 5000, 5000
	truthy(MatchSim.train(sim, 1, barracks.id, "Guard", rid()), "train a guard")
	local trained = nil
	for _ = 1, 400 do
		MatchSim.step(sim)
		for _, u in unitsOf(sim, 1) do
			if u.tier > 0 then
				trained = u
			end
		end
		if trained then
			break
		end
	end
	truthy(trained, "a squad from the level 2 barracks")
	local u = trained :: Types.Unit
	eq(u.tier, 1)
	truthy(math.abs(u.maxHp - RulesConfig.units.Guard.maxHp * 1.12) < 0.01, "+12% health")
	-- The levels travel over the network.
	local state = NetCodec.decode(NetCodec.encode(MatchSim.toNetState(sim)))
	for _, nb in state.buildings do
		if nb.id == hall.id then
			eq(nb.level, 2, "net level")
		end
	end
	for _, ns in state.squads do
		if ns.id == u.id then
			eq(ns.tier, 1, "net tier")
		end
	end
	eq(select(2, MatchSim.upgrade(sim, 1, barracks.id, rid())), "hallLevel", "level 3 needs a level 3 hall")
end)

test("beacons: fortify an owned beacon; level 2 shoots, a lone hero hard; capture costs a level", function()
	local sim = newSim(43)
	driveHero(sim, 1)
	driveHero(sim, 2)
	local beacon = nil
	for _, bc in sim.beaconList do
		if not bc.isCenter then
			beacon = bc
			break
		end
	end
	truthy(beacon, "a side beacon")
	local node = MapConfig.node(beacon.id)
	local a, b = unitsOf(sim, 1)[1], unitsOf(sim, 2)[1]
	for _, u in sim.units do
		if u ~= a and u ~= b then
			u.hp = 0
		end
	end
	MatchSim.step(sim)
	local function put(u, x: number, z: number)
		u.x, u.z, u.goalX, u.goalZ, u.path, u.arrived = x, z, x, z, {}, true
		u.hp, u.maxHp = 100000, 100000
	end
	local hall1, hall2 = townHall(sim, 1), townHall(sim, 2)
	MatchSim.setCommander(sim, 1, hall1.x, hall1.z)
	MatchSim.setCommander(sim, 2, hall2.x, hall2.z)
	put(a, hall1.x, hall1.z)
	put(b, hall2.x, hall2.z)
	beacon.owner, beacon.status, beacon.scoring = 1, "Owned", true
	local seat = sim.seats[1]
	seat.gold, seat.wood = 3000, 3000
	eq(select(2, MatchSim.upgrade(sim, 2, beacon.id, rid())), "notOwner")
	truthy(MatchSim.upgrade(sim, 1, beacon.id, rid()), "fortify starts")
	stepN(sim, RulesConfig.beaconLevels[1].ticks + 1)
	eq(beacon.level, 2, "watchtower built")
	-- Level 2 shoots an enemy squad near the ring.
	local attack = RulesConfig.beaconAttack[2]
	put(b, node.x + beacon.radius + 2, node.z)
	stepN(sim, attack.cooldown + 2)
	truthy(b.hp < 100000, "the beacon shoots the squad")
	-- A lone hero takes the heavy tower damage.
	put(b, hall2.x, hall2.z)
	local hero = sim.seats[2].hero
	hero.hp = hero.maxHp
	beacon.cooldown = 0
	MatchSim.setCommander(sim, 2, node.x + beacon.radius + 2, node.z)
	MatchSim.step(sim)
	local lost = hero.maxHp - hero.hp
	truthy(lost >= attack.damage * RulesConfig.hero.towerMultiplier * 0.5, "a lone hero is hit hard: " .. lost)
	-- A hero alone does not take a fortified beacon, even if it survives the arrows.
	hero.hp = 100000
	MatchSim.setCommander(sim, 2, node.x, node.z)
	stepN(sim, MatchSim.captureNeed(beacon) + 5)
	eq(beacon.owner, 1, "a lone hero cannot capture a fortified beacon")
	eq(beacon.progress, 0, "no capture progress")
	MatchSim.setCommander(sim, 2, hall2.x, hall2.z)
	-- Seat 2 takes it with troops, more slowly: the beacon drops back to level 1.
	local need = MatchSim.captureNeed(beacon)
	eq(need, beacon.captureTicks * RulesConfig.beaconCaptureFactor[2], "a fortified beacon takes longer")
	put(b, node.x, node.z)
	stepN(sim, beacon.captureTicks + 2)
	eq(beacon.owner, 1, "not yet taken after the plain capture time")
	stepN(sim, need - beacon.captureTicks + 5)
	eq(beacon.owner, 2, "captured")
	eq(beacon.level, 1, "a captured beacon loses a level")
end)

test("healing: a squad heals at its camp after a pause, not in the field", function()
	local sim = newSim(32)
	local u = unitsOf(sim, 1)[1]
	local hall = townHall(sim, 1)
	local d = math.sqrt((u.x - hall.x) ^ 2 + (u.z - hall.z) ^ 2)
	truthy(d <= RulesConfig.heal.hallRadius, "the first squad starts at home")
	u.hp = u.maxHp * 0.5
	u.lastHitTick = sim.tick
	stepN(sim, 30)
	eq(u.hp, u.maxHp * 0.5, "no healing right after a hit")
	stepN(sim, RulesConfig.heal.delayTicks + 20)
	truthy(u.hp > u.maxHp * 0.5, "heals at home")
	local fx, fz = MapConfig.forwardOfSeat(1)
	local x, z = hall.x + fx * 120, hall.z + fz * 120
	u.x, u.z, u.goalX, u.goalZ, u.path = x, z, x, z, {}
	u.hp = u.maxHp * 0.5
	u.lastHitTick = -1000
	stepN(sim, 30)
	eq(u.hp, u.maxHp * 0.5, "no healing in the field")
end)

test("influence: beacons pay double in the last minute", function()
	local sim = newSim(33)
	local beacon = nil
	for _, b in sim.beaconList do
		if not b.isCenter then
			beacon = b
			break
		end
	end
	beacon.owner = 1
	beacon.status = "Owned"
	beacon.scoring = true
	for _, u in sim.units do
		u.hp = 0
	end
	MatchSim.step(sim)
	local interval = RulesConfig.payoutIntervalTicks
	sim.tick = (math.floor(RulesConfig.lastMinuteTick / interval) + 1) * interval
	local before = sim.seats[1].score
	stepN(sim, interval)
	eq(sim.seats[1].score - before, beacon.points * RulesConfig.lastMinuteMultiplier, "double influence")
end)

test("orders: move to a point, ownership, bad kinds", function()
	local sim = newSim(10)
	local guard = unitsOf(sim, 1)[1]
	local enemy = unitsOf(sim, 2)[1]
	local ok, err = MatchSim.issueOrder(sim, 1, { enemy.id }, "MoveTo", { x = 0, z = 0 })
	eq(ok, false)
	eq(err, "notOwner")
	local okK, errK = MatchSim.issueOrder(sim, 1, { guard.id }, "Dance" :: any, { x = 0, z = 0 })
	eq(okK, false)
	eq(errK, "badKind")
	local hall = townHall(sim, 1)
	local fx, fz = MapConfig.forwardOfSeat(1)
	local ccx, ccz = MapConfig.cellOf(hall.x + fx * 50 + 20, hall.z + fz * 50)
	local wx, wz = Grid.nearestWalkable(sim.world, ccx, ccz, 12)
	truthy(wx and wz, "open ground ahead of the camp")
	local tx, tz = MapConfig.cellCenter(wx :: number, wz :: number)
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = tx, z = tz }), "move")
	stepN(sim, 200)
	local d = math.sqrt((guard.x - tx) ^ 2 + (guard.z - tz) ^ 2)
	truthy(d < 12, "arrived near the point, distance " .. math.floor(d))
end)

test("orders: stop holds the spot; standing squads strike back, marching squads march on", function()
	local sim = newSim(11)
	local guard = unitsOf(sim, 1)[1]
	local enemy = unitsOf(sim, 2)[1]
	local function place(u, x, z)
		u.x, u.z, u.path = x, z, {}
		u.goalX, u.goalZ, u.arrived, u.moving = x, z, true, false
		u.mode = "Hold"
		u.hp = u.maxHp * 20
	end
	-- Stop: the squad halts where it is and stays there.
	place(guard, 0, 0)
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = -40, z = 0 }), "move")
	stepN(sim, 8)
	truthy(guard.x < -1, "on the way")
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "Hold", nil), "stop")
	local sx, sz = guard.x, guard.z
	stepN(sim, 30)
	eq(guard.mode, "Hold")
	truthy(math.abs(guard.x - sx) + math.abs(guard.z - sz) < 0.5, "stays where it stopped")

	-- An archer out of the guard's sight shoots it: a standing guard strikes back.
	place(guard, 0, 0)
	enemy.unitType = "Ranger"
	place(enemy, 25, 0)
	stepN(sim, 40)
	truthy(guard.hp < guard.maxHp * 20, "the archer hits the guard")
	local d = math.sqrt((guard.x - enemy.x) ^ 2 + (guard.z - enemy.z) ^ 2)
	truthy(d < 15, "the guard closed in on the archer, distance " .. math.floor(d))

	-- A squad on the march does not turn back to an archer shooting from beyond its sight
	-- (a move fights only what comes within RulesConfig.acquireRadius): it gets out of fire.
	place(guard, 0, 0)
	place(enemy, 25, 0)
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = -45, z = 0 }), "retreat")
	stepN(sim, 80)
	truthy(guard.x < -25, "the guard got away, x = " .. math.floor(guard.x))
end)

test("rally: trained squads walk to the rally point; only the owner of a trainer sets it", function()
	local sim = newSim(12)
	local seat = sim.seats[1]
	local barracks = buildNear(sim, 1, "Barracks")
	local house = buildNear(sim, 1, "House")
	seat.gold, seat.wood = 1000, 1000
	local bad, badErr = MatchSim.setRally(sim, 2, barracks.id, 0, 0)
	eq(bad, false)
	eq(badErr, "notOwner")
	local noTrain, noTrainErr = MatchSim.setRally(sim, 1, house.id, 0, 0)
	eq(noTrain, false)
	eq(noTrainErr, "badTarget", "a house trains nothing")
	local hall = townHall(sim, 1)
	local fx, fz = MapConfig.forwardOfSeat(1)
	local ccx, ccz = MapConfig.cellOf(hall.x + fx * 60 - fz * 20, hall.z + fz * 60 + fx * 20)
	local wx, wz = Grid.nearestWalkable(sim.world, ccx, ccz, 12)
	truthy(wx and wz, "open ground for the rally")
	local tx, tz = MapConfig.cellCenter(wx :: number, wz :: number)
	truthy(MatchSim.setRally(sim, 1, barracks.id, tx, tz), "rally set")
	eq(barracks.rallyX, tx)
	local before: { [number]: boolean } = {}
	for _, u in unitsOf(sim, 1) do
		before[u.id] = true
	end
	truthy(MatchSim.train(sim, 1, barracks.id, "Guard", rid()), "queued")
	stepN(sim, RulesConfig.units.Guard.trainTicks + 300)
	local fresh = nil
	for _, u in unitsOf(sim, 1) do
		if not before[u.id] then
			fresh = u
		end
	end
	truthy(fresh, "a guard came out")
	if fresh then
		local d = math.sqrt((fresh.x - tx) ^ 2 + (fresh.z - tz) ^ 2)
		truthy(d < 12, "the new guard stands at the rally point, distance " .. math.floor(d))
	end
	local state = NetCodec.decode(NetCodec.encode(MatchSim.toNetState(sim)))
	for _, b in state.buildings do
		if b.id == barracks.id then
			truthy(math.abs(b.rallyX - tx) < 0.2 and math.abs(b.rallyZ - tz) < 0.2, "rally point goes over the net")
		end
	end
end)

test("veterans: kills earn stars, stars add damage and armor", function()
	local sim = newSim(13)
	local guard = unitsOf(sim, 1)[1]
	local enemy = unitsOf(sim, 2)[1]
	guard.x, guard.z, guard.path, guard.arrived, guard.mode = 0, 0, {}, true, "Hold"
	guard.goalX, guard.goalZ = 0, 0
	guard.hp = guard.maxHp * 50
	local need = RulesConfig.veterancy.killsForRank
	local promoted = 0
	for k = 1, need[2] do
		enemy.x, enemy.z, enemy.path, enemy.arrived, enemy.mode = 6, 0, {}, true, "Hold"
		enemy.goalX, enemy.goalZ = 6, 0
		enemy.hp, enemy.alive = 1, true
		if not sim.unitById[enemy.id] then
			sim.unitById[enemy.id] = enemy
			table.insert(sim.units, enemy)
		end
		for _ = 1, 40 do
			MatchSim.step(sim)
			for _, event in MatchSim.drainEvents(sim) do
				if event.kind == "rankUp" and event.a == guard.id then
					promoted += 1
				end
			end
			if not sim.unitById[enemy.id] then
				break
			end
		end
		eq(guard.kills, k, "kill " .. k .. " counted")
	end
	eq(guard.rank, 2, "two stars")
	eq(promoted, 2, "promoted twice")
	local state = NetCodec.decode(NetCodec.encode(MatchSim.toNetState(sim)))
	for _, s in state.squads do
		if s.id == guard.id then
			eq(s.rank, 2, "rank goes over the net")
		end
	end
end)

-- Ranking and network ------------------------------------------------------------------------------

test("ranking: survivors first, the eliminated by survival time", function()
	local sim = newSim()
	local s = sim.seats
	s[1].score, s[2].score, s[3].score, s[4].score = 5, 30, 50, 10
	s[3].alive, s[3].eliminatedTick = false, 4000
	s[4].alive, s[4].eliminatedTick = false, 5000
	local result = Ranking.compute(s, 7200)
	eq(result.places[1].seatId, 2, "alive with more influence")
	eq(result.places[2].seatId, 1, "alive")
	eq(result.places[3].seatId, 4, "held out longer")
	eq(result.places[4].seatId, 3, "fell first")
end)

test("net: packed state decodes to the same squads, workers and buildings", function()
	local sim = newSim(12)
	stepN(sim, 50)
	local state = MatchSim.toNetState(sim)
	local decoded = NetCodec.decode(NetCodec.encode(state))
	eq(#decoded.squads, #state.squads)
	eq(#decoded.workers, #state.workers)
	eq(#decoded.buildings, #state.buildings)
	for i, b in state.buildings do
		local d = decoded.buildings[i]
		eq(d.id, b.id)
		eq(d.btype, b.btype)
		eq(d.cx, b.cx)
		eq(d.cz, b.cz)
		eq(d.built, b.built)
	end
	for i, w in state.workers do
		local d = decoded.workers[i]
		eq(d.id, w.id)
		truthy(math.abs(d.x - w.x) < 0.11, "worker x")
		eq(d.job, w.job)
	end
	local cells = { 1, 2, 500, 16384 }
	local back = NetCodec.decodeCells(NetCodec.encodeCells(cells))
	for i, c in cells do
		eq(back[i], c, "cell")
	end
end)

-- Camps, repair, order queue, network deltas, path cache -----------------------------------------

-- A walkable spot about `offset` studs east of (x, z).
local function openSpot(sim: Sim, x: number, z: number, offset: number): (number, number)
	local cx, cz = MapConfig.cellOf(x + offset, z)
	local wx, wz = Grid.nearestWalkable(sim.world, cx, cz, 12)
	truthy(wx and wz, "open ground")
	return MapConfig.cellCenter(wx :: number, wz :: number)
end

test("camps: one per sector, cleared for gold, back later stronger with the other reward", function()
	local sim = newSim(21)
	eq(#sim.camps, 4, "camps")
	local camp = sim.camps[1]
	eq(camp.kind, "Gold")
	eq(sim.owner[camp.id], nil, "camps belong to nobody")
	local guard = unitsOf(sim, 1)[1]
	guard.x, guard.z = openSpot(sim, camp.x, camp.z, 8)
	guard.path = {}
	guard.maxHp *= 40
	guard.hp = guard.maxHp
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "Attack", { camp = camp.id }), "attack the camp")
	local reward: Types.SimEvent? = nil
	local struck = false
	for _ = 1, 6000 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "campCleared" and event.a == camp.id then
				reward = event
			elseif event.kind == "attack" and event.a == camp.id then
				struck = true
			end
		end
		if reward or not guard.alive then
			break
		end
	end
	truthy(struck, "the camp fights back")
	truthy(reward, "camp cleared")
	eq(reward and reward.seat, 1, "reward seat")
	eq(reward and reward.amount, RulesConfig.camp.gold, "gold")
	eq(camp.alive, false)
	local oldMax = camp.maxHp
	stepN(sim, RulesConfig.camp.respawnTicks + 2)
	eq(camp.alive, true, "back")
	eq(camp.round, 1, "round")
	eq(camp.kind, "Banner", "the other reward")
	truthy(camp.maxHp > oldMax, "stronger")
end)

test("repair: workers mend a damaged building for wood, not while it is hit", function()
	local sim = newSim(22)
	local house = buildNear(sim, 1, "House")
	local seat = sim.seats[1]
	MatchSim.setGoldWorkers(sim, 1, #workersOf(sim, 1)) -- little wood income meanwhile
	stepN(sim, 5)
	local ok, err = MatchSim.setRepair(sim, 1, house.id, true)
	eq(ok, false)
	eq(err, "full")
	house.hp = math.floor(house.maxHp * 0.4)
	truthy(MatchSim.setRepair(sim, 1, house.id, true), "repair on")
	local okEnemy, errEnemy = MatchSim.setRepair(sim, 2, house.id, true)
	eq(okEnemy, false)
	eq(errEnemy, "notOwner")
	seat.wood = 400
	-- under fire: nothing is mended
	local hpBefore = house.hp
	for _ = 1, 150 do
		house.lastHitTick = sim.tick
		MatchSim.step(sim)
	end
	eq(house.hp, hpBefore, "no repair under fire")
	-- no wood: nothing is mended either
	for _ = 1, 200 do
		seat.wood = 0
		MatchSim.step(sim)
	end
	eq(house.hp, hpBefore, "no repair without wood")
	seat.wood = 400
	local woodBefore = seat.wood
	local repaired = false
	for _ = 1, 4000 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "repaired" and event.a == house.id then
				repaired = true
			end
		end
		if repaired then
			break
		end
	end
	truthy(repaired, "repaired event")
	eq(house.hp, house.maxHp, "full health")
	eq(house.repair, false, "repair switched off")
	truthy(seat.wood < woodBefore + 60, "wood spent (deliveries aside)")
	for _, w in workersOf(sim, 1) do
		truthy(w.state ~= "Repair", "workers back to work")
	end
end)

test("orders: Shift queues waypoints that are walked one after another", function()
	local sim = newSim(23)
	local guard = unitsOf(sim, 1)[1]
	local hall = townHall(sim, 1)
	local fx, fz = MapConfig.forwardOfSeat(1)
	local ax, az = openSpot(sim, hall.x + fx * 40, hall.z + fz * 40, 0)
	local bx, bz = openSpot(sim, hall.x + fx * 40, hall.z + fz * 40, 30)
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = ax, z = az }), "first")
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = bx, z = bz, queued = true }), "queued")
	eq(#guard.orders, 1, "one waypoint waiting")
	local nearA = false
	for _ = 1, 600 do
		MatchSim.step(sim)
		if math.sqrt((guard.x - ax) ^ 2 + (guard.z - az) ^ 2) < 10 then
			nearA = true
		end
		if nearA and #guard.orders == 0 and guard.arrived then
			break
		end
	end
	truthy(nearA, "passed the first point")
	eq(#guard.orders, 0, "queue used up")
	local d = math.sqrt((guard.x - bx) ^ 2 + (guard.z - bz) ^ 2)
	truthy(d < 12, "ended at the second point, distance " .. math.floor(d))
	-- a plain order drops the queue
	MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = ax, z = az })
	MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = bx, z = bz, queued = true })
	MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = ax, z = az })
	eq(#guard.orders, 0, "queue cleared")
end)

test("combat: squads at an enemy Town Hall wear it down", function()
	local sim = newSim(24)
	local hall = townHall(sim, 2)
	for _, u in unitsOf(sim, 2) do
		u.hp = 0
	end
	local ids = {}
	for i, kind in { "Guard", "Ranger", "Rider" } do
		local x, z = openSpot(sim, hall.x, hall.z, 14 + i * 3)
		local u = MatchSim.spawnUnit(sim, sim.seats[1], kind :: any, x, z)
		u.maxHp *= 20 -- the hall shoots back; this test is about the damage dealt
		u.hp = u.maxHp
		table.insert(ids, u.id)
	end
	local before = hall.hp
	truthy(MatchSim.issueOrder(sim, 1, ids, "Attack", { building = hall.id }), "attack the hall")
	stepN(sim, 400)
	truthy(hall.hp < before - 150, string.format("hall lost health: %d -> %d", before, hall.hp))
end)

test("paths: long order paths are cached and reused from the same area", function()
	local sim = newSim(25)
	local guard = unitsOf(sim, 1)[1]
	local tx, tz = openSpot(sim, 0, 0, 0)
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = tx, z = tz }), "first")
	local size = sim.pathCacheSize
	truthy(size >= 1, "cached")
	local firstPath = table.clone(guard.path)
	MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = tx, z = tz })
	eq(sim.pathCacheSize, size, "reused, not searched again")
	eq(#guard.path, #firstPath, "same route")
	-- a new building changes the walls: the cache is dropped
	buildNear(sim, 1, "House")
	MatchSim.issueOrder(sim, 1, { guard.id }, "MoveTo", { x = tx, z = tz })
	eq(sim.pathCacheRev, sim.blockRev, "cache follows the walls")
end)

test("hero: hits the foe in front, sticks to it, every third blow is heavy and cleaves", function()
	local sim = newSim(27)
	driveHero(sim, 1)
	local hero = sim.seats[1].hero
	local seat2 = sim.seats[2]
	-- open ground in the middle: the hero at the origin looks east (+X)
	local ahead = MatchSim.spawnUnit(sim, seat2, "Guard", 4, 0)
	local behind = MatchSim.spawnUnit(sim, seat2, "Guard", -4, 0)
	local beside = MatchSim.spawnUnit(sim, seat2, "Guard", 5.5, 2.5)
	for _, u in { ahead, behind, beside } do
		u.maxHp *= 30
		u.hp = u.maxHp
		u.path = {}
		u.arrived = true
		u.goalX, u.goalZ = u.x, u.z
	end
	hero.maxHp *= 50
	hero.hp = hero.maxHp
	MatchSim.setCommander(sim, 1, 0, 0, 1, 0)
	local blows: { Types.SimEvent } = {}
	local cleaved = false
	for _ = 1, 45 do
		MatchSim.setCommander(sim, 1, 0, 0, 1, 0)
		-- keep the squads in place: this test is about the hero's choice
		for _, u in { ahead, behind, beside } do
			u.path = {}
		end
		MatchSim.step(sim)
		local heavyNow = false
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "attack" and event.a == hero.id then
				if event.b == ahead.id then
					table.insert(blows, event)
					heavyNow = heavyNow or event.text == "heavy"
				elseif event.b == beside.id then
					cleaved = true
				elseif event.b == behind.id then
					error("the hero turned to the foe behind it")
				end
			end
		end
		if heavyNow then
			break
		end
	end
	truthy(#blows >= RulesConfig.hero.comboHits, "blows on the foe ahead: " .. #blows)
	eq(blows[1].text, nil, "first blow is a plain one")
	eq(blows[RulesConfig.hero.comboHits].text, "heavy", "third blow is heavy")
	truthy(blows[RulesConfig.hero.comboHits].amount > blows[1].amount * 1.5, "heavy blow is stronger")
	truthy(cleaved, "the heavy blow cleaves the squad next to the target")
end)

test("camps: workers flee from bandits and the reward follows the damage dealt", function()
	local sim = newSim(28)
	local camp = sim.camps[1]
	local worker = workersOf(sim, 1)[1]
	worker.x, worker.z = openSpot(sim, camp.x, camp.z, 10)
	worker.path = {}
	stepN(sim, 6)
	truthy(worker.fleeUntil > sim.tick, "the worker runs from the camp")
	-- seat 1 did nearly all the work; seat 2 only lands the last blow
	camp.damageBy = { [1] = camp.maxHp - 5 }
	camp.hp = 5
	camp.lastHitTick = sim.tick
	local guard = unitsOf(sim, 2)[1]
	guard.x, guard.z = openSpot(sim, camp.x, camp.z, 6)
	guard.path = {}
	guard.maxHp *= 20
	guard.hp = guard.maxHp
	truthy(MatchSim.issueOrder(sim, 2, { guard.id }, "Attack", { camp = camp.id }), "seat 2 attacks")
	local reward: Types.SimEvent? = nil
	for _ = 1, 300 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "campCleared" and event.a == camp.id then
				reward = event
			end
		end
		if reward then
			break
		end
	end
	truthy(reward, "cleared")
	eq(reward and reward.seat, 1, "the seat that did the most damage is rewarded")
end)

test("repair: nobody is sent while enemy soldiers stand by the building", function()
	local sim = newSim(29)
	local house = buildNear(sim, 1, "House")
	house.hp = math.floor(house.maxHp * 0.5)
	sim.seats[1].wood = 500
	truthy(MatchSim.setRepair(sim, 1, house.id, true), "repair on")
	local enemy = MatchSim.spawnUnit(sim, sim.seats[2], "Guard", openSpot(sim, house.x, house.z, 14))
	for _ = 1, 40 do
		enemy.hp = enemy.maxHp -- the town hall shoots it; it has to stay for the test
		enemy.path = {}
		MatchSim.step(sim)
	end
	for _, w in workersOf(sim, 1) do
		truthy(w.state ~= "Repair", "no repairer under threat")
	end
	enemy.hp = 0
	stepN(sim, 90) -- the hit pause and the workers' own fright pass first
	local repairing = 0
	for _, w in workersOf(sim, 1) do
		if w.state == "Repair" then
			repairing += 1
		end
	end
	truthy(repairing > 0, "repairers come once the enemy is gone")
end)

test("net: delta packets rebuild the same state as full packets", function()
	local sim = newSim(26)
	local enc = NetCodec.newEncodeStream()
	local dec = NetCodec.newDecodeStream()
	-- before a keyframe the client cannot decode deltas
	stepN(sim, 5)
	local early = NetCodec.encodeDelta(NetCodec.newEncodeStream(), MatchSim.toNetState(sim), false)
	eq(NetCodec.decodeDelta(NetCodec.newDecodeStream(), early), nil, "delta without base")
	local first = NetCodec.encodeDelta(enc, MatchSim.toNetState(sim), true)
	truthy(NetCodec.decodeDelta(dec, first), "keyframe decodes")
	local saved = 0
	for round = 1, 30 do
		stepN(sim, 3)
		if round == 10 then
			sim.units[1].hp = 0 -- a squad is gone
		end
		local state = MatchSim.toNetState(sim)
		local packet = NetCodec.encodeDelta(enc, state, false)
		local got = NetCodec.decodeDelta(dec, packet)
		truthy(got, "delta decodes, round " .. round)
		local full = NetCodec.decode(NetCodec.encode(state))
		local g = got :: Types.NetState
		eq(#g.squads, #full.squads, "squads")
		eq(#g.workers, #full.workers, "workers")
		eq(#g.buildings, #full.buildings, "buildings")
		for i, sq in full.squads do
			eq(g.squads[i].id, sq.id, "squad id")
			eq(g.squads[i].hp, sq.hp, "squad hp")
			eq(g.squads[i].x, sq.x, "squad x")
		end
		for i, w in full.workers do
			eq(g.workers[i].id, w.id, "worker id")
			eq(g.workers[i].x, w.x, "worker x")
		end
		for i, b in full.buildings do
			eq(g.buildings[i].hp, b.hp, "building hp")
		end
		eq(#(g.beacons or {}), #(full.beacons or {}), "beacons")
		eq(#(g.camps or {}), #(full.camps or {}), "camps")
		if packet.beacons == nil then
			saved += 1
		end
	end
	truthy(saved > 0, "unchanged beacons are not sent again")
	-- a skipped packet breaks the chain: wait for the next keyframe
	NetCodec.encodeDelta(enc, MatchSim.toNetState(sim), false)
	local after = NetCodec.encodeDelta(enc, MatchSim.toNetState(sim), false)
	eq(NetCodec.decodeDelta(dec, after), nil, "gap -> wait for a keyframe")
end)

-- Smart hero -------------------------------------------------------------------------------------

local function homeSpotOf(sim: Sim, seatId: number): (number, number)
	local base = MapConfig.node(sim.seats[seatId].baseId)
	local fx, fz = MapConfig.forwardOfSeat(seatId)
	return base.x + fx * 20, base.z + fz * 20
end

-- A bot seat with its hero (acts on its own).
local function smartHero(sim: Sim, seatId: number): Types.Hero
	sim.seats[seatId].hasHero = true
	return sim.seats[seatId].hero
end

test("smart hero: a hurt hero goes home, heals and goes back to work", function()
	local sim = newSim(51)
	local seat = sim.seats[1]
	local hero = smartHero(sim, 1)
	local homeX, homeZ = homeSpotOf(sim, 1)
	-- 40 studs out towards the middle (on a free cell), badly hurt
	local d = math.sqrt(homeX * homeX + homeZ * homeZ)
	local sx, sz = homeX - homeX / d * 40, homeZ - homeZ / d * 40
	local ncx, ncz = Grid.nearestWalkable(sim.world, MapConfig.cellOf(sx, sz))
	if ncx and ncz then
		sx, sz = MapConfig.cellCenter(ncx, ncz)
	end
	seat.commanderX, seat.commanderZ = sx, sz
	hero.hp = hero.maxHp * 0.3
	stepN(sim, RulesConfig.hero.brain.thinkTicks + 1)
	eq(hero.task, "Heal", "a hurt hero heads home")
	local start = math.sqrt((seat.commanderX - homeX) ^ 2 + (seat.commanderZ - homeZ) ^ 2)
	stepN(sim, 60)
	local later = math.sqrt((seat.commanderX - homeX) ^ 2 + (seat.commanderZ - homeZ) ^ 2)
	truthy(later < start - 10, string.format("walks home: %.1f -> %.1f", start, later))
	stepN(sim, 400)
	truthy(hero.hp >= hero.maxHp * RulesConfig.hero.brain.healedAt, "healed at home: " .. hero.hp)
	truthy(hero.task ~= "Heal", "back to work: " .. tostring(hero.task))
end)

test("smart hero: defends its Town Hall", function()
	local sim = newSim(52)
	local hero = smartHero(sim, 1)
	local hall = townHall(sim, 1)
	local fx, fz = MapConfig.forwardOfSeat(1)
	local raider =
		MatchSim.spawnUnit(sim, sim.seats[2], "Guard", hall.x + fx * 30 + fz * 12, hall.z + fz * 30 - fx * 12)
	raider.hp = raider.maxHp * 20
	raider.maxHp = raider.hp
	local blows = 0
	local seenDefend = false
	for _ = 1, 120 do
		raider.path, raider.moving = {}, false
		MatchSim.step(sim)
		seenDefend = seenDefend or hero.task == "Defend"
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "attack" and event.a == hero.id then
				blows += 1
			end
		end
	end
	truthy(seenDefend, "the hero turns to defend")
	truthy(blows > 0, "the hero strikes the raider")
end)

test("smart hero: walks with its army in the field, a little behind it", function()
	local sim = newSim(53)
	local seat = sim.seats[1]
	local hero = smartHero(sim, 1)
	local homeX, homeZ = homeSpotOf(sim, 1)
	local guard = unitsOf(sim, 1)[1]
	-- halfway between home and the middle
	local gx, gz = homeX * 0.55, homeZ * 0.55
	guard.x, guard.z, guard.path = gx, gz, {}
	guard.goalX, guard.goalZ, guard.arrived, guard.moving = gx, gz, true, false
	guard.mode = "Hold"
	stepN(sim, 200)
	eq(hero.task, "Army", "with the army")
	local d = math.sqrt((seat.commanderX - guard.x) ^ 2 + (seat.commanderZ - guard.z) ^ 2)
	truthy(d <= RulesConfig.hero.brain.behind + 6, "close to its squad: " .. d)
	local toHomeHero = math.sqrt((seat.commanderX - homeX) ^ 2 + (seat.commanderZ - homeZ) ^ 2)
	local toHomeGuard = math.sqrt((guard.x - homeX) ^ 2 + (guard.z - homeZ) ^ 2)
	truthy(toHomeHero < toHomeGuard, "a little behind it")
end)

test("smart hero: never fights alone under enemy towers, does with an escort", function()
	local sim = newSim(54)
	local seat = sim.seats[1]
	local hero = smartHero(sim, 1)
	hero.maxHp *= 100
	hero.hp = hero.maxHp
	local foe = unitsOf(sim, 2)[1]
	local hall2 = townHall(sim, 2)
	-- the foe stands right under its Town Hall; the hero is close enough to see it
	local fx, fz = MapConfig.forwardOfSeat(2)
	foe.x, foe.z = hall2.x + fx * 16, hall2.z + fz * 16
	foe.path, foe.moving, foe.goalX, foe.goalZ, foe.arrived = {}, false, foe.x, foe.z, true
	seat.commanderX, seat.commanderZ = foe.x + fx * 18, foe.z + fz * 18
	hero.goalX = nil
	MatchSim.step(sim)
	truthy(hero.task ~= "Fight", "no lone attack under the hall: " .. tostring(hero.task))
	-- an own squad next to the foe draws the arrows: now the hero joins in
	local guard = unitsOf(sim, 1)[1]
	guard.x, guard.z = foe.x + fx * 4, foe.z + fz * 4
	guard.path, guard.moving, guard.goalX, guard.goalZ, guard.arrived = {}, false, guard.x, guard.z, true
	guard.mode = "Hold"
	seat.commanderX, seat.commanderZ = foe.x + fx * 18, foe.z + fz * 18
	hero.goalX = nil
	MatchSim.step(sim)
	eq(hero.task, "Fight", "with an escort it fights")
end)

test("9t: the general joins the storm of an enemy building instead of watching", function()
	local sim = newSim(55)
	local seat = sim.seats[1]
	local hero = smartHero(sim, 1)
	hero.maxHp *= 100
	hero.hp = hero.maxHp
	for _, u in unitsOf(sim, 2) do
		u.hp = 0
	end
	local house = buildNear(sim, 2, "House")
	house.hp = house.maxHp
	-- own squads hit the house; the general stands a little behind them
	local fx, fz = MapConfig.forwardOfSeat(2)
	local guard = unitsOf(sim, 1)[1]
	guard.hp = guard.maxHp * 50
	guard.x, guard.z = house.x + fx * 8, house.z + fz * 8
	guard.path, guard.moving = {}, false
	truthy(MatchSim.issueOrder(sim, 1, { guard.id }, "Attack", { building = house.id }), "attack order")
	seat.commanderX, seat.commanderZ = house.x + fx * 20, house.z + fz * 20
	hero.goalX = nil
	local hpBefore = house.hp
	local fought = false
	for _ = 1, 200 do
		MatchSim.step(sim)
		if hero.task == "Fight" then
			fought = true
		end
	end
	truthy(fought, "the general goes to fight: " .. tostring(hero.task))
	local reach = Grid.distanceToRect(seat.commanderX, seat.commanderZ, house.cx, house.cz, house.size)
	truthy(not house.alive or reach <= RulesConfig.hero.range + 1, "at the wall: " .. reach)
	truthy(not house.alive or house.hp < hpBefore, "the house is hit")
end)

test("9u: attack orders show a target lock; a click on a building's roof picks the building", function()
	local fs = require("@lune/fs")
	local marks = fs.readFile("src/client/arena/AttackMarks.luau")
	for _, needle in
		{
			"function AttackMarks.flash",
			"function AttackMarks.setHover",
			"function AttackMarks.update",
			"function AttackMarks.clear",
			"icon_swords",
			"mySquads",
		}
	do
		assert(string.find(marks, needle, 1, true), "AttackMarks lacks " .. needle)
	end
	local controller = fs.readFile("src/client/arena/Controller.luau")
	assert(string.find(controller, "AttackMarks.flash(key)", 1, true), "the attack order flashes its target")
	assert(not string.find(controller, "markAttack", 1, true), "the old squad-only blink is gone")
	local input = fs.readFile("src/client/arena/InputController.luau")
	for _, needle in
		{ "FB_Buildings", "Workspace:Raycast", "unitNear", "AttackMarks.setHover", "function InputController.update" }
	do
		assert(string.find(input, needle, 1, true), "InputController lacks " .. needle)
	end
	local boot = fs.readFile("src/client/arena/ArenaBootstrap.client.luau")
	for _, needle in
		{
			'{ "AttackMarks", AttackMarks.update }',
			'{ "InputController", InputController.update }',
			"AttackMarks.clear()",
		}
	do
		assert(string.find(boot, needle, 1, true), "ArenaBootstrap lacks " .. needle)
	end
	-- building models are named <type><id>: the roof click finds the id
	local bv = fs.readFile("src/client/arena/BuildingView.luau")
	assert(string.find(bv, "model.Name = b.btype .. b.id", 1, true), "building models keep the id in the name")
	-- no beacon id can be read as an attack target ("B<number>" / "N<number>" / "U<number>")
	for _, map in MapConfig.maps do
		for _, node in map.nodes do
			local kind = string.sub(node.id, 1, 1)
			local num = tonumber(string.sub(node.id, 2))
			assert(
				not ((kind == "B" or kind == "N" or kind == "U") and num),
				"node id looks like a target: " .. node.id
			)
		end
	end
end)

test("9t: an attack order on an enemy squad hunts it down; rams only walk along", function()
	local sim = newSim(56)
	local guards = unitsOf(sim, 1)
	local prey = unitsOf(sim, 2)[1]
	for i, u in unitsOf(sim, 2) do
		if i > 1 then
			u.hp = 0
		end
	end
	-- the prey stands in the open, far beyond the squad's own sight
	local hall1 = townHall(sim, 1)
	local fx, fz = MapConfig.forwardOfSeat(1)
	prey.x, prey.z = hall1.x + fx * 70, hall1.z + fz * 70
	prey.path, prey.moving, prey.goalX, prey.goalZ, prey.arrived = {}, false, prey.x, prey.z, true
	prey.mode = "Hold"
	local hunter = guards[1]
	hunter.hp = hunter.maxHp * 20
	hunter.x, hunter.z = hall1.x + fx * 20, hall1.z + fz * 20
	hunter.path = {}
	truthy(
		(hunter.x - prey.x) ^ 2 + (hunter.z - prey.z) ^ 2 > RulesConfig.acquireRadius ^ 2,
		"the prey is out of sight"
	)
	-- not an own squad, not a fallen one
	local ok, err = MatchSim.issueOrder(sim, 1, { hunter.id }, "Attack", { unit = hunter.id })
	eq(ok, false, "an own squad is no target")
	eq(err, "badTarget")
	truthy(MatchSim.issueOrder(sim, 1, { hunter.id }, "Attack", { unit = prey.id }), "attack the squad")
	eq(hunter.mode, "Attack")
	eq(hunter.attackBuilding, prey.id, "the prey is the target")
	local killed = false
	for _ = 1, 1500 do
		MatchSim.step(sim)
		if prey.hp <= 0 or not prey.alive then
			killed = true
			break
		end
	end
	truthy(killed, "the prey falls")
	stepN(sim, 2)
	eq(hunter.attackBuilding, nil, "the order ends with it")
	truthy(hunter.mode ~= "Attack", "and the squad stands: " .. tostring(hunter.mode))
	ok, err = MatchSim.issueOrder(sim, 1, { hunter.id }, "Attack", { unit = prey.id })
	eq(ok, false, "a fallen squad is no target")
	-- a ram sent at a squad walks there instead (it cannot fight squads)
	local seat1 = sim.seats[1]
	local ram = MatchSim.spawnUnit(sim, seat1, "Ram", hunter.x, hunter.z)
	local other = MatchSim.spawnUnit(sim, sim.seats[2], "Guard", hunter.x + fx * 40, hunter.z + fz * 40)
	truthy(MatchSim.issueOrder(sim, 1, { ram.id, hunter.id }, "Attack", { unit = other.id }), "mixed order")
	eq(ram.mode, "MoveTo", "the ram walks")
	eq(hunter.mode, "Attack", "the guard attacks")
	-- the net state names the target, the client draws its route from it
	local state = MatchSim.toNetState(sim)
	local found = false
	for _, sq in state.squads do
		if sq.id == hunter.id then
			found = sq.target == "U" .. other.id
		end
	end
	truthy(found, "target U<id> in the net state")
end)

test("smart hero: the player takes the hero over and lets it go again", function()
	local sim = newSim(55)
	driveHero(sim, 1)
	local seat = sim.seats[1]
	local homeX, homeZ = homeSpotOf(sim, 1)
	MatchSim.setCommander(sim, 1, homeX + 3, homeZ)
	eq(seat.commanderX, homeX + 3, "a driven hero follows the avatar")
	stepN(sim, 6)
	eq(seat.hero.task, nil, "no task while driven")
	local ok = MatchSim.setHeroAuto(sim, 1, true)
	truthy(ok, "let go")
	MatchSim.setCommander(sim, 1, homeX + 30, homeZ)
	truthy(seat.commanderX ~= homeX + 30, "the avatar no longer moves a hero acting on its own")
	stepN(sim, 6)
	truthy(seat.hero.task ~= nil, "the hero has a task")
	local state = MatchSim.toNetState(sim)
	eq(state.seats[1].hero and state.seats[1].hero.auto, true, "the client is told")
	eq(MatchSim.setHeroAuto(sim, 1, "yes"), false, "bad value refused")
end)

-- Modes: 2 v 2, gifts, seats taken over, bot names and levels -------------------------------------

test("modes: quick FFA by default, 2 v 2 puts N+E against S+W", function()
	local ffa = newSim()
	eq(ffa.mode.id, ModeConfig.defaultMode)
	eq(ffa.matchTicks, RulesConfig.matchTicks, "12 minutes")
	truthy(MatchSim.isFoe(ffa, 1, 2), "FFA: everyone is a foe")
	eq(MatchSim.isAlly(ffa, 1, 2), false)
	local sim = teamSim()
	eq(sim.mode.id, "quick_2v2")
	eq(sim.seats[1].team, sim.seats[2].team, "N and E together")
	eq(sim.seats[3].team, sim.seats[4].team, "S and W together")
	truthy(sim.seats[1].team ~= sim.seats[3].team, "two teams")
	truthy(MatchSim.isAlly(sim, 1, 2), "ally")
	eq(MatchSim.isFoe(sim, 1, 2), false)
	truthy(MatchSim.isFoe(sim, 2, 3), "foe")
	eq(MatchSim.isAlly(sim, 1, 1), false, "a seat is not its own ally")
	eq(sim.matchTicks, ModeConfig.get("quick_2v2").matchTicks)
	eq(MatchSim.aliveTeams(sim), 2)
	eq(ModeConfig.get("nonsense").id, ModeConfig.defaultMode, "unknown mode -> default")
	for _, id in ModeConfig.queueOrder do
		truthy(ModeConfig.get(id).queueable, id .. " queueable")
		truthy(ModeConfig.isMode(id), id)
		truthy(Locale.has("ru", "mode." .. id), id .. " has a name")
	end
end)

test("modes: allies do not fight, foes do", function()
	local sim = teamSim(33)
	local c = MapConfig.node("C")
	local x, z = openSpot(sim, c.x, c.z, 0)
	local a = MatchSim.spawnUnit(sim, sim.seats[1], "Guard", x, z)
	local b = MatchSim.spawnUnit(sim, sim.seats[2], "Guard", openSpot(sim, x, z, 3))
	stepN(sim, 60)
	eq(a.hp, a.maxHp, "seat 1 untouched by its ally")
	eq(b.hp, b.maxHp, "seat 2 untouched by its ally")
	local foe = MatchSim.spawnUnit(sim, sim.seats[3], "Guard", openSpot(sim, x, z, -3))
	stepN(sim, 60)
	truthy(a.hp < a.maxHp or b.hp < b.maxHp or foe.hp < foe.maxHp, "a fight with the foe")
	-- an ally's Town Hall does not shoot, a foe's does
	local hall = townHall(sim, 1)
	local guest = MatchSim.spawnUnit(sim, sim.seats[2], "Guard", openSpot(sim, hall.x, hall.z, 14))
	for _ = 1, 40 do
		guest.path = {}
		MatchSim.step(sim)
	end
	eq(guest.hp, guest.maxHp, "the allied hall holds fire")
	local ok, err = MatchSim.issueOrder(sim, 2, { guest.id }, "Attack", { building = hall.id })
	eq(ok, false, "no attack order on an ally's building")
	truthy(err ~= nil, "refused: " .. tostring(err))
end)

test("modes: allies on one beacon capture it together, foes contest it", function()
	local function setup(sim: Sim, other: number)
		local beacon = sim.beacons.O_NE
		local node = MapConfig.node(beacon.id)
		local x, z = openSpot(sim, node.x, node.z, 0)
		local a = MatchSim.spawnUnit(sim, sim.seats[1], "Guard", x, z)
		local b = MatchSim.spawnUnit(sim, sim.seats[other], "Guard", openSpot(sim, x, z, 2))
		for _ = 1, 30 do
			a.hp, b.hp = a.maxHp, b.maxHp
			a.path, b.path = {}, {}
			MatchSim.step(sim)
		end
		return beacon
	end
	local team = setup(teamSim(34), 2)
	eq(team.status, "Capturing", "allies are one side")
	truthy(team.progress > 0, "progress")
	local ffa = setup(newSim(34), 2)
	eq(ffa.status, "Contested", "in FFA the two seats fight over it")
end)

test("modes: the rear beacon pays half the influence in 2 v 2, full gold", function()
	local function earn(sim: Sim): number
		local beacon = sim.beacons.O_NE
		beacon.owner, beacon.status, beacon.scoring = 1, "Owned", true
		local before = sim.seats[1].stats.sidePoints
		stepN(sim, RulesConfig.payoutIntervalTicks * 4)
		return sim.seats[1].stats.sidePoints - before
	end
	local team, ffa = teamSim(35), newSim(35)
	truthy(team.beacons.O_NE.rear, "O_NE lies between N and E")
	truthy(team.beacons.O_SW.rear, "O_SW lies between S and W")
	eq(team.beacons.O_SE.rear, false, "O_SE is a front beacon")
	eq(ffa.beacons.O_NE.rear, false, "no rear beacons in FFA")
	local half = earn(team)
	local full = earn(ffa)
	truthy(full > 0, "the beacon pays")
	eq(half * 2, full, "half the influence")
end)

test("modes: 2 v 2 ends when one team is down; allies share the place", function()
	local sim = teamSim(36)
	sim.seats[3].alive, sim.seats[3].eliminatedTick = false, 1
	MatchSim.step(sim)
	eq(sim.phase, "Running", "one of two still stands")
	sim.seats[4].alive, sim.seats[4].eliminatedTick = false, 2
	MatchSim.step(sim)
	eq(sim.phase, "Finished", "the team is down")
	local result = sim.result :: Types.MatchResult
	local placeOf = {}
	for _, row in result.places do
		placeOf[row.seatId] = row.place
	end
	eq(placeOf[1], 1)
	eq(placeOf[2], 1, "the ally wins too")
	eq(placeOf[3], 2)
	eq(placeOf[4], 2)
	local ffa = newSim(36)
	ffa.seats[3].alive, ffa.seats[3].eliminatedTick = false, 1
	ffa.seats[4].alive, ffa.seats[4].eliminatedTick = false, 2
	MatchSim.step(ffa)
	eq(ffa.phase, "Running", "FFA goes on with two seats")
end)

test("ranking: teams sum influence; every seat takes its team's place", function()
	local sim = teamSim()
	local s = sim.seats
	s[1].score, s[2].score, s[3].score, s[4].score = 10, 10, 40, 1 -- 20 vs 41
	local result = Ranking.compute(s, 7200, true)
	eq(#result.places, 4)
	eq(result.places[1].team, s[3].team, "the better team is listed first")
	eq(result.places[2].team, s[3].team)
	for _, row in result.places do
		eq(row.place, if row.team == s[3].team then 1 else 2, "place of seat " .. row.seatId)
	end
	s[3].alive, s[3].eliminatedTick = false, 500
	s[4].alive, s[4].eliminatedTick = false, 900
	local after = Ranking.compute(s, 7200, true)
	for _, row in after.places do
		eq(row.place, if row.team == s[1].team then 1 else 2, "standing team first: " .. row.seatId)
	end
end)

test("gifts: 100 gold or wood to an ally, with a cooldown; not to foes, not in FFA", function()
	local sim = teamSim(37)
	local me, ally = sim.seats[1], sim.seats[2]
	me.gold, me.wood, ally.gold = 500, 500, 0
	local ok, err = MatchSim.gift(sim, 1, 2, "gold", rid())
	truthy(ok, "gift: " .. tostring(err))
	eq(me.gold, 500 - RulesConfig.gift.amount)
	eq(ally.gold, RulesConfig.gift.amount)
	local events = MatchSim.drainEvents(sim)
	local seen = false
	for _, e in events do
		if e.kind == "gift" then
			seen = true
			eq(e.seat, 1)
			eq(e.b, 2)
			eq(e.text, "gold")
		end
	end
	truthy(seen, "gift event")
	eq(select(2, MatchSim.gift(sim, 1, 2, "wood", rid())), "cooldown")
	eq(select(2, MatchSim.gift(sim, 1, 3, "wood", rid())), "badTarget", "not to a foe")
	eq(select(2, MatchSim.gift(sim, 1, 1, "wood", rid())), "badTarget", "not to oneself")
	eq(select(2, MatchSim.gift(sim, 1, 2, "stone", rid())), "badRequest")
	stepN(sim, RulesConfig.gift.cooldownTicks)
	truthy(MatchSim.gift(sim, 1, 2, "wood", rid()), "after the cooldown")
	stepN(sim, RulesConfig.gift.cooldownTicks)
	me.gold = 10
	eq(select(2, MatchSim.gift(sim, 1, 2, "gold", rid())), "resources")
	local ffa = newSim(37)
	ffa.seats[1].gold = 500
	eq(select(2, MatchSim.gift(ffa, 1, 2, "gold", rid())), "badTarget", "no allies in FFA")
end)

test("talk: fixed phrases only, with a cooldown; everyone sees them", function()
	local sim = newSim(41)
	truthy(MatchSim.say(sim, 1, "hello", rid()), "hello")
	local events = MatchSim.drainEvents(sim)
	eq(#events, 1)
	eq(events[1].kind, "say")
	eq(events[1].seat, 1)
	eq(events[1].text, "hello")
	eq(select(2, MatchSim.say(sim, 1, "gg", rid())), "cooldown")
	eq(select(2, MatchSim.say(sim, 2, "free text", rid())), "badRequest", "no free text")
	eq(select(2, MatchSim.say(sim, 2, 5, rid())), "badRequest")
	stepN(sim, RulesConfig.talk.cooldownTicks)
	truthy(MatchSim.say(sim, 1, "gg", rid()), "after the cooldown")
end)

test("signals: team modes only, a point on the map, a cooldown", function()
	local ffa = newSim(42)
	eq(select(2, MatchSim.signal(ffa, 1, "attack", 0, 0, rid())), "badTarget", "no allies in FFA")
	local sim = teamSim(42)
	truthy(MatchSim.signal(sim, 1, "attack", 10, 9999, rid()), "attack")
	local signal = sim.seats[1].signal :: any
	eq(signal.kind, "attack")
	eq(signal.z, MapConfig.halfSize, "clamped to the map")
	local events = MatchSim.drainEvents(sim)
	eq(events[1].kind, "signal")
	eq(events[1].x, 10)
	eq(select(2, MatchSim.signal(sim, 1, "help", 0, 0, rid())), "cooldown")
	eq(select(2, MatchSim.signal(sim, 2, "dance", 0, 0, rid())), "badRequest")
	eq(select(2, MatchSim.signal(sim, 2, "help", 0 / 0, 0, rid())), "badRequest", "NaN")
end)

test("signals: an ally bot answers, its squads head to the marked point", function()
	local sim = teamSim(43)
	local brain = BotBrain.new(2, "Boom", 43, 0)
	local hall = townHall(sim, 2)
	local guard = unitsOf(sim, 2)[1]
	truthy(guard, "the bot has a guard")
	-- a point between the bot's camp and the center
	local px, pz = hall.x * 0.6, hall.z * 0.6
	local before = math.sqrt((guard.x - px) ^ 2 + (guard.z - pz) ^ 2)
	truthy(MatchSim.signal(sim, 1, "defend", px, pz, rid()), "signal")
	local answered = false
	for _ = 1, 400 do
		BotBrain.think(brain, sim)
		MatchSim.step(sim)
		for _, e in MatchSim.drainEvents(sim) do
			if e.kind == "say" and e.seat == 2 then
				eq(e.text, "ok")
				answered = true
			end
		end
	end
	truthy(answered, "the bot says ok")
	local after = math.sqrt((guard.x - px) ^ 2 + (guard.z - pz) ^ 2)
	truthy(after < 20 and after < before, string.format("guard went to the point: %.1f -> %.1f", before, after))
	-- an enemy bot ignores it
	local foe = BotBrain.new(3, "Boom", 43, sim.tick)
	sim.seats[1].signalReadyTick = 0
	truthy(MatchSim.signal(sim, 1, "attack", px, pz, rid()), "second signal")
	for _ = 1, 60 do
		BotBrain.think(foe, sim)
		MatchSim.step(sim)
		for _, e in MatchSim.drainEvents(sim) do
			truthy(not (e.kind == "say" and e.seat == 3), "a foe does not answer")
		end
	end
end)

test("join in progress: a player takes a bot's seat, the feed shows it", function()
	local sim = newSim(38)
	stepN(sim, 50)
	MatchSim.drainEvents(sim)
	truthy(MatchSim.claimSeat(sim, 2, 777, "Newcomer"), "claimed")
	local seat = sim.seats[2]
	eq(seat.mode, "Human")
	eq(seat.userId, 777)
	eq(seat.name, "Newcomer")
	local left, joined = false, false
	for _, e in MatchSim.drainEvents(sim) do
		if e.kind == "seatLeft" and e.seat == 2 then
			left = true
		elseif e.kind == "seatJoined" and e.seat == 2 and e.text == "Newcomer" then
			joined = true
		end
	end
	truthy(left and joined, "seatLeft + seatJoined")
	eq(MatchSim.claimSeat(sim, 2, 778, "Late"), false, "a human seat is not taken")
	sim.seats[3].alive = false
	eq(MatchSim.claimSeat(sim, 3, 779, "Late"), false, "nor a fallen one")
end)

test("quests and career count only what the player did, not the takeover bot", function()
	local sim = newSim(39)
	MatchSim.setSeatMode(sim, 1, "Human")
	local seat = sim.seats[1]
	-- the player plays: 3 kills, 10 influence
	seat.stats.kills, seat.score = 3, 10
	eq(MatchSim.ownStats(seat).kills, 3)
	-- the player drops, a bot drives: +5 kills, +20 influence
	MatchSim.setSeatMode(sim, 1, "TakeoverBot")
	seat.stats.kills, seat.score = 8, 30
	eq(MatchSim.ownStats(seat).kills, 3, "the bot's kills are not the player's")
	eq(MatchSim.ownStats(seat).score, 10)
	-- the player is back: +2 kills, +5 influence
	MatchSim.setSeatMode(sim, 1, "Human")
	seat.stats.kills, seat.score = 10, 35
	local own = MatchSim.ownStats(seat)
	eq(own.kills, 5, "3 before + 2 after the return")
	eq(own.score, 15)
	eq(own.captures, 0)
	-- a player who arrives late: what the bot did before they came is not theirs
	local late = MatchSim.new({ matchId = "late", seed = 2, seats = seats() })
	MatchSim.setSeatMode(late, 2, "TakeoverBot")
	local s2 = late.seats[2]
	s2.stats.captures, s2.stats.built = 2, 4
	MatchSim.setSeatMode(late, 2, "Human")
	s2.stats.captures = 3
	eq(MatchSim.ownStats(s2).captures, 1)
	eq(MatchSim.ownStats(s2).built, 0)
	-- a newcomer takes a bot's seat: the bot's deeds stay the bot's
	local s3 = late.seats[3]
	s3.stats.kills, s3.score = 7, 40
	truthy(MatchSim.claimSeat(late, 3, 900, "Newcomer"))
	s3.stats.kills, s3.score = 9, 45
	eq(MatchSim.ownStats(s3).kills, 2)
	eq(MatchSim.ownStats(s3).score, 5)
end)

test("crystal pickup: two allies around it share the progress", function()
	local sim = teamSim(5)
	-- the ally's unit is met first; when it falls, the other ally's unit carries on
	local ally = MatchSim.spawnUnit(sim, sim.seats[2], "Guard", 3, 0)
	MatchSim.spawnUnit(sim, sim.seats[1], "Guard", -3, 0)
	sim.cargo = {
		index = 1,
		x = 0,
		z = 0,
		spawnTick = sim.tick,
		expireTick = sim.tick + 100000,
		carrier = nil,
		pickupSeat = nil,
		pickupProgress = 0,
		lockedUntil = 0,
	}
	local steps = 0
	while sim.cargo and not sim.cargo.carrier and steps < 40 do
		if steps == 4 then
			ally.hp = 0
		end
		MatchSim.step(sim)
		steps += 1
	end
	truthy(sim.cargo and sim.cargo.carrier, "picked up")
	truthy(steps <= RulesConfig.cargoPickupTicks + 1, "no restart when the ally fell: " .. steps .. " ticks")
	eq(sim.teamOf[sim.unitById[sim.cargo.carrier].seat], sim.teamOf[1])
end)

test("bot names: valid Roblox usernames, all different, same seed -> same names", function()
	local names = BotNames.generate(Rng.new(5), 500)
	eq(#names, 500)
	local seen: { [string]: boolean } = {}
	for _, name in names do
		truthy(BotNames.isValid(name), "valid: " .. name)
		truthy(not seen[string.lower(name)], "unique: " .. name)
		seen[string.lower(name)] = true
	end
	local again = BotNames.generate(Rng.new(5), 20)
	for i = 1, 20 do
		eq(again[i], names[i], "deterministic")
	end
	local taken = { [string.lower(names[1])] = true }
	for _, name in BotNames.generate(Rng.new(5), 20, taken) do
		truthy(name ~= names[1], "taken names are skipped")
	end
	for _, bad in { "ab", "a__b", "_abc", "abc_", "has space", "abcdefghijklmnopqrstu" } do
		eq(BotNames.isValid(bad), false, bad)
	end
end)

test("bot levels: a Warlord thinks faster and keeps more workers than a Recruit", function()
	local low = BotBrain.new(1, "Boom", 1, 0, "Recruit") :: any
	local high = BotBrain.new(1, "Boom", 1, 0, "Warlord") :: any
	local default = BotBrain.new(1, "Boom", 1, 0) :: any
	truthy(high.cfg.think < low.cfg.think, "think interval")
	truthy(high.workerTarget > low.workerTarget, "workers")
	eq(default.level, RulesConfig.defaultBotLevel)
	for _, level in RulesConfig.botLevelOrder do
		truthy(RulesConfig.botLevels[level], "config for " .. level)
	end
	-- 8c: each level up thinks at least as often, keeps at least as many workers and goes out
	-- in groups at least as big (measured with scripts/balance.py levels)
	local order = RulesConfig.botLevelOrder
	for i = 2, #order do
		local a, b = RulesConfig.botLevels[order[i - 1]], RulesConfig.botLevels[order[i]]
		truthy(b.think <= a.think, order[i] .. " thinks as often")
		truthy(b.workers >= a.workers, order[i] .. " workers")
		truthy(b.group >= a.group, order[i] .. " group")
		truthy(b.rating > a.rating, order[i] .. " rating")
	end
	local recruit = RulesConfig.botLevels.Recruit
	eq(recruit.research, false, "a Recruit does not research")
	eq(recruit.retreat, false, "a Recruit does not pull wounded squads back")
	eq(recruit.group, 1, "a Recruit sends squads out one by one")
end)

test("8d: error reports group by message, keep no names and stay small", function()
	-- names come out of instance paths and of the sender's own name
	local text = "Players.CoolKid42.PlayerGui.FB_Hud.Script:12: attempt to index nil (CoolKid42)"
	local clean = Reports.scrub(text, { "CoolKid42" })
	truthy(not string.find(clean, "CoolKid42", 1, true), "no name left: " .. clean)
	truthy(string.find(clean, "Players.<player>.PlayerGui", 1, true) ~= nil, "path kept")
	-- a name with pattern characters is cut as plain text
	eq(Reports.scrub("hi a.b-c%d", { "a.b-c%d" }), "hi <player>")
	-- the same error on another line or with another number is one entry
	local t0 = 1_800_000_000
	local a = Reports.seen("client", "arena", "Hud:120: bad 5", "stack", t0, 40, nil)
	local b = Reports.seen("client", "arena", "Hud:131: bad 7", "", t0 + 30, 41, nil)
	truthy(a and b, "both seen")
	eq((a :: any).key, (b :: any).key, "numbers do not split an error")
	eq(Reports.seen("server", "arena", "", "", t0, 1, nil), nil, "an empty message is nothing")
	eq(Reports.seen("server", "arena", 5, "", t0, 1, nil), nil, "a non-string is nothing")
	local batch = {}
	Reports.addToBatch(batch, a :: any)
	Reports.addToBatch(batch, b :: any)
	local entry = batch[(a :: any).key]
	eq(entry.n, 2)
	eq(entry.ver, 41, "the newest version")
	-- merging into the stored day adds counts and keeps the first time
	local day = Reports.mergeErrors(nil, batch)
	day = Reports.mergeErrors(day, { [(a :: any).key] = table.clone(entry) })
	eq(day.entries[(a :: any).key].n, 4)
	eq(day.entries[(a :: any).key].first, t0)
	-- the cap drops the rarest errors
	local many = {}
	for i = 1, Reports.maxEntries + 10 do
		-- letters, not digits: digits do not split errors
		local word = string.char(97 + i % 26) .. string.char(97 + (i // 26) % 26)
		local e = Reports.seen("server", "lobby", "error kind " .. word, "", t0 + i, 1, nil) :: any
		e.entry.n = if i <= 10 then 1 else 5
		many[e.key] = e.entry
	end
	local capped = Reports.mergeErrors(nil, many)
	local count, rare = 0, 0
	for _, e in capped.entries do
		count += 1
		if e.n == 1 then
			rare += 1
		end
	end
	eq(count, Reports.maxEntries)
	eq(rare, 0, "the rarest went first")
	-- long text is cut on a character boundary
	local long = string.rep("я", 400)
	local cut = Reports.cut(long, 301)
	truthy(utf8.len(cut) ~= nil and #cut <= 301, "valid UTF-8 after the cut")
	-- the day keys
	eq(Reports.day(0), "1970-01-01")
	eq(Reports.errorKey(86400 * 365), "errors:1971-01-01")
	eq(string.sub(Reports.feedbackKey(t0), 1, 9), "feedback:")
end)

test("8d: feedback text is tidied, short or broken text refused, old messages go first", function()
	eq(Reports.cleanFeedback("  hi  "), nil, "too short")
	eq(Reports.cleanFeedback(42), nil)
	eq(Reports.cleanFeedback("ok \0\7 fine\n\n\nnext   line  "), "ok fine\nnext line")
	eq(Reports.cleanFeedback("\255\254 bad bytes"), nil, "broken UTF-8")
	local long = Reports.cleanFeedback(string.rep("слово ", 200)) :: string
	truthy(#long <= Reports.maxFeedbackText and utf8.len(long) ~= nil, "cut and valid")
	local items = {}
	for i = 1, Reports.maxFeedback + 5 do
		table.insert(items, { u = i, t = "text " .. i, kind = "bug", at = i, place = "lobby", ver = 1 })
	end
	local day = Reports.mergeFeedback(nil, items)
	eq(#day.items, Reports.maxFeedback)
	eq(day.items[1].u, 6, "the oldest went")
	-- the remotes and the texts exist
	truthy(Protocol.C2S.ReportError and Protocol.C2S.Feedback, "remotes")
	for _, key in { "feedback.open", "feedback.title", "feedback.hint", "feedback.sent", "err.feedbackLimit" } do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
	for _, key in { "err.feedbackWait", "err.feedbackShort", "feedback.bug", "feedback.idea" } do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
end)

test("8c: bots spread their waves instead of all falling on one camp", function()
	local list: { Types.SeatInit } = {}
	for i = 1, 4 do
		table.insert(list, { mode = "Bot", userId = nil, name = "B" .. i, side = i })
	end
	local sim = MatchSim.new({ matchId = "gang", seed = 5, seats = list })
	local brains = {}
	for i = 1, 4 do
		brains[i] = BotBrain.new(i, "Boom", 5, 0)
	end
	-- nobody has an army yet: seat 1 picks a neighbour (2 and 4 are neighbours, 3 is across)
	local first = BotBrain.chooseVictim(brains[1], sim)
	truthy(first == 2 or first == 4, "a neighbour first")
	-- another bot's wave is already on that neighbour: seat 1 goes for the other one
	local other = if first == 2 then 4 else 2
	local helper = 3 -- seat 3 sits across from seat 1
	BotBrain.setWaveTarget(brains[helper], sim, first)
	eq(BotBrain.chooseVictim(brains[1], sim), other, "the camp under attack is left alone")
	-- that wave ended: the first choice is back
	BotBrain.setWaveTarget(brains[helper], sim, nil)
	eq(BotBrain.chooseVictim(brains[1], sim), first, "back to the first choice")
	-- a person took the attacking seat: its old wave does not count any more
	BotBrain.setWaveTarget(brains[helper], sim, first)
	sim.seats[helper].mode = "Human"
	eq(BotBrain.chooseVictim(brains[1], sim), first, "a person's seat keeps no bot wave")
end)

-- Duel and custom game ------------------------------------------------------------------------------

test("duel: two seats on the isthmus, the ford slows and takes no buildings", function()
	local sim = duelSim(3)
	eq(sim.map, "isthmus")
	eq(#sim.seats, 2)
	eq(sim.centerOpenTick, 90 * RulesConfig.ticksPerSecond)
	eq(sim.mode.ranked, true)
	eq(ModeConfig.get("ranked_duel").maxBots, 1, "8s: a lone duel searcher may meet a bot")
	truthy(MatchSim.isFoe(sim, 1, 2), "the two are foes")
	local fordIndex: number? = nil
	for i = 1, #sim.world.terrain do
		if sim.world.slow[i] then
			fordIndex = i
			break
		end
	end
	truthy(fordIndex, "a ford cell")
	local fcx, fcz = MapConfig.cellOfIndex(fordIndex :: number)
	local fx, fz = MapConfig.cellCenter(fcx, fcz)
	eq(MatchSim.slowAt(sim, fx, fz), RulesConfig.fordSpeedFactor, "slow on the ford")
	local hall = townHall(sim, 1)
	eq(MatchSim.slowAt(sim, hall.x, hall.z + 40), 1, "full speed on land")
	local ok = Placement.check(sim.world, sim.buildings, 1, "Tower", fcx, fcz)
	eq(ok, false, "no tower on the ford")
	-- a spot that is fine on land is refused once the ford covers it
	local spot: { number }? = nil
	for dz = -12, 12, 3 do
		for dx = -12, 12, 3 do
			local cx, cz = MapConfig.cellOf(hall.x + dx * 4, hall.z + dz * 4)
			if not spot and Placement.check(sim.world, sim.buildings, 1, "Tower", cx, cz) then
				spot = { cx, cz }
			end
		end
	end
	truthy(spot, "a free spot near the Town Hall")
	local s = spot :: { number }
	local index = MapConfig.index(s[1], s[2])
	sim.world.slow[index] = true
	local ok2, err2 = Placement.check(sim.world, sim.buildings, 1, "Tower", s[1], s[2])
	eq(ok2, false)
	eq(err2, "blocked")
	sim.world.slow[index] = nil
	-- the center beacon stays shut until 1:30, then opens
	local center = sim.beacons["C"]
	truthy(center, "center beacon")
	stepN(sim, 10)
	eq(center.status, "Locked", "closed at the start")
	stepN(sim, sim.centerOpenTick - sim.tick + 2)
	truthy(center.status ~= "Locked", "open after 1:30")
	MapConfig.use("valley")
end)

test("custom game: settings are cleaned, the mode follows them", function()
	local d = ModeConfig.sanitizeCustom(nil)
	eq(d.map, "valley")
	eq(d.format, "ffa")
	eq(d.minutes, 12)
	local c = ModeConfig.sanitizeCustom({
		map = "isthmus",
		format = "ffa",
		minutes = 11,
		botLevel = "Nope",
		richStart = "yes",
		fastBuild = true,
	})
	eq(c.map, "isthmus")
	eq(c.format, "duel", "the isthmus is a duel map")
	eq(c.minutes, 12, "an odd length falls back")
	eq(c.botLevel, RulesConfig.defaultBotLevel)
	eq(c.richStart, false, "only true turns an option on")
	eq(c.fastBuild, true)
	eq(ModeConfig.sanitizeCustom({ map = "moon" }).map, "valley")
	local teams = ModeConfig.resolve("custom", { map = "valley", format = "teams", minutes = 8 })
	eq(teams.seats, 4)
	truthy(teams.teams, "2 v 2 teams")
	eq(teams.matchTicks, 8 * 60 * RulesConfig.ticksPerSecond)
	local duel = ModeConfig.resolve("custom", { map = "isthmus" })
	eq(duel.seats, 2)
	eq(duel.map, "isthmus")
	eq(ModeConfig.resolve("quick_ffa", { map = "isthmus" }).map, "valley", "settings only shape custom games")
	eq(ModeConfig.get("custom").seats, 4, "resolve does not change the base mode")

	local sim = MatchSim.new({
		matchId = "custom",
		seed = 4,
		seats = seats(2),
		mode = "custom",
		custom = { map = "isthmus", format = "duel", minutes = 8, richStart = true, fastBuild = true },
	})
	eq(sim.map, "isthmus")
	eq(sim.matchTicks, 8 * 60 * RulesConfig.ticksPerSecond)
	eq(sim.seats[1].gold, RulesConfig.startGold * 2, "rich start")
	eq(sim.seats[1].wood, RulesConfig.startWood * 2)
	eq(sim.speed, 1.5, "fast building")
	local plain = MatchSim.new({ matchId = "custom2", seed = 4, seats = seats(), mode = "custom" })
	eq(plain.map, "valley")
	eq(plain.seats[1].gold, RulesConfig.startGold)
	local wrong = pcall(function()
		MatchSim.new({ matchId = "bad", seed = 1, seats = seats(), mode = "ranked_duel" })
	end)
	eq(wrong, false, "four seats do not fit a duel")
	MapConfig.use("valley")
end)

-- Full matches -------------------------------------------------------------------------------------

local function runBotMatch(seed: number, heroes: boolean?, mode: string?, map: string?): (Sim, { [string]: number })
	local list = seats(ModeConfig.resolve(mode or ModeConfig.defaultMode, nil).seats)
	if heroes then
		for _, init in list do
			init.hero = true
		end
	end
	local sim = MatchSim.new({ matchId = "bots-" .. seed, seed = seed, seats = list, mode = mode, map = map })
	local brains = {}
	for i = 1, #list do
		brains[i] = BotBrain.new(i, RulesConfig.botStyles[(i + seed) % 3 + 1], seed, 0)
	end
	local counts: { [string]: number } = {}
	local guard = 0
	while sim.phase == "Running" do
		for i = 1, #list do
			BotBrain.think(brains[i], sim)
		end
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "built" and event.text then
				counts[event.text] = (counts[event.text] or 0) + 1
			elseif event.kind == "spawn" and event.a then
				local u = sim.unitById[event.a]
				if u then
					counts[u.unitType] = (counts[u.unitType] or 0) + 1
				end
			elseif event.kind == "attack" and event.a and sim.heroById[event.a] then
				counts.heroBlows = (counts.heroBlows or 0) + 1
			elseif
				event.kind == "razed"
				or event.kind == "eliminated"
				or event.kind == "capture"
				or event.kind == "upgraded"
			then
				counts[event.kind] = (counts[event.kind] or 0) + 1
			end
		end
		guard += 1
		assert(guard <= sim.matchTicks, "match did not end")
	end
	return sim, counts
end

test("7u: the Frost Vale: frozen water, the valley's camps, a full bot match", function()
	for _, seed in { 3, 17, 40 } do
		MapConfig.use("valley")
		local summer = WorldGen.generate(seed)
		eq(next(summer.ice), nil, "no ice in the valley")
		eq(next(summer.slow), nil, "no slow ground in the valley")
		MapConfig.use("frost")
		local winter = WorldGen.generate(seed)
		local water, ice = 0, 0
		for i = 1, winter.w * winter.w do
			if summer.terrain[i] == 3 then
				water += 1
			end
			if winter.ice[i] then
				ice += 1
				eq(winter.terrain[i], 0, "ice is open ground")
				truthy(winter.slow[i], "ice is slow")
				eq(winter.occ[i], 0, "no mine on ice")
			else
				eq(winter.terrain[i], summer.terrain[i], "the rest is the valley")
			end
			truthy(winter.terrain[i] ~= 3, "no open water left")
		end
		truthy(water > 0, "the valley has water to freeze")
		eq(ice, water, "every water cell froze")
		for _, th in MapConfig.townHalls do
			eq(winter.ice[MapConfig.index(th.cx, th.cz)], nil)
		end
	end
	MapConfig.use("valley")
	-- the map list: custom games may pick it, quick matches rotate it in, ranked stays
	local c = ModeConfig.sanitizeCustom({ map = "frost", format = "teams" })
	eq(c.map, "frost")
	eq(c.format, "teams")
	eq(ModeConfig.sanitizeCustom({ map = "frost", format = "duel" }).format, "ffa")
	truthy(table.find(ModeConfig.mapsOf(ModeConfig.get("quick_ffa")), "frost"))
	truthy(table.find(ModeConfig.mapsOf(ModeConfig.get("quick_2v2")), "frost"))
	eq(table.find(ModeConfig.mapsOf(ModeConfig.get("ranked_ffa")), "frost"), nil, "ranked keeps off the ice")
	eq(MatchSim.new({ matchId = "f1", seed = 2, seats = seats(), mode = "quick_ffa", map = "frost" }).map, "frost")
	eq(MatchSim.new({ matchId = "f2", seed = 2, seats = seats(), mode = "ranked_ffa", map = "frost" }).map, "valley")
	eq(MatchSim.new({ matchId = "f3", seed = 2, seats = seats(), mode = "quick_ffa", map = "isthmus" }).map, "valley")
	local custom = MatchSim.new({
		matchId = "f4",
		seed = 2,
		seats = seats(),
		mode = "custom",
		custom = { map = "frost", format = "ffa", minutes = 8 },
	})
	eq(custom.map, "frost")
	truthy(next(custom.world.ice) ~= nil, "the custom game's world is frozen")
	for _, key in MapConfig.mapOrder do
		truthy(Locale.has("en", "map." .. key) and Locale.has("ru", "map." .. key), key)
	end
	-- bots play a whole match on it
	local sim, counts = runBotMatch(23, false, "quick_ffa", "frost")
	eq(sim.map, "frost")
	eq(sim.phase, "Finished")
	eq(#(sim.result :: Types.MatchResult).places, 4)
	truthy((counts.capture or 0) >= 3, "beacons captured: " .. tostring(counts.capture))
	MapConfig.use("valley")
end)

test("7v: capture effects: a slot to buy, wear and show; a set; per-map wins and Ice Conqueror", function()
	local now = 600 * 86400
	local data = Profile.new(now - 86400)
	-- the slot: the plain one is free and worn by default
	eq(Catalog.defaults.capture, "capture_plain")
	truthy(table.find(Catalog.slots, "capture"))
	eq(Profile.looks(data).capture, "capture_plain")
	local captures = 0
	for _, item in Catalog.items do
		if item.slot == "capture" then
			captures += 1
			truthy(item.fx and item.glyph, item.id)
			truthy(item.rarity ~= "legendary", "no Robux-only capture effects: " .. item.id)
			truthy(Locale.has("en", "item." .. item.id) and Locale.has("ru", "item." .. item.id), item.id)
			if item.rarity ~= "free" and not item.exclusive then
				truthy(table.find(Boxes.itemsOf(item.rarity), item.id), "in the boxes: " .. item.id)
			end
		end
	end
	truthy(captures >= 8)
	-- buy, wear, take off; a wrong slot or an item not owned is refused
	data.embers = 5000
	truthy(Profile.buy(data, "capture_gold", "c1", now, false))
	truthy(Profile.equip(data, "capture", "capture_gold"))
	eq(Profile.looks(data).capture, "capture_gold")
	eq(Profile.equip(data, "capture", "capture_phoenix"), nil, "not owned")
	eq(Profile.equip(data, "capture", "emblem_swords"), nil, "an emblem is not a capture effect")
	eq(Profile.equip(data, "emblem", "capture_gold"), nil)
	truthy(Profile.equip(data, "capture", nil))
	eq(Profile.looks(data).capture, "capture_plain")
	-- the set of signs gives its title and frame
	for _, id in { "capture_leaves", "capture_embers", "capture_petals" } do
		truthy(Profile.buy(data, id, "c_" .. id, now, false), id)
	end
	truthy(table.find(data.titles, Collection.title("signs")), "the set's title")
	truthy(Profile.owns(data, Collection.frame("signs")), "the set's frame")
	-- per-map wins: the history keeps the map; ten Frost Vale wins earn Ice Conqueror
	local n = 0
	local function match(map: string, place: number, mode: string?)
		n += 1
		return Profile.applyMatch(data, {
			matchId = "m" .. n,
			mode = mode or "quick_ffa",
			place = place,
			seats = 4,
			qualified = true,
			at = now + n * 600,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
			map = map,
		}, 7) :: any
	end
	match("valley", 1)
	eq(data.history[1].map, "valley")
	match("frost", 3)
	eq(data.mapStats.frost.matches, 1)
	eq(data.mapStats.frost.wins, 0)
	match("frost", 1, "custom")
	eq(data.mapStats.frost.matches, 1, "custom games do not count")
	local earned = false
	for _ = 1, 10 do
		local a = match("frost", 1)
		if a.achievements and table.find(a.achievements, "ice_conqueror") then
			earned = true
		end
	end
	truthy(earned, "Ice Conqueror after ten wins")
	eq(data.mapStats.frost.wins, 10)
	eq(data.mapStats.valley.wins, 1)
	eq((Profile.view(data, 7, now + 100000) :: any).mapStats.frost.wins, 10)
end)

test("8a: music and effects: regions of one sheet, what plays where, the music setting", function()
	local AudioConfig = require("../src/shared/AudioConfig")
	for name, id in AudioConfig.music do
		truthy(id > 0, name)
	end
	truthy(AudioConfig.sheet > 0)
	-- the regions lie one after another in the sheet, none empty, none overlapping
	local list = {}
	for name, r in AudioConfig.regions do
		truthy(r[2] > r[1], name)
		table.insert(list, r)
	end
	table.sort(list, function(x, y)
		return x[1] < y[1]
	end)
	for i = 2, #list do
		truthy(list[i][1] >= list[i - 1][2], "no overlap")
	end
	for _, name in
		{ "capture", "alarm", "built", "coins", "razed", "lastMinute", "tick", "deliver", "victory", "defeat" }
	do
		truthy(AudioConfig.regions[name], name)
	end
	eq(AudioConfig.mode(true, false), "battle")
	eq(AudioConfig.mode(true, true), "menu", "the training's lessons: the calm theme (9h)")
	eq(AudioConfig.mode(true, true, true), "battle", "the training's raid: the battle music (9h)")
	eq(AudioConfig.mode(false, false), "menu")
	eq(AudioConfig.url(5), "rbxassetid://5")
	-- the music volume: its own setting, the same steps as the sound
	local now = 600 * 86400
	local data = Profile.new(now)
	eq(data.settings.music, 50)
	truthy(Profile.setSetting(data, "music", 25))
	eq(data.settings.music, 25)
	eq(data.settings.volume, 75, "the sound volume is apart")
	eq(select(2, Profile.setSetting(data, "music", 33)), "badRequest")
	local old = Profile.new(now)
	old.settings.music = nil :: any
	eq(Profile.migrate(old :: any, now).settings.music, 50)
	truthy(Locale.has("en", "settings.music") and Locale.has("ru", "settings.music"))
end)

test("8a: purchase test: every receipt is granted exactly once despite failing writes", function()
	local Receipts = require("../src/server/arena/Receipts")
	local now = 600 * 86400
	local function deepCopy(v: any): any
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, x in v do
			out[k] = deepCopy(x)
		end
		return out
	end
	-- a store whose writes fail before applying, or apply and then answer a failure
	local function world(failBefore: number, failAfter: number, seed: number)
		local store: { [number]: any } = {}
		for id = 1, 6 do
			store[id] = Profile.new(now - 86400)
		end
		local state = seed
		local function roll(): number
			state = (state * 1103515245 + 12345) % 2147483648
			return state / 2147483648
		end
		local d: any = {
			Profile = Profile,
			keyOf = Products.keyOf,
			kindOf = function(key)
				return (Catalog.product(key))
			end,
			isAd = function(info)
				return info.ad == true
			end,
			update = function(userId, transform, _sku)
				if roll() < failBefore then
					return false, nil, nil
				end
				local copy = deepCopy(store[userId])
				local result = transform(copy)
				if result == false then
					return true, deepCopy(store[userId]), false
				end
				store[userId] = copy
				if roll() < failAfter then
					return false, nil, nil -- written, but the answer was lost
				end
				return true, deepCopy(copy), result
			end,
			read = function(userId)
				if roll() < failBefore then
					return false, nil
				end
				return true, deepCopy(store[userId])
			end,
			nameOf = function(userId)
				return "Player" .. userId
			end,
			now = function()
				return now
			end,
		}
		return store, d
	end
	local products = {
		"pack_handful",
		"pack_bonfire",
		"pack_eternal",
		"emblem_dragon",
		"frame_aurora",
		"pass_premium",
		"present_embers",
		"present_pass",
		"ad",
	}
	-- one sequence of purchases, the same for both worlds
	local plan = {}
	local seq = 7
	local function pick(n: number): number
		seq = (seq * 1103515245 + 12345) % 2147483648
		return seq % n + 1
	end
	for i = 1, 400 do
		local buyer = pick(6)
		local product = products[pick(#products)]
		local friend = (buyer % 6) + 1
		table.insert(plan, {
			buyer = buyer,
			product = product,
			friend = if pick(5) > 1 then friend else nil, -- sometimes no friend chosen
			purchaseId = "P" .. i,
		})
	end
	local function run(failBefore: number, failAfter: number)
		local store, d = world(failBefore, failAfter, 99)
		local tries, retries = 0, 0
		for _, row in plan do
			local isAd = row.product == "ad"
			local key = if isAd then Catalog.adReward.productKey else row.product
			if Catalog.product(key) == "present" and row.friend then
				Profile.choosePresent(store[row.buyer], key, row.friend, "Player" .. row.friend, now)
			end
			local info =
				{ ProductId = Products.idOf(key), PurchaseId = row.purchaseId, PlayerId = row.buyer, ad = isAd }
			local granted = false
			for _ = 1, 60 do
				tries += 1
				if Receipts.process(info, d).decision == "granted" then
					granted = true
					break
				end
				retries += 1
			end
			truthy(granted, "granted in the end: " .. row.purchaseId)
			-- Roblox may deliver a granted receipt again: it changes nothing (a failed write
			-- just asks again)
			local before = deepCopy(store[row.buyer])
			local again = "retry"
			for _ = 1, 60 do
				again = Receipts.process(info, d).decision
				if again == "granted" then
					break
				end
			end
			eq(again, "granted", row.product .. " " .. row.purchaseId)
			eq(store[row.buyer].embers, before.embers, "a repeat pays nothing: " .. row.purchaseId)
		end
		return store, tries, retries
	end
	local clean = run(0, 0)
	local messy, _, retries = run(0.2, 0.15)
	truthy(retries > 50, "the writes did fail along the way")
	for id = 1, 6 do
		local a, b = clean[id], messy[id]
		eq(b.embers, a.embers, "Embers of " .. id)
		eq(#b.owned, #a.owned, "items of " .. id)
		eq(#b.packsBought, #a.packsBought, "first doubles of " .. id)
		eq(b.presentsGot, a.presentsGot, "presents got by " .. id)
		eq(b.presentsSent, a.presentsSent, "presents sent by " .. id)
		eq(b.pass.premium, a.pass.premium, "pass of " .. id)
		eq(b.ads.count, a.ads.count, "ads of " .. id)
	end
	-- a present with a friend never pays the buyer, and the friend got every one of them
	local sentTotal, gotTotal = 0, 0
	for id = 1, 6 do
		sentTotal += clean[id].presentsSent
		gotTotal += clean[id].presentsGot
	end
	eq(sentTotal, gotTotal)
	truthy(sentTotal > 10)
	-- an unknown product is never granted (Roblox keeps it until it is known)
	local _, d = world(0, 0, 1)
	eq(Receipts.process({ ProductId = 12345, PurchaseId = "X", PlayerId = 1 }, d).decision, "retry")
end)

test("7x: rewarded ads: a fixed reward, never the first-purchase double, a few a day", function()
	local now = 600 * 86400
	local data = Profile.new(now - 86400)
	eq(Profile.adsLeft(data, now), Catalog.adReward.perDay)
	-- the reward is a product sold in the shop (Roblox's rule for ad rewards)
	eq(Catalog.product(Catalog.adReward.productKey), "pack")
	local g = Profile.grantAd(data, "ad:1", now) :: any
	eq(g.embers, Catalog.adReward.embers)
	truthy(g.ad)
	eq(data.embers, Catalog.adReward.embers)
	eq(select(2, Profile.grantAd(data, "ad:1", now)), "done", "a receipt retried never pays twice")
	eq(Profile.adsLeft(data, now), Catalog.adReward.perDay - 1)
	eq(#data.packsBought, 0, "an ad never uses the pack's first-purchase double")
	for i = 2, Catalog.adReward.perDay do
		Profile.grantAd(data, "ad:" .. i, now)
	end
	eq(Profile.adsLeft(data, now), 0)
	truthy(Profile.grantAd(data, "ad:late", now), "shown already: given even past the limit")
	eq(Profile.adsLeft(data, now + 86400), Catalog.adReward.perDay, "a new day")
	eq((Profile.view(data, 7, now + 86400) :: any).adsLeft, Catalog.adReward.perDay)
	-- keys are never an ad reward (keys are never sold)
	eq(data.keys.field + data.keys.royal, Profile.new(now).keys.field + Profile.new(now).keys.royal)
end)

test("7x: presents: the friend gets it once, the buyer's side closes; no friend: the buyer", function()
	local now = 600 * 86400
	local buyer = Profile.new(now - 86400)
	local friend = Profile.new(now - 86400)
	for _, present in Catalog.presents do
		eq(Catalog.product(present.id), "present")
		truthy(Products.ids[present.id] ~= nil, present.id)
		truthy(present.pass or (present.embers or 0) > 0, present.id)
		truthy(Locale.has("en", "item." .. present.id) and Locale.has("ru", "item." .. present.id), present.id)
	end
	eq(Profile.choosePresent(buyer, "pack_handful", 9, "Friend", now), false, "not a present")
	eq(Profile.choosePresent(buyer, "present_embers", 0, "Friend", now), false)
	truthy(Profile.choosePresent(buyer, "present_embers", 9, "Friend", now))
	eq(Profile.presentTarget(buyer, "present_pass"), nil, "another product: not this friend")
	eq((Profile.presentTarget(buyer, "present_embers")), 9)
	eq((Profile.bindPresent(buyer, "present_embers", "P1") :: any).to, 9, "the receipt takes the friend")
	local g = Profile.receivePresent(friend, "present_embers", "P1", "Buyer", now) :: any
	truthy(g.present)
	eq(g.from, "Buyer")
	eq(g.embers, 240)
	eq(friend.embers, 240)
	eq(#friend.packsBought, 0, "a present never takes the friend's own first double")
	eq(select(2, Profile.receivePresent(friend, "present_embers", "P1", "Buyer", now)), "done")
	eq(friend.embers, 240, "a retried receipt gives once")
	local sent = Profile.presentSent(buyer, "present_embers", "P1", "Friend") :: any
	eq(sent.sentTo, "Friend")
	eq(buyer.embers, 0, "the buyer pays, the friend gets")
	eq(buyer.presentsSent, 1)
	eq(friend.presentsGot, 1)
	eq(Profile.presentTarget(buyer, "present_embers"), nil, "the choice is cleared")
	eq(select(2, Profile.presentSent(buyer, "present_embers", "P1", "Friend")), "done")
	-- the pass: the friend's premium track of the season
	local pg = Profile.receivePresent(friend, "present_pass", "P2", "Buyer", now) :: any
	truthy(pg.pass)
	local again = Profile.receivePresent(friend, "present_pass", "P3", "Buyer", now) :: any
	truthy(again.compensated, "premium already on: Embers instead")
	-- no friend chosen: the buyer gets the present (the purchase is never lost)
	local own = Profile.grantProduct(buyer, "present_embers", "P4", now) :: any
	eq(own.embers, 240)
	eq(select(2, Profile.receivePresent(friend, "pack_handful", "P5", "Buyer", now)), "badRequest")
	-- an old profile gets the new fields
	local old = Profile.new(now)
	old.ads = nil :: any
	old.presentOut = nil :: any
	(old :: any).commends = { fair = 1 } -- commends (stage 7w) were removed
	local filled = Profile.migrate(old :: any, now)
	eq((filled :: any).commends, nil, "the removed commends are dropped")
	eq(Profile.adsLeft(filled, now), Catalog.adReward.perDay)
	eq(Profile.presentTarget(filled, "present_pass"), nil)
end)

test("7w: a tip after a match fits what the player did", function()
	local function seat(id: number, f: { [string]: any })
		local row = {
			seatId = id,
			place = 2,
			alive = true,
			captures = 3,
			gathered = 1000,
			deliveries = 1,
			kills = 20,
			camps = 1,
		}
		for k, v in f do
			row[k] = v
		end
		return row
	end
	local others = { seat(2, {}), seat(3, {}), seat(4, {}) }
	local function tipFor(me: { [string]: any })
		local places = { seat(1, me) }
		for _, o in others do
			table.insert(places, o)
		end
		return Tips.after(places, 1)
	end
	eq(tipFor({ captures = 0 }), "captures")
	eq(tipFor({ gathered = 300 }), "economy")
	eq(tipFor({ deliveries = 0 }), "cargo")
	eq(tipFor({ kills = 2 }), "army")
	eq(tipFor({ alive = false }), "defend")
	eq(tipFor({ camps = 0 }), "camps")
	eq(tipFor({ place = 1 }), "won")
	eq(tipFor({}), "center")
	eq(Tips.after({ seat(2, {}) }, 1), nil, "not in the result")
	eq(Tips.after({ seat(2, {}) }, nil), nil, "a spectator")
	for _, id in { "captures", "economy", "cargo", "army", "defend", "camps", "won", "center" } do
		truthy(Locale.has("en", "advice." .. id) and Locale.has("ru", "advice." .. id), id)
	end
end)

test("7u: a shared goal due is found without a write", function()
	local winter = Events.events[1]
	local at = winter.from + 86400
	local data = Profile.new(at - 86400)
	eq(Profile.communityDue(data, at, 100), false)
	eq(Profile.communityDue(data, at, 500), true)
	Profile.claimCommunity(data, at, 500)
	eq(Profile.communityDue(data, at, 1000), false, "the next goal is 1500")
	eq(Profile.communityDue(data, at, 1500), true)
	eq(Profile.communityDue(data, winter.to + 10, 9999), false, "no event")
end)

test("full match: four bots build, train, fight and finish with a result", function()
	local sim, counts = runBotMatch(42)
	eq(sim.phase, "Finished")
	local result = sim.result :: Types.MatchResult
	truthy(result, "result")
	eq(#result.places, 4)
	truthy((counts.House or 0) >= 4, "houses: " .. tostring(counts.House))
	truthy((counts.Barracks or 0) >= 3, "barracks: " .. tostring(counts.Barracks))
	truthy((counts.Guard or 0) + (counts.Ranger or 0) >= 12, "army trained")
	truthy((counts.capture or 0) >= 3, "beacons captured: " .. tostring(counts.capture))
	local ok, err = MatchSim.issueOrder(sim, 1, { 101 }, "MoveTo", { x = 0, z = 0 })
	eq(ok, false)
	eq(err, "phase")
	print(
		string.format(
			"       seed 42 tick %d alive %d, scores %d/%d/%d/%d, razed %d, eliminated %d",
			sim.tick,
			MatchSim.aliveCount(sim),
			sim.seats[1].score,
			sim.seats[2].score,
			sim.seats[3].score,
			sim.seats[4].score,
			counts.razed or 0,
			counts.eliminated or 0
		)
	)
end)

test("full match: bots with smart heroes finish; the heroes fight", function()
	local sim, counts = runBotMatch(42, true)
	eq(sim.phase, "Finished")
	truthy(sim.result, "result")
	truthy((counts.heroBlows or 0) > 20, "hero blows: " .. tostring(counts.heroBlows))
	truthy((counts.capture or 0) >= 3, "beacons captured: " .. tostring(counts.capture))
end)

test("full match: deterministic for the same seed", function()
	local a = runBotMatch(7)
	local b = runBotMatch(7)
	eq(a.tick, b.tick, "end tick")
	for i = 1, 4 do
		eq(a.seats[i].score, b.seats[i].score, "score " .. i)
		eq(a.seats[i].stats.gathered, b.seats[i].stats.gathered, "gathered " .. i)
		eq(a.seats[i].alive, b.seats[i].alive, "alive " .. i)
	end
end)

test("full match: 2 v 2 bots finish with team places, the same for the same seed", function()
	local sim, counts = runBotMatch(11, false, "quick_2v2")
	eq(sim.phase, "Finished")
	local result = sim.result :: Types.MatchResult
	eq(#result.places, 4)
	local placeOfTeam: { [number]: number } = {}
	for _, row in result.places do
		local p = placeOfTeam[row.team]
		if p then
			eq(row.place, p, "allies share the place")
		else
			placeOfTeam[row.team] = row.place
		end
	end
	truthy((counts.capture or 0) >= 2, "beacons captured: " .. tostring(counts.capture))
	local again = runBotMatch(11, false, "quick_2v2")
	eq(again.tick, sim.tick, "deterministic end tick")
	for i = 1, 4 do
		eq(again.seats[i].score, sim.seats[i].score, "score " .. i)
	end
	print(
		string.format(
			"       2v2 seed 11 tick %d, scores %d+%d vs %d+%d",
			sim.tick,
			sim.seats[1].score,
			sim.seats[2].score,
			sim.seats[3].score,
			sim.seats[4].score
		)
	)
end)

test("full match: a duel on the isthmus finishes, the same for the same seed", function()
	local sim, counts = runBotMatch(21, true, "ranked_duel")
	eq(sim.phase, "Finished")
	local result = sim.result :: Types.MatchResult
	eq(#result.places, 2)
	truthy((counts.House or 0) >= 2, "houses: " .. tostring(counts.House))
	truthy((counts.Barracks or 0) >= 2, "barracks: " .. tostring(counts.Barracks))
	truthy((counts.capture or 0) >= 1, "beacons captured: " .. tostring(counts.capture))
	local again = runBotMatch(21, true, "ranked_duel")
	eq(again.tick, sim.tick, "deterministic end tick")
	for i = 1, 2 do
		eq(again.seats[i].score, sim.seats[i].score, "score " .. i)
	end
	print(
		string.format("       duel seed 21 tick %d, scores %d vs %d", sim.tick, sim.seats[1].score, sim.seats[2].score)
	)
	-- the summary graphs: a point every 10 s and one at the end, for every seat
	local line = result.timeline :: Types.Timeline
	truthy(line, "timeline")
	eq(line.ticks[#line.ticks], sim.tick, "the last point is the end")
	eq(#line.ticks, math.ceil(sim.tick / line.every), "a point every 10 s")
	for i = 1, 2 do
		local key = tostring(sim.seats[i].seatId)
		eq(#line.army[key], #line.ticks)
		eq(line.score[key][#line.ticks], sim.seats[i].score, "influence at the end")
		eq(line.gold[key][#line.ticks], sim.seats[i].stats.goldGathered)
	end
	truthy(sim.seats[1].stats.goldGathered > 0 and sim.seats[1].stats.goldGathered <= sim.seats[1].stats.gathered)
	MapConfig.use("valley")
end)

test("quests: the same three per player and period, new on a new day and week, one replacement", function()
	local DAY = 86400
	local monday = 4 * DAY -- 1970-01-05 was a Monday
	eq(Quests.week(monday), 1)
	eq(Quests.week(monday - 1), 0, "Sunday is still the week before")
	eq(Quests.untilNextWeek(monday), 7 * DAY)
	local a, b = Quests.newState(), Quests.newState()
	Quests.refresh(a, 42, monday + 100)
	Quests.refresh(b, 42, monday + 5000)
	eq(#a.daily, 3)
	eq(#a.weekly, 3)
	for i = 1, 3 do
		eq(a.daily[i].id, b.daily[i].id, "same player, same day: same quests")
		for j = i + 1, 3 do
			truthy(a.daily[i].id ~= a.daily[j].id, "three different quests")
		end
	end
	local weeklyIds = { a.weekly[1].id, a.weekly[2].id, a.weekly[3].id }
	truthy(Quests.refresh(a, 42, monday + DAY), "a new day")
	eq(a.daily[1].progress, 0)
	eq(a.weekly[1].id, weeklyIds[1], "the weekly list stays all week")
	local old = a.daily[2].id
	local fresh = Quests.replace(a, 42, 2, monday + DAY)
	truthy(fresh and fresh ~= old, "replaced")
	local again, why = Quests.replace(a, 42, 1, monday + DAY)
	eq(again, nil)
	eq(why, "cooldown", "one replacement a day")
	truthy(Quests.replace(a, 42, 1, monday + 2 * DAY), "a new day, a new replacement")
end)

test("quests: progress from matches, rewards once, distinct modes", function()
	local state = Quests.newState()
	state.day, state.week = 10, Quests.week(10 * 86400)
	state.daily = {
		{ id = "play2", progress = 0, done = false },
		{ id = "capture4", progress = 0, done = false },
		{ id = "top3", progress = 0, done = false },
	}
	state.weekly = {
		{ id = "modes3", progress = 0, done = false },
		{ id = "win3", progress = 0, done = false },
		{ id = "influence1000", progress = 0, done = false },
	}
	local function match(mode: string, place: number, captures: number, score: number): Quests.Counted
		return {
			mode = mode,
			place = place,
			seats = if mode == "quick_ffa" then 4 else 2, -- 2 v 2: places among two teams
			captures = captures,
			deliveries = 0,
			built = 0,
			goldGathered = 0,
			heroKills = 0,
			camps = 0,
			townHalls = 0,
			upgrades3 = 0,
			score = score,
			heroManualSeconds = 0,
		}
	end
	local at = 10 * 86400 + 60
	local done = Quests.count(state, 1, match("quick_ffa", 4, 3, 400), at)
	eq(#done, 0)
	done = Quests.count(state, 1, match("quick_2v2", 2, 2, 700), at)
	eq(#done, 3, "play 2, capture 4 and 1000 influence")
	local embers = 0
	for _, d in done do
		embers += d.embers
	end
	eq(embers, 15 + 15 + 40)
	eq(state.daily[2].progress, 4, "capped at the goal")
	done = Quests.count(state, 1, match("quick_2v2", 2, 9, 900), at)
	eq(#done, 0, "done quests pay once")
	done = Quests.count(state, 1, match("ranked_duel", 1, 0, 0), at)
	eq(#done, 1, "three modes played (a duel's first place is no top 3 of four)")
	eq(done[1].id, "modes3")
	eq(done[1].fieldKeys, 1, "the first weekly quest also gives a field key")

	-- a match of yesterday, written after the lists moved on, never brings yesterday's back
	local today = Quests.newState()
	Quests.refresh(today, 1, 11 * 86400 + 30)
	today.daily[1].progress = 1
	local before = today.daily[1].id
	Quests.count(today, 1, match("quick_ffa", 1, 1, 10), 10 * 86400 + 86000)
	eq(today.day, 11, "still today's list")
	eq(today.daily[1].id, before)
	eq(today.daily[1].progress, 1, "today's progress is kept, yesterday's match does not count for it")
end)

test("login streak: day by day, a missed day starts again, full weeks raise day 7", function()
	local DAY = 86400
	local login = Quests.newLogin()
	local day, reward = Quests.claimLogin(login, 100 * DAY + 10)
	eq(day, 1)
	eq((reward :: any).embers, 50)
	eq(Quests.claimLogin(login, 100 * DAY + 5000), nil, "once a day")
	for d = 2, 7 do
		day, reward = Quests.claimLogin(login, (99 + d) * DAY + 10)
		eq(day, d)
	end
	eq((reward :: any).royalKeys, 1)
	eq((reward :: any).embers, 150, "the first week: no bonus yet")
	for d = 1, 7 do
		day, reward = Quests.claimLogin(login, (106 + d) * DAY + 10)
		eq(day, d, "the second week")
	end
	eq((reward :: any).embers, 150 + 50, "one full week before: +50")
	day = Quests.claimLogin(login, 116 * DAY)
	eq(day, 1, "a missed day starts the row again")
	eq(login.weeks, 0, "and drops the week bonus")
end)

test("profile 7p: +10% xp with the party mate, recent players newest first", function()
	local t = 300 * 86400 + 100
	local function entry(id: string, at: number): Profile.MatchEntry
		return {
			matchId = id,
			mode = "quick_2v2",
			place = 1,
			seats = 2,
			qualified = true,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}
	end
	local alone, together = Profile.new(0), Profile.new(0)
	local a = Profile.applyMatch(alone, entry("f1", t), 7) :: any
	local e = entry("f1", t)
	e.withFriend = true
	e.met = {
		{ userId = 11, name = "Mate", ally = true },
		{ userId = 12, name = "Rival", ally = false },
		{ userId = 7, name = "Me", ally = true },
	}
	local b = Profile.applyMatch(together, e, 7) :: any
	truthy(a.xp > 0)
	eq(b.xp, math.floor(a.xp * Events.friendFactor + 0.5), "+10%")
	eq(b.friendXp, b.xp - a.xp)
	eq(a.friendXp, nil)
	eq(#together.recent, 2, "never the player themself")
	eq(together.recent[1].userId, 11)
	eq(together.recent[1].ally, true)
	eq(together.recent[2].ally, false)
	-- a later match: the same person moves to the top, the list keeps Profile.recentSize
	local met = {}
	for i = 1, Profile.recentSize + 3 do
		table.insert(met, { userId = 100 + i, name = "P" .. i, ally = false })
	end
	table.insert(met, 1, { userId = 12, name = "Rival", ally = true })
	Profile.addRecent(together, met, "quick_ffa", t + 60, 7)
	eq(#together.recent, Profile.recentSize)
	eq(together.recent[1].userId, 12, "met again: on top, once")
	eq(together.recent[1].ally, true)
	local seen = {}
	for _, r in together.recent do
		truthy(not seen[r.userId], "one row a person")
		seen[r.userId] = true
	end
	-- custom games and training add nobody
	local c = entry("f2", t + 120)
	c.mode = "custom"
	c.met = { { userId = 999, name = "X", ally = false } }
	Profile.applyMatch(together, c, 7)
	truthy(not seen[999] and together.recent[1].userId ~= 999)
	-- old profiles get an empty list
	local old = Profile.new(0) :: any
	old.recent = nil
	eq(#Profile.migrate(old, t).recent, 0)
	truthy(Profile.view(together, 7, t).recent ~= nil)
end)

test("profile 7q: numbers with the party mate, Brothers in Arms after 10 wins together", function()
	local t = 310 * 86400 + 100
	local data = Profile.new(0)
	local function play(i: number, place: number, mate: number?)
		local e: Profile.MatchEntry = {
			matchId = "pal" .. i,
			mode = "quick_2v2",
			place = place,
			seats = 2,
			qualified = true,
			at = t + i * 60,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}
		if mate then
			e.withFriend = true
			e.mate = { userId = mate, name = "Mate" .. mate }
		end
		return Profile.applyMatch(data, e, 7) :: any
	end
	play(1, 2, 11)
	for i = 2, 10 do
		local a = play(i, 1, 11)
		truthy(not (a.achievements and table.find(a.achievements, "brothers")), "not yet at " .. (i - 1) .. " wins")
	end
	play(11, 1, nil) -- alone: no win together
	local a = play(12, 1, 11)
	truthy(a.achievements and table.find(a.achievements, "brothers"), "10th win together")
	eq(data.totals.friendWins, 10)
	eq(data.pals["11"].matches, 11)
	eq(data.pals["11"].wins, 10)
	truthy(table.find(data.titles, "ach:brothers") ~= nil)
	-- the list keeps the mates played with most recently
	for i = 1, Profile.palsSize + 5 do
		Profile.addPal(data, 1000 + i, "P" .. i, false, t + 10000 + i)
	end
	local count = 0
	for _ in data.pals do
		count += 1
	end
	eq(count, Profile.palsSize)
	eq(data.pals["11"], nil, "the oldest went first")
	truthy(data.pals[tostring(1000 + Profile.palsSize + 5)] ~= nil)
	-- old profiles: the new totals and pals appear
	local old = Profile.new(0) :: any
	old.pals, old.totals.friendWins = nil, nil
	local m = Profile.migrate(old, t)
	eq(m.totals.friendWins, 0)
	truthy(m.pals ~= nil)
end)

test("profile: login claim pays and boosts, quests pay with the match", function()
	local DAY = 86400
	local data = Profile.new(0)
	local t = 200 * DAY + 100
	for d = 1, 5 do
		local claim = Profile.claimLogin(data, t + (d - 1) * DAY)
		eq((claim :: any).day, d)
	end
	eq(data.keys.field, 1, "day 3")
	eq(data.embers, 50 + 100 + 40, "days 1 and 4 + the rewards of levels 2 and 3 (350 xp)")
	truthy(data.boostUntil > t + 4 * DAY, "day 5: +50% xp for 30 minutes")
	local entry: Profile.MatchEntry = {
		matchId = "b1",
		mode = "quick_ffa",
		place = 4,
		seats = 4,
		qualified = true,
		at = t + 4 * DAY + 60,
		captures = 0,
		kills = 0,
		razed = 0,
		deliveries = 0,
		gathered = 0,
	}
	local applied = Profile.applyMatch(data, entry, 7) :: any
	truthy(applied.boosted)
	eq(applied.xp, 105, "70 x 1.5")
	entry.matchId, entry.at = "b2", t + 4 * DAY + 3600
	applied = Profile.applyMatch(data, entry, 7) :: any
	eq(applied.xp, 70, "the boost ended")
	local view = Profile.view(data, 7, entry.at)
	eq(#view.quests.daily, 3)
	eq(view.login.canClaim, false, "claimed today")
	eq(view.login.day, 5)
	eq(#view.login.row, 7)
end)

test("full match: all unit types and buildings appear across seeds", function()
	local total: { [string]: number } = {}
	for seed = 1, 4 do
		local _, counts = runBotMatch(seed * 13)
		for key, n in counts do
			total[key] = (total[key] or 0) + n
		end
	end
	for _, key in { "Guard", "Ranger", "Rider", "Ram", "Storehouse", "Stable", "Forge", "Tower", "upgraded" } do
		truthy((total[key] or 0) > 0, "seen " .. key)
	end
end)

-- Matchmaking (GDD section 6) ------------------------------------------------------------------

local function tickets(list: { { number } }): { Matchmaking.Ticket }
	-- { userId, joinedAt, rating? }
	local out = {}
	for _, row in list do
		table.insert(out, { userId = row[1], joinedAt = row[2], rating = row[3] })
	end
	return out
end

local function humansIn(lineup: Matchmaking.Lineup): number
	local n = 0
	for _, userId in lineup.seats do
		if userId ~= 0 then
			n += 1
		end
	end
	return n
end

local TIMING = { firstDelay = 8, gap = 2 }

test("matchmaking quick: 4+0 at once, 3+1, 2+2, 1+3 after bots arrive one by one", function()
	local four = tickets({ { 1, 0 }, { 2, 1 }, { 3, 2 }, { 4, 3 } })
	local lineups, rest = Matchmaking.assemble("quick_ffa", four, 3, TIMING)
	eq(#lineups, 1, "4+0")
	eq(lineups[1].bots, 0)
	eq(humansIn(lineups[1]), 4)
	eq(#rest, 0)
	for humans = 1, 3 do
		local list = {}
		for i = 1, humans do
			table.insert(list, { userId = i, joinedAt = i - 1 })
		end
		local need = 4 - humans
		local ready = TIMING.firstDelay + (need - 1) * TIMING.gap
		eq(#(Matchmaking.assemble("quick_ffa", list, ready - 0.1, TIMING)), 0, humans .. ": not yet")
		local l = Matchmaking.assemble("quick_ffa", list, ready, TIMING)
		eq(#l, 1, humans .. "+" .. need)
		eq(l[1].bots, need)
		eq(humansIn(l[1]), humans)
	end
	eq(Matchmaking.botsShown(0, 7.9, 3, TIMING), 0)
	eq(Matchmaking.botsShown(0, 8, 3, TIMING), 1)
	eq(Matchmaking.botsShown(0, 10.5, 3, TIMING), 2)
	eq(Matchmaking.botsShown(0, 99, 3, TIMING), 3)
	-- a person who comes while bots arrive takes a seat no bot has taken yet
	local late = tickets({ { 1, 0 }, { 2, 9 } })
	local l = Matchmaking.assemble("quick_ffa", late, 10, TIMING)
	eq(#l, 1, "1 + late + 2 bots")
	eq(l[1].bots, 2)
	-- five people: four go, the fifth waits
	local five = tickets({ { 1, 0 }, { 2, 1 }, { 3, 2 }, { 4, 3 }, { 5, 4 } })
	local lineups5, rest5 = Matchmaking.assemble("quick_ffa", five, 4, TIMING)
	eq(#lineups5, 1)
	eq(#rest5, 1)
	eq(rest5[1].userId, 5)
	local t = Matchmaking.quickTiming(0, 1)
	eq(t.firstDelay, RulesConfig.botFill.firstMin)
	eq(t.gap, RulesConfig.botFill.gapMax)
end)

test("matchmaking quick: every group's bots arrive by that group's own timing", function()
	-- seven people: the first four start at once; the other three wait for one bot, which comes
	-- by the timing of the second group (the one the lobby shows to its people)
	local seven = tickets({ { 1, 0 }, { 2, 1 }, { 3, 2 }, { 4, 3 }, { 5, 10 }, { 6, 11 }, { 7, 12 } })
	local function timing(oldest: Matchmaking.Ticket): Matchmaking.QuickTiming
		return if oldest.userId == 5 then { firstDelay = 30, gap = 2 } else TIMING
	end
	local l, rest = Matchmaking.assemble("quick_ffa", seven, 39.9, timing)
	eq(#l, 1, "the second group waits for its own first bot (10 + 30 s)")
	eq(#rest, 3)
	l = Matchmaking.assemble("quick_ffa", seven, 40, timing)
	eq(#l, 2, "then it starts with one bot")
	eq(l[2].bots, 1)
end)

test("matchmaking 2 v 2: a party plays on one team, singles balance the teams", function()
	local list: { Matchmaking.Ticket } = {
		{ userId = 1, joinedAt = 0 },
		{ userId = 2, joinedAt = 1, party = "p" },
		{ userId = 3, joinedAt = 2 },
		{ userId = 4, joinedAt = 3, party = "p" },
	}
	local lineups = Matchmaking.assemble("quick_2v2", list, 3, TIMING)
	eq(#lineups, 1)
	local seats = lineups[1].seats
	local mode = ModeConfig.get("quick_2v2")
	local teamOf = {}
	for seatId, userId in seats do
		teamOf[userId] = (mode.teams :: { number })[seatId]
	end
	eq(teamOf[2], teamOf[4], "the party together")
	eq(teamOf[1], teamOf[3], "the singles together")
	-- two singles + bots: one person per team
	local two = tickets({ { 1, 0 }, { 2, 0 } })
	local l = Matchmaking.assemble("quick_2v2", two, 99, TIMING)
	eq(#l, 1)
	local a, b = 0, 0
	for seatId, userId in l[1].seats do
		if userId ~= 0 then
			if (mode.teams :: { number })[seatId] == 1 then
				a += 1
			else
				b += 1
			end
		end
	end
	eq(a, 1, "team 1")
	eq(b, 1, "team 2")
end)

test("matchmaking party (7o): one lineup in FFA, waits for its other ticket, no bot-only lineups", function()
	-- FFA: a party of two and three singles: the party never splits across lineups
	local list: { Matchmaking.Ticket } = {
		{ userId = 1, joinedAt = 0 },
		{ userId = 2, joinedAt = 0, party = "p", partySize = 2 },
		{ userId = 3, joinedAt = 1 },
		{ userId = 4, joinedAt = 2 },
		{ userId = 5, joinedAt = 0, party = "p", partySize = 2 },
	}
	local lineups, rest = Matchmaking.assemble("quick_ffa", list, 2, TIMING)
	eq(#lineups, 1, "four people at once")
	local seated = {}
	for _, userId in lineups[1].seats do
		seated[userId] = true
	end
	eq(seated[2] == true, seated[5] == true, "the party is seated together or not at all")
	eq(#rest, 1)
	truthy(rest[1].party == nil, "a single waits, not half of the party")
	-- only one ticket of the party has come: it waits for the other up to partyWait
	local half: { Matchmaking.Ticket } = { { userId = 7, joinedAt = 0, party = "q", partySize = 2 } }
	local wait = Matchmaking.rules.partyWait
	local l0, r0 = Matchmaking.assemble("quick_ffa", half, wait - 0.1, TIMING)
	eq(#l0, 0, "no lineup of bots alone while the party waits")
	eq(#r0, 1)
	local l1 = Matchmaking.assemble("quick_ffa", half, wait + 99, TIMING)
	eq(#l1, 1, "after partyWait the part goes alone")
	eq(l1[1].bots, 3)
	-- a waiting half does not hold up a single: the single's bots come by its own timing
	local mixed: { Matchmaking.Ticket } = {
		{ userId = 8, joinedAt = 0, party = "r", partySize = 2 },
		{ userId = 9, joinedAt = 1 },
	}
	local ready = 1 + TIMING.firstDelay + 2 * TIMING.gap -- 13 s: before partyWait
	truthy(ready < wait)
	local l2 = Matchmaking.assemble("quick_ffa", mixed, ready - 0.1, TIMING)
	eq(#l2, 0, "the single's bots are timed from the single's own search")
	local l3, r3 = Matchmaking.assemble("quick_ffa", mixed, ready, TIMING)
	eq(#l3, 1)
	eq(l3[1].seats[1], 9)
	eq(#r3, 1, "the half of the party still waits")
	eq(r3[1].userId, 8)
	-- 2 v 2: a full party is one team even with bots
	local duo: { Matchmaking.Ticket } = {
		{ userId = 11, joinedAt = 0, party = "s", partySize = 2 },
		{ userId = 12, joinedAt = 0, party = "s", partySize = 2 },
	}
	local l4 = Matchmaking.assemble("quick_2v2", duo, 99, TIMING)
	eq(#l4, 1)
	eq(l4[1].bots, 2)
	local mode = ModeConfig.get("quick_2v2")
	local teamOf = {}
	for seatId, userId in l4[1].seats do
		teamOf[userId] = (mode.teams :: { number })[seatId]
	end
	eq(teamOf[11], teamOf[12], "the party on one team")
end)

test("8s: the quick free-for-all bots play softer; ranked and 2 v 2 keep their level", function()
	truthy(ModeConfig.get("quick_ffa").botEase, "quick FFA eases")
	truthy(not ModeConfig.get("ranked_ffa").botEase, "ranked does not")
	truthy(not ModeConfig.get("quick_2v2").botEase, "2 v 2 does not")
	truthy(ModeConfig.get("ranked_ffa").queueable, "ranked FFA is in the queue")
	eq(ModeConfig.queueOrder[3], "ranked_ffa", "the main ranked mode before the duel")
	local plain = RulesConfig.botLevels.Soldier
	eq(RulesConfig.easedLevel(plain, false), plain, "no ease: the very table")
	local eased = RulesConfig.easedLevel(plain, true)
	truthy(eased.think > plain.think, "thinks slower")
	truthy(eased.wave < plain.wave and eased.workers < plain.workers, "smaller waves and economy")
	truthy(eased.waveShift > plain.waveShift, "first wave later")
	truthy(eased.counter < plain.counter, "counters less")
	eq(eased.rating, plain.rating - RulesConfig.botEase.rating)
	eq(plain.think, 18, "the level table itself is untouched (9p: 18)")
	local brain = BotBrain.new(1, "Boom", 1, 0, "Soldier", true) :: any
	eq(brain.cfg.think, eased.think)
	eq(brain.level, "Soldier", "the level name stays")
	truthy(brain.workerTarget <= (BotBrain.new(1, "Boom", 1, 0, "Soldier") :: any).workerTarget)
end)

test("8y: clean capture plazas, mines on their own cells, watch-fire monuments, winter decor", function()
	local fs = require("@lune/fs")
	local process = require("@lune/process")
	local serde = require("@lune/serde")
	local MapConfig = require("../src/shared/MapConfig")
	fs.writeDir("build/test-world")
	for _, map in { "valley", "isthmus", "frost", "canyon" } do
		local out = "build/test-world/" .. map .. ".json"
		local run = process.exec("lune", { "run", "scripts/ui/world.luau", out, map, "1", "900" })
		truthy(run.ok, map .. " world built: " .. run.stderr)
		local dump = serde.decode("json", fs.readFile(out))
		MapConfig.use(map)
		local plazas, anchors, mineParts, monuments, flowers = {}, {}, {}, {}, 0
		for _, node in MapConfig.nodes do
			if node.kind ~= "Base" then
				table.insert(plazas, node)
			end
		end
		for _, part in dump.parts do
			local x, z = part.cf[1], part.cf[3]
			local path = part.path
			-- flowers, bushes, reeds and pebbles never grow on the paved plazas
			if string.find(path, "FB_World.Decor", 1, true) or string.find(path, "Landmarks.Ford", 1, true) then
				for _, node in plazas do
					local r = node.radius + 2
					truthy((x - node.x) ^ 2 + (z - node.z) ^ 2 > r * r, map .. ": decor on the plaza of " .. node.id)
				end
			end
			local mine = string.match(path, "%.(Mine%-%d+)%.")
			if mine then
				table.insert(mineParts, { mine = mine, x = x, z = z })
			end
			local beacon = string.match(path, "Arena%.Beacons%.(O_%u+)%.")
			if beacon then
				monuments[beacon] = monuments[beacon] or {}
				monuments[beacon][string.match(path, "[^.]+$")] = true
			end
			if string.sub(path, -7) == ".Flower" or string.sub(path, -6) == ".Bloom" then
				flowers += 1
			end
		end
		-- every piece of a mine (mouth, rails, cart, ore) stays on its 3x3 cells
		local seats: { Types.SeatInit } = {}
		for i = 1, MapConfig.current.seats do
			table.insert(seats, { mode = "Bot", userId = nil, name = "B" .. i, side = i })
		end
		local mode = if MapConfig.current.seats == 2 then "ranked_duel" else "quick_ffa"
		local sim = MatchSim.new({ matchId = "world", seed = 1, seats = seats, mode = mode, map = map })
		for _, m in sim.world.mines do
			anchors["Mine" .. m.id] = { m.x, 0, m.z }
		end
		local half = 3 * MapConfig.cellSize / 2 + 0.3
		truthy(#mineParts > 0, map .. ": mines drawn")
		for _, p in mineParts do
			local a = anchors[p.mine]
			truthy(a ~= nil, p.mine .. " anchor")
			truthy(
				math.abs(p.x - a[1]) <= half and math.abs(p.z - a[3]) <= half,
				map .. ": " .. p.mine .. " spills over"
			)
		end
		-- the side beacons are monuments with a fire, keeping the names the client looks for
		local sides = 0
		for id, names in monuments do
			sides += 1
			for _, name in { "Pillar", "Brazier", "Flame", "FlagPole", "Flag" } do
				truthy(names[name], map .. ": " .. id .. " has " .. name)
			end
		end
		truthy(sides >= 2, map .. ": side beacons")
		if MapConfig.current.winter then
			eq(flowers, 0, "no summer flowers on the snow")
		else
			truthy(flowers > 0, map .. ": flowers on the meadows (desert blooms in the canyon)")
		end
	end
	MapConfig.use("valley")
	fs.removeDir("build/test-world")
	-- the sea coast is flat beach, not sand domes taller than the land
	local terrain = fs.readFile("src/client/arena/TerrainView.luau")
	truthy(not string.find(terrain, "FillBall(Vector3.new(bx, -8, bz)", 1, true), "no sand domes")
end)

test("8x: fair seats for bots; the board, chat and signal menus on the kit's wood at the HUD's zoom", function()
	local fs = require("@lune/fs")
	local list: { Types.SeatInit } = {}
	for i = 1, 4 do
		table.insert(list, { mode = "Bot", userId = nil, name = "B" .. i, side = i })
	end
	local sim = MatchSim.new({ matchId = "fair", seed = 7, seats = list })
	-- with nothing between them, every bot picks the next camp round the table, not seat 2 for all
	for i = 1, 4 do
		eq(BotBrain.chooseVictim(BotBrain.new(i, "Boom", 7, 0), sim), i % 4 + 1, "seat " .. i)
	end
	-- the first bot to think turns with the seed instead of always being seat 1
	local firsts = {}
	for seed = 0, 3 do
		local best, at = nil, math.huge
		for i = 1, 4 do
			local t = BotBrain.new(i, "Boom", seed, 0).nextThink
			if t < at then
				best, at = i, t
			end
		end
		firsts[best :: number] = true
	end
	local distinct = 0
	for _ in firsts do
		distinct += 1
	end
	eq(distinct, 4, "every seat leads in some match")
	local social = fs.readFile("src/client/arena/SocialView.luau")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	-- the scoreboard, its card and both menus are wood panels that follow the HUD's zoom
	truthy(string.find(social, 'woodPanel("Scoreboard"', 1, true), "board on wood")
	truthy(string.find(social, 'menuPanel("Phrases", "social.phrases"', 1, true), "phrases on wood")
	truthy(string.find(social, 'menuPanel("Signals", "social.signals"', 1, true), "signals on wood")
	truthy(string.find(social, "SocialView.place(boardZoom)", 1, true), "zoom applied once built")
	-- the side panel is as tall as what it shows
	truthy(string.find(hud, "content <= PANEL_FIT_MAX", 1, true), "panel fits its content")
end)

test("8w: screens fill any monitor; the general's row under his health; the kit tutorial", function()
	local fs = require("@lune/fs")
	local ui = fs.readFile("src/client/common/Ui.luau")
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	local page = fs.readFile("src/client/common/Page.luau")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	local tutorial = fs.readFile("src/client/arena/TutorialRunner.luau")
	-- the canvas is stretched to the screen's shape; blocks keep to their edges in zones
	truthy(string.find(ui, "function Ui.fitCanvas(", 1, true), "fitCanvas")
	truthy(string.find(ui, "canvas.Size = UDim2.fromOffset(math.max(w, size.X / k), math.max(h, size.Y / k))", 1, true))
	for _, zone in
		{ 'zone(0, 0, "TopLeft")', 'zone(1, 0, "TopRight")', 'zone(0, 0.5, "Left")', 'zone(1, 0.5, "Right")' }
	do
		truthy(string.find(menu, zone, 1, true), "menu " .. zone)
	end
	truthy(string.find(menu, "Size = UDim2.new(1, -2 * M, 0, PATH_H)", 1, true), "path along the whole bottom")
	truthy(not string.find(menu, "0.3, 1.6)", 1, true), "no 1.6 cap on the menu")
	truthy(
		string.find(page, 'zone(0, 0, "HeaderLeft")', 1, true)
			and string.find(page, 'zone(1, 0, "HeaderRight")', 1, true)
	)
	-- lead the general and the chat sit in a row under the general's plate
	truthy(string.find(hud, "at(1, 0, GENERAL_ROW_X, 68)", 1, true), "general row")
	truthy(
		string.find(hud, "for _, button in { refs.chat, refs.ping, refs.gift } do", 1, true),
		"laid out from the right"
	)
	-- the training card on the kit's wood at the HUD's scale
	truthy(string.find(tutorial, 'Ui.panel("kit_wood"', 1, true), "tutorial on wood")
	truthy(string.find(tutorial, "Ui.fitCanvas(gui, canvas, 1280, 540)", 1, true), "tutorial at the HUD's scale (9h)")
end)

test("8v: a card tap adds one squad; a short-lived Selected line and ✕; no groups row", function()
	local fs = require("@lune/fs")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	local controller = fs.readFile("src/client/arena/Controller.luau")
	-- a card adds the next squad of its type; past the last one the type is let go
	truthy(string.find(controller, "function Controller.addCard(kind: string)", 1, true), "addCard")
	truthy(string.find(hud, "Controller.addCard(kind)", 1, true), "cards add")
	-- the groups row and the always-on selection strip are gone from the screen
	truthy(not string.find(hud, "HOLD_TO_SAVE", 1, true), "no groups row")
	truthy(not string.find(hud, "recallGroup", 1, true), "groups stay on the keyboard only")
	-- "Selected: ..." shows for a moment after the player's own change, not when squads fall
	truthy(string.find(hud, "SELECTION_SECONDS", 1, true), "short-lived selection line")
	truthy(string.find(hud, "if not quiet then", 1, true), "quiet changes stay hidden")
	truthy(string.find(controller, 'setSelection({ mode = "none" }, true)', 1, true), "falls are quiet")
	-- the Deselect button while anything is selected (stage 9l: "all troops" too, for phones)
	truthy(string.find(hud, 'Controller.selection.mode ~= "none" and #squads > 0', 1, true), "Deselect rule")
	for _, lang in { "en", "ru" } do
		truthy(Locale.has(lang, "select.noneOfType"), lang .. " select.noneOfType")
		truthy(not Locale.has(lang, "hud.groupHint"), lang .. " no group hint")
	end
end)

test("8u: the match HUD on the HUD kit: layout edges, kit pieces, plates, panel kinds", function()
	local fs = require("@lune/fs")
	local ArtConfig = require("../src/shared/ArtConfig")
	local RulesConfig = require("../src/shared/RulesConfig")
	-- the kit's pieces are packed, uploaded and stretch where they should
	truthy(ArtConfig.atlases.hud1 and ArtConfig.atlases.hud1 > 0, "hud atlas id")
	for _, key in { "hud_plate", "hud_toast", "hud_general", "hud_card", "hud_build", "hud_minimap_frame" } do
		local piece = ArtConfig.pieces[key]
		truthy(piece and piece.atlas == "hud1" and piece.slice, key .. " slices")
	end
	for _, kind in { "Worker", "Guard", "Ranger", "Rider", "Ram" } do
		truthy(ArtConfig.pieces["ub_" .. kind], "troop picture " .. kind)
	end
	for _, btype in RulesConfig.buildingOrder do
		truthy(ArtConfig.pieces["ub_" .. btype], "building picture " .. btype)
	end
	for _, side in RulesConfig.sides do
		truthy(ArtConfig.pieces["team_" .. side.id], "team banner " .. side.id)
	end
	for _, key in { "act_follow", "act_stop", "act_return", "act_home", "act_general", "act_battle", "act_queue" } do
		truthy(ArtConfig.pieces[key], key)
	end
	local hud = fs.readFile("src/client/arena/Hud.luau")
	-- blocks keep to their edges of the kit's canvas
	truthy(string.find(hud, "return UDim2.new(ax, x - ax * W, ay, y - ay * H)", 1, true), "edge placement")
	for _, block in
		{
			"at(0, 0, 16, 12)",
			"at(0.5, 0, 336, 10)",
			"at(0.5, 0, 400, 70)",
			"at(1, 0, 1001, 12)",
			"at(1, 0, 1215, 12)",
			"at(0, 1, 292, 579)",
			"at(1, 1, 826, 570)",
			"at(0, 1, 454, 579)",
		}
	do
		truthy(string.find(hud, block, 1, true), "block " .. block)
	end
	-- the minimap sits where the HUD says, and the social buttons moved into the HUD
	truthy(string.find(hud, "MapPanel.placeMini(", 1, true), "minimap corner")
	truthy(string.find(fs.readFile("src/client/arena/MapPanel.luau"), "function MapPanel.placeMini(", 1, true))
	local social = fs.readFile("src/client/arena/SocialView.luau")
	truthy(not string.find(social, "topButton(", 1, true), "no top buttons over the general")
	truthy(string.find(hud, "SocialView.togglePhrases()", 1, true), "chat button")
	truthy(string.find(hud, "SocialView.toggleBoard()", 1, true), "plates open the board")
	-- the panel: cards, the gold level-up and small actions; explicit heights in the list
	truthy(string.find(hud, 'end, "act_repair", "action")', 1, true), "repair action")
	truthy(string.find(hud, 'end, "ub_Veteran", "main")', 1, true), "gold level-up")
	truthy(
		not string.find(
			hud,
			"AutomaticSize = Enum.AutomaticSize.Y,\n\t\tBackgroundTransparency = 1,\n\t\tParent = body"
		)
	)
	-- bots stay unmarked on the plates
	truthy(not string.find(hud, '"hud.bot"', 1, true), "no bot tag")
	-- the new words exist in both languages
	for _, key in
		{
			"hud.ally",
			"hud.workers",
			"hud.home",
			"hud.toGeneral",
			"hud.noAlert",
			"hud.generalFight",
			"hud.generalAuto",
			"hud.generalDown",
			"select.noneOfType",
			"panel.training",
			"panel.researchTitle",
		}
	do
		truthy(Locale.has("en", key) and Locale.has("ru", key), "locale " .. key)
	end
end)

test("8t: the UI pack polish: set portraits, kit skins kept, readable counters, row sizes", function()
	local fs = require("@lune/fs")
	-- a faction set shows its general from the key art, not the player's face
	local looks = fs.readFile("src/client/arena/Looks.luau")
	truthy(string.find(looks, 'item.slot == "army"', 1, true), "set preview branch")
	truthy(string.find(looks, "ArtConfig.factions[id]", 1, true), "set preview art")
	local shop = fs.readFile("src/client/arena/ShopView.luau")
	-- clearing a panel keeps its kit skin (the bundle strip lost its parchment)
	truthy(string.find(shop, 'child.Name ~= "ArtSkin"', 1, true), "clear keeps skins")
	truthy(string.find(shop, 'refs.bundle = Ui.panel("kit_caption"', 1, true), "bundle on parchment")
	-- forge cards are kit slot cards spread over the row
	truthy(string.find(shop, "1 / FORGE_COLUMNS", 1, true), "forge grid fills the row")
	local career = fs.readFile("src/client/arena/CareerView.luau")
	truthy(string.find(career, "local count = bar.caption", 1, true), "quest count inside the bar")
	truthy(string.find(career, 'icon = "icon_trophy"', 1, true), "stats header icons")
	-- the four statistics rows fit the sheet: 58 + 3 * 44 + 40 must stay under 294 - 48
	truthy(58 + 3 * 44 + 40 <= 294 - 48, "stats rows fit")
	truthy(string.find(career, "Position = UDim2.fromOffset(10, 58 + (r - 1) * 44)", 1, true), "stats row pitch")
	-- rows of chips and tabs share one text size
	local page = fs.readFile("src/client/common/Page.luau")
	truthy(string.find(page, "function Page.oneLineRow(", 1, true), "oneLineRow")
	truthy(
		string.find(fs.readFile("src/client/arena/MenuScreen.luau"), "Page.oneLineRow(row.chips", 1, true),
		"custom chips"
	)
	-- locale: the new keys exist in both languages
	for _, key in { "bundle.title", "bundle.detail", "bundle.complete", "career.statMode.ranked_ffa" } do
		truthy(Locale.has("ru", key) and Locale.has("en", key), key)
	end
end)

test("matchmaking: join in progress routed until 0:45, accepted at 0:30, refused at 1:05", function()
	local tps = RulesConfig.ticksPerSecond
	truthy(Matchmaking.canAccept("quick_ffa", 30 * tps), "0:30 accepted")
	truthy(not Matchmaking.canAccept("quick_ffa", 65 * tps), "1:05 refused")
	truthy(Matchmaking.canRoute("quick_2v2", 40 * tps), "routed at 0:40")
	truthy(not Matchmaking.canRoute("quick_2v2", 50 * tps), "no route at 0:50")
	truthy(not Matchmaking.canAccept("ranked_ffa", 1), "ranked never")
	truthy(not Matchmaking.canAccept("ranked_duel", 1), "duel never")
end)

test("matchmaking ranked: 4+0, 3+1 after 40 s, 2+2 after 2 min, 1 alone after 90 s; windows widen", function()
	local four = tickets({ { 1, 0, 1000 }, { 2, 0, 1050 }, { 3, 0, 980 }, { 4, 0, 1020 } })
	local l = Matchmaking.assemble("ranked_ffa", four, 1)
	eq(#l, 1, "4+0")
	eq(l[1].bots, 0)
	-- someone else searches too (far away in rating): the group waits the full time for people
	local three = tickets({ { 1, 0, 1000 }, { 2, 5, 1000 }, { 3, 10, 1000 }, { 9, 0, 2400 } })
	eq(#(Matchmaking.assemble("ranked_ffa", three, 49)), 0, "3: waiting for a fourth")
	l = Matchmaking.assemble("ranked_ffa", three, 50)
	eq(#l, 1, "3+1")
	eq(l[1].bots, 1)
	local two = tickets({ { 1, 0, 1000 }, { 2, 30, 1000 }, { 9, 100, 2400 } })
	eq(#(Matchmaking.assemble("ranked_ffa", two, 149)), 0, "2: not before 2 minutes")
	l = Matchmaking.assemble("ranked_ffa", two, 150)
	eq(#l, 1, "2+2 after both waited 2 minutes")
	eq(l[1].bots, 2)
	-- stage 8s: one person with nobody else searching plays three bots after 90 s
	local one = tickets({ { 1, 0, 1000 } })
	eq(#(Matchmaking.assemble("ranked_ffa", one, 89)), 0, "1 alone: not before 90 s")
	l = Matchmaking.assemble("ranked_ffa", one, 90)
	eq(#l, 1, "1 alone after 90 s")
	eq(l[1].bots, 3)
	eq(l[1].seats[1], 1, "the person on the first seat")
	eq(l[1].seats[2], 0, "bots on the others")
	-- someone else searches (too far in rating to join): the lone one waits for people
	local oneOfTwo = tickets({ { 1, 0, 1000 }, { 9, 0, 2400 } })
	eq(#(Matchmaking.assemble("ranked_ffa", oneOfTwo, 100)), 0, "1 waits while another searches")
	-- far ratings: not at first, any rating after 6 minutes
	local far = tickets({ { 1, 0, 1000 }, { 2, 0, 1700 }, { 3, 0, 1000 }, { 4, 0, 1000 } })
	local early = Matchmaking.assemble("ranked_ffa", far, 1)
	eq(#early, 0, "1700 does not fit at first")
	l = Matchmaking.assemble("ranked_ffa", far, 360)
	eq(#l, 1)
	eq(l[1].bots, 0, "everyone fits after 6 minutes")
	eq(Matchmaking.ratingWindow(0), 100)
	eq(Matchmaking.ratingWindow(20), 150)
	eq(Matchmaking.ratingWindow(180), 500)
	eq(Matchmaking.ratingWindow(400), math.huge)
	eq(Matchmaking.declinePause(1), 60)
	eq(Matchmaking.declinePause(2), 300)
	eq(Matchmaking.declinePause(9), 900)
end)

test("8e: a group that is the whole queue waits less; a thin queue widens windows twice as fast", function()
	-- nobody else searches: three wait 25 s, two wait 60 s
	local three = tickets({ { 1, 0, 1000 }, { 2, 5, 1000 }, { 3, 10, 1000 } })
	eq(#(Matchmaking.assemble("ranked_ffa", three, 34)), 0, "three alone: not before 25 s")
	local l = Matchmaking.assemble("ranked_ffa", three, 35)
	eq(#l, 1)
	eq(l[1].bots, 1)
	local two = tickets({ { 1, 0, 1000 }, { 2, 30, 1000 } })
	eq(#(Matchmaking.assemble("ranked_ffa", two, 89)), 0, "two alone: not before 60 s")
	l = Matchmaking.assemble("ranked_ffa", two, 90)
	eq(#l, 1)
	eq(l[1].bots, 2)
	-- duel 300 apart: the window reaches 300 after 80 s, after 40 s when the two are the queue
	local pair = tickets({ { 1, 0, 1000 }, { 2, 0, 1300 } })
	eq(#(Matchmaking.assemble("ranked_duel", pair, 39)), 0)
	eq(#(Matchmaking.assemble("ranked_duel", pair, 40)), 1, "thin queue: twice as fast")
	local busy = tickets({ { 1, 0, 1000 }, { 2, 0, 1300 }, { 3, 0, 2400 } })
	eq(#(Matchmaking.assemble("ranked_duel", busy, 40)), 0, "three searching: the usual speed")
	local both = Matchmaking.assemble("ranked_duel", busy, 80)
	eq(#both, 2)
	eq(both[1].bots, 0, "the two people together")
	eq(both[2].bots, 1, "the one left alone in the queue plays a bot (8s)")
end)

test("8e: search preview shows who fits now, the window and when bots step in", function()
	local list = tickets({ { 1, 0, 1000 }, { 2, 10, 1060 }, { 3, 20, 1800 } })
	local p = Matchmaking.preview("ranked_ffa", list, 1, 30)
	truthy(p, "in the queue")
	local preview = p :: Matchmaking.Preview
	eq(#preview.group, 2, "1800 does not fit yet")
	eq(preview.group[1].userId, 1, "the player first")
	eq(preview.searching, 3)
	eq(preview.waited, 30)
	eq(preview.window, Matchmaking.ratingWindow(60), "three searching for four seats: a thin queue, twice as fast")
	eq(preview.botsIn, Matchmaking.rules.rankedTwoWait - 20, "two together for 20 s")
	eq(Matchmaking.preview("ranked_ffa", list, 99, 30), nil, "not searching")
	local duel = Matchmaking.preview("ranked_duel", list, 1, 30) :: Matchmaking.Preview
	eq(duel.botsIn, nil, "the duel: others search, no bot")
	local loneDuel = Matchmaking.preview("ranked_duel", tickets({ { 1, 0, 1000 } }), 1, 20) :: Matchmaking.Preview
	eq(loneDuel.botsIn, Matchmaking.rules.rankedDuelWaitAlone - 20, "the duel alone: a bot after 60 s")
	local late = Matchmaking.preview("ranked_duel", list, 1, 400) :: Matchmaking.Preview
	eq(late.window, -1, "any rating after 6 minutes")
	local lone = Matchmaking.preview("ranked_ffa", tickets({ { 1, 0, 1000 } }), 1, 30) :: Matchmaking.Preview
	eq(lone.botsIn, Matchmaking.rules.rankedOneWaitAlone - 30, "alone: three bots after 90 s (8s)")
	local quick = Matchmaking.preview("quick_ffa", tickets({ { 1, 0 }, { 2, 1 } }), 2, 5) :: Matchmaking.Preview
	eq(#quick.group, 2)
	eq(quick.window, 0)
end)

test("8e: queue lab — thin ranked queues lose few people, busy duels stay fair", function()
	local Queue = require("./queue")
	local ffa = Queue.run("ranked_ffa", 1, 6, 3)
	truthy(ffa.arrived > 250, "people arrived")
	truthy(ffa.quitShare < 0.1, "ranked FFA at 1 search/min: quit " .. ffa.quitShare)
	local duel = Queue.run("ranked_duel", 8, 2, 3)
	truthy(duel.spreadMean < 90, "busy duel spread " .. duel.spreadMean)
	truthy(duel.waitMedian < 20, "busy duel median wait " .. duel.waitMedian)
	-- the run leaves the live rules as they were
	local saved = Matchmaking.rules.rankedTwoWait
	Queue.run("ranked_ffa", 2, 0.5, 1, { rankedTwoWait = 999 })
	eq(Matchmaking.rules.rankedTwoWait, saved)
end)

test("matchmaking ranked: friends are kept apart when another lineup is possible", function()
	local list = tickets({ { 1, 0 }, { 2, 0 }, { 3, 0 }, { 4, 0 }, { 5, 0 } })
	list[1].friends = { 2 }
	local l, rest = Matchmaking.assemble("ranked_ffa", list, 1)
	eq(#l, 1)
	eq(#rest, 1)
	eq(rest[1].userId, 2, "the friend waits for another match")
	-- only four people: friends play together rather than not at all... after the 3+1 wait
	local four = tickets({ { 1, 0 }, { 2, 0 }, { 3, 0 }, { 4, 0 } })
	four[1].friends = { 2 }
	l = Matchmaking.assemble("ranked_ffa", four, 1)
	eq(#l, 1, "together when apart cannot start")
	eq(l[1].bots, 0)
end)

test("matchmaking duel: two people; one alone in the queue meets a bot after 60 s", function()
	local alone = tickets({ { 1, 0, 1000 } })
	eq(#(Matchmaking.assemble("ranked_duel", alone, 59)), 0, "alone: not before 60 s")
	local vsBot = Matchmaking.assemble("ranked_duel", alone, 60)
	eq(#vsBot, 1, "alone after 60 s: against a bot (8s)")
	eq(vsBot[1].bots, 1)
	eq(vsBot[1].seats[1], 1)
	-- another searcher far in rating: the two wait for each other (windows widen), no bot
	local apart = tickets({ { 1, 0, 1000 }, { 2, 0, 2400 } })
	eq(#(Matchmaking.assemble("ranked_duel", apart, 60)), 0, "someone else searches: no bot")
	local l = Matchmaking.assemble("ranked_duel", tickets({ { 1, 0, 1000 }, { 2, 3, 1040 } }), 5)
	eq(#l, 1)
	eq(l[1].bots, 0)
	eq(#l[1].seats, 2)
	eq(#(Matchmaking.assemble("custom", tickets({ { 1, 0 } }), 99)), 0, "custom is not matched")
end)

test("online lineup: an absent person starts as a takeover bot and takes the seat back", function()
	local inits = seats()
	inits[2] = { mode = "TakeoverBot", userId = 222, name = "Late", side = 2 }
	local sim = MatchSim.new({ matchId = "online", seed = 5, seats = inits, mode = "quick_ffa" })
	local brain = BotBrain.new(2, "Boom", 5, 0)
	for _ = 1, 200 do
		BotBrain.think(brain, sim)
		MatchSim.step(sim)
	end
	truthy(#workersOf(sim, 2) > RulesConfig.startWorkers, "the takeover bot plays the seat")
	MatchSim.setSeatMode(sim, 2, "Human")
	eq(sim.seats[2].mode, "Human")
	eq(sim.seats[2].userId, 222)
	stepN(sim, 10)
end)

test("places: the role follows the place; Studio and unknown places play alone", function()
	eq(PlaceConfig.role(PlaceConfig.lobbyPlaceId, false), "lobby")
	eq(PlaceConfig.role(PlaceConfig.arenaPlaceId, false), "arena")
	eq(PlaceConfig.role(PlaceConfig.lobbyPlaceId, true), "solo", "Studio")
	eq(PlaceConfig.role(0, false), "solo", "an unpublished place")
	truthy(PlaceConfig.lobbyPlaceId ~= PlaceConfig.arenaPlaceId, "two places")
end)

-- Progress and profile (GDD section 8, 11) ------------------------------------------------------

test("progress: level curve 2 = 100, 5 = 550, 10 = 1800, 20 = 6175, then 900 a level", function()
	eq(Progress.xpForLevel(1), 0)
	eq(Progress.xpForLevel(2), 100)
	eq(Progress.xpForLevel(5), 550)
	eq(Progress.xpForLevel(10), 1800)
	eq(Progress.xpForLevel(20), 6175)
	eq(Progress.xpForLevel(21), 6175 + 900)
	eq(Progress.xpForLevel(100), 6175 + 900 * 80)
	local level, into, need = Progress.levelOf(560)
	eq(level, 5)
	eq(into, 10)
	eq(need, Progress.xpForLevel(6) - 550)
	eq(Progress.step(1), "recruit")
	eq(Progress.step(5), "sentry")
	eq(Progress.step(10), "captain")
	eq(Progress.step(20), "marshal")
	eq(Progress.step(50), "warlord")
	eq(Progress.step(100), "keeper")
	eq(Progress.levelReward(3).embers, 20)
	eq(Progress.levelReward(5).fieldKeys, 1)
	eq(Progress.levelReward(10).items, 1)
	eq(Progress.levelReward(25).royalKeys, 1)
	eq(Progress.levelReward(25).embers, 300)
	eq(Progress.levelReward(100).title, "keeper")
	eq(Progress.levelReward(101).embers, 25)
end)

test("progress: match rewards by mode and place, ranked +20%, first win of the day +100 xp, +20 Embers", function()
	local r = Progress.matchReward("quick_ffa", 1, false)
	eq(r.xp, 120)
	eq(r.embers, 26)
	eq(Progress.matchReward("quick_ffa", 4, true).xp, 70, "first win needs a win")
	eq(Progress.matchReward("quick_2v2", 1, false).embers, 24)
	eq(Progress.matchReward("quick_2v2", 2, false).xp, 80)
	eq(Progress.matchReward("ranked_duel", 1, false).xp, 120, "100 + 20%")
	eq(Progress.matchReward("ranked_ffa", 2, false).embers, 26, "22 + 20%")
	local first = Progress.matchReward("quick_ffa", 1, true)
	eq(first.xp, 220)
	eq(first.embers, 26 + 20)
	truthy(first.firstWin)
	eq(Progress.matchReward("custom", 1, true).xp, 0, "custom games give nothing")
end)

test("progress: participation needs half the time (180 s min), 3 useful minutes, staying", function()
	local tps = RulesConfig.ticksPerSecond
	truthy(Progress.qualified(400 * tps, 720 * tps, 3, true), "a full match")
	truthy(not Progress.qualified(300 * tps, 720 * tps, 3, true), "less than half")
	truthy(not Progress.qualified(720 * tps, 720 * tps, 2, true), "two useful minutes")
	truthy(not Progress.qualified(720 * tps, 720 * tps, 5, false), "left before the result")
	truthy(Progress.qualified(120 * tps, 120 * tps, 3, true), "knocked out at 2:00, played all of it")
	truthy(
		Progress.qualified(100 * tps, 100 * tps, 2, true),
		"a duel over at 1:40: two useful minutes are all there were"
	)
	truthy(not Progress.qualified(100 * tps, 100 * tps, 1, true), "a duel over at 1:40 with one useful minute")
end)

test("elo: equal sizes, zero sum, stronger beats weaker for less", function()
	-- a duel between equals: +15 / -15
	eq(Elo.change(1000, 1, { { rating = 1000, place = 2 } }, "duel"), 15)
	eq(Elo.change(1000, 2, { { rating = 1000, place = 1 } }, "duel"), -15)
	-- FFA of four equals: about +20, +7, -7, -20, summing to zero
	local function ffa(ratings: { number }, places: { number }, kind: string?): { number }
		local out = {}
		for i, r in ratings do
			local opponents = {}
			for j, o in ratings do
				if j ~= i then
					table.insert(opponents, { rating = o, place = places[j] })
				end
			end
			table.insert(out, Elo.change(r, places[i], opponents, kind or "ffa"))
		end
		return out
	end
	local equal = ffa({ 1000, 1000, 1000, 1000 }, { 1, 2, 3, 4 })
	eq(equal[1], 20)
	eq(equal[2], 7)
	eq(equal[3], -7)
	eq(equal[4], -20)
	-- any ratings: the exact changes of people sum to zero (no inflation)
	local ratings, places = { 1480, 1020, 760, 1210 }, { 3, 1, 4, 2 }
	local sum = 0
	for i, r in ratings do
		local opponents = {}
		for j, o in ratings do
			if j ~= i then
				table.insert(opponents, { rating = o, place = places[j] })
			end
		end
		sum += Elo.exactChange(r, places[i], opponents, "ffa")
	end
	truthy(math.abs(sum) < 1e-9, "zero sum, got " .. sum)
	local rounded = ffa(ratings, places)
	local total = 0
	for _, d in rounded do
		total += d
	end
	truthy(math.abs(total) <= 2, "rounding keeps it near zero")
	-- the first is always up, the last always down
	truthy(rounded[2] > 0 and rounded[3] < 0)
	-- beating a weaker player gives less than beating a stronger one
	local easy = Elo.change(1600, 1, { { rating = 1000, place = 2 } }, "duel")
	local hard = Elo.change(1000, 1, { { rating = 1600, place = 2 } }, "duel")
	truthy(easy >= 0 and easy < 5 and hard > 25, "easy " .. easy .. ", hard " .. hard)
	-- a draw between equals moves nothing
	eq(Elo.change(1000, 1, { { rating = 1000, place = 1 } }, "duel"), 0)
	-- limits: 40 a match, 80 in calibration; the leave penalty on top
	truthy(math.abs(Elo.change(100, 1, { { rating = 3000, place = 2 } }, "duel")) <= Elo.maxChange)
	eq(Elo.change(1000, 1, { { rating = 1000, place = 2 } }, "duel", { calibrating = true }), 30)
	eq(Elo.change(1000, 2, { { rating = 1000, place = 1 } }, "duel", { left = true }), -25)
	-- bots count half
	local withBots = Elo.change(1000, 1, {
		{ rating = 1050, place = 2, bot = true },
		{ rating = 1050, place = 3, bot = true },
		{ rating = 1000, place = 4 },
	}, "ffa")
	truthy(withBots > 0 and withBots < 20, "bots half: " .. withBots)
	-- never under the floor
	eq(Elo.apply(110, -40), Elo.floor)
end)

test("elo: levels 1..10 by the number, seasons and the soft reset", function()
	eq((Elo.levelOf(100)), 1)
	eq((Elo.levelOf(699)), 1)
	eq((Elo.levelOf(700)), 2)
	eq((Elo.levelOf(1000)), 4, "the start is level 4")
	eq((Elo.levelOf(1050)), 5)
	eq((Elo.levelOf(1999)), 9)
	local level, min, nextMin = Elo.levelOf(2400)
	eq(level, 10)
	eq(min, 2000)
	eq(nextMin, nil, "level 10 is the top")
	eq(Elo.levelName(10), "overlord")
	eq((Elo.seasonOf(0)), 1, "before the first season it is season 1")
	eq((Elo.seasonOf(Elo.seasonStart + 5)), 1)
	eq((Elo.seasonOf(Elo.seasonStart + Elo.seasonSeconds)), 2)
	eq(Elo.softReset(2000), 1500)
	eq(Elo.softReset(600), 800)
	eq(Elo.softReset(1000), 1000)
end)

test("profile: ranked matches move the rating, leaves pause the search, seasons reset", function()
	local t0 = Elo.seasonStart + 1000
	local data = Profile.new(t0)
	eq(data.rating.value, 1000)
	local function ranked(id: string, place: number, left: boolean?, at: number?): Profile.MatchEntry
		return {
			matchId = id,
			mode = "ranked_duel",
			place = place,
			seats = 2,
			qualified = not left,
			at = at or t0,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
			rated = {
				kind = "duel",
				place = place,
				opponents = { { rating = 1000, place = 3 - place } },
				left = left == true,
			},
			left = left,
		}
	end
	local a = Profile.applyMatch(data, ranked("r1", 1), 7) :: any
	eq(a.rating.change, 30, "calibration doubles: +30 for an equal win")
	eq(a.rating.calibrating, true)
	eq(data.rating.value, 1030)
	eq(data.history[1].rating, 30)
	for i = 2, 5 do
		Profile.applyMatch(data, ranked("r" .. i, 1), 7)
	end
	eq(data.rating.played, 5)
	local before = data.rating.value
	local b = Profile.applyMatch(data, ranked("r6", 2), 7) :: any
	eq(b.rating.calibrating, false, "after 5 matches the normal size")
	truthy(b.rating.change < 0 and b.rating.change > -30)
	eq(data.rating.value, before + b.rating.change)
	eq(Profile.applyMatch(data, ranked("r6", 2), 7), nil, "once per match")
	-- leaving: the last place and -10 more; 3 leaves in a week pause the ranked search
	local c = Profile.applyMatch(data, ranked("l1", 2, true, t0 + 10), 7) :: any
	truthy(c.rating.change <= -Elo.leavePenalty - 1)
	eq(data.history[1].left, true)
	eq(Profile.rankedPause(data, t0 + 20), 0, "one leave: no pause")
	Profile.applyMatch(data, ranked("l2", 2, true, t0 + 30), 7)
	Profile.applyMatch(data, ranked("l3", 2, true, t0 + 40), 7)
	truthy(Profile.rankedPause(data, t0 + 50) > 0, "three leaves: paused")
	eq(Profile.rankedPause(data, t0 + 40 + Profile.leavePause + 1), 0, "for 30 minutes")
	-- a leave gives no xp and no quests
	eq(c.xp, 0)
	-- the view shows the level and the calibration
	local view = Profile.view(data, 7, t0 + 60)
	eq(view.rating.value, data.rating.value)
	eq(view.rating.calibrationLeft, 0)
	eq(view.rating.level, (Elo.levelOf(data.rating.value)))
	-- a new season: soft reset, calibration again, the old season kept
	local value = data.rating.value
	local nextSeason = Elo.seasonStart + Elo.seasonSeconds + 100
	eq(Profile.view(data, 7, nextSeason).rating.value, Elo.softReset(value), "the view shows the reset at once")
	eq((Profile.currentRating(data, nextSeason)), Elo.softReset(value))
	Profile.applyMatch(data, ranked("s2", 1, false, nextSeason), 7)
	eq(data.rating.season, 2)
	eq(data.rating.played, 1)
	eq(#data.rating.seasons, 1)
	eq(data.rating.seasons[1].value, value)
	-- the season reward: a title by the peak level (calibrated), items from level 5 and 8
	local peakTitle = Profile.seasonTitle(1, data.rating.seasons[1].peak)
	eq(data.rating.seasons[1].title, peakTitle)
	truthy(table.find(data.titles, peakTitle), "the season title is given")
	eq(string.match(peakTitle, "^season:1:%a+$") ~= nil, true)
	-- the view of a profile from an old season shows the new one without changing it
	local stale = Profile.new(t0)
	stale.rating.value, stale.rating.peak, stale.rating.played = 1400, 1450, 3
	local seen = Profile.view(stale, 7, nextSeason).rating
	eq(seen.season, 2)
	eq(seen.value, Elo.softReset(1400))
	eq(stale.rating.season, 1, "the view writes nothing")
	-- not calibrated: the season is kept, but without a reward
	local items = stale.unclaimedItems
	Profile.syncSeason(stale, nextSeason)
	eq(stale.rating.seasons[1].title, nil)
	eq(#stale.titles, 0)
	eq(stale.unclaimedItems, items)
	-- level 8 peak: a frame and a banner trim
	local strong = Profile.new(t0)
	strong.rating.value, strong.rating.peak, strong.rating.played = 1600, 1650, 12
	Profile.syncSeason(strong, nextSeason)
	eq(strong.unclaimedItems, 2)
	eq(strong.titles[1], "season:1:commander")
	-- quick matches move only the hidden skill
	local quick: Profile.MatchEntry = {
		matchId = "q1",
		mode = "quick_ffa",
		place = 1,
		seats = 4,
		qualified = true,
		at = nextSeason,
		captures = 0,
		kills = 0,
		razed = 0,
		deliveries = 0,
		gathered = 0,
		skill = {
			kind = "ffa",
			place = 1,
			opponents = {
				{ rating = 1000, place = 2 },
				{ rating = 1000, place = 3 },
				{ rating = 1000, place = 4 },
			},
		},
	}
	local rating = data.rating.value
	local q = Profile.applyMatch(data, quick, 7) :: any
	eq(q.rating, nil)
	eq(data.rating.value, rating, "the banner rating stays")
	eq(data.rating.skill, 1020, "the hidden skill moves")
	-- migration gives an old profile a rating
	local old = Profile.migrate({ xp = 10 }, t0)
	eq(old.rating.value, 1000)
	eq(#old.rating.leaves, 0)
end)

test("catalog: a showcase of 4 a day, one deal, the same for everyone", function()
	local a, b = Catalog.showcase(400), Catalog.showcase(400)
	eq(#a, Catalog.showcaseSize)
	local seen, legendary = {}, 0
	for i, offer in a do
		eq(offer.id, b[i].id, "the same showcase for the same day")
		truthy(not seen[offer.id], "different items")
		seen[offer.id] = true
		local item = Catalog.get(offer.id) :: Catalog.Item
		truthy(item.rarity ~= "free", "free items are not sold")
		-- legendary items are Robux only, except the legendary faction sets (8o: Embers only)
		legendary += if item.rarity == "legendary" and item.slot ~= "army" then 1 else 0
		eq(offer.deal, i == 1)
		if offer.deal then
			truthy(offer.price < (Catalog.priceOf(item) :: number), "the deal is cheaper")
			eq(Catalog.priceOn(offer.id, 400), offer.price)
		end
	end
	eq(legendary, 0)
	local differs = false
	for day = 401, 410 do
		if Catalog.showcase(day)[1].id ~= a[1].id then
			differs = true
		end
	end
	truthy(differs, "the showcase changes by day")
	-- every item has a slot, a known rarity and what it shows
	for _, item in Catalog.items do
		truthy((Catalog.prices[item.rarity] or Catalog.robuxPrices[item.rarity]) ~= nil, item.id)
		local shows = if item.slot == "emblem"
			then item.glyph ~= nil
			elseif item.slot == "capture" then item.glyph ~= nil and item.fx ~= nil
			elseif item.slot == "army" then item.glyph ~= nil and Armies.styles[item.id] ~= nil
			else (item.color or item.colors) ~= nil
		truthy(shows, item.id)
	end
end)

test("profile: buying, tokens and looks; a retried purchase never pays twice", function()
	local now = 500 * 86400 + 10
	local data = Profile.new(now)
	data.embers = 100
	-- find a common item that is not today's deal
	local common = nil
	local dealId = Catalog.showcase(500)[1].id
	for _, item in Catalog.items do
		if item.rarity == "common" and item.id ~= dealId then
			common = item.id
			break
		end
	end
	local bought = Profile.buy(data, common, "op1", now) :: any
	eq(bought.price, 60)
	eq(data.embers, 40)
	truthy(Profile.owns(data, common))
	local again, why = Profile.buy(data, common, "op1", now)
	eq(again, nil)
	eq(why, "done", "the same operation is not paid again")
	eq(data.embers, 40)
	eq(select(2, Profile.buy(data, common, "op2", now)), "owned")
	eq(select(2, Profile.buy(data, "emblem_lion", "op3", now)), "embers", "600 is too much")
	data.embers = 10000
	eq(select(2, Profile.buy(data, "emblem_dragon", "op3b", now)), "robux", "legendary: Robux only")
	eq(Catalog.priceOn("emblem_dragon", 500), nil)
	data.embers = 40
	eq(select(2, Profile.buy(data, "emblem_swords", "op4", now)), "badRequest", "free items are not sold")
	-- tokens: common and rare only
	data.unclaimedItems = 1
	eq(select(2, Profile.buy(data, "emblem_lion", "op5", now, true)), "badRequest", "epic is not for a token")
	local token = Profile.buy(data, "emblem_wolf", "op6", now, true) :: any
	eq(token.price, 0)
	eq(data.unclaimedItems, 0)
	eq(data.embers, 40)
	eq(select(2, Profile.buy(data, "frame_silver", "op7", now, true)), "noTokens")
	-- looks: defaults, owned items, titles held
	eq(Profile.looks(data).emblem, "emblem_swords")
	eq(Profile.looks(data).frame, "frame_plain")
	truthy(Profile.equip(data, "emblem", "emblem_wolf"))
	eq(Profile.looks(data).emblem, "emblem_wolf")
	eq(select(2, Profile.equip(data, "frame", "frame_gold")), "badRequest", "not owned")
	eq(select(2, Profile.equip(data, "emblem", "frame_plain")), "badRequest", "wrong slot")
	eq(select(2, Profile.equip(data, "title", "keeper")), "badRequest", "a title not held")
	table.insert(data.titles, "season:1:knight")
	truthy(Profile.equip(data, "title", "season:1:knight"))
	eq(Profile.looks(data).title, "season:1:knight")
	truthy(Profile.equip(data, "title", nil))
	eq(Profile.looks(data).title, nil)
	-- the view shows the showcase and the tokens
	local view = Profile.view(data, 7, now)
	eq(#view.shop.offers, Catalog.showcaseSize)
	eq(view.shop.tokens, 0)
	eq(view.looks.emblem, "emblem_wolf")
	-- an old profile gets the new fields
	local old = Profile.migrate({ xp = 5 }, now)
	eq(#old.owned, 0)
	eq(Profile.looks(old).frame, "frame_plain")
end)

test("profile: Robux products: packs double once, items, a receipt never pays twice", function()
	local data = Profile.new(0)
	local g = Profile.grantProduct(data, "pack_campfire", "p1") :: any
	eq(g.embers, 220, "the first purchase of a pack: double")
	truthy(g.doubled)
	eq(data.embers, 220)
	eq(select(2, Profile.grantProduct(data, "pack_campfire", "p1")), "done", "the same receipt again")
	eq(data.embers, 220)
	g = Profile.grantProduct(data, "pack_campfire", "p2") :: any
	eq(g.embers, 110, "the second purchase: plain")
	eq(data.embers, 330)
	eq((Profile.grantProduct(data, "pack_handful", "p3") :: any).embers, 80, "another pack: its own first double")
	-- a Robux item
	g = Profile.grantProduct(data, "emblem_dragon", "p4") :: any
	eq(g.itemId, "emblem_dragon")
	truthy(Profile.owns(data, "emblem_dragon"))
	g = Profile.grantProduct(data, "emblem_dragon", "p5") :: any
	truthy(g.compensated, "bought twice in a race: Embers instead")
	eq(g.embers, Catalog.ownedCompensation)
	eq(select(2, Profile.grantProduct(data, "emblem_wolf", "p6")), "badRequest", "not a Robux item")
	eq(select(2, Profile.grantProduct(data, "nothing", "p7")), "badRequest")
	-- every product key is known to the catalog and to the products list
	for _, key in Catalog.productKeys() do
		truthy(Catalog.product(key) ~= nil, key)
		truthy(Products.ids[key] ~= nil, "Products has " .. key)
	end
	for key in Products.ids do
		truthy(Catalog.product(key) ~= nil, "Catalog sells " .. key)
	end
	-- old receipts are forgotten past the limit, the newest kept
	for i = 1, Profile.receiptsSize + 5 do
		Profile.grantProduct(data, "pack_handful", "r" .. i)
	end
	eq(#data.receipts, Profile.receiptsSize)
	eq(select(2, Profile.grantProduct(data, "pack_handful", "r" .. Profile.receiptsSize)), "done")
end)

test("boxes: odds add up, 100 000 opens match them, the royal box is at least rare", function()
	for _, kind in Boxes.kinds do
		local sum = 0
		for _, permille in Boxes.boxes[kind].odds do
			sum += permille
		end
		eq(sum, 1000, kind)
	end
	local rng = Rng.new(7)
	local function roll(n: number): number
		return rng:int(1, n)
	end
	local counts = {}
	local N = 100000
	for _ = 1, N do
		local r = Boxes.rollRarity(Boxes.boxes.field, roll, false)
		counts[r] = (counts[r] or 0) + 1
	end
	for rarity, permille in Boxes.boxes.field.odds do
		local share = (counts[rarity] or 0) / N * 1000
		truthy(math.abs(share - permille) < 6, rarity .. ": " .. share .. " vs " .. permille)
	end
	for _ = 1, 2000 do
		truthy(Boxes.rollRarity(Boxes.boxes.royal, roll, false) ~= "common", "royal: no common")
	end
end)

test("boxes: new items first, repeats give shards, the pity guarantees a legendary", function()
	local always1 = function(_n: number): number
		return 1
	end
	-- roll 1 of 1000 is common in a field box; the first common not owned is given
	local owned = {}
	local picks, pity = Boxes.open("field", function(id)
		return owned[id] == true
	end, 0, always1)
	eq(#picks, 1)
	eq(picks[1].rarity, "common")
	eq(picks[1].repeated, false)
	eq(pity, 1)
	-- every common owned: a repeat, shards
	for _, id in Boxes.itemsOf("common") do
		owned[id] = true
	end
	picks = Boxes.open("field", function(id)
		return owned[id] == true
	end, 0, always1)
	truthy(picks[1].repeated)
	eq(picks[1].shards, Boxes.shardsFor.common)
	-- the 40th field box since the last legendary is legendary, and the count starts again
	picks, pity = Boxes.open("field", function()
		return false
	end, 39, always1)
	eq(picks[1].rarity, "legendary")
	eq(pity, 0)
	-- the royal box: two picks, never the same new item twice
	picks = Boxes.open("royal", function()
		return false
	end, 0, always1)
	eq(#picks, 2)
	truthy(picks[1].id ~= picks[2].id)
	eq(Boxes.untilPity("field", 0), 40)
end)

test("profile: boxes take keys, give items or shards; the Forge; retries are harmless", function()
	local data = Profile.new(0)
	local always1 = function(_n: number): number
		return 1
	end
	eq(select(2, Profile.openBox(data, "field", "b0", always1)), "noKey")
	data.keys.field = 2
	local opened = Profile.openBox(data, "field", "b1", always1) :: any
	eq(data.keys.field, 1)
	truthy(Profile.owns(data, opened.picks[1].id))
	eq(opened.untilPity, 39)
	eq(data.pity.field, 1)
	eq(select(2, Profile.openBox(data, "field", "b1", always1)), "done", "the same request again")
	eq(data.keys.field, 1)
	eq(select(2, Profile.openBox(data, "nothing", "b2", always1)), "badRequest")
	-- the Forge
	data.shards = 50
	local common = Boxes.itemsOf("common")[2]
	local made = Profile.forge(data, common, "f1") :: any
	eq(made.price, 40)
	eq(data.shards, 10)
	truthy(Profile.owns(data, common))
	eq(select(2, Profile.forge(data, common, "f2")), "owned")
	eq(select(2, Profile.forge(data, "emblem_lion", "f3")), "shards", "240 shards")
	eq(select(2, Profile.forge(data, "emblem_dragon", "f4")), "badRequest", "legendary: not forged")
	eq(select(2, Profile.forge(data, "emblem_swords", "f5")), "badRequest", "free")
	-- an old profile gets shards and pity
	local old = Profile.migrate({ schemaVersion = 3, embers = 5 }, 0)
	eq(old.shards, 0)
	eq(old.pity.royal, 0)
end)

test("pass: 60 levels, keys only on the free track, premium pays for the next premium", function()
	local free = Pass.between("free", 0, Pass.levels)
	eq(free.fieldKeys, 4)
	eq(free.royalKeys, 2)
	eq(free.items, 14)
	local premium = Pass.between("premium", 0, Pass.levels)
	eq(premium.fieldKeys + premium.royalKeys, 0, "no keys for money")
	eq(premium.embers, 20 * 60 + 300)
	truthy(premium.embers >= Pass.premiumEmbers, "enough for the next premium")
	eq((Pass.levelOf(0)), 0)
	eq((Pass.levelOf(2500)), 2)
	eq(select(2, Pass.levelOf(2500)), 500)
	eq((Pass.levelOf(10 ^ 7)), Pass.levels)
end)

test("profile: the pass fills from matches, quests and login; premium gives back levels", function()
	local DAY = 86400
	local now = Elo.seasonStart + 3 * DAY
	local data = Profile.new(now)
	-- quest pass xp earned before the pass existed counts once
	data.quests.passXp = 2500
	local gain = Profile.passProgress(data, now, 600) :: any
	eq(gain.xp, 3100)
	eq(gain.from, 0)
	eq(gain.to, 3)
	eq(data.unclaimedItems, 1, "level 3: an item token")
	eq(Profile.passProgress(data, now, 0), nil, "nothing new")
	-- premium for Embers gives the premium rewards of levels 1..3
	data.embers = 1000
	local bought = Profile.buyPass(data, now, "pp1") :: any
	eq(bought.price, Pass.premiumEmbers)
	eq(data.embers, 1000 - 800 + 60, "level 3 premium: 60 Embers")
	eq(data.shards, 10 + 10 + 25, "free levels 1 and 2, premium level 2: shards")
	eq(data.boostUntil, now + 60 * 60, "premium level 1: an hour of +50% xp (8r)")
	eq(select(2, Profile.buyPass(data, now, "pp2")), "owned")
	eq(select(2, Profile.buyPass(data, now, "pp1")), "done")
	-- next levels give both tracks
	Profile.passProgress(data, now, 2000)
	eq(data.pass.free, 5)
	eq(data.pass.premiumLevel, 5)
	-- a match adds its xp to the pass
	local applied = Profile.applyMatch(data, {
		matchId = "pm1",
		mode = "quick_ffa",
		place = 1,
		seats = 4,
		qualified = true,
		at = now,
		captures = 0,
		kills = 0,
		razed = 0,
		deliveries = 0,
		gathered = 0,
	}) :: any
	local questXp = 0
	for _, done in applied.quests do
		questXp += done.passXp
	end
	eq(applied.pass.xp, applied.xp + questXp, "the match xp and its quests' pass xp")
	-- a new season: a new pass, premium ends
	Profile.syncPass(data, now + Elo.seasonSeconds)
	eq(data.pass.xp, 0)
	eq(data.pass.premium, false)
	eq(data.pass.season, 2)
	-- the Robux premium: once per season, then Embers instead
	local g = Profile.grantProduct(data, "pass_premium", "rp1", now + Elo.seasonSeconds) :: any
	truthy(g.pass)
	truthy(data.pass.premium)
	g = Profile.grantProduct(data, "pass_premium", "rp2", now + Elo.seasonSeconds) :: any
	truthy(g.compensated)
	eq(g.embers, Pass.premiumEmbers)
	-- old profiles get a pass
	eq(Profile.migrate({ schemaVersion = 3 }, now).pass.xp, 0)
end)

test("8r: the pass gives its own looks and boosts, every level something, bonus chests after 60", function()
	local DAY = 86400
	-- the pass's own looks: exclusive, never sold, rolled or forged, never a faction set
	local seen = {}
	for level = 1, Pass.levels do
		for _, track in { "free", "premium" } do
			local r = if track == "free" then Pass.free(level) else Pass.premium(level)
			local total = r.embers + r.fieldKeys + r.royalKeys + r.items + r.shards + r.boostMinutes + #r.looks
			truthy(total > 0, "something on " .. track .. " level " .. level)
			if track == "premium" then
				eq(r.fieldKeys + r.royalKeys, 0, "no keys for money")
			end
			for _, id in r.looks do
				local item = Catalog.get(id) :: any
				truthy(item, id)
				eq(item.source, "pass", id)
				truthy(item.exclusive, id)
				truthy(item.slot ~= "army", "no faction set in the pass: " .. id)
				truthy(not Catalog.forRobux(item) and not Catalog.forEmbers(item), "never sold: " .. id)
				eq(Boxes.forgePrice(id, Elo.seasonStart), nil, "never forged: " .. id)
				truthy(not table.find(Boxes.itemsOf(item.rarity), id), "never rolled: " .. id)
				truthy(Locale.has("en", "item." .. id) and Locale.has("ru", "item." .. id), id)
				truthy(not seen[id], "once: " .. id)
				seen[id] = track
			end
		end
	end
	local free = Pass.between("free", 0, Pass.levels)
	local premium = Pass.between("premium", 0, Pass.levels)
	eq(#free.looks, 3)
	eq(#premium.looks, 6)
	eq(Pass.premium(Pass.levels).looks[1], "frame_pass_conqueror", "the legendary frame tops the premium track")
	eq(Pass.premium(Pass.levels).embers, 360)
	truthy(free.boostMinutes > 0 and premium.boostMinutes > free.boostMinutes)
	-- the whole season with premium: every look owned, the boosts add up
	local now = Elo.seasonStart + 3 * DAY
	local data = Profile.new(now)
	data.embers = 1000
	truthy(Profile.buyPass(data, now, "p8r"))
	eq(data.boostUntil, 0, "level 0: nothing yet")
	local gain = Profile.passProgress(data, now, Pass.levels * Pass.xpPerLevel) :: any
	eq(gain.to, Pass.levels)
	eq(gain.bonus, nil, "no bonus chest yet")
	eq(#gain.reward.looks, 9)
	for id in seen do
		truthy(Profile.owns(data, id), "owned: " .. id)
	end
	eq(data.boostUntil, now + (free.boostMinutes + premium.boostMinutes) * 60)
	truthy(Profile.equip(data, "frame", "frame_pass_conqueror"))
	-- bonus chests: every 2000 pass xp after the last level; the third holds a field key
	local keys = data.keys.field
	local shards = data.shards
	gain = Profile.passProgress(data, now, 2 * Pass.bonusXp + 500) :: any
	eq(gain.bonus, 2)
	eq(data.pass.bonus, 2)
	eq(data.shards, shards + 50)
	eq(data.keys.field, keys)
	gain = Profile.passProgress(data, now, 1500) :: any
	eq(gain.bonus, 1)
	eq(data.keys.field, keys + 1)
	truthy(Profile.passProgress(data, now, 100))
	local view = Profile.view(data, 1, now) :: any
	eq(view.pass.bonus, 3)
	eq(view.pass.bonusNeed, Pass.bonusXp)
	eq(view.pass.bonusInto, 100)
	-- the next season: a new pass; a look owned already turns into shards
	local later = now + Elo.seasonSeconds
	Profile.syncPass(data, later)
	eq(data.pass.bonus, 0)
	shards = data.shards
	local owned = #data.owned
	Profile.passProgress(data, later, 14 * Pass.xpPerLevel)
	eq(#data.owned, owned, "no second copy")
	truthy(data.shards >= shards + Pass.ownedShards)
	-- an old save gets the bonus count
	eq(Profile.migrate({ schemaVersion = 3, pass = { season = 1, xp = 0 } }, now).pass.bonus, 0)
end)

test("events: the double xp weekend, codes, the Premium bonus", function()
	local SAT = 1796428800 -- Saturday 2026-12-05, the first weekend of December
	truthy(Events.doubleXp(SAT), "first Saturday")
	truthy(Events.doubleXp(SAT + 86400 + 86399), "its Sunday, to the end")
	truthy(not Events.doubleXp(SAT + 2 * 86400), "Monday")
	truthy(not Events.doubleXp(SAT - 1), "Friday")
	eq(Events.doubleUntil(SAT + 3600), SAT + 2 * 86400, "ends on Monday 00:00")
	eq(Events.doubleUntil(SAT - 1), nil)
	truthy(not Events.doubleXp(1793491200), "Sunday 1st: the Saturday before was last month")
	truthy(Events.doubleXp(1794009600) and Events.doubleXp(1794096000), "Saturday 7th, Sunday 8th")
	truthy(not Events.doubleXp(1794614400), "the second Saturday")
	eq(Events.normalizeCode(" four-banners "), "FOURBANNERS")
	eq(Events.normalizeCode("ab"), nil, "too short")
	eq(Events.normalizeCode("КОД123"), nil, "Latin only")
	eq(Events.premiumBonus(22), 3)
	eq(Events.premiumBonus(0), 0)
end)

test("profile: xp bonuses never stack, Premium Embers, a return, codes once", function()
	local DAY = 86400
	local SAT = 1796428800
	local function entry(id: string, at: number, premium: boolean?): any
		return {
			matchId = id,
			mode = "quick_ffa",
			place = 2,
			seats = 4,
			qualified = true,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
			premium = premium,
		}
	end
	local base = Progress.matchReward("quick_ffa", 2, false)
	local data = Profile.new(SAT - 3 * DAY)
	data.lastWinDay = Progress.day(SAT) -- no first-win bonus in these matches
	-- an ordinary day: no bonus
	local plain = Profile.applyMatch(data, entry("e1", SAT - 2 * DAY)) :: any
	eq(plain.xpBonus, nil)
	data.lastWinDay = Progress.day(SAT)
	-- the weekend: x2, also over the login boost (the largest one, not both)
	data.boostUntil = SAT + DAY
	local weekend = Profile.applyMatch(data, entry("e2", SAT + 3600, true)) :: any
	eq(weekend.xpBonus, "double")
	eq(weekend.xp, math.floor(base.xp * 2 + 0.5))
	eq(weekend.premiumEmbers, Events.premiumBonus(base.embers))
	truthy(weekend.embers >= base.embers + weekend.premiumEmbers, "the bonus is in the Embers")
	-- after the weekend the login boost alone
	data.boostUntil = SAT + 3 * DAY
	local boosted = Profile.applyMatch(data, entry("e3", SAT + 2 * DAY + 10)) :: any
	eq(boosted.xpBonus, "boost")
	eq(boosted.premiumEmbers, nil, "not a Premium member")
	-- a return after 14+ days away (by visits, not by daily claims): a Royal key and +50% for 7 days
	local back = Profile.new(SAT - 40 * DAY)
	eq(Profile.touch(back, SAT - 40 * DAY), false, "a new player is not returning")
	eq(Profile.touch(back, SAT - 30 * DAY), false, "10 days")
	local royal = back.keys.royal
	eq(Profile.touch(back, SAT + 3 * DAY), true, "33 days away")
	eq(back.keys.royal, royal + Events.returnRoyalKeys)
	eq(back.returnUntil, SAT + 3 * DAY + Events.returnBoostDays * DAY)
	eq(Profile.touch(back, SAT + 3 * DAY + 60), false, "the next visit is not a return")
	-- daily visits without claiming the login reward are not a return
	local daily = Profile.new(SAT - 30 * DAY)
	Profile.claimLogin(daily, SAT - 30 * DAY)
	for d = 29, 1, -1 do
		Profile.touch(daily, SAT - d * DAY)
	end
	eq(Profile.touch(daily, SAT), false)
	-- an old profile without visit times uses its last match
	local older = Profile.migrate({ schemaVersion = 3, createdAt = SAT - 90 * DAY }, SAT - 90 * DAY)
	older.history = { { matchId = "h", mode = "quick_ffa", place = 1, seats = 4, at = SAT - 5 * DAY, xp = 1 } }
	eq(Profile.touch(older, SAT), false, "played 5 days ago")
	back.lastWinDay = Progress.day(SAT + 4 * DAY)
	local returned = Profile.applyMatch(back, entry("e4", SAT + 4 * DAY)) :: any
	eq(returned.xpBonus, "return")
	eq(returned.xp, math.floor(base.xp * Events.returnFactor + 0.5))
	-- codes: once per account
	local r = Profile.redeemCode(data, "FOURBANNERS", { embers = 100 }) :: any
	eq(r.embers, 100)
	eq(select(2, Profile.redeemCode(data, "FOURBANNERS", { embers = 100 })), "used")
	local keys = data.keys.field
	Profile.redeemCode(data, "PASS1", { fieldKeys = 1 })
	eq(data.keys.field, keys + 1)
	-- old profiles get the new fields
	local old = Profile.migrate({ schemaVersion = 3 }, SAT)
	eq(old.returnUntil, 0)
	eq(#old.codes, 0)
	-- the view shows the weekend
	eq(Profile.view(data, 1, SAT + 3600).doubleLeft, 2 * DAY - 3600)
end)

test("profile: invite a friend: new players only, both get a key at level 5, once", function()
	local DAY = 86400
	local t = 1796428800
	eq(Events.inviterOf("inv:12345"), 12345)
	eq(Events.inviterOf("inv:-5"), nil)
	eq(Events.inviterOf("inv:1.5"), nil)
	eq(Events.inviterOf("other"), nil)
	eq(Events.inviterOf(nil), nil)
	local friend = Profile.new(t)
	eq(Profile.setInviter(friend, 7, 7, t), false, "not oneself")
	truthy(Profile.setInviter(friend, 1, 2, t + DAY))
	eq(Profile.setInviter(friend, 3, 2, t + DAY), false, "only the first inviter")
	local old = Profile.new(t - 10 * DAY)
	eq(Profile.setInviter(old, 1, 3, t), false, "not an old profile")
	eq(Profile.inviteDue(friend), nil, "below the level")
	Profile.addXp(friend, 100000)
	truthy(Profile.level(friend) >= Events.inviteLevel)
	eq(Profile.inviteDue(friend), 1)
	local inviter = Profile.new(t - 30 * DAY)
	local royal = inviter.keys.royal
	truthy(Profile.rewardInviter(inviter, 2))
	eq(Profile.rewardInviter(inviter, 2), false, "once per friend")
	eq(inviter.keys.royal, royal + Events.inviteRoyalKeys)
	local own = friend.keys.royal
	truthy(Profile.rewardInvited(friend))
	eq(Profile.rewardInvited(friend), false, "once")
	eq(friend.keys.royal, own + Events.inviteRoyalKeys)
	eq(Profile.inviteDue(friend), nil)
	for id = 100, 100 + Events.inviteMax do
		Profile.rewardInviter(inviter, id)
	end
	eq(#inviter.friends, Events.inviteMax, "up to the limit")
	eq(Profile.view(inviter, 1, t).invite.friends, Events.inviteMax)
	eq(Profile.migrate({ schemaVersion = 3 }, t).invitedBy, 0)
end)

test("profile: achievements: counted from own public matches, given once with a title", function()
	local t = Elo.seasonStart + 86400
	local data = Profile.new(t)
	local n = 0
	local function play(mode: string, place: number, extra: { [string]: any }?): any
		n += 1
		local e: any = {
			matchId = "a" .. n,
			mode = mode,
			place = place,
			seats = 4,
			qualified = true,
			at = t + n,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}
		for k, v in extra or {} do
			e[k] = v
		end
		return Profile.applyMatch(data, e, 1)
	end
	local a = play("quick_ffa", 2, { captures = 1 })
	eq(a.achievements and a.achievements[1], "first_beacon")
	truthy(table.find(data.titles, "ach:first_beacon"), "the title")
	eq(play("quick_ffa", 2, { captures = 3 }).achievements, nil, "only once")
	-- custom games count for nothing
	eq(play("custom", 1, { townHalls = 50 }).achievements, nil)
	eq(data.totals.townHalls, 0)
	-- a first place, and Town Halls over several matches: a Royal key
	local royal = data.keys.royal
	local won = play("quick_ffa", 1, { townHalls = 6 })
	truthy(table.find(won.achievements, "arena_winner"))
	won = play("quick_ffa", 3, { townHalls = 4 })
	truthy(table.find(won.achievements, "wall_breaker"))
	truthy(data.keys.royal >= royal + 1)
	-- the season veteran counts this season only
	data.seasonMatches = { season = 0, count = 99 }
	local counts = Profile.achievementCounts(data, t)
	eq(counts.seasonMatches, 0, "an old season")
	-- the view lists every achievement with its progress
	local view = Profile.view(data, 1, t).achievements
	eq(#view, #Achievements.list)
	eq(view[1].done, true)
	-- old profiles get the new fields and earn what their stats already show
	local old = Profile.migrate({
		schemaVersion = 3,
		stats = {
			quick_ffa = {
				matches = 3,
				wins = 1,
				placeSum = 6,
				captures = 2,
				kills = 0,
				razed = 0,
				deliveries = 30,
				gathered = 0,
			},
		},
	}, t)
	local got = Profile.earnAchievements(old, t)
	eq(#got, 3, "first beacon, arena winner, courier")
	eq(#Profile.earnAchievements(old, t), 0)
end)

test("profile: the starter pack: a week from the first match, once, x2 xp, exclusive item", function()
	local DAY = 86400
	local t = 1796601600 -- a Monday: no double xp weekend
	local pack = Catalog.starterPack
	local item = Catalog.get(pack.itemId) :: any
	truthy(item and item.exclusive, "an exclusive item")
	eq(Catalog.forEmbers(item), false)
	eq(Boxes.forgePrice(pack.itemId), nil, "never forged")
	eq(table.find(Boxes.itemsOf("epic"), pack.itemId), nil, "never in boxes")
	eq(Catalog.product(pack.itemId), nil, "not sold alone")
	eq(Catalog.product(pack.id), "starter")
	truthy(table.find(Catalog.productKeys(), pack.id))
	local data = Profile.new(t)
	eq(Profile.starterLeft(data, t), 0, "no match yet")
	local function entry(id: string, at: number): any
		return {
			matchId = id,
			mode = "quick_ffa",
			place = 2,
			seats = 4,
			qualified = true,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}
	end
	Profile.applyMatch(data, entry("s1", t))
	eq(Profile.starterLeft(data, t + DAY), 6 * DAY)
	eq(Profile.starterLeft(data, t + 8 * DAY), 0, "the week is over")
	eq(select(2, Profile.buy(data, pack.itemId, "op1", t)), "exclusive")
	local embers = data.embers
	local g = Profile.grantProduct(data, pack.id, "rs1", t + DAY) :: any
	truthy(g.starter)
	eq(g.itemId, pack.itemId)
	eq(data.embers, embers + pack.embers)
	truthy(Profile.owns(data, pack.itemId))
	eq(Profile.starterLeft(data, t + DAY), 0, "bought")
	eq(select(2, Profile.grantProduct(data, pack.id, "rs1", t + DAY)), "done", "the same receipt")
	local again = Profile.grantProduct(data, pack.id, "rs2", t + DAY) :: any
	truthy(again.compensated, "a second purchase in a race: Embers")
	-- x2 match xp for the pack's days
	data.lastWinDay = Progress.day(t + 2 * DAY)
	local base = Progress.matchReward("quick_ffa", 2, false)
	local a = Profile.applyMatch(data, entry("s2", t + 2 * DAY)) :: any
	eq(a.xpBonus, "starter")
	eq(a.xp, base.xp * 2)
	data.lastWinDay = Progress.day(t + 5 * DAY)
	eq((Profile.applyMatch(data, entry("s3", t + 5 * DAY)) :: any).xpBonus, nil, "3 days only")
	-- profiles from before: the week counts from their oldest match kept
	local old = Profile.migrate({ schemaVersion = 3, history = { { at = t - 30 * DAY }, { at = t - 20 * DAY } } }, t)
	eq(old.firstMatchAt, t - 30 * DAY)
	eq(Profile.starterLeft(old, t), 0)
	eq(Profile.migrate({ schemaVersion = 3 }, t).firstMatchAt, 0)
end)

test("mastery: points from own blows, levels give Embers and titles, never strength", function()
	eq(Mastery.levelOf(0), 0)
	eq(Mastery.levelOf(10), 1)
	eq(Mastery.levelOf(259), 4)
	eq(Mastery.levelOf(260), 5)
	eq(Mastery.levelOf(99999), 10)
	eq(Mastery.nextAt(10), nil)
	eq(Mastery.title("Ranger", 5), "mastery:Ranger:5")
	eq(Mastery.title("Ranger", 4), nil)
	-- the simulation credits the troop type that landed the blow
	local sim, _ = runBotMatch(42)
	local total = 0
	for _, seat in sim.seats do
		for _, kind in Mastery.kinds do
			total += (seat.stats :: any)[Mastery.statKey(kind)]
		end
	end
	truthy(total > 0, "mastery points in a bot match")
	-- the profile: levels, Embers, titles; only qualified public matches
	local t = 1796601600
	local data = Profile.new(t)
	local embers = data.embers
	local ups = Profile.addMastery(data, { Ranger = 270, Guard = 5, Hero = -3 }) :: any
	eq(#ups, 1)
	eq(ups[1].kind, "Ranger")
	eq(ups[1].to, 5)
	eq(data.embers, embers + 5 * Mastery.levelEmbers)
	truthy(table.find(data.titles, "mastery:Ranger:5"))
	eq(data.mastery.Hero, 0, "never below zero")
	eq(Profile.addMastery(data, { Guard = 1 }), nil, "no new level")
	eq(Profile.masteryLevels(data).Ranger, 5)
	local function entry(id: string, qualified: boolean, mode: string?): any
		return {
			matchId = id,
			mode = mode or "quick_ffa",
			place = 2,
			seats = 4,
			qualified = qualified,
			at = t,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
			mastery = { Rider = 50 },
		}
	end
	Profile.applyMatch(data, entry("mq1", false))
	eq(data.mastery.Rider, 0, "not qualified: nothing")
	Profile.applyMatch(data, entry("mq2", true, "custom"))
	eq(data.mastery.Rider, 0, "custom game: nothing")
	local a = Profile.applyMatch(data, entry("mq3", true)) :: any
	eq(data.mastery.Rider, 50)
	eq(a.mastery[1].to, 2)
	eq(#Profile.view(data, 1, t).mastery, #Mastery.kinds)
	eq(Profile.migrate({ schemaVersion = 3 }, t).mastery.Guard, 0)
end)

test("collection, legend and the month calendar: given once, with titles", function()
	local DAY = 86400
	local t = 1796601600 -- Monday 2026-12-07
	-- every part of every set is a catalog item; no exclusive items in sets
	for _, set in Collection.sets do
		for _, id in set.items do
			local item = Catalog.get(id) :: any
			truthy(item, "catalog item " .. id)
			-- only event sets hold exclusive items (their event's box)
			truthy(not item.exclusive or (set.event and item.event == set.event), "not exclusive: " .. id)
		end
		if set.id ~= "legends" and not set.event then
			for _, id in set.items do
				truthy(Catalog.forEmbers(Catalog.get(id) :: any) or Catalog.isFree(id), "playable set " .. id)
			end
		end
	end
	local data = Profile.new(t)
	data.embers = 10000
	Profile.buy(data, "emblem_moon", "c1", t)
	local r = Profile.buy(data, "emblem_sun", "c2", t) :: any
	eq(r.sets and r.sets[1], "sky", "the free star + moon + sun")
	truthy(table.find(data.titles, "col:sky"))
	local embers = data.embers
	eq(#Profile.earnCollections(data), 0, "once")
	eq(data.embers, embers)
	local view = Profile.view(data, 1, t).collections
	eq(#view, #Collection.sets)
	eq(view[1].done, true)
	-- Robux-only sets give the title only
	for _, id in { "emblem_dragon", "emblem_trident", "frame_aurora", "frame_ember" } do
		table.insert(data.owned, id)
	end
	embers = data.embers
	local got = Profile.earnCollections(data)
	eq(got[1], "legends")
	eq(data.embers, embers, "no Embers for a Robux set")
	-- Legend: a season's top 100, once
	local royal = data.keys.royal
	local earned = Profile.markTop100(data, 1, t)
	eq(earned[1], "legend")
	eq(data.keys.royal, royal + 1)
	eq(#Profile.markTop100(data, 2, t), 0, "once")
	truthy(table.find(data.titles, "ach:legend"))
	-- the month calendar: 20 claims in December, the reward once; January starts again
	local m = Profile.new(t)
	local first = 1796083200 -- 2026-12-01
	local rewarded = 0
	for d = 0, 24 do
		local claim = Profile.claimLogin(m, first + d * DAY + 60) :: any
		if claim.month then
			rewarded += 1
			eq(d + 1, Events.monthDays, "on the 20th claim")
		end
	end
	eq(rewarded, 1)
	eq(Profile.view(m, 1, first + 24 * DAY).month.rewarded, true)
	local jan = Profile.claimLogin(m, first + 31 * DAY + 60) :: any
	eq(jan.month, nil)
	eq(m.month.days, 1, "a new month")
	eq(Profile.migrate({ schemaVersion = 3 }, t).month.days, 0)
end)

test("7k: set frames, items of the month, the bundle of the week", function()
	local DAY = 86400
	local t = 1796601600 -- Monday 2026-12-07
	-- every set has its exclusive frame; items of the month are exclusive epic emblems
	for _, set in Collection.sets do
		local frame = Catalog.get(Collection.frame(set.id)) :: any
		truthy(frame and frame.exclusive and frame.slot == "frame" and frame.colors, "frame of " .. set.id)
	end
	for m = 1, 12 do
		local item = Catalog.get(string.format("emblem_month%02d", m)) :: any
		truthy(item and item.exclusive and item.month == m and item.glyph, "month item " .. m)
		truthy(not Catalog.forEmbers(item), "not sold")
		truthy(not table.find(Boxes.itemsOf("epic"), item.id), "not in boxes")
		eq(Catalog.product(item.id), nil, "not a product")
	end
	-- a completed set gives its frame, also for sets completed before 7k
	local data = Profile.new(t)
	data.embers = 10000
	Profile.buy(data, "emblem_moon", "f1", t)
	Profile.buy(data, "emblem_sun", "f2", t)
	truthy(Profile.owns(data, "frame_set_sky"), "the sky frame")
	truthy(Profile.equip(data, "frame", "frame_set_sky"))
	local old = Profile.new(t)
	table.insert(old.collections, "gems")
	Profile.earnCollections(old)
	truthy(Profile.owns(old, "frame_set_gems"), "given late")
	eq(#old.owned, 1, "once")
	Profile.earnCollections(old)
	eq(#old.owned, 1, "still once")
	-- the month calendar gives December's emblem; the next December: Embers instead
	local m = Profile.new(t)
	local first = 1796083200 -- 2026-12-01
	local got
	for d = 0, Events.monthDays - 1 do
		got = Profile.claimLogin(m, first + d * DAY + 60) :: any
	end
	eq(got.month, true)
	eq(got.monthItem, "emblem_month12")
	truthy(Profile.owns(m, "emblem_month12"))
	eq(Profile.view(m, 1, first).month.item, "emblem_month12")
	local nextDec = first + 365 * DAY
	local embers
	for d = 0, Events.monthDays - 1 do
		embers = m.embers
		got = Profile.claimLogin(m, nextDec + d * DAY + 60) :: any
	end
	eq(got.monthItem, nil, "owned")
	truthy(m.embers - embers >= Events.monthEmbers + Events.monthOwnedEmbers, "Embers instead")
	-- the Forge: an item of the month only after its first month
	eq(Boxes.forgePrice("emblem_month12", first + 5 * DAY), nil, "December 2026: not yet")
	eq(Boxes.forgePrice("emblem_month12", first + 31 * DAY), Boxes.forgePrices.epic, "January 2027")
	eq(Boxes.forgePrice("emblem_month01", first + 40 * DAY), nil, "January 2027: its own month")
	eq(Boxes.forgePrice("emblem_month01", first + 62 * DAY), Boxes.forgePrices.epic, "February 2027")
	eq(Boxes.forgePrice("emblem_month12"), nil, "no time: no")
	eq(Boxes.forgePrice("frame_set_sky", first + 400 * DAY), nil, "set frames never")
	eq(Boxes.forgePrice("emblem_vanguard", first + 400 * DAY), nil, "the starter emblem never")
	local smith = Profile.new(t)
	smith.shards = 1000
	eq(select(2, Profile.forge(smith, "emblem_month12", "s1", first)), "badRequest")
	truthy(Profile.forge(smith, "emblem_month12", "s2", first + 31 * DAY), "forged later")
	-- the bundle of the week: sets with Embers in turn, the missing parts at -30%
	local seen = {}
	for w = 0, 9 do
		local set = Collection.bundleOf(w)
		truthy(set.embers > 0, "no Robux set")
		seen[set.id] = true
	end
	for _, set in Collection.sets do
		eq(seen[set.id] == true, set.embers > 0 and not set.event, "every Embers set comes: " .. set.id)
	end
	local week = Quests.week(t)
	local set = Collection.bundleOf(week)
	local buyer = Profile.new(t)
	buyer.embers = 5000
	local full = 0
	for _, id in set.items do
		full += Catalog.prices[(Catalog.get(id) :: any).rarity]
	end
	local view = Profile.view(buyer, 1, t).bundle
	eq(view.id, set.id)
	eq(view.full, full)
	-- own one part: it is not paid for
	local part = set.items[#set.items]
	table.insert(buyer.owned, part)
	local partPrice = Catalog.prices[(Catalog.get(part) :: any).rarity]
	local expect = math.floor((full - partPrice) * 0.7 + 0.5)
	eq(Profile.view(buyer, 1, t).bundle.price, expect)
	eq(select(2, Profile.buyBundle(buyer, "legends", "b0", t)), "badRequest", "not this week's")
	local poor = Profile.new(t)
	eq(select(2, Profile.buyBundle(poor, set.id, "b1", t)), "embers")
	local before = buyer.embers
	local r = Profile.buyBundle(buyer, set.id, "b2", t) :: any
	truthy(r, "bought")
	eq(r.price, expect)
	eq(#r.items, #set.items - 1)
	eq(r.sets and r.sets[1], set.id, "the set is complete")
	eq(buyer.embers, before - expect + set.embers, "paid, then the set's reward")
	truthy(Profile.owns(buyer, Collection.frame(set.id)), "with its frame")
	eq(select(2, Profile.buyBundle(buyer, set.id, "b2", t)), "done", "a retry pays nothing")
	eq(select(2, Profile.buyBundle(buyer, set.id, "b3", t)), "owned")
	eq(Profile.view(buyer, 1, t).bundle.missing, 0)
	eq(Collection.bundleOf(Quests.week(t + 7 * DAY)) ~= set, true, "next week: another set")
end)

test("7s: the whole winter: teaser, New Year gift, second wave, trail to the veteran, shards", function()
	local DAY = 86400
	local winter = Events.events[1]
	eq(winter.id, "winter")
	eq(winter.to, 1803859200, "to the end of February 2027")
	-- one player's winter on a shifted clock
	local t0 = winter.from - 10 * DAY
	local data = Profile.new(t0 - 60 * DAY)
	Profile.touch(data, t0)
	eq((Events.nextEvent(t0, Events.teaserDays) :: any).id, "winter", "the teaser 10 days before")
	eq(Profile.view(data, 7, t0).event, nil)
	local n = 0
	local function match(at: number, place: number)
		n += 1
		return Profile.applyMatch(data, {
			matchId = "w" .. n,
			mode = "quick_ffa",
			place = place,
			seats = 4,
			qualified = true,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}, 7) :: any
	end
	local rng = Rng.new(11)
	local function openEvent(at: number): any
		n += 1
		return Profile.openBox(data, "event", "op" .. n, function(k)
			return rng:int(1, k)
		end, at)
	end
	-- December: the first wave only
	local dec = winter.from + 2 * DAY
	match(dec, 1)
	truthy(data.keys.event >= 1)
	local opened = openEvent(dec) :: any
	for _, pick in opened.picks do
		local item = Catalog.get(pick.id) :: any
		eq(item.after, nil, "no second-wave item before 25 January: " .. pick.id)
		eq(item.trail, nil)
	end
	-- the New Year gift: once, in its window, by a visit or by a match
	local gift: any = nil
	for _, g in Events.gifts do
		if g.id == "newyear2027" then
			gift = g
		end
	end
	local keysBefore, embersBefore = data.keys.event, data.embers
	eq(#Profile.claimGifts(data, gift.from - 1), 0, "not before the window")
	match(gift.from + 3600, 2) -- playing through the night
	eq(data.keys.event, keysBefore + (gift.eventKeys or 0) + 1, "gift keys + the match key")
	truthy(data.embers >= embersBefore + (gift.embers or 0))
	Profile.touch(data, gift.from + 7200)
	eq(#Profile.claimGifts(data, gift.from + 7200), 0, "once")
	eq((Profile.view(data, 7, gift.from + 7200) :: any).gift.id, gift.id, "the menu shows it")
	eq((Profile.view(data, 7, gift.from + 3600 + Events.giftShownSeconds + 1) :: any).gift, nil, "a day later: not")
	-- February: the second wave can come out of the box
	local feb = 1800835200 + 3 * DAY
	local wave = {}
	for _, item in Catalog.items do
		if item.after then
			table.insert(wave, item.id)
			truthy(table.find(Boxes.eventItemsOf("winter", item.rarity, feb), item.id) ~= nil)
			eq(table.find(Boxes.eventItemsOf("winter", item.rarity, dec), item.id), nil)
		end
	end
	eq(#wave, 2)
	-- the trail to the end: the star and the veteran frame
	local day = feb
	while data.eventTrail.steps < #Events.trails.winter do
		match(day, 1)
		day += 600
		truthy(day < winter.to, "the trail fits in the winter")
	end
	truthy(Profile.owns(data, "emblem_winter_star"))
	truthy(Profile.owns(data, "frame_winter_veteran"))
	-- March: the box is closed, the keys left turn into shards
	data.keys.event += 3
	local left = data.keys.event
	local shardsBefore = data.shards
	local after = winter.to + 60
	local _, err = openEvent(after)
	eq(err, "eventOver")
	Profile.touch(data, after)
	eq(data.keys.event, 0)
	eq(data.shards, shardsBefore + left * Events.eventKeyShards)
	eq(Profile.view(data, 7, after).event, nil)
end)

test("7t: weekly event tasks, the shared goal, the pioneer frame", function()
	local DAY = 86400
	local winter = Events.events[1]
	local start = winter.from
	local data = Profile.new(start - 30 * DAY)
	-- the pioneer frame: a visit in the first three days; never in a box or the trail
	Profile.touch(data, start + DAY)
	truthy(Profile.owns(data, "frame_winter_first"))
	eq((Profile.view(data, 7, start + DAY) :: any).gift.id, "winter_first")
	local late = Profile.new(start - 30 * DAY)
	Profile.touch(late, start + 4 * DAY)
	eq(Profile.owns(late, "frame_winter_first"), false, "too late for the pioneer frame")
	for _, id in { "frame_winter_first", "emblem_winter_bonfire" } do
		local item = Catalog.get(id) :: any
		truthy(item and item.source, id)
		for _, now in { start + DAY, 1800835200 + DAY } do
			eq(table.find(Boxes.eventItemsOf("winter", item.rarity, now), id), nil, "never in the box: " .. id)
		end
	end
	-- weekly tasks: each gives its key once a week; a new week starts again
	local n = 0
	local function match(at: number, place: number, captures: number, community: number?)
		n += 1
		return Profile.applyMatch(data, {
			matchId = "t" .. n,
			mode = "quick_ffa",
			place = place,
			seats = 4,
			qualified = true,
			at = at,
			captures = captures,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
			community = community,
		}, 7) :: any
	end
	local week = Quests.week(start + 2 * DAY)
	local at = (week * 7 - 3) * DAY + 3600 -- the Monday of that week
	if at < start then
		week += 1
		at += 7 * DAY
	end
	local done = {}
	for i = 1, 12 do
		local a = match(at + i * 600, if i <= 3 then 1 else 3, 2)
		for _, id in a.eventTasks or {} do
			table.insert(done, id)
		end
	end
	table.sort(done)
	eq(table.concat(done, ","), "captures,matches,wins", "all three tasks once")
	local view = (Profile.view(data, 7, at + 9000) :: any).event.tasks
	eq(#view.rows, 3)
	for _, row in view.rows do
		truthy(row.done, row.id)
		eq(row.value, row.goal)
	end
	local a = match(at + 7 * DAY, 1, 2)
	eq(a.eventTasks, nil, "one match of a new week completes nothing")
	eq(data.eventTasks.week, week + 1)
	eq((Profile.view(data, 7, at + 7 * DAY + 60) :: any).event.tasks.rows[1].value, 1)
	-- the shared goal: each step once, past steps given together; the item at the end
	local keys, embers = data.keys.event, data.embers
	local c = match(at + 7 * DAY + 600, 3, 0, 1600)
	eq(#c.community, 2, "500 and 1500 together")
	eq(data.keys.event, keys + 1 + 1, "the step key + the match key")
	truthy(data.embers >= embers + 100)
	eq(#(match(at + 7 * DAY + 1200, 3, 0, 1600).community or {}), 0, "not again")
	data.owned[#data.owned + 1] = "emblem_winter_bonfire" -- owned already: Embers instead
	local before = data.embers
	Profile.touch(data, at + 7 * DAY + 1800, 7000)
	eq(data.community.claimed, #Events.community.winter)
	truthy(data.embers >= before + Events.giftOwnedEmbers)
	local count = 0
	for _, id in data.owned do
		if id == "emblem_winter_bonfire" then
			count += 1
		end
	end
	eq(count, 1, "no second copy")
	-- after the event nothing is counted
	eq(#Profile.claimCommunity(data, winter.to + 60, 9000), 0)
	eq(#Profile.countEventTasks(data, winter.to + 60, { matches = 1 }), 0)
end)

test("7r: the event trail gives each step once, the star is never in the box; the teaser", function()
	local DAY = 86400
	local start = 1797638400
	local during = start + DAY
	-- the teaser: two weeks before, not earlier, not during
	eq((Events.nextEvent(start - 13 * DAY, Events.teaserDays) :: any).id, "winter")
	eq(Events.nextEvent(start - 15 * DAY, Events.teaserDays), nil)
	eq(Events.nextEvent(during, Events.teaserDays), nil)
	-- the star: an event item, never in the event box
	local star = Catalog.get("emblem_winter_star") :: any
	truthy(star and star.exclusive and star.trail and star.event == "winter")
	for _, rarity in { "rare", "epic", "legendary" } do
		truthy(not table.find(Boxes.eventItemsOf("winter", rarity), "emblem_winter_star"))
	end
	local steps = Events.trails.winter
	local data = Profile.new(during - 30 * DAY)
	local function match(i: number, at: number, place: number, qualified: boolean?)
		return Profile.applyMatch(data, {
			matchId = "t" .. i,
			mode = "quick_ffa",
			place = place,
			seats = 4,
			qualified = qualified ~= false,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}, 7) :: any
	end
	eq(match(0, start - DAY, 1).trail, nil, "no trail before the event")
	eq(match(1, during, 2, false).trail, nil, "an unqualified match gives nothing")
	local a = match(2, during, 2)
	eq(a.trail.points, Events.trailPoints.match)
	local b = match(3, during + 60, 1)
	eq(b.trail.points, Events.trailPoints.win)
	eq(b.trail.total, Events.trailPoints.match + Events.trailPoints.win)
	-- play on until the whole trail is done: every step once, the keys and Embers given
	local reached, keysFromTrail, i = 0, 0, 4
	while data.eventTrail.steps < #steps do
		local r = match(i, during + i * 60, 1)
		for _, step in r.trail.steps do
			reached += 1
			eq(step.points, steps[reached].points)
			keysFromTrail += step.eventKeys or 0
		end
		i += 1
		truthy(i < 200)
	end
	eq(reached, #steps)
	local expected = 0
	for _, step in steps do
		expected += step.eventKeys or 0
	end
	eq(keysFromTrail, expected)
	truthy(Profile.owns(data, "emblem_winter_star"), "the star at the end")
	local more = match(999, during + DAY, 1)
	eq(#more.trail.steps, 0, "nothing more after the last step")
	local view = Profile.view(data, 7, during + DAY).event
	eq(view.trail.reached, #steps)
	truthy(view.trail.points >= steps[#steps].points)
	-- a new event starts the trail anew
	data.eventTrail.id = "older"
	local fresh = match(1000, during + 2 * DAY, 2)
	eq(fresh.trail.total, Events.trailPoints.match)
	eq(data.eventTrail.steps, 0)
	-- the star owned already: Embers instead (second pass, e.g. a later event of the same trail)
	local embersBefore = data.embers
	data.eventTrail.points, data.eventTrail.steps = steps[#steps].points - 1, #steps - 1
	local last = match(1001, during + 2 * DAY + 60, 2)
	eq(last.trail.steps[1].item, nil)
	truthy(data.embers >= embersBefore + Events.trailOwnedEmbers)
end)

test("7l: the winter event: keys, the event box, leftovers to shards; settings", function()
	local DAY = 86400
	local before = 1797638400 - DAY -- 2026-12-18
	local during = 1797638400 + 2 * DAY + 3600 -- 2026-12-21
	local after = 1803859200 + DAY -- 2027-03-02: the winter lasts to the end of February (7s)
	eq(Events.eventAt(before), nil)
	eq((Events.eventAt(during) :: any).id, "winter")
	eq(Events.eventAt(after), nil)
	-- event items: exclusive, never sold, never in other boxes, the event set gives no bundle
	for _, item in Catalog.items do
		if item.event then
			truthy(item.exclusive and not Catalog.forEmbers(item), "event item " .. item.id)
			truthy(not table.find(Boxes.itemsOf(item.rarity), item.id), "not in normal boxes")
			eq(Boxes.forgePrice(item.id, after), nil, "not forged")
		end
	end
	for w = 0, 20 do
		truthy(not Collection.bundleOf(w).event, "no event bundle")
	end
	-- keys: the login reward and 2 public matches a day
	local data = Profile.new(during - 30 * DAY)
	local claim = Profile.claimLogin(data, during) :: any
	eq(claim.eventKey, true)
	eq(data.keys.event, 1)
	local function match(id: string, at: number, mode: string?)
		return Profile.applyMatch(data, {
			matchId = id,
			mode = mode or "quick_ffa",
			place = 2,
			seats = 4,
			qualified = true,
			at = at,
			captures = 0,
			kills = 0,
			razed = 0,
			deliveries = 0,
			gathered = 0,
		}) :: any
	end
	eq(match("e1", during).eventKey, true)
	eq(match("e2", during + 60).eventKey, true)
	eq(match("e3", during + 120).eventKey, nil, "2 a day")
	eq(match("e4", during + DAY).eventKey, true, "the next day again")
	eq(match("e5", before).eventKey, nil, "not before the event")
	eq(data.keys.event, 4)
	eq(Profile.view(data, 1, during + DAY).event.matchKeys, 1)
	eq(Profile.view(data, 1, after).event, nil)
	-- the event box: only event items, only during the event, repeats to shards
	local n = 0
	local rng = Rng.new(7)
	local roll = function(k: number): number
		return rng:int(1, k)
	end
	eq(select(2, Profile.openBox(data, "event", "x0", roll, after)), "eventOver")
	eq(data.keys.event, 4, "no key taken")
	data.keys.event = 40
	for i = 1, 40 do
		local opened = Profile.openBox(data, "event", "x" .. i, roll, during) :: any
		truthy(opened, "opened " .. i)
		for _, pick in opened.picks do
			eq((Catalog.get(pick.id) :: any).event, "winter")
		end
		eq(opened.untilPity, 0, "no pity")
		if opened.sets then
			n += 1
			eq(opened.sets[1], "winter")
		end
	end
	eq(n, 1, "the winter set once")
	truthy(table.find(data.titles, "col:winter"))
	truthy(Profile.owns(data, "frame_set_winter"))
	eq(data.pity.event, 0)
	-- leftovers turn into shards when no event runs (on the next visit)
	data.keys.event = 3
	local shards = data.shards
	Profile.touch(data, during + 3 * DAY)
	eq(data.keys.event, 3, "kept during the event")
	Profile.touch(data, after)
	eq(data.keys.event, 0)
	eq(data.shards, shards + 3 * Events.eventKeyShards)
	-- settings
	eq(Profile.view(data, 1, after).settings.classicLooks, false)
	truthy(Profile.setSetting(data, "classicLooks", true))
	eq(data.settings.classicLooks, true)
	eq(select(2, Profile.setSetting(data, "classicLooks", "yes")), "badRequest")
	eq(select(2, Profile.setSetting(data, "other", true)), "badRequest")
	local old = Profile.migrate({ schemaVersion = 3, keys = { field = 2, royal = 1 } }, after)
	eq(old.keys.event, 0)
	eq(old.keys.field, 2)
	eq(old.settings.classicLooks, false)
end)

test("7m: settings: volume steps, snow, classic looks; old profiles get defaults", function()
	local data = Profile.new(0)
	eq(data.settings.volume, 75)
	eq(data.settings.snow, true)
	for _, v in Profile.volumeSteps do
		truthy(Profile.setSetting(data, "volume", v))
		eq(data.settings.volume, v)
	end
	eq(select(2, Profile.setSetting(data, "volume", 60)), "badRequest", "only the steps")
	eq(select(2, Profile.setSetting(data, "volume", true)), "badRequest")
	truthy(Profile.setSetting(data, "snow", false))
	eq(data.settings.snow, false)
	eq(select(2, Profile.setSetting(data, "snow", 1)), "badRequest")
	local old = Profile.migrate({ schemaVersion = 3, settings = { classicLooks = true } }, 0)
	eq(old.settings.classicLooks, true, "kept")
	eq(old.settings.volume, 75)
	eq(old.settings.snow, true)
	eq(Profile.view(old, 1, 0).settings.volume, 75)
end)

test("7n: the public card shows play, not the wallet", function()
	local t = 1796601600
	local data = Profile.new(t)
	data.embers = 999
	data.shards = 55
	table.insert(data.achievements, "first_beacon")
	table.insert(data.collections, "sky")
	data.mastery.Ranger = 100
	data.stats.quick_ffa = {
		matches = 5,
		wins = 2,
		placeSum = 10,
		captures = 0,
		kills = 0,
		razed = 0,
		deliveries = 0,
		gathered = 0,
	} :: any
	data.stats.custom =
		{ matches = 9, wins = 9, placeSum = 9, captures = 0, kills = 0, razed = 0, deliveries = 0, gathered = 0 } :: any
	local card = Profile.card(data, t)
	eq(card.matches, 5, "custom games not counted")
	eq(card.wins, 2)
	eq(card.achievements, 1)
	eq(card.collections, 1)
	eq(card.mastery.kind, "Ranger")
	eq(card.mastery.level, Mastery.levelOf(100))
	eq(card.calibrating, true)
	eq(card.level, Profile.level(data))
	eq(card.looks.emblem, Catalog.defaults.emblem)
	for _, hidden in { "embers", "shards", "owned", "keys", "receipts", "settings", "codes" } do
		eq(card[hidden], nil, "no " .. hidden)
	end
end)

test("profile: a result applies once; levels give track rewards; migration keeps data", function()
	local data = Profile.new(0)
	local entry: Profile.MatchEntry = {
		matchId = "m1",
		mode = "quick_ffa",
		place = 1,
		seats = 4,
		qualified = true,
		at = 86400 * 10 + 5,
		captures = 3,
		kills = 7,
		razed = 2,
		deliveries = 1,
		gathered = 900,
	}
	local applied = Profile.applyMatch(data, entry) :: any
	truthy(applied, "applied")
	eq(applied.xp, 220, "a win + first win of the day")
	eq(applied.levelFrom, 1)
	eq(applied.levelTo, 2, "220 xp: level 2 (level 3 needs 225)")
	-- captures and a first place: the "First Beacon" and "Arena Winner" achievements
	eq(#applied.achievements, 2)
	eq(data.embers, 46 + 20 + 30 + 30, "match + the level 2 reward + two achievements")
	eq(Profile.applyMatch(data, entry), nil, "the same match never pays twice")
	eq(data.stats.quick_ffa.matches, 1)
	eq(data.stats.quick_ffa.kills, 7)
	eq(#data.history, 1)
	-- a second win the same day: no first-win bonus
	local second = table.clone(entry)
	second.matchId = "m2"
	eq((Profile.applyMatch(data, second) :: any).xp, 120)
	-- not qualified: counted in stats, no reward
	local afk = table.clone(entry)
	afk.matchId = "m3"
	afk.qualified = false
	eq((Profile.applyMatch(data, afk) :: any).xp, 0)
	eq(data.stats.quick_ffa.matches, 3)
	-- history keeps the last 20
	for i = 1, 30 do
		local e = table.clone(entry)
		e.matchId = "h" .. i
		Profile.applyMatch(data, e)
	end
	eq(#data.history, Profile.historySize)
	eq(data.history[1].matchId, "h30", "newest first")
	-- migration fills what is missing and keeps what is there
	local old = { xp = 640, embers = 55, keys = { field = 2 } }
	local migrated = Profile.migrate(old, 0)
	eq(migrated.xp, 640)
	eq(migrated.embers, 55, "no schema version: written by this version")
	-- schema 1 kept Embers ten times bigger: divided once (rounded up), then doubled (schema 3)
	local v1 = Profile.migrate({ schemaVersion = 1, embers = 1234 }, 0)
	eq(v1.embers, 248)
	eq(v1.schemaVersion, 3)
	eq(Profile.migrate(v1, 0).embers, 248, "only once")
	eq(Profile.migrate({ schemaVersion = 2, embers = 33 }, 0).embers, 66, "schema 2: doubled once")
	eq(migrated.keys.field, 2)
	eq(migrated.keys.royal, 0)
	eq(#migrated.processed, 0)
	eq(Profile.migrate(nil, 0).xp, 0)
	eq(Profile.view(migrated).level, 5)
end)

test("locale: placeholders are {n} and match English", function()
	local bad = Locale.badPlaceholders()
	eq(#bad, 0, table.concat(bad, "; "))
end)

test("locale: every key exists in EN and RU", function()
	local missing = Locale.missingKeys()
	eq(#missing, 0, "missing: " .. table.concat(missing, ", "))
	eq(Locale.get("ru", "order.ReturnBase"), "На базу")
	for _, btype in RulesConfig.buildingOrder do
		truthy(Locale.has("en", "building." .. btype), "building name " .. btype)
	end
	for rid0 in RulesConfig.researches do
		truthy(Locale.has("ru", "research." .. rid0), "research name " .. rid0)
	end
	eq(Locale.format(75), "1:15")
	for _, key in MapConfig.mapOrder do
		truthy(Locale.has("ru", "map." .. key), "map name " .. key)
		truthy(Locale.has("en", "custom.mapNote." .. key), "map note " .. key)
		for _, format in ModeConfig.customFormats[key] do
			truthy(Locale.has("ru", "custom.format." .. format), "format " .. format)
		end
	end
	for _, level in RulesConfig.botLevelOrder do
		truthy(Locale.has("ru", "botLevel." .. level), "bot level " .. level)
	end
	for _, map in MapConfig.mapOrder do
		for _, id in MapConfig.get(map).beaconIds do
			truthy(Locale.has("ru", "node." .. id), "beacon name " .. id)
		end
	end
end)

test("8f: the UI kit: every kit piece the screens name exists, stretchable ones have slices", function()
	local ArtConfig = require("../src/shared/ArtConfig")
	local fs = require("@lune/fs")
	truthy((ArtConfig.atlases.kit or 0) > 0, "kit atlas uploaded")
	local whole = {
		kit_back = true,
		kit_gear = true,
		kit_plus = true,
		kit_ring = true,
		kit_close = true,
		kit_toggle_on = true,
		kit_toggle_off = true,
		kit_knob = true,
	}
	local used = 0
	local function scan(dir: string)
		for _, name in fs.readDir(dir) do
			local path = dir .. "/" .. name
			if fs.isDir(path) then
				scan(path)
			elseif string.match(name, "%.luau$") then
				for key in string.gmatch(fs.readFile(path), '"(kit_[%a_]+)"') do
					if string.sub(key, -1) == "_" then
						-- a prefix ("kit_rar_" .. rarity): every paid rarity has its frame
						for _, rarity in { "common", "rare", "epic", "legendary" } do
							truthy(ArtConfig.pieces[key .. rarity], key .. rarity)
						end
						continue
					end
					local piece = ArtConfig.pieces[key]
					truthy(piece, path .. ": " .. key)
					if piece and not whole[key] then
						truthy(piece.slice, key .. " slice")
					end
					used += 1
				end
			end
		end
	end
	scan("src/client")
	truthy(used >= 20, "screens use the kit")
	-- the main menu's own texts exist in both languages
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	for key in string.gmatch(menu, 'Lang%.t%("(menu%.[%a]+)"') do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
	eq(Locale.get("ru", "menu.path"), "Путь командира")
	-- stage 8g: the ready-made assets, with hover and pressed buttons
	for _, key in { "kit_btn_wood", "kit_btn_gold", "kit_tab_on" } do
		local base, hover, pressed =
			ArtConfig.pieces[key], ArtConfig.pieces[key .. "_hover"], ArtConfig.pieces[key .. "_pressed"]
		truthy(base and hover and pressed, key .. " states")
		eq(hover.w, base.w)
		eq(pressed.h, base.h)
	end
	for _, key in
		{ "icon_trophy", "icon_swords", "icon_scroll", "icon_castle", "icon_banner", "icon_shield", "kit_close" }
	do
		truthy(ArtConfig.pieces[key], key)
	end
	truthy((ArtConfig.atlases.assets1 or 0) > 0 and (ArtConfig.atlases.assets2 or 0) > 0, "asset atlases uploaded")
end)

test("8g: phone taps: own tap detection on the touch object, not TouchTapInWorld", function()
	local fs = require("@lune/fs")
	local source = fs.readFile("src/client/arena/InputController.luau")
	-- TouchTapInWorld reports the tap counting the top bar: an order landed off the finger
	truthy(not string.find(source, "TouchTapInWorld:Connect", 1, true), "no TouchTapInWorld handler")
	truthy(string.find(source, "ScreenPointToRay", 1, true), "taps cast in screen space")
	truthy(string.find(source, "function InputController.isTap", 1, true), "tap rule")
end)

test("8h: motion: buttons, menu, windows and battle effects use the shared Anim and Fx pieces", function()
	local fs = require("@lune/fs")
	local anim = fs.readFile("src/client/common/Anim.luau")
	for _, name in { "hover", "slideIn", "popIn", "bump", "pulse", "shine", "spin", "embers", "confetti", "windowIn" } do
		truthy(string.find(anim, "function Anim." .. name .. "(", 1, true), "Anim." .. name)
	end
	-- every themed button reacts to the pointer and to a tap
	local ui = fs.readFile("src/client/common/Ui.luau")
	local _, hovers = string.gsub(ui, "Anim%.hover%(button%)", "")
	truthy(hovers >= 2, "Ui.button and Ui.kitButton swell")
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	for _, piece in { "playIntro()", "Anim.pulse(refs.play", "Anim.shine(refs.play", "Anim.embers(", "Anim.spin(" } do
		truthy(string.find(menu, piece, 1, true), "menu: " .. piece)
	end
	-- the status line moves every frame: it must not be in the intro (its slide would fight it)
	truthy(not string.find(menu, "slide(refs.status", 1, true), "status not slid")
	-- stage 8k: the full-screen pages come in through Page.show (Anim.windowIn inside)
	truthy(string.find(fs.readFile("src/client/common/Page.luau"), "Anim.windowIn(", 1, true), "Page")
	for _, view in { "CareerView", "ShopView", "SettingsView", "PartyView", "ResultsScreen" } do
		local source = fs.readFile("src/client/arena/" .. view .. ".luau")
		truthy(string.find(source, "Anim.windowIn(", 1, true) or string.find(source, "page.show()", 1, true), view)
	end
	truthy(string.find(fs.readFile("src/client/arena/ResultsScreen.luau"), "Anim.confetti(", 1, true), "win confetti")
	local fx = fs.readFile("src/client/arena/Fx.luau")
	for _, name in { "ring", "flash", "smoke", "float" } do
		truthy(string.find(fx, "function Fx." .. name .. "(", 1, true), "Fx." .. name)
	end
	truthy(string.find(fx, "CameraController.shake(", 1, true), "shake on heavy events")
	truthy(
		string.find(fs.readFile("src/client/arena/CameraController.luau"), "function CameraController.shake(", 1, true),
		"camera shake"
	)
	-- the new particles still go through the phone budget
	truthy(string.find(fx, "local n = take(count or 12)", 1, true), "smoke within the budget")
end)

test("8b: pictures: every piece inside its atlas, nothing overlaps, nothing in the game without one", function()
	local ArtConfig = require("../src/shared/ArtConfig")
	local fs = require("@lune/fs")
	for name, id in ArtConfig.atlases do
		truthy(id > 0, "atlas " .. name)
	end
	-- inside the 1024 atlas, slices inside the piece, no two pieces of one atlas overlap
	local byAtlas = {}
	for key, piece in ArtConfig.pieces do
		truthy(ArtConfig.atlases[piece.atlas], key .. " atlas")
		truthy(piece.x >= 0 and piece.y >= 0 and piece.x + piece.w <= 1024 and piece.y + piece.h <= 1024, key)
		if piece.slice then
			local s = piece.slice
			truthy(s[1] + s[3] < piece.w and s[2] + s[4] <= piece.h, key .. " slice")
		end
		byAtlas[piece.atlas] = byAtlas[piece.atlas] or {}
		table.insert(byAtlas[piece.atlas], { key = key, p = piece })
	end
	for _, list in byAtlas do
		for i = 1, #list do
			for j = i + 1, #list do
				local a, b = list[i].p, list[j].p
				local apart = a.x + a.w <= b.x or b.x + b.w <= a.x or a.y + a.h <= b.y or b.y + b.h <= a.y
				-- two keys for one picture (stage 8g aliases) share the very same rectangle
				local alias = a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h
				truthy(apart or alias, list[i].key .. " / " .. list[j].key)
			end
		end
	end
	-- the same key rules as client/common/Art
	local function research(rid: string): string
		local hero = string.match(rid, "^(Hero%a+)%d$")
		return "rs_" .. (hero or rid)
	end
	local function has(key: string)
		truthy(ArtConfig.pieces[key], "picture " .. key)
	end
	for btype in RulesConfig.buildings do
		has("bld_" .. btype)
	end
	for kind in RulesConfig.units do
		has("unit_" .. kind)
	end
	has("unit_Worker")
	has("unit_Hero")
	for rid in RulesConfig.researches do
		has(research(rid))
	end
	for _, mode in ModeConfig.modes do
		has("mode_" .. mode.id)
	end
	for _, def in Achievements.list do
		has("ach_" .. def.id)
	end
	for _, item in Catalog.items do
		if item.slot == "emblem" or item.slot == "capture" then
			has(item.id)
		end
	end
	for _, pack in Catalog.packs do
		has(pack.id)
	end
	for side = 1, #RulesConfig.sides do
		has("side_" .. side)
		has("general_" .. side)
	end
	for level = 1, #Elo.levels do
		has("level_" .. level)
	end
	for _, level in RulesConfig.botLevelOrder do
		has("rank_" .. level) -- bot level emblem in the custom game room (8c)
	end
	for _, key in { "res_gold", "res_wood", "res_pop", "key_field", "key_royal", "key_winter", "order_rally" } do
		has(key)
	end
	for _, key in { "order_stop", "order_repair", "shop_pass", "shop_present", "ui_window", "ui_tooltip" } do
		has(key)
	end
	-- the loading screen runs before the shared modules: its picture id is written there too
	local loading = fs.readFile("src/first/Loading.client.luau")
	eq(tonumber(string.match(loading, "local LOADING_IMAGE = (%d+)")), ArtConfig.backgrounds.loading)
	eq(tonumber(string.match(loading, "local LOGO_IMAGE = (%d+)")), ArtConfig.backgrounds.logo) -- stage 8i
	truthy(ArtConfig.backgrounds.menu > 0)
end)

test("8i: faction sets dress troops, heroes and buildings, cost Embers only and show in the shop", function()
	local fs = require("@lune/fs")
	local function within(list: { string }, value: string?): boolean
		return value ~= nil and table.find(list, value) ~= nil
	end
	local seen = 0
	for _, item in Catalog.items do
		if item.slot == "army" then
			seen += 1
			local style = Armies.style(item.id)
			eq(style.id, item.id)
			truthy(within(Armies.helms, style.troops.helm), item.id .. " helm")
			truthy(within(Armies.shields, style.troops.shield), item.id .. " shield")
			truthy(within(Armies.finials, style.buildings.finial), item.id .. " finial")
			truthy(style.buildings.aura == nil or within(Armies.auras, style.buildings.aura), item.id .. " aura")
			eq(Catalog.tokenTakes(item), false) -- never handed out by a Robux token
			if item.rarity ~= "free" then
				eq(Catalog.priceOf(item), Catalog.armyPrices[item.rarity])
			end
			truthy(Locale.has("en", "item." .. item.id), item.id .. " name")
			truthy(Locale.has("ru", "army.desc." .. item.id), item.id .. " text")
		end
	end
	eq(seen, #Armies.order)
	eq(Catalog.defaults.army, "army_classic")
	eq(Armies.style("nope").id, "army_classic") -- unknown ids fall back to the classic look
	for _, view in { "SquadView", "BuildingView" } do
		local source = fs.readFile("src/client/arena/" .. view .. ".luau")
		truthy(string.find(source, "function " .. view .. ".preview(", 1, true), view)
	end
	truthy(string.find(fs.readFile("src/client/arena/HeroView.luau"), "Armies.style(", 1, true), "heroes wear the set")
	truthy(string.find(fs.readFile("src/client/arena/ShopView.luau"), '"army"', 1, true), "shop has a factions tab")
	-- stage 8s: the menu centre holds the mode picker; the sets live in the shop and collection
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(not string.find(menu, "SquadView", 1, true), "no commander model in the menu")
	truthy(not string.find(menu, "ViewportFrame", 1, true), "no 3D view in the menu")
end)

test("8j: skinned text draws over its skin, and no glyph the Roblox fonts lack", function()
	local fs = require("@lune/fs")
	local art = fs.readFile("src/client/common/Art.luau")
	-- ZIndexBehavior.Sibling draws a child over its parent: the skin hid the parent's text
	truthy(string.find(art, "local function mirrorText(", 1, true), "text copy")
	truthy(string.find(art, "mirrorText(frame)", 1, true), "skins copy their text")
	for _, prop in { "Text", "TextColor3", "TextTransparency", "FontFace", "TextScaled", "ZIndex" } do
		truthy(string.find(art, '"' .. prop .. '"', 1, true), prop)
	end
	-- these showed as empty boxes in the game (✦ in the wallet, ☾ on the purple side)
	local missing = { "✦", "☾", "★", "✓", "⚑", "➶", "−", "✕" }
	local function scan(dir: string)
		for _, name in fs.readDir(dir) do
			local path = dir .. "/" .. name
			if fs.isDir(path) then
				scan(path)
			elseif string.sub(name, -5) == ".luau" then
				for number, line in string.split(fs.readFile(path), "\n") do
					if not string.match(line, "^%s*%-%-") then
						for _, glyph in missing do
							truthy(not string.find(line, glyph, 1, true), path .. ":" .. number .. " " .. glyph)
						end
					end
				end
			end
		end
	end
	scan("src")
	-- the frame preview shows the player's face, not a gold "7"
	local looks = fs.readFile("src/client/arena/Looks.luau")
	truthy(not string.find(looks, 'label.Text = "7"', 1, true), "frame preview")
	truthy(string.find(looks, "GetUserThumbnailAsync", 1, true), "face in the frame")
	-- the title plaque does not wait for IsLoaded to hide behind the logo
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, "plaque.Visible = false\n\t\ttask.spawn", 1, true), "plaque hidden at once")
end)

test("8k: the screens are full pages of the concepts, one lettering, nothing broken mid-word", function()
	local fs = require("@lune/fs")
	local page = fs.readFile("src/client/common/Page.luau")
	for _, name in
		{ "new", "oneLine", "heading", "ink", "panel", "caption", "bar", "portrait", "zoom", "upper", "number" }
	do
		truthy(string.find(page, "function Page." .. name .. "(", 1, true), "Page." .. name)
	end
	-- the canvas of every page: 1280 x 720, scaled to the screen
	truthy(string.find(page, "Page.W, Page.H = 1280, 720", 1, true), "page canvas")
	-- tabs never break a word in two ("Faction sets" did); stage 8t: the whole row shares one size
	truthy(string.find(page, "Page.oneLineRow(row", 1, true), "tabs on one line")
	truthy(string.find(page, "function Page.oneLineRow(", 1, true), "Page.oneLineRow")
	-- one heavy sans everywhere: the serif titles mixed two letterings on one screen
	local ui = fs.readFile("src/client/common/Ui.luau")
	truthy(string.find(ui, 'Ui.fontTitle = Font.new("rbxasset://fonts/families/GothamSSm.json"', 1, true), "title font")
	for _, view in { "ShopView", "CareerView", "SettingsView" } do
		truthy(string.find(fs.readFile("src/client/arena/" .. view .. ".luau"), "Page.new(", 1, true), view .. " page")
	end
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, 'name = "FB_Custom"', 1, true), "custom game page")
	truthy(string.find(menu, 'Page.upper(Lang.t("menu.play"))', 1, true), "FIND MATCH in capitals")
	truthy(string.find(menu, "Page.oneLine(refs.pName", 1, true), "the name on one line")
	-- the language moved to the settings; the menu has no button for it any more
	truthy(not string.find(menu, "refs.language", 1, true), "no language button")
	truthy(string.find(fs.readFile("src/client/arena/SettingsView.luau"), "Lang.toggle()", 1, true), "language row")
	-- the results and the HUD are drawn on the same 1280 x 720 scale
	truthy(
		string.find(
			fs.readFile("src/client/arena/ResultsScreen.luau"),
			"Size = UDim2.fromOffset(Page.W, Page.H)",
			1,
			true
		),
		"results canvas"
	)
	local hud = fs.readFile("src/client/arena/Hud.luau")
	-- stage 8u: the kit's 1280 x 720 canvas fits the screen, phones draw it smaller
	truthy(string.find(hud, "math.clamp(math.min(size.X / W, size.Y / 540), 0.5, 3)", 1, true), "HUD zoom")
	local _, onGui = string.gsub(hud, "Parent = gui,", "")
	eq(onGui, 1, "every HUD piece in the zoomed layer (only the layer on the screen)")
	-- a call chained onto Play() made the capture previews throw (stage 8k)
	truthy(not string.find(fs.readFile("src/client/arena/Looks.luau"), ":Play()(", 1, true), "Looks")
	-- the new words exist in both languages
	for _, key in
		{
			"settings.tab.graphics",
			"settings.tab.sound",
			"settings.tab.controls",
			"settings.defaults",
			"settings.languageShort",
			"controls.select",
			"controls.signals",
			"search.format.ffa",
			"search.players",
			"custom.settings",
			"custom.playersShort",
			"results.victory",
			"results.defeat",
			"results.rewards",
			"results.xpTile",
			"results.embersTile",
			"event.title.winter",
			"event.cardSoon",
			"menu.giftTitle",
			"rating.play",
			"quests.tabDaily",
			"pass.levelOf",
			"shop.dealDay",
			"career.tileMatches",
		}
	do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
	-- capitals for Cyrillic too (string.upper changes only a-z): the same rule as Page.upper
	local function upper(text: string): string
		local out = {}
		for _, code in utf8.codes(text) do
			if code >= 0x430 and code <= 0x44F then
				code -= 0x20
			elseif code == 0x451 then
				code = 0x401
			elseif code >= 97 and code <= 122 then
				code -= 32
			end
			table.insert(out, utf8.char(code))
		end
		return table.concat(out)
	end
	eq(upper(Locale.get("ru", "menu.play")), "НАЙТИ МАТЧ")
	eq(upper("Ёлка find"), "ЁЛКА FIND")
	truthy(string.find(page, "code >= 0x430 and code <= 0x44F", 1, true), "same rule in Page.upper")
end)

test("8o: sets sorted by rarity, a viking clan, painted key art in the faction window", function()
	local fs = require("@lune/fs")
	local process = require("@lune/process")
	local Armies = require("../src/shared/Armies")
	local Catalog = require("../src/shared/Catalog")
	local Locale = require("../src/shared/Locale")
	local ArtConfig = require("../src/shared/ArtConfig")
	-- the sets go free, common, rare, legendary; every paid one is sold for Embers
	local rank = { free = 0, common = 1, rare = 2, epic = 3, legendary = 4 }
	local last, kinds = -1, {}
	for _, id in Armies.order do
		local item = Catalog.get(id) :: Catalog.Item
		truthy(item ~= nil and item.slot == "army", id)
		truthy(rank[item.rarity] >= last, id .. " sorted by rarity")
		last = rank[item.rarity]
		kinds[item.rarity] = (kinds[item.rarity] or 0) + 1
		-- stage 9o: every paid set is a developer product; `robuxOnly` ones never for Embers
		eq(Catalog.forRobux(item), item.robux ~= nil, id .. " for Robux only with a Robux price")
		if item.rarity ~= "free" then
			truthy(Catalog.forRobux(item), id .. " for Robux")
			eq(Catalog.forEmbers(item), not item.robuxOnly, id .. " for Embers unless Robux only")
			eq(Catalog.priceOf(item), Catalog.armyPrices[item.rarity], id .. " price")
		end
	end
	truthy(kinds.common >= 5 and kinds.rare >= 3 and kinds.legendary >= 3, "common, rare and legendary sets")
	eq(Catalog.armyPrices.legendary, 2400)
	-- the viking clan
	local viking = Catalog.get("army_viking") :: Catalog.Item
	eq(viking.rarity, "legendary")
	eq(Armies.style("army_viking").theme, "vikings")
	truthy(table.find(Armies.themes, "vikings") ~= nil, "a vikings theme")
	for _, lang in { "en", "ru" } do
		for _, key in { "item.army_viking", "army.desc.army_viking" } do
			truthy(Locale.has(lang, key), lang .. " " .. key)
		end
	end
	-- the key arts: uploaded pictures of 1024 x 576 with the tiles cut inside them
	local arts = 0
	for id, art in ArtConfig.factions do
		arts += 1
		truthy(table.find(Armies.order, id) ~= nil, id .. " art for a set on sale")
		truthy(art.image > 0 and art.w == 1024 and art.h == 576, id .. " picture")
		for _, kind in { "hero", "buildings", "troops" } do
			local r = (art :: any)[kind]
			truthy(r[1] >= 0 and r[2] >= 0 and r[1] + r[3] <= art.w and r[2] + r[4] <= art.h, id .. " " .. kind)
			truthy(r[3] / r[4] > 1.6, id .. " " .. kind .. " as wide as a tile")
		end
		truthy(fs.isFile("art/factions/" .. id .. ".jpg"), id .. " art file")
	end
	eq(arts, #Armies.order, "stage 8r: every set has its key art")
	truthy(ArtConfig.factions.army_viking ~= nil, "the vikings have their art")

	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local env = Sandbox.env
	local ArmyStage = Sandbox.require("Arena.ArmyStage")
	local image = env.Instance.new("ImageLabel")
	truthy(ArmyStage.showArt(image, "army_viking", "hero"), "the viking art shows")
	eq(image.Image, "rbxassetid://" .. ArtConfig.factions.army_viking.image)
	eq(image.ImageRectSize.X, ArtConfig.factions.army_viking.hero[3])
	eq(image.Visible, true)
	eq(ArmyStage.showArt(image, "army_nothing", "scene"), false)
	eq(image.Visible, false, "no art: the 3D stage stays")
	local shop = fs.readFile("src/client/arena/ShopView.luau")
	truthy(string.find(shop, 'ArmyStage.showArt(refs.armyArt, id, "scene")', 1, true), "the scene shows the art")
	-- stage 8r: the 3D switch is gone
	for _, word in { '"shop.show3d"', "armyArt = not armyArt", "ArtSwitch" } do
		eq(string.find(shop, word, 1, true), nil, "no " .. word)
	end
	truthy(string.find(fs.readFile("src/client/arena/BuildingView.luau"), "YARD.vikings", 1, true), "viking yards")
end)

test("8n: the faction window of the concept, figures with hands and eyes, dressed buildings, livelier moves", function()
	local fs = require("@lune/fs")
	local process = require("@lune/process")
	local Armies = require("../src/shared/Armies")
	local Catalog = require("../src/shared/Catalog")
	local Locale = require("../src/shared/Locale")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local env = Sandbox.env
	local ArmyStage = Sandbox.require("Arena.ArmyStage")
	local SquadView = Sandbox.require("Arena.SquadView")
	local BuildingView = Sandbox.require("Arena.BuildingView")
	local HeroView = Sandbox.require("Arena.HeroView")
	local side = env.Color3.fromRGB(60, 110, 220)
	local function parts(root): { any }
		local list = {}
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") then
				table.insert(list, d)
			end
		end
		return list
	end

	-- a model moves with its pivot in the headless preview, as in Roblox
	local m = env.Instance.new("Model")
	local p = env.Instance.new("Part")
	p.CFrame = env.CFrame.new(1, 2, 3)
	p.Parent = m
	m:PivotTo(env.CFrame.new(10, 0, 0))
	eq(p.CFrame.Position.X, 11, "PivotTo moves the parts")

	-- every set has a land; its scene holds the general, the Town Hall, two towers and troops
	for _, id in Armies.order do
		truthy(ArmyStage.look(id) ~= nil, id .. " look")
		local viewport = env.Instance.new("ViewportFrame")
		local camera = env.Instance.new("Camera")
		camera.Parent = viewport
		viewport.CurrentCamera = camera
		local sky = env.Instance.new("Frame")
		ArmyStage.scene(viewport, sky, id, side)
		local names = {}
		for _, d in viewport:GetDescendants() do
			if d:IsA("Model") then
				names[d.Name] = (names[d.Name] or 0) + 1
			end
		end
		eq(names.Hero, 1, id .. " general")
		eq(names.TownHall, 1, id .. " hall")
		eq(names.Tower, 2, id .. " towers")
		truthy((names.Guard or 0) >= 3 and (names.Rider or 0) >= 2 and (names.Ranger or 0) >= 2, id .. " troops")
		truthy(sky:FindFirstChildOfClass("UIGradient") ~= nil, id .. " sky")
		eq(viewport.BackgroundTransparency, 1, id .. " the sky shows through")
		for _, kind in { "hero", "buildings", "troops" } do
			local tile = env.Instance.new("ViewportFrame")
			local tileCamera = env.Instance.new("Camera")
			tileCamera.Parent = tile
			tile.CurrentCamera = tileCamera
			ArmyStage.tile(tile, nil, id, side, kind)
			truthy(#parts(tile) > 10, id .. " tile " .. kind)
		end
		local card = env.Instance.new("ViewportFrame")
		ArmyStage.portrait(card, nil, id, side)
		truthy(#parts(card) > 20, id .. " card")
	end

	-- the window: native size, set cards, a plaque, a ribbon, three tiles, an embers button
	local shop = fs.readFile("src/client/arena/ShopView.luau")
	truthy(string.find(shop, "buildArmy(pages.army)", 1, true), "drawn at full size")
	for _, key in { "kit_plaque", "kit_ribbon_red", "kit_parch", "kit_panel_blue", "shop.armyTile.", "shop.armyTitle" } do
		truthy(string.find(shop, key, 1, true), "window has " .. key)
	end
	for _, lang in { "en", "ru" } do
		for _, key in { "shop.armyTitle", "shop.armyTile.hero", "shop.armyTile.buildings", "shop.armyTile.troops" } do
			truthy(Locale.has(lang, key), lang .. " " .. key)
		end
	end
	eq(Locale.get("ru", "shop.armyTitle"), "Наборы фракций", "the concept's title")
	-- every paid set is on sale: for Embers, or for Robux only (stage 9o, `robuxOnly`)
	for _, id in Armies.order do
		local item = Catalog.get(id)
		if item and item.rarity ~= "free" then
			truthy(Catalog.forEmbers(item) or (item.robuxOnly and Catalog.forRobux(item)), id .. " on sale")
		end
	end
	-- the page title never breaks over two lines
	truthy(string.find(fs.readFile("src/client/common/Page.luau"), "Page.oneLine(title,", 1, true), "title one line")

	-- figures: eyes, hands and boots for every set; the classic lancer has arms and legs
	local EYE = env.Color3.fromRGB(28, 24, 22)
	local function eyes(model): number
		local n = 0
		for _, part in parts(model) do
			if part.Color == EYE then
				n += 1
			end
		end
		return n
	end
	for _, unit in { "Guard", "Ranger", "Rider" } do
		truthy(eyes(SquadView.preview(unit, "army_classic", side)) >= 2, unit .. " eyes")
	end
	truthy(eyes(HeroView.preview("army_classic", side)) >= 2, "general's eyes")
	for _, theme in Armies.themes do
		local id
		for _, sid in Armies.order do
			if Armies.style(sid).theme == theme then
				id = sid
			end
		end
		truthy(#parts(SquadView.preview("Guard", id, side)) > 0, theme .. " guard")
		-- (the cyber general wears a closed visor: no eyes to draw)
		truthy(theme == "cyber" or eyes(HeroView.preview(id, side)) >= 2, theme .. " general's eyes")
	end
	local source = fs.readFile("src/client/arena/SquadView.luau")
	for _, word in { "local function detail(", 'role = "rein"', '"neck"', '"tail"', "armSway", "twist" } do
		truthy(string.find(source, word, 1, true), "SquadView " .. word)
	end
	local hero = fs.readFile("src/client/arena/HeroView.luau")
	truthy(string.find(hero, "CFrame.Angles(lean, 0, roll)", 1, true), "the general sways and leans")

	-- buildings: yard props for every set, facades for the themed ones
	local building = fs.readFile("src/client/arena/BuildingView.luau")
	truthy(string.find(building, "local function yardFor(", 1, true), "yard props")
	truthy(string.find(building, "local function facadeFor(", 1, true), "facades")
	local neon = 0
	for _, part in parts(BuildingView.preview("TownHall", "army_cyber", side, 1)) do
		if part.Material == env.Enum.Material.Neon then
			neon += 1
		end
	end
	truthy(neon >= 8, "the cyber hall glows: " .. neon)
end)

test("8m: themed sets draw their own troops, generals and buildings with the same limbs", function()
	local fs = require("@lune/fs")
	local process = require("@lune/process")
	local Armies = require("../src/shared/Armies")
	local Catalog = require("../src/shared/Catalog")
	-- every theme is worn by a set on sale, themed sets carry no medieval roof finial
	local worn = {}
	for _, id in Armies.order do
		local style = Armies.style(id)
		if style.theme then
			worn[style.theme] = true
			eq(style.buildings.finial, "none", id .. " finial")
			truthy(Catalog.get(id) ~= nil, id .. " in the catalog")
		end
	end
	for _, theme in Armies.themes do
		truthy(worn[theme], theme .. " is worn by a set")
	end
	for _, id in { "army_modern", "army_cyber", "army_samurai" } do
		truthy(table.find(Armies.order, id) ~= nil, id)
		eq(Catalog.priceOf(Catalog.get(id)), Catalog.armyPrices[Catalog.get(id).rarity]) -- Embers only
		eq(Catalog.tokenTakes(Catalog.get(id)), false) -- no Robux token hands it out
	end
	eq(Armies.style("army_forest").theme, "elves")
	eq(Armies.style("army_dune").theme, "egypt")

	-- build every themed model headless and check the limbs the animations drive
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local SquadView = Sandbox.require("Arena.SquadView")
	local BuildingView = Sandbox.require("Arena.BuildingView")
	local HeroView = Sandbox.require("Arena.HeroView")
	local FactionModels = Sandbox.require("Arena.FactionModels")
	local side = Sandbox.env.Color3.fromRGB(60, 110, 220)
	local NEEDS = {
		Guard = { "legL", "legR", "weapon" },
		Ranger = { "legL", "legR", "bow", "draw", "nock" },
		Rider = { "h1", "h2", "h3", "h4", "lance" },
		Ram = { "log" },
	}
	local squads = FactionModels.squads({ SKIN = side, STEEL = side })
	local heroes = FactionModels.heroes({ GOLD = side, STEEL = side, DARK = side, SKIN = side })
	local buildings = FactionModels.buildings({
		gable = function() end,
		GOLD = side,
		EMBER = side,
		WATER = side,
		DARKWOOD = side,
		SOOT = side,
		BLADE = side,
	})
	for _, theme in Armies.themes do
		for unit, roles in NEEDS do
			local design = squads[theme][unit]
			truthy(design and #design >= 8, theme .. " " .. unit)
			local has = {}
			for _, spec in design do
				if spec.role then
					has[spec.role] = true
					truthy(spec.joint ~= nil, theme .. " " .. unit .. " joint")
				end
			end
			for _, role in roles do
				truthy(has[role], theme .. " " .. unit .. " has " .. role)
			end
		end
		local hero, head, roles = heroes[theme], false, {}
		for _, spec in hero do
			head = head or spec.head == true
			if spec.role then
				roles[spec.role] = true
			end
		end
		truthy(head and roles.legL and roles.legR and roles.arm, theme .. " general")
		for _, btype in { "TownHall", "House", "Storehouse", "Barracks", "Stable", "Forge", "Tower", "Palisade" } do
			truthy(buildings[theme][btype] and #buildings[theme][btype] >= 4, theme .. " " .. btype)
		end
		local emblem, smoke = false, false
		for _, spec in buildings[theme].TownHall do
			emblem = emblem or spec.emblem == true
		end
		for _, spec in buildings[theme].Forge do
			smoke = smoke or spec.smoke == true
		end
		truthy(emblem, theme .. " town hall carries the emblem")
		truthy(smoke, theme .. " forge smokes")
	end
	-- the views really use them: a themed set's figures and halls differ from the classic ones
	local function count(model): number
		local n = 0
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				n += 1
			end
		end
		return n
	end
	local classicGuard = count(SquadView.preview("Guard", "army_classic", side))
	local classicHall = count(BuildingView.preview("TownHall", "army_classic", side, 1))
	local classicHero = count(HeroView.preview("army_classic", side))
	for _, id in Armies.order do
		if Armies.style(id).theme then
			truthy(count(SquadView.preview("Guard", id, side)) ~= classicGuard, id .. " guard")
			truthy(count(BuildingView.preview("TownHall", id, side, 3)) ~= classicHall, id .. " hall")
			truthy(count(HeroView.preview(id, side)) ~= classicHero, id .. " general")
		end
	end
	local shop = fs.readFile("src/client/arena/ShopView.luau")
	-- stage 8n: the faction window's scenes are drawn by ArmyStage, the general in front
	local stage = fs.readFile("src/client/arena/ArmyStage.luau")
	truthy(string.find(stage, "HeroView.preview(id, color)", 1, true), "the shop shows the set's general")
	truthy(string.find(shop, "ArmyStage.scene(", 1, true), "the shop draws the set's scene")
	truthy(fs.isFile("scripts/ui/models.luau") and fs.isFile("scripts/ui/render3d.js"), "3D check tools")
end)

test("8p: a search survives MemoryStore failures; nobody leaves the queue without an answer", function()
	local process = require("@lune/process")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	Sandbox.mountServer(process.cwd)
	local OnlineStore = Sandbox.require("Server.Arena.OnlineStore")
	-- a fake MemoryStore: maps in tables; `fail` names the calls that fail now
	local hash: { [string]: { [string]: any } } = {}
	local sorted: { [string]: { [string]: any } } = {}
	local fail: { [string]: any } = {}
	local clock = 1000
	local sets = 0
	local function map(of, name)
		of[name] = of[name] or {}
		return of[name]
	end
	OnlineStore.now = function()
		return clock
	end
	OnlineStore.get = function(m, k)
		return if fail.get then nil else map(hash, m)[k]
	end
	OnlineStore.read = function(m, k)
		if fail.read then
			return false, nil
		end
		return true, map(hash, m)[k]
	end
	OnlineStore.set = function(m, k, v)
		sets += 1
		if fail.set or (fail.setFrom and sets >= fail.setFrom) then
			return false
		end
		map(hash, m)[k] = v
		return true
	end
	OnlineStore.remove = function(m, k)
		map(hash, m)[k] = nil
	end
	OnlineStore.put = function(m, k, v)
		if fail.put then
			return false
		end
		map(sorted, m)[k] = v
		return true
	end
	OnlineStore.drop = function(m, k)
		map(sorted, m)[k] = nil
	end
	OnlineStore.updateSorted = function(m, k, _ttl, fn)
		if fail.updateSorted then
			return false
		end
		local new = fn(map(sorted, m)[k], 0)
		if new ~= nil then
			map(sorted, m)[k] = new
		end
		return true
	end
	OnlineStore.reserve = function()
		return "code", "private"
	end
	OnlineStore.teleport = function()
		return true
	end
	local Matchmaker = Sandbox.require("Server.Arena.Matchmaker")
	local T = Matchmaker._test
	local player = Sandbox.services.Players.LocalPlayer
	local uid = tostring(player.UserId)
	local q = "mm_q_ranked_duel"

	-- the first write of the ticket fails: the search writes it again, it never just "searches"
	fail.put = true
	truthy(Matchmaker.enqueue(player, "ranked_duel"))
	eq(T.entry(player).written, false, "the failed write is known")
	eq(map(sorted, q)[uid], nil)
	T.poll()
	eq(map(sorted, q)[uid], nil, "MemoryStore still down")
	fail.put = nil
	T.poll()
	truthy(map(sorted, q)[uid], "written again once MemoryStore answers")
	eq(T.entry(player).written, true)

	-- the ticket expired while MemoryStore was down: brought back at the refresh
	map(sorted, q)[uid] = nil
	clock += 11
	T.poll()
	truthy(map(sorted, q)[uid], "an expired ticket comes back")

	-- the ticket is gone because the coordinator answered: never brought back
	local entry = T.entry(player)
	map(sorted, q)[uid] = nil
	map(hash, "mm_assign")[uid] = { matchId = "m1", code = "c", mode = "ranked_duel", joinedAt = entry.joinedAt }
	fail.get = true -- the poll misses the answer, the refresh finds the ticket gone
	clock += 11
	T.poll()
	eq(map(sorted, q)[uid], nil, "a taken ticket is not written again")
	fail.get = nil
	T.poll()
	truthy(T.entry(player).teleporting, "the answer is taken next")
	eq(map(hash, "mm_assign")[uid], nil)
	eq(map(sorted, q)[uid], nil)

	-- a lineup whose second answer fails: nobody leaves the queue, the first answer is taken back
	map(sorted, q)["11"] = { userId = 11, name = "A", joinedAt = 1 }
	map(sorted, q)["12"] = { userId = 12, name = "B", joinedAt = 2 }
	local seats = { { userId = 11, name = "A", joinedAt = 1 }, { userId = 12, name = "B", joinedAt = 2 } }
	sets = 0
	fail.setFrom = 3 -- the match record and the first answer are written, the second fails
	eq(T.launch("ranked_duel", seats, nil), nil, "not launched")
	eq(map(hash, "mm_assign")["11"], nil, "the written answer is taken back")
	eq(map(hash, "mm_assign")["12"], nil)
	truthy(map(sorted, q)["11"] and map(sorted, q)["12"], "both stay in the queue")
	fail.setFrom = nil
	local matchId = T.launch("ranked_duel", seats, nil)
	truthy(matchId, "the next round launches")
	eq(map(hash, "mm_assign")["11"].matchId, matchId)
	eq(map(hash, "mm_assign")["12"].matchId, matchId)
	eq(map(sorted, q)["11"], nil, "they leave the queue with their answers written")
	eq(map(sorted, q)["12"], nil)
end)

test("8p: a present goes to the friend chosen for that purchase, whatever comes after", function()
	local Receipts = require("../src/server/arena/Receipts")
	local now = 600 * 86400
	local store = { [1] = Profile.new(now - 86400), [2] = Profile.new(now - 86400), [3] = Profile.new(now - 86400) }
	local down: { [number]: boolean } = {}
	local d: any = {
		Profile = Profile,
		keyOf = Products.keyOf,
		kindOf = function(key)
			return (Catalog.product(key))
		end,
		isAd = function()
			return false
		end,
		update = function(userId, transform)
			if down[userId] then
				return false, nil, nil
			end
			local r = transform(store[userId])
			return true, store[userId], if r == false then false else r
		end,
		read = function(userId)
			return true, store[userId]
		end,
		nameOf = function(userId)
			return "Player" .. userId
		end,
		now = function()
			return now
		end,
	}
	local key = "present_embers"
	local function receipt(id: string)
		return Receipts.process({ ProductId = Products.idOf(key), PurchaseId = id, PlayerId = 1 }, d)
	end
	local buyer = store[1]
	-- friend 2 chosen and bought; the receipt waits (friend 2's profile does not answer)
	truthy(Profile.choosePresent(buyer, key, 2, "Two", now))
	truthy(Profile.presentPrompted(buyer, key, true))
	down[2] = true
	eq(receipt("P1").decision, "retry")
	-- meanwhile friend 3 is chosen and bought: the waiting receipt keeps friend 2
	truthy(Profile.choosePresent(buyer, key, 3, "Three", now))
	truthy(Profile.presentPrompted(buyer, key, true))
	eq(receipt("P2").decision, "granted")
	eq(store[3].presentsGot, 1, "the second purchase reached friend 3")
	down[2] = nil
	eq(receipt("P1").decision, "granted")
	eq(store[2].presentsGot, 1, "the first purchase reached friend 2, not friend 3 or the buyer")
	eq(store[3].presentsGot, 1)
	eq(buyer.presentsSent, 2)
	eq(buyer.embers, 0, "the buyer never gets a present meant for a friend")
	eq(next(buyer.presentBound), nil, "the bindings are closed")
	eq(receipt("P1").decision, "granted", "a repeated receipt")
	eq(store[2].presentsGot, 1, "pays nothing twice")
	-- a window closed without a purchase drops its choice
	truthy(Profile.choosePresent(buyer, key, 2, "Two", now))
	truthy(Profile.presentPrompted(buyer, key, false))
	eq(Profile.presentTarget(buyer, key), nil)
	-- a choice replaced before its window closed: the new friend
	truthy(Profile.choosePresent(buyer, key, 2, "Two", now))
	truthy(Profile.choosePresent(buyer, key, 3, "Three", now))
	eq(#buyer.presentQueue, 1)
	-- the receipt before the window closed: it takes the open choice
	eq(receipt("P3").decision, "granted")
	eq(store[3].presentsGot, 2)
	eq(Profile.presentPrompted(buyer, key, true), false, "nothing left to mark")
	-- old choices are forgotten after a few days
	truthy(Profile.choosePresent(buyer, key, 2, "Two", now))
	Profile.presentPrompted(buyer, key, true)
	truthy(Profile.choosePresent(buyer, "present_pass", 3, "Three", now + Profile.presentKeepSeconds + 1))
	eq(#buyer.presentQueue, 1, "the stale bought choice is gone")
	-- the one choice of a profile from stage 7x is kept
	local old: any = Profile.new(now)
	old.presentQueue, old.presentBound = nil, nil
	old.presentOut = { key = key, to = 2, name = "Two", at = now }
	local filled = Profile.migrate(old, now)
	eq((filled :: any).presentOut, nil)
	eq((Profile.presentTarget(filled, key)), 2)
end)

test("8q: smarter fights: counters and the wounded first, comrades join, riders charge", function()
	-- a clear patch in the middle of the map, nobody else around
	local function arena(seed: number)
		local sim = newSim(seed)
		for _, u in sim.units do
			u.hp = 0
		end
		stepN(sim, 1)
		for _, camp in sim.camps do
			camp.alive = false
		end
		local x, z = openSpot(sim, 0, 0, 0)
		return sim, x, z
	end
	local function put(sim: Sim, seatId: number, kind: string, x: number, z: number): Types.Unit
		local u = MatchSim.spawnUnit(sim, sim.seats[seatId], kind :: any, x, z)
		u.goalX, u.goalZ = x, z
		return u
	end
	-- a rider goes for the archers it counters, not the nearer swordsmen
	local sim, x, z = arena(81)
	local rider = put(sim, 1, "Rider", x, z)
	put(sim, 2, "Guard", x + 6, z)
	local archers = put(sim, 2, "Ranger", x + 10, z)
	MatchSim.step(sim)
	eq(rider.engage, archers.id, "the rider picks the archers")
	-- swordsmen finish the wounded squad first
	sim, x, z = arena(82)
	local guard = put(sim, 1, "Guard", x, z)
	put(sim, 2, "Guard", x + 6, z)
	local hurt = put(sim, 2, "Guard", x + 9, z)
	hurt.hp = hurt.maxHp * 0.15
	MatchSim.step(sim)
	eq(guard.engage, hurt.id, "the wounded foe first")
	-- a squad standing by joins the fight of a comrade beyond its own sight
	sim, x, z = arena(83)
	local idle = put(sim, 1, "Guard", x, z)
	local struck = put(sim, 1, "Guard", x + 10, z)
	local shooter = put(sim, 2, "Ranger", x + 31, z) -- beyond the idle squad's own sight (22)
	struck.lastHitBy, struck.lastHitTick = shooter.id, sim.tick
	MatchSim.step(sim)
	eq(idle.engage, shooter.id, "the idle squad goes for the archers")
	-- a rider that runs at its foe lands a charge, one that stands next to it does not
	sim, x, z = arena(84)
	local runner = put(sim, 1, "Rider", x, z)
	runner.maxHp *= 10 -- swordsmen counter riders: this test is about the blows, not who wins
	runner.hp = runner.maxHp
	local target = put(sim, 2, "Guard", x + 18, z)
	target.maxHp *= 10
	target.hp = target.maxHp
	local charged, fightingStill = nil, nil
	for _ = 1, 60 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "attack" and event.a == runner.id and charged == nil then
				charged = event.text == "charge"
				fightingStill = not runner.moving
			end
		end
	end
	eq(charged, true, "the first blow after the run is a charge")
	eq(fightingStill, true, "a squad in reach of its foe stands to fight (no marching column)")
	local blows = 0
	for _ = 1, 40 do
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "attack" and event.a == runner.id then
				blows += 1
				eq(event.text, nil, "no charge while standing in the melee")
			end
		end
	end
	truthy(blows >= 2, "kept fighting")
end)

test("8q: horses ride through a fight smoothly", function()
	local process = require("@lune/process")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local MatchStore = Sandbox.require("Arena.MatchStore")
	local function squad(id: number, seat: number, x: number)
		local hp = RulesConfig.units.Rider.maxHp
		return {
			id = id,
			seat = seat,
			unitType = "Rider",
			x = x,
			z = 0,
			fx = 1,
			fz = 0,
			hp = hp,
			maxHp = hp,
			mode = "Hold",
			moving = false,
			rank = 0,
			tier = 0,
		}
	end
	MatchStore.applySnapshot({
		matchId = "horses",
		protocol = 2,
		seed = 1,
		yourSeat = 1,
		countdownEndsAt = 0,
		timeScale = 1,
		humansAtStart = 1,
		goneTrees = {},
		state = {
			squads = { squad(1, 1, 0), squad(2, 2, 9) },
			workers = {},
			buildings = {},
			mines = {},
			camps = {},
			beacons = {},
			seats = {},
			tick = 1,
			phase = "Playing",
			matchId = "horses",
		},
	})
	local SquadView = Sandbox.require("Arena.SquadView")
	SquadView.start()
	local dt = 1 / 60
	local last = {}
	local kicks, turns, frames = 0, 0, 0
	for frame = 1, 60 * 12 do
		if frame % 30 == 1 then
			SquadView.onEvents({ { kind = "attack", a = 1, b = 2 }, { kind = "attack", a = 2, b = 1 } })
		end
		Sandbox.advance(dt)
		SquadView.update(dt)
		for _, id in { 1, 2 } do
			for i, f in SquadView.visual(id).fs do
				local key = id * 100 + i
				local p = last[key]
				local vx, vz = 0, 0
				if p then
					vx, vz = (f.x - p.x) / dt, (f.z - p.z) / dt
					if p.vx then
						-- a jolt: the speed changes by more than 3 studs/s from one frame to the next
						if math.sqrt((vx - p.vx) ^ 2 + (vz - p.vz) ^ 2) > 3 then
							kicks += 1
						end
						-- a snap: the heading turns by more than 60 degrees in one frame
						local s1, s2 = math.sqrt(vx * vx + vz * vz), math.sqrt(p.vx * p.vx + p.vz * p.vz)
						if s1 > 2 and s2 > 2 and (vx * p.vx + vz * p.vz) / (s1 * s2) < 0.5 then
							turns += 1
						end
					end
				end
				last[key] = { x = f.x, z = f.z, vx = if p then vx else nil, vz = if p then vz else nil }
				frames += 1
			end
		end
	end
	truthy(frames > 1000, "figures on the field")
	truthy(kicks <= frames * 0.01, string.format("jolts: %d of %d frames", kicks, frames))
	eq(turns, 0, "no snap turns")
end)

test("8p: the field reads from afar: minimap, squad tags, a full build panel, captures", function()
	local process = require("@lune/process")
	local fs = require("@lune/fs")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local MatchStore = Sandbox.require("Arena.MatchStore")
	local MapPanel = Sandbox.require("Arena.MapPanel")
	-- fights on the minimap: enemies within reach, one mark per place, mine marked
	local state = {
		squads = {
			{ id = 1, seat = 1, x = 0, z = 0 },
			{ id = 2, seat = 2, x = 10, z = 0 },
			{ id = 3, seat = 3, x = 14, z = 6 }, -- the same fight
			{ id = 4, seat = 2, x = 200, z = 200 },
			{ id = 5, seat = 2, x = 205, z = 200 }, -- one seat: no fight
			{ id = 6, seat = 3, x = -150, z = 0 },
			{ id = 7, seat = 4, x = -140, z = 0 },
		},
	}
	local marks = MapPanel.battles(state, 1)
	eq(#marks, 2, "two fights")
	truthy(marks[1].mine, "my squad fights in the first")
	eq(marks[2].mine, false)
	eq(#MapPanel.battles({ squads = { state.squads[1], state.squads[4] } }, 1), 0, "far apart: no fight")
	truthy(MapPanel.miniShown, "the closed map stays as the corner minimap")
	-- a match: the squad tags carry the role chip, the soldier notches, the fight badge and the
	-- selection chevron
	local MatchSim = Sandbox.require("Shared.Sim.MatchSim")
	local seats = { { mode = "Human", userId = 1, name = "Me", side = 1 } }
	for seatId, name in { "Falcon", "Amber", "Spark" } do
		table.insert(seats, { mode = "Bot", name = name, side = seatId + 1 })
	end
	local sim = MatchSim.new({ matchId = "tags", seed = 1, seats = seats })
	for _ = 1, 600 do
		MatchSim.step(sim)
	end
	MatchStore.applySnapshot({
		matchId = sim.matchId,
		protocol = 2,
		seed = sim.seed,
		yourSeat = 1,
		countdownEndsAt = 0,
		timeScale = 1,
		humansAtStart = 1,
		goneTrees = {},
		state = MatchSim.toNetState(sim),
	})
	local SquadView = Sandbox.require("Arena.SquadView")
	SquadView.start()
	SquadView.update(0.1)
	local squad = MatchStore.state.squads[1]
	truthy(squad, "a squad on the field")
	SquadView.setSelection({ [squad.id] = true })
	SquadView.update(0.1)
	local visual = SquadView.visual(squad.id)
	truthy(visual.chevron.Visible, "the selected squad shows the chevron")
	truthy(visual.ring.Visible, "and its ring")
	eq(visual.fightBadge.Visible, false, "no fight yet")
	local notches = 0
	for _, child in visual.hpBar:GetChildren() do
		if child.ClassName == "Frame" and child ~= visual.hpFill then
			notches += 1
		end
	end
	eq(notches, RulesConfig.units[squad.unitType].figures - 1, "a notch between soldiers")
	for _, unitType in { "Guard", "Ranger", "Rider", "Ram" } do
		truthy(SquadView.roleColors[unitType], "a role colour for " .. unitType)
	end
	-- the panel shows every building at once and puts the level-up first; beacons light up
	local hud = fs.readFile("src/client/arena/Hud.luau")
	truthy(string.find(hud, "the level-up: a gold row of its own above the cards", 1, true))
	truthy(string.find(fs.readFile("src/client/arena/BeaconView.luau"), "entry.pillar", 1, true))
	truthy(string.find(fs.readFile("src/client/arena/SquadView.luau"), "CHEER_TIME", 1, true))
end)

test("8l: living frames on the portraits; daily, awards, statistics and the party redrawn", function()
	local fs = require("@lune/fs")
	local looks = fs.readFile("src/client/arena/Looks.luau")
	truthy(string.find(looks, "function Looks.ring(", 1, true), "Looks.ring")
	-- every rarity of frame has a look, and the animation runs from one loop
	for _, rarity in { "free", "common", "rare", "epic", "legendary" } do
		truthy(string.find(looks, rarity .. " = ", 1, true), "tier " .. rarity)
	end
	truthy(select(2, string.gsub(looks, "RenderStepped:Connect", "")) == 2, "one ring loop next to the badge loop")
	-- the menu's and the career's portrait wear the equipped frame
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, "Looks.ring(refs.pFace.holder, profile.looks and profile.looks.frame)", 1, true), "menu")
	local career = fs.readFile("src/client/arena/CareerView.luau")
	truthy(string.find(career, "Looks.ring(refs.cFace.holder", 1, true), "career")
	-- the shop's frame preview shows the same ring
	truthy(string.find(looks, "Looks.ring(holder, id)", 1, true), "shop preview")
	-- the face sits under the ring's gem and sparks, over its band
	local page = fs.readFile("src/client/common/Page.luau")
	truthy(string.find(page, "ZIndex = holder.ZIndex + 2,", 1, true), "face two steps up")
	truthy(string.find(page, 'Name = "PlainRing"', 1, true), "plain ring named")
	truthy(string.find(page, "function Page.capital(", 1, true), "Page.capital")
	-- the old 600 px tabs are gone: no zoom and the new pages are built
	truthy(not string.find(career, "Page.zoom(", 1, true), "no zoomed tabs")
	for _, fn in { "buildDailyPage", "buildAwardsPage", "buildStatsPage" } do
		truthy(string.find(career, "local function " .. fn .. "(", 1, true), fn)
	end
	-- the party: a canvas window with portraits and kit buttons
	local party = fs.readFile("src/client/arena/PartyView.luau")
	truthy(string.find(party, "CANVAS_W, CANVAS_H = 1280, 720", 1, true), "party canvas")
	truthy(string.find(party, "Page.portrait(frame", 1, true), "party portraits")
	truthy(not string.find(party, "Ui.button(", 1, true), "no plain buttons in the party")
	-- new words in both languages
	for _, key in
		{
			"awards.tab.ach",
			"awards.tab.mastery",
			"awards.tab.col",
			"daily.calendar",
			"daily.today",
			"daily.ready",
			"career.walletTitle",
			"career.statsTitle",
			"party.yours",
			"party.nearby",
			"party.free",
		}
	do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
end)

test("8r: a finger swipes the lists on phones; a button on top keeps its touch", function()
	local fs = require("@lune/fs")
	local process = require("@lune/process")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local env = Sandbox.env
	local Ui = Sandbox.require("Common.Ui")
	local UDim2, Vector3 = env.UDim2, env.Vector3
	local gui = Ui.screen("T_Swipe", 50, Sandbox.playerGui)
	-- a window scaled to half size, like the pages on a phone
	local root = Ui.make("Frame", {
		Size = UDim2.fromOffset(1280, 720),
		BackgroundTransparency = 1,
		Active = true,
		Parent = gui,
	})
	Ui.make("UIScale", { Scale = 0.5, Parent = root })
	local scroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(100, 100),
		Size = UDim2.fromOffset(600, 300),
		CanvasSize = UDim2.fromOffset(3000, 0),
		ScrollingDirection = env.Enum.ScrollingDirection.X,
		Parent = root,
	}) :: any
	for i = 0, 19 do
		Ui.panel("kit_slot", {
			Position = UDim2.fromOffset(i * 150, 10),
			Size = UDim2.fromOffset(140, 280),
			ZIndex = 3,
			Parent = scroll,
		}, 14)
	end
	local button = Ui.make("TextButton", {
		Position = UDim2.fromOffset(100, 100),
		Size = UDim2.fromOffset(60, 60),
		ZIndex = 5,
		Parent = root,
	}) :: any
	local UIS = Sandbox.services.UserInputService
	local function swipe(x: number, y: number, dx: number, steps: number): any
		local input = { Position = Vector3.new(x, y, 0), UserInputType = env.Enum.UserInputType.Touch }
		UIS.TouchStarted:Fire(input, false)
		for step = 1, steps do
			Sandbox.advance(1 / 60)
			input.Position = Vector3.new(x + dx * step / steps, y, 0)
			UIS.TouchMoved:Fire(input, false)
		end
		return input
	end
	local mid = scroll.AbsolutePosition + scroll.AbsoluteSize / 2
	-- 200 screen pixels at half scale: 400 canvas units to the right
	local input = swipe(mid.X, mid.Y, -200, 10)
	truthy(math.abs(scroll.CanvasPosition.X - 400) < 1, "dragged: " .. tostring(scroll.CanvasPosition.X))
	eq(scroll.CanvasPosition.Y, 0, "a sideways list never moves down")
	eq(scroll.Interactable, false, "a swipe presses no button in the list")
	UIS.TouchEnded:Fire(input, false)
	Sandbox.advance(0.2)
	eq(scroll.Interactable, true, "the buttons work again after the swipe")
	local glided = scroll.CanvasPosition.X
	truthy(glided > 420, "it glides on after the finger: " .. tostring(glided))
	Sandbox.advance(3)
	local rest = scroll.CanvasPosition.X
	Sandbox.advance(1)
	eq(scroll.CanvasPosition.X, rest, "and stops")
	-- never past the end of the canvas
	UIS.TouchEnded:Fire(swipe(mid.X, mid.Y, -3000, 10), false)
	Sandbox.advance(3)
	truthy(scroll.CanvasPosition.X <= 3000 - 600 + 0.5, "at most the end: " .. tostring(scroll.CanvasPosition.X))
	-- a touch on a button above the list stays the button's
	local before = scroll.CanvasPosition.X
	local at = button.AbsolutePosition
	UIS.TouchEnded:Fire(swipe(at.X + 5, at.Y + 5, 150, 10), false)
	eq(scroll.CanvasPosition.X, before, "the button keeps its touch")
	-- when the engine scrolls the frame itself the swipe steps aside (never twice as far)
	scroll.CanvasPosition = env.Vector2.new(500, 0)
	input = { Position = Vector3.new(mid.X, mid.Y, 0), UserInputType = env.Enum.UserInputType.Touch }
	UIS.TouchStarted:Fire(input, false)
	scroll.CanvasPosition = env.Vector2.new(540, 0) -- the engine's own move
	input.Position = Vector3.new(mid.X - 100, mid.Y, 0)
	UIS.TouchMoved:Fire(input, false)
	eq(scroll.CanvasPosition.X, 540, "the engine's scroll is left alone")
	UIS.TouchEnded:Fire(input, false)
	-- every list of the game is made by Ui.make: all of them get swipes
	for _, path in { "src/client/arena/CareerView.luau", "src/client/arena/ShopView.luau" } do
		truthy(not string.find(fs.readFile(path), 'Instance.new("ScrollingFrame")', 1, true), path)
	end
	gui:Destroy()
end)

test("8z: every sound the game plays has a region; world sounds fade to nothing at their reach", function()
	local fs = require("@lune/fs")
	local AudioConfig = require("../src/shared/AudioConfig")
	-- every effect plays regions the sheet has; a world sound has a reach
	for name, effect in AudioConfig.effects do
		truthy(#effect.regions > 0, name)
		-- (stage 9b: an effect of the ambience sheet plays that sheet's regions)
		local regions = if effect.sheet == "ambience" then AudioConfig.ambience.regions else AudioConfig.regions
		for _, region in effect.regions do
			truthy(regions[region], name .. ": " .. region)
		end
		truthy(effect.volume > 0 and effect.volume <= 1, name)
		truthy(effect.gap >= 0, name)
		if effect.world then
			truthy((effect.reach or 0) > 0, name .. " reach")
		end
	end
	-- the old sheet's regions are a subset (the sounds that came before keep playing until
	-- the new sheet loads)
	for name, r in AudioConfig.legacy.regions do
		truthy(AudioConfig.regions[name], name)
		truthy(r[2] > r[1], name)
	end
	-- loud near, fading, silent at the reach and beyond
	eq(AudioConfig.falloff(0, 100), 1)
	eq(AudioConfig.falloff(25, 100), 1)
	eq(AudioConfig.falloff(100, 100), 0)
	eq(AudioConfig.falloff(300, 100), 0)
	local last = 2
	for d = 0, 100, 5 do
		local v = AudioConfig.falloff(d, 100)
		truthy(v <= last and v >= 0, "monotonic at " .. d)
		last = v
	end
	-- every name the client plays (Sfx.play, Sfx.playAt, Fx.sound, Fx.soundAt) is an effect
	local found = 0
	local function scan(dir: string)
		for _, entry in fs.readDir(dir) do
			local path = dir .. "/" .. entry
			if fs.isDir(path) then
				scan(path)
			elseif string.sub(entry, -5) == ".luau" then
				local text = fs.readFile(path)
				for _, pattern in
					{
						'Sfx%.play%("([%w_]+)"',
						'Sfx%.playAt%("([%w_]+)"',
						'Fx%.sound%("([%w_]+)"',
						'Fx%.soundAt%("([%w_]+)"',
					}
				do
					for name in string.gmatch(text, pattern) do
						found += 1
						truthy(AudioConfig.effects[name], path .. ": " .. name)
					end
				end
			end
		end
	end
	scan("src/client")
	truthy(found > 60, "the game plays many sounds: " .. found)
	-- and the names chosen in code (the order, the shot, the tool) too
	for _, name in { "move", "attack", "shot", "arrow", "chop", "pick", "hammer", "lost", "heroRise" } do
		truthy(AudioConfig.effects[name], name)
	end
	-- the battle: blows, arrows, falls and the workers' tools are heard where they happen
	for _, name in { "clash", "arrow", "arrowHit", "shot", "death", "chop", "pick", "hammer", "hitWood", "razed" } do
		truthy(AudioConfig.effects[name] and AudioConfig.effects[name].world, name)
	end
end)

test("9a: the box carousel: the prize at the stop, the rest by the box's odds, a smooth stop", function()
	local Reel = require("../src/shared/Reel")
	local Boxes = require("../src/shared/Boxes")
	local Catalog = require("../src/shared/Catalog")
	local seed = 7
	local function roll(n: number): number
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed % n + 1
	end
	for _, kind in { "field", "royal" } do
		local prize = { id = Boxes.itemsOf("legendary")[1], rarity = "legendary" }
		local cards = Reel.strip(kind, prize, roll)
		eq(#cards, Reel.LENGTH, kind)
		eq(cards[Reel.STOP].id, prize.id, "the prize sits at the stop")
		local counts = {}
		for i, card in cards do
			local item = Catalog.get(card.id)
			truthy(item, card.id)
			eq(item.rarity, card.rarity, card.id)
			truthy(not item.exclusive, "no exclusive item on the strip: " .. card.id)
			if i ~= Reel.STOP then
				truthy(Boxes.boxes[kind].odds[card.rarity], kind .. " can give " .. card.rarity)
				counts[card.rarity] = (counts[card.rarity] or 0) + 1
			end
			if i > 1 and #Boxes.itemsOf(card.rarity) > 3 then
				-- (a rare repeat after a second draw is allowed, a run of three is not)
				truthy(not (cards[i - 1].id == card.id and cards[i - 2] and cards[i - 2].id == card.id), "no run")
			end
		end
		if kind == "royal" then
			eq(counts.common, nil, "the royal box shows no common card")
		end
	end
	-- over many strips the cards follow the published odds (a fair look, no teasing)
	local tally, total = {}, 0
	for _ = 1, 60 do
		for i, card in Reel.strip("field", { id = Boxes.itemsOf("common")[1], rarity = "common" }, roll) do
			if i ~= Reel.STOP then
				tally[card.rarity] = (tally[card.rarity] or 0) + 1
				total += 1
			end
		end
	end
	for rarity, permille in Boxes.boxes.field.odds do
		local share = (tally[rarity] or 0) / total
		truthy(math.abs(share - permille / 1000) < 0.04, rarity .. " " .. share)
	end
	-- the motion: from 0, never backwards while spinning, a stop within the card, then the centre
	for _, landingRoll in { 1, 501, 1001 } do
		local landing = Reel.landing(function()
			return landingRoll
		end)
		truthy(math.abs(landing) <= Reel.CARD * 0.4 + 0.01, "lands on the prize card")
		eq(Reel.offsetAt(0, landing), 0)
		local last = -1
		for t = 0, Reel.SPIN, 0.05 do
			local x = Reel.offsetAt(t, landing)
			truthy(x >= last - 1e-6, "forward at " .. t)
			last = x
		end
		eq(Reel.cardAt(Reel.offsetAt(Reel.SPIN, landing)), Reel.STOP, "stopped on the prize")
		eq(Reel.offsetAt(Reel.SPIN + Reel.SETTLE + 0.01, landing), Reel.distance(), "then its centre")
		truthy(Reel.done(Reel.SPIN + Reel.SETTLE))
		truthy(not Reel.done(Reel.SPIN))
	end
	-- fast at first, slow at the end
	local d = Reel.distance()
	truthy(Reel.offsetAt(1, 0) > d * 0.5, "half the way in the first second")
	truthy(Reel.offsetAt(Reel.SPIN, 0) - Reel.offsetAt(Reel.SPIN - 1, 0) < Reel.PITCH, "the last second: under a card")
	eq(Reel.best({ { id = "a", rarity = "rare" }, { id = "b", rarity = "legendary" } }), "legendary")
	for _, rarity in Boxes.rarityOrder do
		truthy(Reel.prizeSound[rarity], rarity)
	end
end)

test("9b: the world's ambience, the counter triangle in open fights, nobody stuck on a player's orders", function()
	local fs = require("@lune/fs")
	local AudioConfig = require("../src/shared/AudioConfig")
	local amb = AudioConfig.ambience
	-- regions of the ambience sheet: on whole hundredths (a loop region loops without a
	-- click), in order, never overlapping; the loops are 20 s each
	local list = {}
	for name, r in amb.regions do
		table.insert(list, { name = name, from = r[1], to = r[2] })
		for _, v in r do
			truthy(math.abs(v * 100 - math.floor(v * 100 + 0.5)) < 1e-6, name .. " on a hundredth")
		end
		truthy(r[2] > r[1], name)
	end
	table.sort(list, function(a, b)
		return a.from < b.from
	end)
	for i = 2, #list do
		truthy(list[i].from >= list[i - 1].to, list[i].name .. " after " .. list[i - 1].name)
	end
	for _, name in amb.loops do
		local r = amb.regions[name]
		truthy(r, name)
		eq(r[2] - r[1], 20, name .. " length")
	end
	-- the levels: the meadow on green maps, the winter wind on Frost Vale; a battle near the
	-- view drowns the birds and raises the din; water sounds only near water; all within 0..1
	local calm = AudioConfig.ambienceLevels("valley", 0, 0, 0)
	truthy(calm.ambField > 0 and calm.ambWinter == 0 and calm.ambWater == 0 and calm.ambBattle == 0, "a calm meadow")
	local winter = AudioConfig.ambienceLevels("frost", 0, 0, 0)
	truthy(winter.ambWinter > 0 and winter.ambField == 0, "the winter wind")
	local fight = AudioConfig.ambienceLevels("valley", 0, 1, 0)
	truthy(fight.ambBattle > 0 and fight.ambField < calm.ambField * 0.5, "a battle drowns the birds")
	truthy(AudioConfig.ambienceLevels("isthmus", 0.6, 0, 0).ambWater > 0, "the sea")
	truthy(AudioConfig.ambienceLevels("valley", 0, 0, 1).ambField < calm.ambField, "softer from high above")
	for _, map in { "valley", "frost", "isthmus" } do
		for _, v in AudioConfig.ambienceLevels(map, 5, 5, 5) do
			truthy(v >= 0 and v <= 1, map .. " level in range")
		end
	end
	-- the new events are heard (the client plays them)
	local client = fs.readFile("src/client/arena/Fx.luau") .. fs.readFile("src/client/arena/BeaconView.luau")
	for _, name in { "treeFall", "workerReady", "campBack", "firework", "captureStep" } do
		truthy(string.find(client, '"' .. name, 1, true), name .. " is played")
	end

	-- the counter triangle holds when equal groups meet in the open (3 squads a side)
	local function fight3(a: string, b: string, seed: number): string
		local sim = newSim(seed)
		for _, u in sim.units do
			u.hp = 0
		end
		for _, w in sim.workers do
			w.hp = 0
		end
		stepN(sim, 1)
		for _, camp in sim.camps do
			camp.alive = false
		end
		local x, z = openSpot(sim, 0, 40, 0)
		local ids1, ids2, mine, theirs = {}, {}, {}, {}
		for i = 1, 3 do
			local ax, az = openSpot(sim, x - 24, z + (i - 2) * 7, 0)
			local u = MatchSim.spawnUnit(sim, sim.seats[1], a :: any, ax, az)
			table.insert(mine, u)
			table.insert(ids1, u.id)
			local bx, bz = openSpot(sim, x + 24, z + (i - 2) * 7, 0)
			local v = MatchSim.spawnUnit(sim, sim.seats[2], b :: any, bx, bz)
			table.insert(theirs, v)
			table.insert(ids2, v.id)
		end
		MatchSim.issueOrder(sim, 1, ids1, "MoveTo", { x = x + 24, z = z })
		MatchSim.issueOrder(sim, 2, ids2, "MoveTo", { x = x - 24, z = z })
		local function left(units): number
			local hp = 0
			for _, u in units do
				if u.alive then
					hp += u.hp
				end
			end
			return hp
		end
		for _ = 1, 1500 do
			MatchSim.step(sim)
			MatchSim.drainEvents(sim)
			if left(mine) <= 0 or left(theirs) <= 0 then
				break
			end
		end
		return if left(mine) > left(theirs) then a else b
	end
	for _, pair in { { "Guard", "Rider" }, { "Rider", "Ranger" }, { "Ranger", "Guard" } } do
		for seed = 1, 3 do
			eq(fight3(pair[1], pair[2], 900 + seed), pair[1], pair[1] .. " beats " .. pair[2])
		end
	end

	-- a player's orders (all squads to a far point every 20 s, through woods and over water)
	-- never leave a squad standing still on its way for 5 s (tests/probe.luau looks longer)
	local sim = newSim(97)
	local brains = {}
	for i = 1, 4 do
		brains[i] = BotBrain.new(i, RulesConfig.botStyles[i % 3 + 1], 97, 0)
	end
	local mark: { [number]: { x: number, z: number, tick: number } } = {}
	local stuck = 0
	for t = 1, 2400 do
		for i = 1, 4 do
			BotBrain.think(brains[i], sim)
		end
		if t % 200 == 100 then
			local ids = {}
			for _, u in sim.units do
				if u.alive and u.seat == 1 then
					table.insert(ids, u.id)
				end
			end
			if #ids > 0 then
				local h = MapConfig.halfSize * 0.85
				MatchSim.issueOrder(sim, 1, ids, "MoveTo", {
					x = ((t * 7919) % 1000 / 1000 * 2 - 1) * h,
					z = ((t * 104723) % 1000 / 1000 * 2 - 1) * h,
				})
			end
		end
		MatchSim.step(sim)
		local blows = {}
		for _, e in MatchSim.drainEvents(sim) do
			if e.a then
				blows[e.a] = true
			end
		end
		for _, u in sim.units do
			if u.alive then
				local m = mark[u.id]
				local moved = m and (u.x - m.x) ^ 2 + (u.z - m.z) ^ 2 > 1
				local wants = u.mode ~= "Hold" and not u.arrived and u.engage == nil
				if not m or moved or blows[u.id] or not wants then
					mark[u.id] = { x = u.x, z = u.z, tick = sim.tick }
				elseif sim.tick - m.tick == 50 then
					stuck += 1
				end
			end
		end
	end
	eq(stuck, 0, "squads stuck on the way")
end)

test("9c: the results window fills in the game: no text on a Frame, the sandbox as strict as Roblox", function()
	local process = require("@lune/process")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local Ui = Sandbox.require("Common.Ui")
	-- Roblox stops the caller at a text property on a Frame; the preview must too, or a window
	-- that is blank in the game renders fine here
	local frame = Ui.make("Frame", {})
	truthy(not pcall(function()
		frame.Text = "x"
	end), "Text on a Frame fails")
	truthy(not pcall(function()
		frame.Image = "x"
	end), "Image on a Frame fails")
	local label = Ui.make("TextLabel", {})
	label.Text = "ok"
	eq(label.Text, "ok", "Text on a TextLabel")
	-- the caption is the label itself, not its plaque found by the shared name
	local Page = Sandbox.require("Common.Page")
	local sheet = Ui.make("Frame", {})
	local caption = Page.caption(sheet, "A", 300)
	truthy(caption:IsA("TextLabel"), "caption is a label")
	caption.Text = "B"
	-- the game's own case (Frost Vale FFA, a player won, I am third): every line filled
	local outPath = process.cwd .. "/tests/.results_ffa.json"
	local run = process.exec("lune", { "run", "scripts/ui/preview.luau", "results:ffa", outPath, "ru" })
	local fs = require("@lune/fs")
	local ok, dump = pcall(fs.readFile, outPath)
	pcall(fs.removeFile, outPath)
	truthy(run.ok, "preview runs: " .. run.stderr)
	truthy(string.find(run.stdout, "0 warnings", 1, true), "no warnings: " .. run.stdout)
	truthy(ok, "dump written")
	for _, text in
		{
			"Награды",
			"Меню",
			"Играть ещё",
			"Сводка",
			"Игрок",
			"#3",
			"xXRocketXx",
			"Вы на 3-м месте",
		}
	do
		truthy(string.find(dump or "", '"' .. text .. '"', 1, true), "shows " .. text)
	end
end)

test("9d: the owner's music: match and last minute on one grid, the change on a bar line", function()
	local process = require("@lune/process")
	local AudioConfig = require("../src/shared/AudioConfig")
	-- new tracks, not the synthesized ones of 8a
	for name, old in { menu = 81894768987179, battle = 134701968758133, tension = 113726708881857 } do
		truthy(AudioConfig.music[name] > 0 and AudioConfig.music[name] ~= old, name)
	end
	-- the grid: whole bars in the loop; the wait to the next bar line
	eq(AudioConfig.matchLoop % AudioConfig.musicBar, 0, "whole bars")
	eq(AudioConfig.barWait(0.5), 1.5)
	eq(AudioConfig.barWait(3.0), 1.0)
	eq(AudioConfig.barWait(1.95), 2.05, "too near: the bar after")
	truthy(math.abs(AudioConfig.barWait(95.5) - 0.5) < 1e-9)
	-- equal power through the change
	for x = 0, 1, 0.125 do
		local a, b = AudioConfig.crossfade(x)
		truthy(math.abs(a * a + b * b - 1) < 1e-9, "power at " .. x)
	end
	local a0, b0 = AudioConfig.crossfade(0)
	eq(a0, 1)
	eq(b0, 0)

	-- the module in the sandbox: a match, then its last minute
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local MatchStore = Sandbox.require("Arena.MatchStore")
	local Music = Sandbox.require("Arena.Music")
	local tick = 0
	MatchStore.state = { phase = "Running" } :: any
	MatchStore.results = nil
	MatchStore.isTutorial = function()
		return false
	end
	MatchStore.matchId = function()
		return "m9d"
	end
	MatchStore.countdownLeft = function()
		return 0
	end
	MatchStore.estimateTick = function()
		return tick
	end
	MatchStore.lastMinuteTick = function()
		return 1000
	end
	Music.start()
	local group = Sandbox.services.SoundService:FindFirstChild("FB_Music")
	local battle = group:FindFirstChild("FB_Music_battle")
	local tension = group:FindFirstChild("FB_Music_tension")
	local menu = group:FindFirstChild("FB_Music_menu")
	battle.TimeLength = AudioConfig.matchLoop
	tension.TimeLength = AudioConfig.matchLoop
	local function run(seconds: number)
		local step = 1 / 30
		for _ = 1, math.floor(seconds / step + 0.5) do
			Sandbox.advance(step)
			Music.update(step)
		end
	end
	run(10.3)
	truthy(battle.IsPlaying and tension.IsPlaying, "both loops run from the start")
	truthy(math.abs(battle.TimePosition - tension.TimePosition) < 1e-6, "in step")
	truthy(battle.Volume > 0.4 and tension.Volume == 0 and menu.Volume == 0, "the battle loop alone")
	local full = battle.Volume
	-- the last minute arrives off the bar line (10.3 s): nothing changes until 12 s
	tick = 1000
	run(1.5) -- 11.8 s
	truthy(tension.Volume == 0, "waits for the bar line")
	run(0.4) -- 12.2 s: the crossfade has begun
	truthy(tension.Volume > 0 and battle.Volume < full, "the change starts on the line")
	truthy(math.abs(battle.TimePosition - tension.TimePosition) < 1e-6, "still in step")
	run(4.2)
	truthy(battle.Volume < 1e-6 and math.abs(tension.Volume - full) < 1e-3, "two bars later: the last minute alone")
	-- the results: the match music fades, the menu theme returns
	MatchStore.state = { phase = "Ended" } :: any
	run(3)
	truthy(not battle.IsPlaying and not tension.IsPlaying and menu.IsPlaying, "the menu after the match")
	-- the source keeps the fight duck and the bar-line change
	local source = require("@lune/fs").readFile("src/client/arena/Music.luau")
	truthy(string.find(source, "Ambience.fight()", 1, true), "gives way in a fight")
	truthy(string.find(source, "AudioConfig.barWait(position)", 1, true), "bar line")
end)

test("9e: a refusal always reads as words: err.*, then shop.err.*, then a plain failure", function()
	local fs = require("@lune/fs")
	local Locale = require("../src/shared/Locale")
	for _, lang in { "en", "ru" } do
		eq(Locale.err(lang, "timeout"), Locale.get(lang, "err.timeout"))
		-- the premium pass for Embers refuses with "embers": the shop's own words, not "err.embers"
		eq(Locale.err(lang, "embers"), Locale.get(lang, "shop.err.embers"))
		eq(Locale.err(lang, "nonsense"), Locale.get(lang, "err.failed"))
		eq(Locale.err(lang, nil), Locale.get(lang, "err.badRequest"))
	end
	-- every code a server or Profile function refuses with has words somewhere
	local codes = {}
	for _, dir in { "src/server/arena", "src/shared" } do
		for _, name in fs.readDir(dir) do
			if string.match(name, "%.luau$") then
				local text = fs.readFile(dir .. "/" .. name)
				for code in string.gmatch(text, 'return nil, "(%a+)"') do
					codes[code] = dir .. "/" .. name
				end
				for code in string.gmatch(text, 'err = "(%a+)"') do
					codes[code] = dir .. "/" .. name
				end
			end
		end
	end
	for code, where in codes do
		truthy(Locale.has("en", "err." .. code) or Locale.has("en", "shop.err." .. code), code .. " (" .. where .. ")")
	end
	-- the screens show a refusal through Lang.err, none builds "err." .. code itself
	for _, name in fs.readDir("src/client/arena") do
		local text = fs.readFile("src/client/arena/" .. name)
		truthy(not string.find(text, 'Lang.t("err." ..', 1, true), name .. " uses Lang.err")
	end
	-- "Play again" refused: the reason under the table, not a button that does nothing
	local results = fs.readFile("src/client/arena/ResultsScreen.luau")
	truthy(string.find(results, "refused = Lang.err(", 1, true), "results say why")
	-- a foe stepping on and off my beacon rings the alarm once in a while, not on every step
	local hud = fs.readFile("src/client/arena/Hud.luau")
	truthy(string.find(hud, "BEACON_ALARM_GAP then", 1, true), "beacon alarm has a gap")
end)

test("9f: the three tracks: drift caught, the sting ducks smoothly, a new match back on the battle loop", function()
	local process = require("@lune/process")
	local AudioConfig = require("../src/shared/AudioConfig")
	-- pure parts: the loop offset wraps, the duck comes back gradually
	truthy(math.abs(AudioConfig.loopOffset(95.9, 0.1, 96) - 0.2) < 1e-9, "wraps forward")
	truthy(math.abs(AudioConfig.loopOffset(0.1, 95.9, 96) + 0.2) < 1e-9, "wraps back")
	eq(AudioConfig.loopOffset(10, 10, 96), 0)
	local d = AudioConfig.stingDuck
	d = AudioConfig.duckStep(d, 1, 0.1)
	truthy(d > AudioConfig.stingDuck and d < 0.4, "a step, not a jump")
	local steps = 0
	while d < 1 do
		d = AudioConfig.duckStep(d, 1, 1 / 30)
		steps += 1
	end
	truthy(math.abs(steps / 30 - (AudioConfig.duckRelease - 0.1)) < 0.1, "back over duckRelease")
	eq(AudioConfig.duckStep(1, AudioConfig.stingDuck, 1), AudioConfig.stingDuck, "down at once-ish")

	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local MatchStore = Sandbox.require("Arena.MatchStore")
	local Music = Sandbox.require("Arena.Music")
	local tick, id = 0, "m9f"
	local open = false
	MatchStore.state = { phase = "Running" } :: any
	MatchStore.results = nil
	MatchStore.isTutorial = function()
		return false
	end
	MatchStore.matchId = function()
		return id
	end
	MatchStore.countdownLeft = function()
		return 0
	end
	MatchStore.estimateTick = function()
		return tick
	end
	MatchStore.lastMinuteTick = function()
		return 1000
	end
	MatchStore.resultsOpen = function()
		return open
	end
	-- a second start keeps the one set of tracks; the 9d test's set is taken away first
	local before = Sandbox.services.SoundService:FindFirstChild("FB_Music")
	if before then
		Music.start()
		local count = 0
		for _, child in Sandbox.services.SoundService:GetChildren() do
			if child.Name == "FB_Music" then
				count += 1
			end
		end
		eq(count, 1, "one music group")
		before:Destroy()
	end
	Music.start()
	local group = Sandbox.services.SoundService:FindFirstChild("FB_Music")
	local battle = group:FindFirstChild("FB_Music_battle")
	local tension = group:FindFirstChild("FB_Music_tension")
	local menu = group:FindFirstChild("FB_Music_menu")
	battle.TimeLength = AudioConfig.matchLoop
	tension.TimeLength = AudioConfig.matchLoop
	menu.TimeLength = 134
	local function apart(): number
		return math.abs(AudioConfig.loopOffset(battle.TimePosition, tension.TimePosition, AudioConfig.matchLoop))
	end
	local function run(seconds: number, each: (() -> ())?)
		local step = 1 / 30
		for _ = 1, math.floor(seconds / step + 0.5) do
			Sandbox.advance(step)
			Music.update(step)
			if each then
				each()
			end
		end
	end
	run(5)
	-- the last-minute loop loaded late (or drifted): it is put back on the battle's beat
	tension.TimePosition = (tension.TimePosition + 0.35) % AudioConfig.matchLoop
	truthy(apart() > 0.3)
	run(1)
	truthy(apart() <= AudioConfig.driftLimit, "caught while silent")
	eq(tension.Volume, 0)
	-- drift just before the line: the change still starts on the beat
	tick = 1000
	run(0.5)
	tension.TimePosition = (tension.TimePosition + 0.2) % AudioConfig.matchLoop
	local heard = false
	run(7, function()
		if tension.Volume > 0 and not heard then
			heard = true
			truthy(apart() <= AudioConfig.driftLimit, "in step when first heard")
		end
	end)
	truthy(heard and battle.Volume < 1e-6, "the last minute alone")
	-- a new match before the old music faded (a quick rematch): back to the battle loop
	id, tick = "m9f-2", 0
	run(0.2)
	truthy(tension.Volume > 0 and battle.Volume > 0, "a crossfade back, not a cut")
	run(5)
	truthy(tension.Volume == 0 and battle.Volume > 0.4, "the new match on the battle loop")
	-- the result: the sting alone, the music ducked; the menu theme after it, rising smoothly
	MatchStore.state = { phase = "Ended" } :: any
	MatchStore.results = { matchId = id, yourSeat = 1, result = { places = { { seatId = 1, place = 1 } } } } :: any
	open = true
	run(AudioConfig.stingSeconds - 0.5)
	truthy(not menu.IsPlaying and battle.Volume == 0, "the fanfare heard alone")
	local last, jump = 0, 0
	run(4, function()
		jump = math.max(jump, menu.Volume - last)
		last = menu.Volume
	end)
	truthy(menu.IsPlaying and menu.Volume > 0.3, "the menu theme after the sting")
	truthy(jump < 0.05, "no jump in the menu's volume: " .. jump)
end)

test("9g: phone fixes: text limits follow the canvas scale, the general's stick, placing by the view", function()
	local process = require("@lune/process")
	local fs = require("@lune/fs")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local UDim2, Vector2, Vector3 = Sandbox.env.UDim2, Sandbox.env.Vector2, Sandbox.env.Vector3
	local Ui = Sandbox.require("Common.Ui")
	-- text limits are screen pixels in Roblox: a canvas drawn at k carries limits times k
	eq(Ui.zoomedLimit(26, 0.5), 13)
	eq(Ui.zoomedLimit(12, 0.66), 8)
	eq(Ui.zoomedLimit(8, 0.05), 1, "never below 1")
	local gui = Ui.screen("T9g", 1, Sandbox.services.Players.LocalPlayer:WaitForChild("PlayerGui"))
	local canvas = Ui.make("Frame", { Size = UDim2.fromOffset(1280, 720), Parent = gui })
	Ui.fitCanvas(gui, canvas, 1280, 720)
	local label = Ui.label({ Size = UDim2.fromOffset(200, 40), Text = "Рейтинг", Parent = canvas })
	label.TextScaled = true
	local limit = Ui.make("UITextSizeConstraint", { MaxTextSize = 26, MinTextSize = 12, Parent = label })
	local k = canvas:FindFirstChildOfClass("UIScale").Scale
	truthy(k > 0.3 and k ~= 1, "the canvas is scaled to the screen")
	eq(limit.MaxTextSize, Ui.zoomedLimit(26, k), "max under the canvas scale")
	eq(limit.MinTextSize, Ui.zoomedLimit(12, k), "min under the canvas scale")
	-- the owner sets the limits again (a bigger word on the build button): the new ones count
	limit.MaxTextSize = 40
	canvas:FindFirstChildOfClass("UIScale").Scale = 0.5
	eq(limit.MaxTextSize, 20, "re-set limits are zoomed from their new value")
	eq(limit.MinTextSize, 6)
	-- a label added later under the canvas is zoomed too
	local late = Ui.label({ Size = UDim2.fromOffset(100, 20), Parent = canvas })
	local lateLimit = Ui.make("UITextSizeConstraint", { MaxTextSize = 30, MinTextSize = 10, Parent = late })
	eq(lateLimit.MaxTextSize, 15)
	-- labels over the world are smaller on a short screen
	eq(Ui.worldScaleFor(720), 1)
	truthy(math.abs(Ui.worldScaleFor(400) - 0.625) < 1e-9)
	eq(Ui.worldScaleFor(200), 0.62)
	for _, name in { "CampView", "BeaconView", "WorldView", "BuildingView", "SquadView", "HeroView", "CargoView" } do
		local text = fs.readFile("src/client/arena/" .. name .. ".luau")
		truthy(string.find(text, 'Ui.worldLabel(Ui.make("BillboardGui"', 1, true), name .. " shrinks on phones")
	end
	-- every UIScale that fits a canvas zooms its text limits
	for _, path in
		{ "src/client/arena/Hud.luau", "src/client/arena/ResultsScreen.luau", "src/client/arena/PartyView.luau" }
	do
		truthy(string.find(fs.readFile(path), "Ui.zoomText(", 1, true), path)
	end

	-- the general's stick: a dead middle, full push at the rim, the way the camera looks
	local HeroControl = Sandbox.require("Arena.HeroControl")
	eq(HeroControl.stickVector(Vector2.new(5, 0), 100), Vector2.zero, "dead middle")
	local rim = HeroControl.stickVector(Vector2.new(0, -100), 100)
	truthy(math.abs(rim.Y + 1) < 1e-9 and rim.X == 0, "full push up at the rim")
	local far = HeroControl.stickVector(Vector2.new(300, 0), 100)
	truthy(math.abs(far.X - 1) < 1e-9, "no more than full past the rim")
	local half = HeroControl.stickVector(Vector2.new(57.5, 0), 100)
	truthy(math.abs(half.X - 0.5) < 1e-6, "the push grows from the dead zone's edge: " .. half.X)
	-- up on the screen walks away from the camera; right walks to the camera's right
	local look = Vector3.new(0, -0.7, -1)
	local up = HeroControl.stickWalk(Vector2.new(0, -1), look)
	truthy(up.Z < -0.99 and math.abs(up.X) < 1e-9, "up walks forward")
	local right = HeroControl.stickWalk(Vector2.new(1, 0), look)
	truthy(right.X > 0.99 and math.abs(right.Z) < 1e-9, "right walks right")
	truthy(not HeroControl.stickHeld())
	local hud = fs.readFile("src/client/arena/Hud.luau")
	truthy(string.find(hud, "HeroControl.bindStick(refs.stick, thumb)", 1, true), "the HUD's stick drives")
	local camera = fs.readFile("src/client/arena/CameraController.luau")
	truthy(string.find(camera, "panBlock and panBlock()", 1, true), "no camera pan under the stick")
	for _, lang in { "en", "ru" } do
		local Locale = require("../src/shared/Locale")
		truthy(#Locale.get(lang, "hud.toGeneral") <= 16, "the camera button's word fits: " .. lang)
	end

	-- placing on a phone: the plan starts on the nearest free spot
	local BuildMode = Sandbox.require("Arena.BuildMode")
	local sim = newSim(3)
	local hall = townHall(sim, 1)
	local hx, hz = MapConfig.cellOf(hall.x, hall.z)
	local Placement = require("../src/shared/Sim/Placement")
	eq(Placement.check(sim.world, sim.buildings, 1, "Tower", hx, hz), false, "the Town Hall's own cells are taken")
	local sx, sz = BuildMode.nearestSpot(sim.world, sim.buildings, 1, "Tower", hx, hz, 12)
	truthy(sx and sz, "a free spot near the hall")
	truthy(Placement.check(sim.world, sim.buildings, 1, "Tower", sx :: number, sz :: number), "and it is free")
	local d = math.max(math.abs((sx :: number) - hx), math.abs((sz :: number) - hz))
	for r = 0, d - 1 do
		for dx = -r, r do
			for dz = -r, r do
				if math.max(math.abs(dx), math.abs(dz)) == r then
					truthy(
						not Placement.check(sim.world, sim.buildings, 1, "Tower", hx + dx, hz + dz),
						"nothing nearer"
					)
				end
			end
		end
	end
	local build = fs.readFile("src/client/arena/BuildMode.luau")
	truthy(string.find(build, "CameraController.aimPoint()", 1, true), "the plan stands in the middle of the view")

	-- the toast: one line or two, no AutomaticSize under the HUD's scale
	local Hud = Sandbox.require("Arena.Hud")
	eq(Hud.toastHeight("Приказ: Маяк СВ"), 44)
	eq(
		Hud.toastHeight(
			"Вы: захвачен Маяк СВ  ⬆ Ваш маяк: нажмите, чтобы укрепить"
		),
		64
	)
	truthy(
		not string.find(
			hud,
			'AutomaticSize = Enum.AutomaticSize.Y,\n\t\tVisible = false,\n\t\tParent = layer,\n\t}, "hud_toast"',
			1,
			true
		)
	)
	-- the big map: the tabs are not under ✕, the hint wraps
	local map = fs.readFile("src/client/arena/MapPanel.luau")
	truthy(string.find(map, "refs.inspectMode.Size = UDim2.fromOffset(tabW, 44)", 1, true), "tabs share the row")
	truthy(string.find(map, "TextWrapped = true, -- stage 9g", 1, true), "the hint wraps")
end)

test("9g: backdrops reach every edge of a phone, past the safe area", function()
	local process = require("@lune/process")
	local fs = require("@lune/fs")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local Ui = Sandbox.require("Common.Ui")
	local UDim2 = Sandbox.env.UDim2
	local Vector2 = Sandbox.env.Vector2
	-- pure: a frame in a screen 36 px down, 48 px in, stretched over the whole 844 x 390 screen
	local pos, size = Ui.fillRect(Vector2.new(48, 36), Vector2.new(0, 0), Vector2.new(844, 390))
	eq(pos, UDim2.fromOffset(-48, -36))
	eq(size, UDim2.fromOffset(844, 390))
	-- in the sandbox: a screen under the top bar, its backdrop covers the bar as well
	local gui = Ui.screen("T9gFill", 1, Sandbox.services.Players.LocalPlayer:WaitForChild("PlayerGui"))
	eq(gui.ClipToDeviceSafeArea, false)
	gui.IgnoreGuiInset = false
	local frame = Ui.make("Frame", { Parent = gui })
	Ui.fill(frame, gui)
	local view = Sandbox.viewport
	eq(frame.AbsolutePosition, Vector2.new(0, 0))
	eq(frame.AbsoluteSize, Vector2.new(view.X, view.Y))
	gui:Destroy()
	-- the screens that use it
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, 'Ui.fill(\n\t\tUi.make("Frame", {\n\t\t\tName = "Backdrop"', 1, true), "menu picture")
	truthy(string.find(menu, 'Name = "Embers"', 1, true))
	for _, path in
		{
			"src/client/common/Page.luau",
			"src/client/arena/ResultsScreen.luau",
			"src/client/arena/PartyView.luau",
			"src/client/arena/BoxReel.luau",
		}
	do
		truthy(string.find(fs.readFile(path), "Ui.fill(", 1, true), path)
	end
	local loading = fs.readFile("src/first/Loading.client.luau")
	truthy(string.find(loading, "gui.ScreenInsets = Enum.ScreenInsets.None", 1, true), "loading picture")
end)

test("9h: the training from the ground up: six chapters, arrows, a reward once, the first-visit offer", function()
	local Tutorial = require("../src/shared/Tutorial")
	-- the lessons: chapters in order (seven since 9s), every chapter has steps, every step a goal
	eq(#Tutorial.chapters, 7)
	eq(Tutorial.count, #Tutorial.steps)
	local last = 0
	for i, step in Tutorial.steps do
		truthy(step.chapter >= last, "chapters in order at " .. step.id)
		last = step.chapter
		eq(Tutorial.indexOf(step.id), i)
		truthy(step.need >= 1, step.id)
	end
	for chapter = 1, #Tutorial.chapters do
		local first, lastStep = Tutorial.chapterRange(chapter)
		truthy(first <= lastStep, "chapter " .. chapter .. " has steps")
		truthy(Tutorial.endsChapter(lastStep))
	end
	eq(Tutorial.share(1), 0)
	eq(Tutorial.share(Tutorial.count + 1), 1)
	-- the goals count what happened
	local function at(id: string)
		return Tutorial.step(Tutorial.indexOf(id) :: number) :: any
	end
	eq(select(2, Tutorial.progress(at("look"), { moved = 5, looked = 2 })), false)
	eq(select(2, Tutorial.progress(at("look"), { moved = Tutorial.lookDistance })), true)
	eq(select(2, Tutorial.progress(at("look"), { looked = Tutorial.lookSeconds })), true, "or long enough")
	eq(select(2, Tutorial.progress(at("workerGold"), { trained = { Guard = 1 } })), false)
	eq(select(2, Tutorial.progress(at("workerGold"), { trained = { WorkerWood = 1 } })), false)
	eq(select(2, Tutorial.progress(at("workerGold"), { trained = { WorkerGold = 1 } })), true)
	eq(select(2, Tutorial.progress(at("workerWood"), { trained = { WorkerWood = 1 } })), true)
	eq(Tutorial.progress(at("soldiers"), { army = 1 }), 1)
	eq(select(2, Tutorial.progress(at("soldiers"), { army = 5 })), true)
	eq(Tutorial.progress(at("soldiers"), { army = 5 }), 2, "the counter stops at the need")
	eq(select(2, Tutorial.progress(at("house"), { built = { House = 1 } })), true)
	eq(select(2, Tutorial.progress(at("barracks"), { built = { House = 2 } })), false)
	eq(select(2, Tutorial.progress(at("lead"), { manual = true })), true)
	eq(select(2, Tutorial.progress(at("auto"), { manual = true })), false)
	eq(select(2, Tutorial.progress(at("auto"), { manual = false })), true)
	eq(select(2, Tutorial.progress(at("walk"), { flagDistance = Tutorial.flagRadius + 1 })), false)
	eq(select(2, Tutorial.progress(at("walk"), { flagDistance = Tutorial.flagRadius - 1 })), true)
	eq(select(2, Tutorial.progress(at("walk"), {})), false, "no general, no flag")
	for _, id in { "beacon", "camp", "defend", "select" } do
		eq(select(2, Tutorial.progress(at(id), {})), false, id)
	end
	eq(select(2, Tutorial.progress(at("beacon"), { captured = 1 })), true)
	eq(select(2, Tutorial.progress(at("camp"), { camps = 1 })), true)
	eq(select(2, Tutorial.progress(at("defend"), { defended = 1 })), true)
	eq(select(2, Tutorial.progress(at("select"), { selected = 3 })), true)
	-- help after a while, then a "Next" button: nobody gets stuck
	eq(Tutorial.helpLevel(0), 0)
	eq(Tutorial.helpLevel(Tutorial.helpAfter), 1)
	eq(Tutorial.helpLevel(Tutorial.skipAfter), 2)
	-- the arrow takes the first target on the screen
	eq(
		Tutorial.pickTarget({ "place", "build:House", "build" }, function(k)
			return k ~= "place"
		end),
		"build:House"
	)
	eq(
		Tutorial.pickTarget({ "a" }, function()
			return false
		end),
		nil
	)
	eq(
		Tutorial.pickTarget(nil, function()
			return true
		end),
		nil
	)

	-- the reward: once per account, the training counts as done with it
	local now = 1_800_000_000
	local data = Profile.new(now)
	eq(data.tutorialReward, false)
	local embers, keys = data.embers, data.keys.field
	local gain = Profile.claimTutorial(data) :: any
	truthy(gain, "the first claim pays")
	eq(gain.embers, Tutorial.reward.embers)
	eq(data.embers - embers >= Tutorial.reward.embers, true)
	eq(data.keys.field - keys >= Tutorial.reward.fieldKeys, true)
	truthy(table.find(data.titles, "cadet"), "the cadet title")
	eq(data.xp, Tutorial.reward.xp)
	eq(data.tutorialDone, true)
	eq(data.tutorialReward, true)
	eq(gain.embers, 67)
	eq(gain.xp, 67)
	truthy(gain.levelTo >= gain.levelFrom, "a level the xp reaches is named in the window")
	local again, why = Profile.claimTutorial(data)
	eq(again, nil)
	eq(why, "claimed")
	eq(Profile.view(data, 1, now).tutorialReward, true)
	-- a profile from before 9h: no reward taken yet, even when the old training was done
	local old = Profile.new(now) :: any
	old.tutorialDone = true
	old.tutorialReward = nil
	local migrated = Profile.migrate(old, now)
	eq(migrated.tutorialReward, false)
	truthy(Profile.claimTutorial(migrated), "an old player can still earn it")

	-- every step speaks both languages; the chapters and the reward too
	for _, lang in { "en", "ru" } do
		for _, step in Tutorial.steps do
			for _, part in { "title", "text", "goal", "help", "done" } do
				truthy(Locale.has(lang, "tutorial." .. step.id .. "." .. part), lang .. " " .. step.id .. "." .. part)
			end
		end
		for _, id in Tutorial.chapters do
			truthy(Locale.has(lang, "tutorial.chapter." .. id), lang .. " chapter " .. id)
			truthy(Locale.has(lang, "tutorial.learn." .. id), lang .. " learn " .. id)
		end
		for _, key in
			{
				"title.cadet",
				"tutorial.offerTitle",
				"tutorial.offerPlay",
				"tutorial.offerSkip",
				"tutorial.doneTitle",
				"tutorial.rewardGot",
				"tutorial.rewardClaimed",
				"tutorial.leaveTitle",
			}
		do
			truthy(Locale.has(lang, key), lang .. " " .. key)
		end
	end
	eq(Locale.get("ru", "title.cadet"), "Кадет академии")
	eq(Locale.get("ru", "tutorial.rewardEmbers", 67), "67 искр", "the game's word for Embers")

	-- the HUD names the buttons the arrow points at
	local fs = require("@lune/fs")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	for _, needle in
		{
			'build:SetAttribute("Tut", "build")',
			'refs.heroMode:SetAttribute("Tut", "lead")',
			'refs.stick:SetAttribute("Tut", "stick")',
			'place:SetAttribute("Tut", "place")',
			'card:SetAttribute("Tut", "card:" .. kind)',
			'tagLast("build:" .. btype)',
			'tagLast("train:" .. (if job then "Worker" .. job else kind))',
		}
	do
		truthy(string.find(hud, needle, 1, true), needle)
	end
	-- every HUD target a step asks for exists
	local known = { build = true, place = true, lead = true, stick = true, repair = true, ["upgrade:beacon"] = true }
	for _, step in Tutorial.steps do
		for _, key in step.ui or {} do
			local kind, what = string.match(key, "^(%a+):(%a+)$")
			if kind == "build" then
				truthy(RulesConfig.buildings[what], key)
			elseif kind == "train" then
				truthy(what == "WorkerGold" or what == "WorkerWood" or RulesConfig.units[what], key)
			elseif kind == "card" then
				truthy(what == "All" or RulesConfig.units[what], key)
			else
				truthy(known[key], key)
			end
		end
	end

	-- the server: the reward's request, once (Profile.claimTutorial), logged as onboarding
	eq(Protocol.C2S.TutorialReward, "TutorialReward")
	local service = fs.readFile("src/server/arena/MatchService.luau")
	truthy(string.find(service, "ProfileService.claimTutorial(player)", 1, true))
	local profiles = fs.readFile("src/server/arena/ProfileService.luau")
	truthy(string.find(profiles, 'logEmbers(player.UserId, data, delta, "Onboarding", "tutorial")', 1, true))

	-- the menu: a new player is offered the training (play or skip), Play is never forced into it
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(not string.find(menu, "callbacks.needsTraining() then\n\t\t\tcallbacks.training()", 1, true))
	truthy(string.find(menu, "startOrOffer()", 1, true))
	local boot = fs.readFile("src/client/arena/ArenaBootstrap.client.luau")
	truthy(string.find(boot, "TutorialRunner.offer(startTraining", 1, true))

	-- the windows build in the sandbox: the offer with its buttons, the card, the final window
	local process = require("@lune/process")
	local Sandbox = require("../scripts/ui/sandbox")
	Sandbox.mountProject(process.cwd)
	local Runner = Sandbox.require("Arena.TutorialRunner")
	Runner.init()
	local played, skipped = 0, 0
	Runner.offer(function()
		played += 1
	end, function()
		skipped += 1
	end)
	truthy(Runner.offerShown())
	local offerGui = Sandbox.playerGui:FindFirstChild("FB_TutorialOffer")
	truthy(offerGui and offerGui.Enabled)
	local window = offerGui:FindFirstChild("Window", true)
	eq(window:FindFirstChild("Play").Text, Locale.get(Sandbox.require("Common.Lang").current, "tutorial.offerPlay"))
	Runner.closeOffer()
	eq(Runner.offerShown(), false)
	Runner.preview(2)
	local tgui = Sandbox.playerGui:FindFirstChild("FB_Tutorial")
	local card = tgui:FindFirstChild("Card", true)
	truthy(card.Visible)
	truthy(string.find(card:FindFirstChild("GoalText", true).Text, "", 1, true))
	eq(card:FindFirstChild("Count", true).Text, "0 / 1")
	Runner.preview(Tutorial.count + 1, nil, "claimed")
	truthy(tgui:FindFirstChild("Final", true).Visible)
	eq(tgui:FindFirstChild("Rewards", true).Visible, false, "a reward taken before is not shown again")

	-- the polish of 9i: no 12-minute clock in the training (it ended a slow first lesson as a match
	-- and paid the reward unearned), calm music in the final window, a new level named there,
	-- the arrow back on "Drive general" when he acts alone during the walk, the offer gives way
	-- to a queue
	local runner = fs.readFile("src/client/arena/TutorialRunner.luau")
	for _, needle in
		{
			"sim.matchTicks = math.huge",
			"sim.lastMinuteTick = math.huge",
			"MatchStore.tutorialFight = false\n\t\tmarkSeen(false)",
			'Lang.t("tutorial.rewardLevel", rewardLevel)',
			'wanted = { "lead" }',
			"facts.trained = facts.trained or {}",
		}
	do
		truthy(string.find(runner, needle, 1, true), needle)
	end
	truthy(
		string.find(
			fs.readFile("src/client/arena/MatchStore.luau"),
			"if MatchStore.isTutorial() then\n\t\treturn math.huge",
			1,
			true
		)
	)
	truthy(string.find(menu, "callbacks.closeOffer()", 1, true))
	truthy(string.find(boot, "closeOffer = TutorialRunner.closeOffer", 1, true))
	for _, lang in { "en", "ru" } do
		truthy(Locale.has(lang, "tutorial.rewardLevel"), lang)
		truthy(Locale.has(lang, "tutorial.walk.helpTouch"), lang)
	end

	-- a scripted player plays all twelve lessons through: none stalls, no "Next" needed, no error
	-- (the general on his own may take the first beacon before its lesson: another is lit then)
	truthy(string.find(fs.readFile("src/client/arena/TutorialRunner.luau"), "local id = pickBeacon()", 1, true))
	for _, lang in { "en", "ru" } do
		local run = process.exec("lune", { "run", "scripts/ui/tutorial_live.luau", lang })
		truthy(run.ok, lang .. ": " .. run.stdout .. run.stderr)
		truthy(string.find(run.stdout, "lessons done: true · next pressed:  · errors: 0", 1, true), run.stdout)
	end
end)

test("9k: a Storehouse at a far mine is worked, gold and wood workers, the card off the world", function()
	-- the camp's mines run dry: the gold workers go to a far mine with a Storehouse next to it
	local sim = newSim(7)
	local seat = sim.seats[1]
	local hall = townHall(sim, 1)
	local far
	for _, mine in sim.world.mines do
		local d = math.sqrt((mine.x - hall.x) ^ 2 + (mine.z - hall.z) ^ 2)
		if d < 120 then
			mine.gold = 0
		elseif d > 200 and d < 320 and (not far or d < far.d) then
			far = { mine = mine, d = d }
		end
	end
	truthy(far, "a far mine")
	local mine = far.mine
	seat.wood += 500
	local cx, cz = Placement.findSpot(sim.world, sim.buildings, 1, "Storehouse", mine.x, mine.z, 10)
	truthy(cx and cz, "a spot by the far mine")
	local ok, err, id = MatchSim.build(sim, 1, "Storehouse", cx :: number, cz :: number, rid())
	truthy(ok, tostring(err))
	local store = sim.buildingById[id :: number]
	stepN(sim, store.buildTicks + 1)
	if not store.built then
		store.built = true
		store.hp = store.maxHp
	end
	local before = seat.gold
	local goldBefore = mine.gold
	stepN(sim, 3000)
	truthy(mine.gold < goldBefore, "the far mine is dug: " .. goldBefore .. " -> " .. mine.gold)
	truthy(seat.gold > before + 200, "gold from the far mine: " .. before .. " -> " .. seat.gold)
	-- the Town Hall trains a gold worker or a wood worker; a job on another unit is refused
	local sim2 = newSim(8)
	local s2 = sim2.seats[1]
	s2.gold, s2.wood = 2000, 2000
	local hall2 = townHall(sim2, 1)
	local okBad, errBad = MatchSim.train(sim2, 1, hall2.id, "Worker", rid(), "Stone")
	eq(okBad, false)
	eq(errBad, "badRequest")
	local okGuard = MatchSim.train(sim2, 1, hall2.id, "Guard", rid(), "Gold")
	eq(okGuard, false, "a job only for workers")
	local gold0 = s2.goldWorkers
	truthy(MatchSim.train(sim2, 1, hall2.id, "Worker", rid(), "Gold"))
	stepN(sim2, 400)
	truthy(s2.goldWorkers >= gold0 + 1, "a gold worker raises the gold count")
	local gold1 = s2.goldWorkers
	truthy(MatchSim.train(sim2, 1, hall2.id, "Worker", rid(), "Wood"))
	stepN(sim2, 400)
	truthy(s2.goldWorkers <= gold1, "a wood worker does not")
	-- locale, HUD and the docked tutorial card
	for _, key in { "hint.noMine", "unit.WorkerGold", "unit.WorkerWood", "tip.workerGold", "tip.workerWood" } do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end
	local fs = require("@lune/fs")
	local runner = fs.readFile("src/client/arena/TutorialRunner.luau")
	truthy(string.find(runner, 'zone(0, 0, "TopLeft")', 1, true), "the card sits top-left, off the world")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	truthy(string.find(hud, '"hint.noMine"', 1, true))
end)

test("9l: bots build a Storehouse at another mine once theirs run dry; Deselect for the whole army", function()
	local sim = newSim(9)
	local seat = sim.seats[2]
	local hall = townHall(sim, 2)
	-- dry every mine the bot's camp reaches
	for _, mine in sim.world.mines do
		if MatchSim.dropoffDistance(sim, 2, mine.x, mine.z) <= RulesConfig.mineDropoffReach then
			mine.gold = 0
		end
	end
	truthy(MatchSim.goldStarved(sim, 2), "the camp is out of gold")
	eq(MatchSim.goldStarved(sim, 1), false, "a camp with mines is not")
	seat.wood += 600
	local brain = BotBrain.new(2, "Rush", 9, 0)
	local built
	for _ = 1, 1500 do
		BotBrain.think(brain, sim)
		MatchSim.step(sim)
		for _, b in sim.buildings do
			if b.seat == 2 and b.btype == "Storehouse" then
				built = b
			end
		end
		if built and built.built then
			break
		end
	end
	truthy(built, "the bot builds a Storehouse")
	truthy(built and built.built, "and finishes it")
	if built then
		truthy(math.sqrt((built.x - hall.x) ^ 2 + (built.z - hall.z) ^ 2) > 60, "away from the dry camp")
		eq(MatchSim.goldStarved(sim, 2), false, "a mine with gold is in reach again")
	end
	-- the HUD: the "Deselect" button for any selection, "all troops" too
	local fs = require("@lune/fs")
	local hud = fs.readFile("src/client/arena/Hud.luau")
	truthy(string.find(hud, 'local any = Controller.selection.mode ~= "none" and #squads > 0', 1, true))
	truthy(string.find(hud, 'refs.selClearText.Text = Lang.t("select.clear")', 1, true))
end)

test("9m: Sunscar Canyon - corner camps, an oasis island with four bridges, gorges and wadis", function()
	local fs = require("@lune/fs")
	local map = MapConfig.get("canyon")
	eq(map.seats, 4)
	eq(map.desert, true)
	eq(map.baseIdBySeat[1], "B_NW")
	for k, id in { "O_N", "O_E", "O_S", "O_W" } do
		local node = map.nodeById[id]
		truthy(node and node.kind == "Beacon", id)
		eq(math.floor(math.sqrt(node.x ^ 2 + node.z ^ 2) + 0.5), MapConfig.canyonBeacon, id .. " on its axis")
		truthy(math.abs(node.x) < 1e-6 or math.abs(node.z) < 1e-6, id .. " on an axis")
		eq(map.neighbours[id][1], k)
		eq(map.neighbours[id][2], k % 4 + 1)
	end
	-- the camps sit in the corners, unlike every other map
	for i = 1, 4 do
		local base = map.nodeById[map.baseIdBySeat[i]]
		truthy(math.abs(math.abs(base.x) - math.abs(base.z)) < 1e-6 and math.abs(base.x) > 140, "corner camp " .. i)
	end
	-- Both side beacons of a camp are exactly as far: bots break the tie clockwise, so every
	-- camp heads for its own gorge first (by list order seats 1 and 2 both went north and
	-- seat 4 won 43% of bot matches, seat 2 only 6%).
	local firstGoal = {}
	for i = 1, 4 do
		local base = map.nodeById[map.baseIdBySeat[i]]
		local best, bestD = nil, math.huge
		for _, id in { "O_N", "O_E", "O_S", "O_W" } do
			local node = map.nodeById[id]
			local d = math.sqrt((node.x - base.x) ^ 2 + (node.z - base.z) ^ 2)
				+ BotBrain.clockwiseLean(node.x, node.z, base :: any)
			if d < bestD then
				best, bestD = id, d
			end
		end
		truthy(
			best and table.find(map.neighbours[best :: string], i) ~= nil,
			"seat " .. i .. " goes to a side of its own"
		)
		eq(firstGoal[best :: string], nil, "seat " .. i .. " shares no first gorge")
		firstGoal[best :: string] = i
	end

	for _, seed in { 3, 17, 40 } do
		MapConfig.use("valley")
		local valleyTrees = WorldGen.generate(seed).treeCount
		MapConfig.use("canyon")
		local world = WorldGen.generate(seed)
		local layout = WorldGen.layout(seed)
		eq(layout.kind, "canyon")
		local canyon = layout.canyon :: WorldGen.Canyon
		truthy(canyon ~= nil, "the canyon's own features")
		local W = world.w
		-- exact four-fold symmetry, the dry riverbeds included
		for cz = 0, W - 1 do
			for cx = 0, W - 1 do
				local rx, rz = MapConfig.rotateCell(cx, cz, 1)
				local a, b = MapConfig.index(cx, cz), MapConfig.index(rx, rz)
				if world.terrain[a] ~= world.terrain[b] or (world.slow[a] == true) ~= (world.slow[b] == true) then
					error(string.format("seed %d: cell %d,%d breaks the symmetry", seed, cx, cz))
				end
			end
		end
		eq(next(world.ice), nil, "no ice in the desert")
		local slow, water = 0, 0
		for i = 1, W * W do
			if world.slow[i] then
				slow += 1
				eq(world.terrain[i], 0, "a dry riverbed is open ground")
			end
			if world.terrain[i] == 3 then
				water += 1
			end
		end
		truthy(slow > 100, "wadis: " .. slow)
		truthy(water > 300, "the oasis lake: " .. water)
		truthy(
			world.treeCount > valleyTrees * 0.7 and world.treeCount < valleyTrees * 1.3,
			string.format("wood like the valley's: %d vs %d", world.treeCount, valleyTrees)
		)
		-- 12 mines: a home mine, a vein and one expansion behind every beacon
		eq(#world.mines, 12)
		local expansions = 0
		for _, m in world.mines do
			if m.expansion then
				expansions += 1
			end
		end
		eq(expansions, 4)
		-- the lake rings the island: water between the island and the shore, open ground on it
		local lake = canyon.lake
		truthy(WorldGen.lakeDepth(lake, 0, 0) < 0, "the island is dry")
		truthy(WorldGen.lakeDepth(lake, 0, -(lake.island + lake.shore) / 2) > 0, "water round it")
		-- the only ways onto the island: four bridges on the diagonals
		local crossings = WorldGen.crossings(layout)
		eq(#crossings, 4, "four bridges")
		for _, b in crossings do
			truthy(math.abs(math.abs(b.x) - math.abs(b.z)) < 4, "a bridge on a diagonal")
			truthy(b.width >= 10 and b.length > 12, "a real bridge")
		end
		-- every camp reaches the center, every beacon, every mine and every ruin
		for seat = 1, 4 do
			local th = MapConfig.townHalls[seat]
			local start = MapConfig.index(th.cx + 2, th.cz + MapConfig.townHallSize)
			local seen = { [start] = true }
			local queue = { start }
			local head = 1
			while head <= #queue do
				local i = queue[head]
				head += 1
				local cx, cz = MapConfig.cellOfIndex(i)
				for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
					local nx, nz = cx + d[1], cz + d[2]
					if MapConfig.inGrid(nx, nz) then
						local j = MapConfig.index(nx, nz)
						if not seen[j] and (world.terrain[j] == 0 or world.occ[j] ~= 0) then
							seen[j] = true
							if world.terrain[j] == 0 then
								table.insert(queue, j)
							end
						end
					end
				end
			end
			local function reach(x: number, z: number): boolean
				local cx, cz = MapConfig.cellOf(x, z)
				for dz = -2, 2 do
					for dx = -2, 2 do
						if MapConfig.inGrid(cx + dx, cz + dz) and seen[MapConfig.index(cx + dx, cz + dz)] then
							return true
						end
					end
				end
				return false
			end
			for _, node in MapConfig.nodes do
				truthy(reach(node.x, node.z), string.format("seed %d seat %d reaches %s", seed, seat, node.id))
			end
			for _, m in world.mines do
				truthy(reach(m.x, m.z), string.format("seed %d seat %d reaches mine %d", seed, seat, m.id))
			end
			for _, lm in layout.landmarks do
				truthy(reach(lm.x, lm.z), "reaches a ruin")
			end
		end
		-- ruins stand in clearings; a gate in every gorge
		for _, lm in layout.landmarks do
			local cx, cz = MapConfig.cellOf(lm.x, lm.z)
			eq(world.terrain[MapConfig.index(cx, cz)], 0, "a ruin in a clearing")
		end
		local gates = 0
		for _, prop in layout.props do
			if prop.kind == "Gate" then
				gates += 1
			end
		end
		eq(gates, 4)
	end
	MapConfig.use("valley")

	-- 2v2: the beacon between two allied corners is their rear beacon
	local teams = ModeConfig.get("quick_2v2")
	MapConfig.use("canyon")
	truthy(ModeConfig.isRearBeacon(teams, "O_N"), "O_N lies between seats 1 and 2")
	truthy(ModeConfig.isRearBeacon(teams, "O_S"), "O_S lies between seats 3 and 4")
	truthy(not ModeConfig.isRearBeacon(teams, "O_E"), "O_E is contested")
	MapConfig.use("valley")
	truthy(ModeConfig.isRearBeacon(teams, "O_NE"), "the valley keeps its own")
	truthy(not ModeConfig.isRearBeacon(teams, "O_N"))

	-- the pools: quick matches and ranked play it, custom games may pick it (never as a duel)
	truthy(table.find(ModeConfig.mapsOf(ModeConfig.get("quick_ffa")), "canyon"))
	truthy(table.find(ModeConfig.mapsOf(ModeConfig.get("quick_2v2")), "canyon"))
	truthy(table.find(ModeConfig.mapsOf(ModeConfig.get("ranked_ffa")), "canyon"))
	eq(ModeConfig.sanitizeCustom({ map = "canyon", format = "duel" }).format, "ffa")
	eq(ModeConfig.sanitizeCustom({ map = "canyon", format = "teams" }).map, "canyon")
	truthy(table.find(MapConfig.mapOrder, "canyon"))
	-- weighted picks: every map of a pool comes up, roughly by its weight
	local tally: { [string]: number } = {}
	local quick = ModeConfig.get("quick_ffa")
	for k = 0, 999 do
		local key = ModeConfig.pickMap(quick, (k + 0.5) / 1000)
		tally[key] = (tally[key] or 0) + 1
	end
	truthy(math.abs((tally.valley or 0) - 400) <= 2, "valley " .. tostring(tally.valley))
	truthy(math.abs((tally.canyon or 0) - 350) <= 2, "canyon " .. tostring(tally.canyon))
	truthy(math.abs((tally.frost or 0) - 250) <= 2, "frost " .. tostring(tally.frost))
	eq(ModeConfig.pickMap(ModeConfig.get("ranked_duel"), 0.7), "isthmus")
	eq(ModeConfig.pickMap(quick, 1), quick.maps and quick.maps[#quick.maps])
	local custom = MatchSim.new({
		matchId = "c9m",
		seed = 5,
		seats = seats(),
		mode = "custom",
		custom = { map = "canyon", format = "teams", minutes = 8 },
	})
	eq(custom.map, "canyon")
	eq(custom.beacons.O_N.rear, true, "the custom 2v2's rear beacon")
	for _, key in { "map.canyon", "map.canyonHint", "custom.mapNote.canyon", "node.O_N", "node.O_S" } do
		truthy(Locale.has("en", key) and Locale.has("ru", key), key)
	end

	-- bots play whole matches on it, free-for-all and 2v2
	for _, mode in { "quick_ffa", "quick_2v2" } do
		local sim, counts = runBotMatch(31, false, mode, "canyon")
		eq(sim.map, "canyon")
		eq(sim.phase, "Finished")
		truthy((counts.capture or 0) >= 3, mode .. ": beacons captured: " .. tostring(counts.capture))
	end
	MapConfig.use("valley")

	-- the client draws it as a desert: tall banded rock, palms, warm light, its own minimap
	local terrain = fs.readFile("src/client/arena/TerrainView.luau")
	truthy(string.find(terrain, "buildCanyonArena", 1, true) and string.find(terrain, "buildCanyonOutskirts", 1, true))
	truthy(string.find(fs.readFile("src/client/arena/WorldView.luau"), 'kind == "Palm"', 1, true))
	truthy(string.find(fs.readFile("src/client/arena/DecorView.luau"), "DesertDecor.bridge", 1, true))
	truthy(string.find(fs.readFile("src/client/arena/Weather.luau"), "warm =", 1, true))
	truthy(string.find(fs.readFile("src/client/arena/MapPanel.luau"), "DESERT_COLORS", 1, true))
	local AudioConfig = require("../src/shared/AudioConfig")
	local dry = AudioConfig.ambienceLevels("canyon", 0, 0, 0)
	truthy(dry.ambField > 0 and dry.ambWinter > 0, "a softer meadow under a dry wind")
end)

test("9n: four friends together - a party of four, many custom rooms with teams, a party room", function()
	local fs = require("@lune/fs")
	local luau = require("@lune/luau")
	local Rooms = require("../src/shared/Rooms")

	-- Shared/Rooms: every group of friends has a room of its own on one server
	local state = Rooms.new()
	local a, b, c, d, e = { n = "A" }, { n = "B" }, { n = "C" }, { n = "D" }, { n = "E" }
	local r1 = Rooms.create(state, a, nil)
	local r2 = Rooms.create(state, e, nil)
	truthy(r1 ~= r2 and r1.id ~= r2.id, "two rooms on one server")
	truthy(Rooms.join(state, r1, b) and Rooms.join(state, r1, c) and Rooms.join(state, r1, d), "four in a room")
	local ok, err = Rooms.join(state, r1, { n = "F" })
	eq(ok, nil)
	eq(err, "roomFull", "a fifth does not fit")
	eq(Rooms.roomOf(state, e), r2, "the other room keeps its own host")
	-- FFA: seats in the order people came
	local plan = Rooms.seatPlan(r1)
	eq(plan[1], a)
	eq(plan[4], d)
	-- 2 v 2: newcomers went to the emptier team (A1 B2 C1 D2): A and C on seats 1-2
	truthy(Rooms.setSettings(r1, { map = "canyon", format = "teams" }), "teams on the canyon")
	plan = Rooms.seatPlan(r1)
	eq(r1.teams[plan[1]], 1)
	eq(r1.teams[plan[2]], 1)
	eq(r1.teams[plan[3]], 2)
	eq(r1.teams[plan[4]], 2)
	-- the host moves people: a full team refuses, a free one takes
	ok, err = Rooms.moveTeam(r1, b)
	eq(err, "teamFull", "team 1 already has two")
	Rooms.leave(state, c)
	truthy(Rooms.moveTeam(r1, b), "B moves to team 1 once C left")
	plan = Rooms.seatPlan(r1)
	eq(plan[1], a)
	eq(plan[2], b)
	eq(plan[3], d)
	eq(plan[4], false, "a bot for D's team")
	-- friends against bots: both on one team
	local v = Rooms.view(r1, a, function(m)
		return { userId = string.byte(m.n), name = m.n }
	end)
	eq(v.isHost, true)
	eq(#v.seats, 4)
	eq(v.seats[4].bot, true)
	eq(v.seats[1].team, 1)
	eq(v.seats[3].team, 2)
	-- a duel holds two: three refuse the switch
	ok, err = Rooms.setSettings(r1, { map = "isthmus", format = "duel" })
	eq(err, "roomFull")
	ok, err = Rooms.moveTeam(Rooms.create(state, { n = "G" }, nil), a)
	eq(err, "noTeams", "no teams in FFA")
	-- the host's seat passes on; an empty room ends
	Rooms.leave(state, a)
	eq(r1.host, b, "the next one hosts")
	Rooms.leave(state, b)
	Rooms.leave(state, d)
	eq(state.rooms[r1.id], nil, "an empty room is gone")

	-- Matchmaking: a party of four is one FFA match, 2 v 2 seats two of a party on one team
	eq(Matchmaking.partyCap(ModeConfig.get("quick_ffa")), 4)
	eq(Matchmaking.partyCap(ModeConfig.get("quick_2v2")), 2)
	local four: { Matchmaking.Ticket } = {}
	for i = 1, 4 do
		table.insert(four, { userId = 20 + i, joinedAt = 0, party = "f", partySize = 4 })
	end
	table.insert(four, 3, { userId = 99, joinedAt = 0 })
	local lineups, rest = Matchmaking.assemble("quick_ffa", four, 1, TIMING)
	eq(#lineups, 1)
	eq(lineups[1].bots, 0, "four friends fill the match")
	for _, userId in lineups[1].seats do
		truthy(userId >= 21 and userId <= 24, "only the party: " .. userId)
	end
	eq(#rest, 1, "the stranger waits for the next match")
	-- three of the four came: they wait for the fourth up to partyWait
	local three = { table.unpack(four, 1, 2) }
	table.insert(three, four[4])
	local l0 = Matchmaking.assemble("quick_ffa", three, 5, TIMING)
	eq(#l0, 0, "the party waits for its last ticket")

	-- Party.luau (server) with stand-in services: up to four, one leaves alone, the leader
	-- sends one out, the party forms again after the match one by one
	local players = {}
	local PlayersStub = {}
	function PlayersStub:GetPlayers()
		return players
	end
	local guid = 0
	local stubGame = {}
	function stubGame:GetService(name: string): any
		if name == "Players" then
			return PlayersStub
		end
		return {
			GenerateGUID = function()
				guid += 1
				return "g" .. guid
			end,
		}
	end
	local source = fs.readFile("src/server/arena/Party.luau")
	local Party = luau.load(source, { debugName = "Party", environment = { game = stubGame } })()
	local function person(id: number)
		local p = { UserId = id, DisplayName = "P" .. id, Parent = PlayersStub }
		table.insert(players, p)
		return p
	end
	local p1, p2, p3, p4, p5 = person(1), person(2), person(3), person(4), person(5)
	eq(Party.size, 4)
	for _, p in { p2, p3, p4 } do
		truthy(Party.invite(p1, p), "invite " .. p.UserId)
		truthy(Party.answer(p, true), "join " .. p.UserId)
	end
	local group = Party.of(p1)
	eq(#group.members, 4, "a party of four")
	ok, err = Party.invite(p1, p5)
	eq(err, "partyFull", "no fifth")
	-- one leaves: the rest stay together
	local before = Party.leave(p3)
	eq(#before, 4, "everyone's search stops")
	eq(#Party.of(p1).members, 3)
	eq(Party.of(p3), nil)
	-- the leader leaves: the crown passes
	Party.leave(p1)
	eq(Party.of(p2).leader, p2, "the next one leads")
	-- the leader sends one out; a party of one ends
	local _, kickErr = Party.kick(p4, p2.UserId)
	eq(kickErr, "partyLeader", "only the leader")
	truthy(Party.kick(p2, p4.UserId), "the leader sends P4 out")
	eq(Party.of(p2), nil, "alone is no party")
	-- after a match: the first waits, the second forms the party, the third and fourth join
	eq(Party.restore(p1, "m1", false), nil, "the first one waits")
	local back = Party.restore(p3, "m1", true)
	truthy(back and #back.members == 2, "two form the party")
	eq(back.leader, p3, "the old leader leads again")
	eq(Party.restore(p4, "m1", false), back, "the third joins")
	eq(Party.restore(p2, "m1", false), back, "the fourth joins")
	eq(#back.members, 4)
	eq(Party.stateFor(p1).size, 4, "the window shows four seats")

	-- the server: rooms per party, teams, kick, a party searches 2 v 2 only as two
	local service = fs.readFile("src/server/arena/MatchService.luau")
	for _, needle in
		{
			"Rooms.new()",
			"syncPartyRoom(group)",
			"syncPartyRoom(joined)",
			"syncPartyRoom(restored)",
			'"partyTooBig"',
			"Net.on(C2S.CustomTeam, onCustomTeam)",
			"Net.on(C2S.PartyKick",
			"Rooms.seatPlan(room)",
			"partyRoom = partyRoomSize",
			"startPartyAgain",
			'payload.mode == "custom"',
		}
	do
		truthy(string.find(service, needle, 1, true), "MatchService: " .. needle)
	end
	truthy(not string.find(service, "customRoom", 1, true), "no single room per server")
	local mm = fs.readFile("src/server/arena/Matchmaker.luau")
	truthy(string.find(mm, "partyLead = if party then party.lead else nil", 1, true), "custom seats keep the party")
	-- the client: four party seats with ×, room seats with teams and "Call friends"
	local partyView = fs.readFile("src/client/arena/PartyView.luau")
	truthy(string.find(partyView, "for i = 1, 4 do", 1, true), "four party seats")
	truthy(string.find(partyView, "C2S.PartyKick", 1, true), "the leader's ×")
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, "C2S.CustomTeam", 1, true), "the host moves people between teams")
	truthy(string.find(menu, "PartyView.open()", 1, true), "Call friends from the room")
	local results = fs.readFile("src/client/arena/ResultsScreen.luau")
	truthy(string.find(results, '"results.againRoom"', 1, true), "back to the room after a custom game")
	for _, lang in { "en", "ru" } do
		for _, key in
			{
				"err.partyTooBig",
				"err.teamFull",
				"err.noTeams",
				"err.notMember",
				"custom.invite",
				"custom.bot",
				"custom.teamHint",
				"results.againRoom",
			}
		do
			truthy(Locale.has(lang, key), lang .. " " .. key)
		end
	end
end)

test("9p: softer bot levels - the lower levels wait before beacons, smaller and later waves", function()
	local fs = require("@lune/fs")
	local order = RulesConfig.botLevelOrder
	for i = 2, #order do
		local a, b = RulesConfig.botLevels[order[i - 1]], RulesConfig.botLevels[order[i]]
		truthy(b.beaconDelay <= a.beaconDelay, order[i] .. " takes beacons as early")
		truthy(b.heroDelay <= a.heroDelay, order[i] .. " hero as early")
		truthy(b.force <= a.force, order[i] .. " forced wave")
		truthy(b.waveShift <= a.waveShift, order[i] .. " first wave")
	end
	local recruit = RulesConfig.botLevels.Recruit
	truthy(recruit.beaconDelay >= 1200 and recruit.heroDelay >= 1800, "a Recruit leaves the beacons for minutes")
	truthy(recruit.workers <= 0.55 and recruit.think >= 40, "a Recruit is slow and poor")
	eq(RulesConfig.botLevels.Warlord.beaconDelay, 0, "a Warlord does not wait")
	-- a Recruit's hero holds back from the beacons, its squads too
	local list = {}
	for i = 1, 4 do
		table.insert(list, { mode = "Bot", userId = nil, name = "Seat " .. i, side = i })
	end
	local sim = MatchSim.new({ matchId = "9p", seed = 5, seats = list, mode = "custom" })
	local brains = {}
	for i = 1, 4 do
		brains[i] = BotBrain.new(i, "Boom", 5, 0, if i == 1 then "Recruit" else "Warlord")
	end
	local taken: { [number]: number } = {}
	while sim.phase == "Running" and sim.tick < 1500 do
		for i = 1, 4 do
			BotBrain.think(brains[i], sim)
		end
		MatchSim.step(sim)
		for _, beacon in sim.beaconList do
			if beacon.owner and not taken[beacon.owner] then
				taken[beacon.owner] = sim.tick
			end
		end
		MatchSim.drainEvents(sim)
	end
	eq(sim.seats[1].heroHoldUntil, recruit.heroDelay, "the hero's hold comes from the level")
	eq(taken[1], nil, "a Recruit took no beacon in the first 2:30")
	truthy(taken[2] or taken[3] or taken[4], "the Warlords did")
	-- the balance lab measures the levels against a beginner stand-in
	local lab = fs.readFile("tests/balance.luau")
	truthy(string.find(lab, 'novice = "custom"', 1, true), "novice test")
end)

test("9o: the build plan matches the building; faction sets for Robux", function()
	local fs = require("@lune/fs")
	-- buildings turn in quarter turns only (they stay square on the plan's cells)
	local building = fs.readFile("src/client/arena/BuildingView.luau")
	truthy(string.find(building, "local yaw = BuildingView.facing(x, z)", 1, true), "snapped yaw")
	truthy(string.find(building, "GroundHeight.footprint(x, z, span)", 1, true), "shared ground")
	-- the same snap, run here: canyon corners (diagonal) and valley sides
	local function facing(x: number, z: number): number
		local quarter = math.pi / 2
		return math.floor(math.atan2(x, z) / quarter + 0.5 + 1e-6) * quarter
	end
	for _, p in { { 150, 150 }, { -150, 150 }, { 150, -150 }, { -150, -150 }, { 2, -202 }, { 202, 2 }, { 37, 180 } } do
		local yaw = facing(p[1], p[2])
		local q = yaw / (math.pi / 2)
		truthy(math.abs(q - math.floor(q + 0.5)) < 1e-9, "quarter turn at " .. p[1] .. "," .. p[2])
		-- the front still looks at the center (within 45 degrees + a hair)
		local d = math.abs((math.atan2(p[1], p[2]) - yaw + math.pi) % (2 * math.pi) - math.pi)
		truthy(d <= math.pi / 4 + 1e-5, "front towards the center")
	end
	local build = fs.readFile("src/client/arena/BuildMode.luau")
	truthy(string.find(build, "GroundHeight.footprint(x, z, span) + PLATFORM", 1, true), "plan on the ground")
	truthy(string.find(build, "GroundMarks.placeSquare(frame, x, z, span, 0.5, ground)", 1, true), "frame height")
	truthy(
		not string.find(fs.readFile("src/client/arena/Hud.luau"), '"✔ " .. Lang.t(if BuildMode', 1, true),
		"no dim glyph"
	)
	-- six sets for Robux only (the user's prices); every other paid set for Robux and Embers
	local only =
		{ army_ash = 49, army_frost = 79, army_modern = 99, army_samurai = 169, army_cyber = 219, army_viking = 249 }
	local Boxes = require("../src/shared/Boxes")
	local n, m = 0, 0
	for _, item in Catalog.items do
		if item.slot == "army" and item.rarity ~= "free" then
			local price = only[item.id]
			truthy(Catalog.forRobux(item), item.id .. " for Robux")
			truthy(Products.idOf(item.id) ~= nil, item.id .. " has a product")
			eq((Catalog.product(item.id)), "item", item.id .. " a product item")
			truthy(table.find(Catalog.productKeys(), item.id) ~= nil, item.id .. " in product keys")
			if price then
				n += 1
				eq(Catalog.robuxPriceOf(item), price, item.id .. " Robux price")
				eq(Catalog.forEmbers(item), false, item.id .. " never for Embers")
				eq(Boxes.forgePrice(item.id), nil, item.id .. " never forged")
				local data0 = Profile.new(1_800_000_000)
				data0.embers = 100000
				eq(select(2, Profile.buy(data0, item.id, "op1", 1_800_000_000)), "robux", item.id .. " Embers refused")
			else
				m += 1
				truthy(Catalog.forEmbers(item), item.id .. " still for Embers")
				truthy((Catalog.robuxPriceOf(item) or 0) > 0, item.id .. " has a Robux price")
			end
		end
	end
	eq(n, 6, "six sets for Robux only")
	eq(m, 7, "seven sets for both")
	-- the showcase never offers a Robux-only set
	for day = 20000, 20060 do
		for _, offer in Catalog.showcase(day) do
			eq(only[offer.id], nil, "showcase " .. offer.id)
		end
	end
	-- a bought set is owned; a second receipt pays Embers, never twice
	local data = Profile.new(1_800_000_000)
	local g = Profile.grantProduct(data, "army_samurai", "r1") :: any
	eq(g.itemId, "army_samurai")
	truthy(Profile.owns(data, "army_samurai"))
	eq(select(2, Profile.grantProduct(data, "army_samurai", "r1")), "done")
	local again = Profile.grantProduct(data, "army_samurai", "r2") :: any
	truthy(again.compensated, "owned twice: compensated")
	-- the shop shows both buttons on a set's page and the Robux price on its card
	local shop = fs.readFile("src/client/arena/ShopView.luau")
	truthy(string.find(shop, "local function robuxButton", 1, true), "robux button")
	truthy(
		string.find(shop, "local both = item2 ~= nil and Catalog.forEmbers(item2)", 1, true),
		"one button when Robux only"
	)
	truthy(string.find(shop, "Catalog.robuxPriceOf(item)", 1, true), "card price")
end)

test("9q: the community - reward once after the server's check, the window at most once a day", function()
	local fs = require("@lune/fs")
	local Group = require("../src/shared/Group")
	eq(Group.id, 735228116, "the community of the experience")
	-- the emblem: given, never sold, rolled, forged or worn by bots
	local item = Catalog.get(Group.item) :: any
	truthy(item and item.exclusive and item.source == "group" and item.slot == "emblem", "the community emblem")
	eq(Boxes.forgePrice(Group.item, 0), nil, "never forged")
	for _, rarity in Catalog.rarityOrder do
		truthy(not table.find(Boxes.itemsOf(rarity), Group.item), "never in a box: " .. rarity)
	end
	local t = 1800000000
	local data = Profile.new(t)
	data.embers = 10
	eq(select(2, Profile.buy(data, Group.item, "op1", t)), "exclusive", "never sold")
	-- the window: after the training, then once per Group.askEvery
	truthy(not (Profile.groupAskDue(data, t)), "not before the training")
	data.tutorialDone = true
	truthy(Profile.groupAskDue(data, t), "due after the training")
	eq(Profile.view(data, 1, t).group.ask, true)
	truthy(Profile.markGroupAsked(data, t), "marked")
	truthy(not (Profile.groupAskDue(data, t + Group.askEvery - 1)), "not again so soon")
	truthy(not (Profile.markGroupAsked(data, t + 60)), "a second mark changes nothing")
	truthy(Profile.groupAskDue(data, t + Group.askEvery), "due again a day later")
	-- the reward: once per account
	local gain = Profile.claimGroup(data) :: any
	eq(gain.embers, Group.embers)
	eq(gain.item, Group.item)
	eq(data.embers, 10 + Group.embers)
	truthy(Profile.owns(data, Group.item), "the emblem is owned")
	eq(select(2, Profile.claimGroup(data)), "claimed")
	eq(data.embers, 10 + Group.embers, "no second reward")
	truthy(not (Profile.groupAskDue(data, t + 10 * Group.askEvery)), "never asked again once rewarded")
	local view = Profile.view(data, 1, t)
	eq(view.group.rewarded, true)
	eq(view.group.ask, false)
	-- old profiles get the fields
	local old = Profile.new(t) :: any
	old.groupReward, old.groupAskedAt = nil, nil
	local migrated = Profile.migrate(old, t)
	eq(migrated.groupReward, false)
	eq(migrated.groupAskedAt, 0)
	-- the window's moment is random inside the range
	for _, x in { 0, 0.3, 1 } do
		local fake = {
			NextNumber = function(_self, a: number, b: number): number
				return a + (b - a) * x
			end,
		}
		local d = Group.askDelay(fake :: any)
		truthy(d >= Group.askAfter.min and d <= Group.askAfter.max, "delay in range")
	end
	-- the server checks the membership itself; the menu never asks over a match or a search
	local server = fs.readFile("src/server/arena/ProfileService.luau")
	truthy(string.find(server, "if not inGroup(player) then", 1, true), "server-side check")
	local menu = fs.readFile("src/client/arena/MenuScreen.luau")
	truthy(string.find(menu, "CommunityView.update(dt or 0, free)", 1, true), "menu drives the window")
	truthy(string.find(menu, 'lobby.phase == "Running"', 1, true), "not over a running match")
	truthy(string.find(menu, "not onArena", 1, true), "lobby servers only")
	for _, lang in { "en", "ru" } do
		truthy(Locale.has(lang, "group.title") and Locale.has(lang, "item.emblem_group"), lang .. " texts")
	end
end)

test(
	"9s: the training 2.0 - a march, the general's duel, a fortified beacon, a tower, repairs, the assault, stars",
	function()
		local fs = require("@lune/fs")
		local Tutorial = require("../src/shared/Tutorial")
		local function at(id: string)
			return Tutorial.step(Tutorial.indexOf(id) :: number) :: any
		end
		-- the new lessons, in their chapters and order
		for _, id in { "march", "duel", "fortify", "tower", "repair", "assault" } do
			truthy(Tutorial.indexOf(id), id)
		end
		eq(at("march").chapter, 3)
		eq(at("duel").chapter, 4)
		eq(at("fortify").chapter, 5)
		eq(at("tower").chapter, 6)
		eq(at("repair").chapter, 6)
		eq(at("assault").chapter, 7)
		truthy((Tutorial.indexOf("select") :: number) < (Tutorial.indexOf("march") :: number), "select, then march")
		truthy(
			(Tutorial.indexOf("march") :: number) < (Tutorial.indexOf("walk") :: number),
			"the army waits at the flag"
		)
		truthy((Tutorial.indexOf("walk") :: number) < (Tutorial.indexOf("duel") :: number), "the general first walks")
		truthy(
			(Tutorial.indexOf("beacon") :: number) < (Tutorial.indexOf("fortify") :: number),
			"a beacon of mine first"
		)
		truthy(
			(Tutorial.indexOf("tower") :: number) < (Tutorial.indexOf("defend") :: number),
			"the tower before the raid"
		)
		truthy((Tutorial.indexOf("defend") :: number) < (Tutorial.indexOf("repair") :: number), "repairs after it")
		eq(Tutorial.steps[Tutorial.count].id, "assault", "the finale")
		-- the goals count what happened
		eq(Tutorial.progress(at("march"), { gathered = 1 }), 1)
		eq(select(2, Tutorial.progress(at("march"), { gathered = 1 })), false)
		eq(select(2, Tutorial.progress(at("march"), { gathered = 4 })), true)
		eq(select(2, Tutorial.progress(at("duel"), { scout = false })), false)
		eq(select(2, Tutorial.progress(at("duel"), { scout = true })), true)
		eq(select(2, Tutorial.progress(at("fortify"), { fortified = 1 })), true)
		eq(select(2, Tutorial.progress(at("tower"), { built = { Tower = 1 } })), true)
		eq(select(2, Tutorial.progress(at("tower"), { built = { House = 1 } })), false)
		eq(select(2, Tutorial.progress(at("repair"), { repairing = true })), true)
		eq(select(2, Tutorial.progress(at("assault"), { razed = false })), false)
		eq(select(2, Tutorial.progress(at("assault"), { razed = true })), true)
		for _, id in { "march", "duel", "fortify", "repair", "assault" } do
			eq(select(2, Tutorial.progress(at(id), {})), false, id .. " needs its deed")
		end
		-- stars: par per step, the grade from their share
		eq(Tutorial.parOf(at("look")), Tutorial.par)
		truthy(Tutorial.parOf(at("assault")) > Tutorial.par, "the long lessons have more time")
		eq(Tutorial.grade(0, Tutorial.count), 1)
		eq(Tutorial.grade(Tutorial.count, Tutorial.count), 3)
		eq(Tutorial.grade(math.ceil(Tutorial.count * 0.6), Tutorial.count), 2)
		eq(Tutorial.grade(0, 0), 1)
		-- the enemy watchtower: free ground only (no zone rules), never on a beacon or a building
		local seats: { any } = { { mode = "Human", userId = 1, name = "a", side = 1 } }
		for seatId = 2, 4 do
			table.insert(seats, { mode = "Bot", name = "b", side = seatId, hero = false })
		end
		local sim = MatchSim.new({ matchId = "t9s", seed = 1, seats = seats } :: any)
		local node = MapConfig.node("O_NE")
		local ncx, ncz = MapConfig.cellOf(node.x, node.z)
		eq(select(2, Placement.free(sim.world, "Tower", ncx - 1, ncz - 1)), "beacon")
		local hall = MatchSim.townHallOf(sim, 1) :: any
		eq(select(2, Placement.free(sim.world, "Tower", hall.cx, hall.cz)), "blocked")
		local spot = nil
		for r = 6, 20 do
			local cx, cz = ncx + r, ncz + r
			if Placement.free(sim.world, "Tower", cx, cz) then
				spot = { cx, cz }
				break
			end
		end
		truthy(spot, "free ground past the beacon")
		local cx, cz = (spot :: any)[1], (spot :: any)[2]
		eq(
			select(2, Placement.check(sim.world, sim.buildings, 2, "Tower", cx, cz)),
			"zone",
			"a normal build is refused there"
		)
		local tower = MatchSim.addBuilding(sim, sim.seats[2], "Tower", cx, cz, true)
		truthy(tower.built and tower.alive and tower.hp == tower.maxHp, "standing at once")
		eq(select(2, Placement.free(sim.world, "Tower", cx, cz)), "blocked", "its cells are taken")
		-- the HUD tags the arrows look for, the runner's new parts
		local hud = fs.readFile("src/client/arena/Hud.luau")
		truthy(string.find(hud, 'tagLast("upgrade:beacon")', 1, true), "the beacon's upgrade button")
		truthy(string.find(hud, 'tagLast("repair")', 1, true), "the repair button")
		local runner = fs.readFile("src/client/arena/TutorialRunner.luau")
		for _, needle in
			{ "sendScout()", "placeOutpost()", "Placement.free(", "Tutorial.grade(", "Tutorial.parOf(", '.done")' }
		do
			truthy(string.find(runner, needle, 1, true), needle)
		end
		truthy(string.find(runner, "CHAPTER_ICONS =", 1, true), "icons")
		-- the fixes after the first playtests: the general leaves the lesson's beacon alone until
		-- its lesson, the lesson's beacon is always the near one, the camera flies to far
		-- targets, the camp stays weak, lost squads come back before the field lessons
		for _, needle in
			{
				"sim.seats[MY_SEAT].heroHoldUntil = math.huge",
				"sim.seats[MY_SEAT].heroHoldUntil = 0",
				"if beacon and beacon.owner == MY_SEAT then",
				"CameraController.inspect(at)",
				"camp.hp = math.min(camp.hp, math.ceil(camp.maxHp * Tutorial.campShare))",
				"ensureArmy()",
				'step.goal == "capture" and facts.captured == 1',
			}
		do
			truthy(string.find(runner, needle, 1, true), needle)
		end
		truthy(Tutorial.minArmy >= 2, "an army for the field lessons")
		local reach = RulesConfig.acquireRadius
		for _, stats in RulesConfig.units do
			reach = math.max(reach, (stats.range or 0) + 8)
		end
		truthy(Tutorial.scoutAhead > Tutorial.gatherRadius + reach, "the scout is the general's, not the army's")
		-- texts for the new parts
		for _, lang in { "en", "ru" } do
			for _, key in
				{
					"tutorial.scout",
					"tutorial.reinforce",
					"tutorial.outpost",
					"tutorial.grade1",
					"tutorial.grade2",
					"tutorial.grade3",
					"tutorial.stars",
				}
			do
				truthy(Locale.has(lang, key), lang .. " " .. key)
			end
		end
		truthy(
			string.find(fs.readFile("src/shared/Locale.luau"), '"tutorial.stars"] = "⭐ {1} of {2}"', 1, true),
			"the stars line"
		)
	end
)

test("9r: Roblox badges follow the profile - achievements, the community, the first visit", function()
	local fs = require("@lune/fs")
	local Badges = require("../src/shared/Badges")
	local Achievements = require("../src/shared/Achievements")
	local keys = {}
	for _, def in Badges.list do
		truthy(not keys[def.key], "one badge per key: " .. def.key)
		keys[def.key] = true
		if def.achievement then
			truthy(Achievements.get(def.achievement) ~= nil, "a real achievement: " .. def.achievement)
		end
		truthy(fs.isFile("art/badges/" .. def.key .. ".png"), "a picture: " .. def.key)
	end
	local saved = {}
	for i, def in Badges.list do
		saved[i] = def.id
		def.id = 100 + i
	end
	local fresh = Badges.due({ achievements = {}, groupReward = false })
	eq(#fresh, 1, "a new player: the welcome badge only")
	local veteran = Badges.due({ achievements = { "first_beacon", "arena_winner", "brothers" }, groupReward = true })
	eq(#veteran, 5, "earned before the badges existed: given too")
	for i, def in Badges.list do
		def.id = saved[i]
	end
	for _, def in Badges.list do
		def.id = 0
	end
	eq(#Badges.due({ achievements = { "first_beacon" }, groupReward = true }), 0, "nothing while not created")
	for i, def in Badges.list do
		def.id = saved[i]
	end
	local server = fs.readFile("src/server/arena/ProfileService.luau")
	truthy(string.find(server, "BadgeAwards.sync, userId, data", 1, true), "every profile copy")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	for _, f in failures do
		print(" - " .. f)
	end
	error("tests failed")
end
