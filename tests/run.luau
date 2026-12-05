--!strict
-- Headless tests for the pure match logic. Run from the repository root:
--   luau tests/run.luau
-- They need only the Luau CLI (https://github.com/luau-lang/luau/releases).

local Types = require("../src/shared/Types")
local RulesConfig = require("../src/shared/RulesConfig")
local MapConfig = require("../src/shared/MapConfig")
local Graph = require("../src/shared/Sim/Graph")
local MatchSim = require("../src/shared/Sim/MatchSim")
local BotBrain = require("../src/shared/Sim/BotBrain")
local Ranking = require("../src/shared/Sim/Ranking")
local Locale = require("../src/shared/Locale")

type Sim = MatchSim.Sim

local passed, failed = 0, 0
local failures: { string } = {}

local function test(name: string, fn: () -> ())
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

local function seats(modes: { Types.SeatMode }?): { Types.SeatInit }
	local list: { Types.SeatInit } = {}
	for i = 1, 4 do
		table.insert(list, {
			mode = if modes then modes[i] else "Bot",
			userId = nil,
			name = "Seat " .. i,
			side = i,
		})
	end
	return list
end

local function newSim(seed: number?): Sim
	return MatchSim.new({ matchId = "test", seed = seed or 1, seats = seats() })
end

local function stepN(sim: Sim, n: number)
	for _ = 1, n do
		MatchSim.step(sim)
	end
end

local function squadsOf(sim: Sim, seat: number): { Types.Squad }
	local list = {}
	for _, squad in sim.squads do
		if squad.seat == seat then
			table.insert(list, squad)
		end
	end
	return list
end

local function place(_sim: Sim, squad: Types.Squad, nodeId: string, dx: number?, dz: number?)
	local node = MapConfig.node(nodeId)
	squad.x = node.x + (dx or 0)
	squad.z = node.z + (dz or 0)
	squad.lastNode = nodeId
	squad.waypoints = {}
	squad.moving = false
	squad.mode = "MoveTo"
	squad.targetNode = nodeId
end

local function spawnExtra(sim: Sim, seat: number, unitType: Types.UnitType): Types.Squad
	sim.seats[seat].supplies = 90
	local ok, err = MatchSim.recruit(sim, seat, unitType, "t-" .. seat .. "-" .. sim.tick .. "-" .. unitType)
	assert(ok, "recruit failed: " .. tostring(err))
	stepN(sim, RulesConfig.recruitTicks)
	local list = squadsOf(sim, seat)
	return list[#list]
end

print("Four Banners - headless rule tests")

test("map: 13 nodes, rotational symmetry and equal route lengths", function()
	eq(#MapConfig.nodes, 13, "node count")
	eq(#MapConfig.edges, 24, "edge count")
	local function d(a, b, s)
		return math.floor(Graph.distance(a, b, s) * 1000 + 0.5)
	end
	local toCenter = d("B_N", "C", 1)
	eq(d("B_E", "C", 2), toCenter, "E->C")
	eq(d("B_S", "C", 3), toCenter, "S->C")
	eq(d("B_W", "C", 4), toCenter, "W->C")
	eq(d("B_N", "O_NE", 1), d("B_E", "O_SE", 2), "nearest beacon symmetric")
	eq(d("B_N", "O_NE", 1), d("B_N", "O_NW", 1), "both neighbour beacons equidistant")
end)

test("map: foreign camps are never on a path", function()
	for seat = 1, 4 do
		for _, a in MapConfig.nodes do
			for _, b in MapConfig.nodes do
				if Graph.isNodeAllowed(a.id, seat) and Graph.isNodeAllowed(b.id, seat) then
					local path = Graph.path(a.id, b.id, seat)
					truthy(path, "path " .. a.id .. "->" .. b.id)
					for _, id in path :: { string } do
						truthy(Graph.isNodeAllowed(id, seat), "seat " .. seat .. " passes " .. id)
					end
				end
			end
		end
	end
	eq(Graph.path("O_NE", "B_N", 2), nil, "seat 2 cannot enter the northern camp")
end)

test("start: four seats, 32 supplies, one free guard each", function()
	local sim = newSim()
	for _, seat in sim.seats do
		eq(seat.supplies, 32, "supplies")
		local list = squadsOf(sim, seat.seatId)
		eq(#list, 1, "squads")
		eq(list[1].unitType, "Guard", "type")
	end
end)

test("supplies: +6 every 10 s, capped at 90", function()
	local sim = newSim()
	stepN(sim, 99)
	eq(sim.seats[1].supplies, 32)
	MatchSim.step(sim)
	eq(sim.seats[1].supplies, 38)
	stepN(sim, 1000)
	eq(sim.seats[1].supplies, 90)
end)

test("recruit: cost, delay 2 s, limit 3, one order at a time, idempotent requestId", function()
	local sim = newSim()
	local ok, err = MatchSim.recruit(sim, 1, "Ranger", "r1")
	truthy(ok, "first recruit " .. tostring(err))
	eq(sim.seats[1].supplies, 6, "charged once")
	local again = MatchSim.recruit(sim, 1, "Ranger", "r1")
	truthy(again, "same requestId returns the first answer")
	eq(sim.seats[1].supplies, 6, "not charged twice")
	local busyOk, busyErr = MatchSim.recruit(sim, 1, "Guard", "r2")
	eq(busyOk, false)
	eq(busyErr, "busy")
	stepN(sim, RulesConfig.recruitTicks - 1)
	eq(#squadsOf(sim, 1), 1, "not yet")
	MatchSim.step(sim)
	eq(#squadsOf(sim, 1), 2, "spawned after 2 s")
	local spawned = squadsOf(sim, 1)[2]
	eq(spawned.mode, "Hold", "new squad holds the camp")
	sim.seats[1].supplies = 90
	truthy(MatchSim.recruit(sim, 1, "Rider", "r3"), "third squad")
	local limitOk, limitErr = MatchSim.recruit(sim, 1, "Guard", "r4")
	eq(limitOk, false)
	eq(limitErr, "busy")
	stepN(sim, RulesConfig.recruitTicks)
	local fullOk, fullErr = MatchSim.recruit(sim, 1, "Guard", "r5")
	eq(fullOk, false)
	eq(fullErr, "limit", "three squads alive")
	local poorSim = newSim()
	local poorOk, poorErr = MatchSim.recruit(poorSim, 1, "Rider", "p")
	truthy(poorOk, "30 <= 32")
	poorSim.seats[2].supplies = 10
	poorOk, poorErr = MatchSim.recruit(poorSim, 2, "Guard", "p2")
	eq(poorOk, false)
	eq(poorErr, "supplies")
	local badOk, badErr = MatchSim.recruit(poorSim, 3, "Dragon", "p3")
	eq(badOk, false)
	eq(badErr, "badRequest")
end)

test("orders: ownership, targets, replacement of the previous order", function()
	local sim = newSim()
	local mine = squadsOf(sim, 1)[1]
	local theirs = squadsOf(sim, 2)[1]
	local ok, err = MatchSim.issueOrder(sim, 1, { theirs.id }, "MoveTo", "O_NE")
	eq(ok, false)
	eq(err, "notOwner")
	ok, err = MatchSim.issueOrder(sim, 1, { mine.id }, "MoveTo", "B_E")
	eq(ok, false)
	eq(err, "badTarget", "foreign camp")
	ok, err = MatchSim.issueOrder(sim, 1, { mine.id }, "MoveTo", "J_N")
	eq(err, "badTarget", "junctions are not order targets")
	ok, err = MatchSim.issueOrder(sim, 1, { 999999 }, "MoveTo", "O_NE")
	eq(err, "notOwner", "unknown id")
	ok, err = MatchSim.issueOrder(sim, 1, { mine.id }, "Teleport" :: any, "O_NE")
	eq(err, "badKind")
	ok = MatchSim.issueOrder(sim, 1, { mine.id }, "MoveTo", "O_NE")
	truthy(ok)
	eq(mine.mode, "MoveTo")
	stepN(sim, 30)
	ok = MatchSim.issueOrder(sim, 1, { mine.id }, "MoveTo", "O_NW")
	truthy(ok)
	eq(mine.targetNode, "O_NW", "replaced")
	ok = MatchSim.issueOrder(sim, 1, { mine.id }, "MoveTo", "B_N")
	eq(mine.mode, "ReturnBase", "own camp means return")
end)

test("movement: squad reaches a beacon in the expected time and holds", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	truthy(MatchSim.issueOrder(sim, 1, { squad.id }, "MoveTo", "O_NE"))
	local cost = MatchSim.routeCost(squad, "O_NE")
	local ticks = math.ceil(cost / RulesConfig.units.Guard.speed * 10) + 5
	stepN(sim, ticks)
	eq(squad.moving, false, "arrived")
	local node = MapConfig.node("O_NE")
	truthy(math.sqrt((squad.x - node.x) ^ 2 + (squad.z - node.z) ^ 2) <= MapConfig.slotRadius + 0.01, "in its slot")
end)

test("movement: re-order mid-edge turns back through the nearest segment end", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	truthy(MatchSim.issueOrder(sim, 1, { squad.id }, "MoveTo", "C"))
	stepN(sim, 40) -- somewhere between the camp and the junction or beyond
	truthy(MatchSim.issueOrder(sim, 1, { squad.id }, "ReturnBase"))
	stepN(sim, 200)
	eq(squad.moving, false)
	local base = MapConfig.node("B_N")
	truthy(math.sqrt((squad.x - base.x) ^ 2 + (squad.z - base.z) ^ 2) <= MapConfig.baseSafeRadius, "back home")
end)

test("follow: squads go to the road node nearest to the commander", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	local node = MapConfig.node("O_NE")
	MatchSim.setCommander(sim, 1, node.x + 5, node.z + 2)
	truthy(MatchSim.issueOrder(sim, 1, { squad.id }, "Follow"))
	eq(squad.targetNode, "O_NE")
	stepN(sim, 150)
	local d = math.sqrt((squad.x - node.x - 5) ^ 2 + (squad.z - node.z - 2) ^ 2)
	truthy(d <= RulesConfig.followFanRadius + 0.5, "next to the commander, got " .. d)
	-- Commander walks to the other beacon: squads re-plan about once per second.
	local other = MapConfig.node("O_NW")
	MatchSim.setCommander(sim, 1, other.x, other.z)
	stepN(sim, 12)
	eq(squad.targetNode, "O_NW", "re-planned")
end)

test("capture: 4 s for a side beacon, empty owned beacon keeps paying", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	place(sim, squad, "O_NE")
	stepN(sim, RulesConfig.sideCaptureTicks - 1)
	eq(sim.beacons.O_NE.owner, nil, "not yet")
	eq(sim.beacons.O_NE.status, "Capturing")
	MatchSim.step(sim)
	eq(sim.beacons.O_NE.owner, 1, "captured after 4 s")
	eq(sim.seats[1].stats.captures, 1)
	-- leave: flag stays
	place(sim, squad, "B_N")
	stepN(sim, 100 - sim.tick % 100)
	eq(sim.beacons.O_NE.owner, 1)
	truthy(sim.seats[1].score >= 1, "empty owned beacon pays")
end)

test("capture: two sides contest, nobody scores, progress resets", function()
	local sim = newSim()
	local a = squadsOf(sim, 1)[1]
	local b = squadsOf(sim, 2)[1]
	place(sim, a, "O_NE")
	stepN(sim, RulesConfig.sideCaptureTicks)
	eq(sim.beacons.O_NE.owner, 1)
	-- Keep the two squads out of each other's reach but both inside the ring.
	place(sim, a, "O_NE", -12, 0)
	place(sim, b, "O_NE", 12, 0)
	local before = sim.seats[1].score
	stepN(sim, 100)
	eq(sim.beacons.O_NE.status, "Contested")
	eq(sim.seats[1].score, before, "contested beacon pays nobody")
	eq(sim.seats[2].score, 0)
	-- Owner leaves: challenger needs the full 4 s, owner is paused meanwhile.
	place(sim, a, "B_N")
	stepN(sim, 1)
	eq(sim.beacons.O_NE.status, "Capturing")
	eq(sim.beacons.O_NE.scoring, false, "previous owner paused")
	-- Challenger leaves before finishing: progress resets, old flag stays.
	stepN(sim, 20)
	place(sim, b, "B_E")
	stepN(sim, 1)
	eq(sim.beacons.O_NE.owner, 1)
	eq(sim.beacons.O_NE.progress, 0)
end)

test("center: locked until 1:30, pays +2, 6 s to capture", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	place(sim, squad, "C")
	stepN(sim, 200)
	eq(sim.beacons.C.status, "Locked")
	eq(sim.beacons.C.owner, nil)
	stepN(sim, RulesConfig.centerOpenTick - sim.tick)
	eq(sim.tick, 900)
	stepN(sim, RulesConfig.centerCaptureTicks - 1)
	eq(sim.beacons.C.owner, nil, "6 s not elapsed")
	MatchSim.step(sim)
	eq(sim.beacons.C.owner, 1)
	local before = sim.seats[1].score
	stepN(sim, 100 - sim.tick % 100)
	eq(sim.seats[1].score - before, 2, "+2 per payout")
	eq(sim.seats[1].stats.centerPayouts, 1)
end)

test("combat: counter bonus, simultaneous mutual kill, dead squads do not capture", function()
	local sim = newSim()
	local guard = squadsOf(sim, 1)[1]
	local rider = spawnExtra(sim, 2, "Rider")
	place(sim, guard, "O_NE", -3, 0)
	place(sim, rider, "O_NE", 3, 0)
	guard.cooldown, rider.cooldown = 0, 0
	local riderHp, guardHp = rider.hp, guard.hp
	MatchSim.step(sim)
	eq(riderHp - rider.hp, 18 * 1.5, "guards x1.5 vs riders")
	eq(guardHp - guard.hp, 20, "riders normal vs guards")
	-- Mutual kill in one tick.
	local sim2 = newSim()
	local g1 = squadsOf(sim2, 1)[1]
	local g2 = squadsOf(sim2, 2)[1]
	place(sim2, g1, "O_NE", -2, 0)
	place(sim2, g2, "O_NE", 2, 0)
	g1.hp, g2.hp = 10, 10
	g1.cooldown, g2.cooldown = 0, 0
	MatchSim.step(sim2)
	eq(g1.alive, false)
	eq(g2.alive, false)
	eq(sim2.beacons.O_NE.status, "Neutral", "fallen squads do not hold the ring")
end)

test("combat: no attacks into or out of a camp's safe circle", function()
	local sim = newSim()
	local home = squadsOf(sim, 1)[1]
	local ranger = spawnExtra(sim, 2, "Ranger")
	local base = MapConfig.node("B_N")
	ranger.x, ranger.z = base.x + 30, base.z + 10 -- 28-range shot would reach the camp edge
	ranger.waypoints = {}
	home.x, home.z = base.x + 10, base.z + 5
	local hp = home.hp
	stepN(sim, 20)
	eq(home.hp, hp, "safe")
end)

test("recovery: one free guard squad after 10 s without troops, only once", function()
	local sim = newSim()
	local squad = squadsOf(sim, 1)[1]
	sim.seats[1].supplies = 0
	squad.hp = 0
	local function killAll(seat: number)
		for _, s in squadsOf(sim, seat) do
			s.hp = 0
			s.cooldown = 1
		end
	end
	killAll(1)
	MatchSim.step(sim) -- removed this tick
	eq(#squadsOf(sim, 1), 0)
	stepN(sim, RulesConfig.recoveryTicks)
	eq(#squadsOf(sim, 1), 1, "recovered")
	truthy(sim.seats[1].recoveryUsed)
	killAll(1)
	sim.seats[1].supplies = 0
	stepN(sim, 300)
	-- supplies come back over time, but no second free squad
	eq(#squadsOf(sim, 1), 0, "no second recovery")
end)

test("ranking: ties by center payouts, then side beacons, shared places 1,1,3,4", function()
	local sim = newSim()
	sim.seats[1].score = 20
	sim.seats[2].score = 20
	sim.seats[2].stats.centerPayouts = 3
	sim.seats[1].stats.centerPayouts = 1
	local result = Ranking.compute(sim.seats, 3900)
	eq(result.places[1].seatId, 2, "more center payouts wins 20/20")
	sim.seats[1].stats.centerPayouts = 3
	sim.seats[1].stats.sideBeaconsLastPayout = 2
	result = Ranking.compute(sim.seats, 3900)
	eq(result.places[1].seatId, 1, "then side beacons in the last payout")
	sim.seats[2].stats.sideBeaconsLastPayout = 2
	sim.seats[3].score = 5
	sim.seats[4].score = 1
	result = Ranking.compute(sim.seats, 3900)
	eq(result.places[1].place, 1)
	eq(result.places[2].place, 1)
	eq(result.places[3].place, 3)
	eq(result.places[4].place, 4)
end)

local function toTick(sim: Sim, tick: number)
	stepN(sim, tick - sim.tick)
end

test("cargo: warning at 0:50, spawns at 0:55 in the center", function()
	local sim = newSim()
	local warned, spawned = false, false
	for _ = 1, 549 do
		MatchSim.step(sim)
		for _, e in MatchSim.drainEvents(sim) do
			if e.kind == "cargoWarning" then
				eq(sim.tick, 500, "warning tick")
				warned = true
			end
		end
	end
	truthy(warned, "warned")
	eq(sim.cargo, nil, "not yet")
	MatchSim.step(sim)
	for _, e in MatchSim.drainEvents(sim) do
		spawned = spawned or e.kind == "cargoSpawn"
	end
	truthy(spawned and sim.cargo ~= nil, "spawned at 0:55")
	local cargo = sim.cargo :: Types.Cargo
	eq(cargo.x, 0)
	eq(cargo.z, 0)
	eq(cargo.expireTick, 550 + 500, "50 s lifetime")
end)

test("cargo: one side 1 s picks up, two sides reset, carrier is slower", function()
	local sim = newSim()
	toTick(sim, 550)
	local a = squadsOf(sim, 1)[1]
	local b = squadsOf(sim, 2)[1]
	place(sim, a, "C", -10, 0)
	place(sim, b, "C", 10, 0) -- 20 apart: no melee, both inside 12
	stepN(sim, 20)
	eq((sim.cargo :: Types.Cargo).carrier, nil, "contested pickup")
	place(sim, b, "B_E")
	stepN(sim, RulesConfig.cargoPickupTicks - 1)
	eq((sim.cargo :: Types.Cargo).carrier, nil, "less than 1 s")
	MatchSim.step(sim)
	eq((sim.cargo :: Types.Cargo).carrier, a.id, "picked up")
	-- 0.85 speed
	truthy(MatchSim.issueOrder(sim, 1, { a.id }, "ReturnBase"))
	local x0, z0 = a.x, a.z
	MatchSim.step(sim)
	local moved = math.sqrt((a.x - x0) ^ 2 + (a.z - z0) ^ 2)
	truthy(math.abs(moved - 14 * 0.85 * 0.1) < 1e-6, "carrier speed, got " .. moved)
end)

test("cargo: delivery gives +24 once, capped at 90", function()
	local sim = newSim()
	toTick(sim, 550)
	local a = squadsOf(sim, 1)[1]
	place(sim, a, "C")
	stepN(sim, RulesConfig.cargoPickupTicks)
	eq((sim.cargo :: Types.Cargo).carrier, a.id)
	local before = sim.seats[1].supplies
	truthy(MatchSim.issueOrder(sim, 1, { a.id }, "ReturnBase"))
	local delivered = 0
	for _ = 1, 400 do
		MatchSim.step(sim)
		for _, e in MatchSim.drainEvents(sim) do
			if e.kind == "cargoDelivered" then
				delivered += 1
			end
		end
	end
	eq(delivered, 1, "one delivery")
	eq(sim.cargo, nil, "event over")
	eq(sim.seats[1].stats.deliveries, 1)
	truthy(sim.seats[1].supplies >= math.min(90, before + 24), "supplies added")
	truthy(sim.seats[1].supplies <= 90, "cap")
end)

test("cargo: carrier falls -> cargo drops on the road, 1 s lock, then re-pickup", function()
	local sim = newSim()
	toTick(sim, 550)
	local a = squadsOf(sim, 1)[1]
	place(sim, a, "C")
	stepN(sim, RulesConfig.cargoPickupTicks)
	eq((sim.cargo :: Types.Cargo).carrier, a.id)
	local j = MapConfig.node("J_N")
	a.x, a.z = j.x + 3, j.z + 40 -- on the J_N - C road
	a.waypoints = {}
	a.hp = 1
	local b = spawnExtra(sim, 2, "Rider")
	b.x, b.z = a.x + 4, a.z
	b.waypoints = {}
	b.cooldown = 0
	a.cooldown = 5
	MatchSim.step(sim)
	eq(a.alive, false)
	local cargo = sim.cargo :: Types.Cargo
	truthy(cargo ~= nil, "still exists")
	eq(cargo.carrier, nil, "dropped")
	truthy(math.abs(cargo.x - j.x) < 1e-6, "snapped onto the road (x = 0)")
	stepN(sim, RulesConfig.cargoDropLockTicks - 1)
	eq(cargo.carrier, nil, "locked for 1 s")
	stepN(sim, RulesConfig.cargoPickupTicks + 1)
	eq(cargo.carrier, b.id, "picked up by the rider")
end)

test("cargo: expires after 50 s even while carried; expiry wins over delivery", function()
	local sim = newSim()
	toTick(sim, 550)
	local a = squadsOf(sim, 1)[1]
	place(sim, a, "C")
	stepN(sim, RulesConfig.cargoPickupTicks)
	local cargo = sim.cargo :: Types.Cargo
	eq(cargo.carrier, a.id)
	-- Arrive home exactly on the expiry tick.
	toTick(sim, cargo.expireTick - 1)
	local base = MapConfig.node("B_N")
	a.x, a.z = base.x, base.z + 22.5 -- one step (1.19 studs) from the safe circle
	a.waypoints = { { x = base.x, z = base.z + 10 } }
	a.moving = true
	local supplies = sim.seats[1].supplies
	MatchSim.step(sim) -- tick == expireTick, the squad enters the circle this tick
	eq(sim.cargo, nil, "gone")
	eq(sim.seats[1].stats.deliveries, 0, "no delivery on the expiry tick")
	truthy(sim.seats[1].supplies - supplies < 24, "no +24")
end)

test("cargo: orders to the marker; own carrier is not a target", function()
	local sim = newSim()
	local a = squadsOf(sim, 1)[1]
	local ok, err = MatchSim.issueOrder(sim, 1, { a.id }, "MoveTo", "CARGO")
	eq(ok, false)
	eq(err, "badTarget", "no cargo yet")
	toTick(sim, 550)
	truthy(MatchSim.issueOrder(sim, 1, { a.id }, "MoveTo", "CARGO"))
	eq(a.targetNode, "CARGO")
	stepN(sim, 160)
	eq((sim.cargo :: Types.Cargo).carrier, a.id, "walked there and picked it up")
	ok, err = MatchSim.issueOrder(sim, 1, { a.id }, "MoveTo", "CARGO")
	eq(err, "badTarget", "own carrier")
	local b = squadsOf(sim, 2)[1]
	truthy(MatchSim.issueOrder(sim, 2, { b.id }, "MoveTo", "CARGO"), "enemy may target the carrier position")
end)

local function runBotMatch(seed: number): Sim
	local sim = MatchSim.new({ matchId = "bots-" .. seed, seed = seed, seats = seats() })
	local brains = {}
	for i = 1, 4 do
		brains[i] = BotBrain.new(i, RulesConfig.botPersonalities[(i - 1) % 3 + 1], seed, 0)
	end
	local guard = 0
	while sim.phase == "Running" do
		for i = 1, 4 do
			BotBrain.think(brains[i], sim)
		end
		MatchSim.step(sim)
		MatchSim.drainEvents(sim)
		guard += 1
		assert(guard <= RulesConfig.matchTicks, "match did not end")
	end
	return sim
end

test("full match: four bots finish 6:30 with a result, commands rejected afterwards", function()
	local sim = runBotMatch(42)
	eq(sim.tick, 3900)
	eq(sim.phase, "Finished")
	local result = sim.result :: Types.MatchResult
	truthy(result, "result")
	eq(#result.places, 4)
	local total = 0
	for _, row in result.places do
		total += row.score
	end
	truthy(total > 20, "influence was actually contested and earned, total " .. total)
	local captures = 0
	for _, seat in sim.seats do
		captures += seat.stats.captures
	end
	truthy(captures >= 5, "beacons changed hands, captures " .. captures)
	local ok, err = MatchSim.issueOrder(sim, 1, { 101 }, "MoveTo", "C")
	eq(ok, false)
	eq(err, "phase")
	local rok, rerr = MatchSim.recruit(sim, 1, "Guard", "after")
	eq(rok, false)
	eq(rerr, "phase")
	print(
		string.format(
			"       seed 42 scores: %d / %d / %d / %d, captures %d",
			sim.seats[1].score,
			sim.seats[2].score,
			sim.seats[3].score,
			sim.seats[4].score,
			captures
		)
	)
end)

test("full match: deterministic for the same seed, two matches in a row", function()
	local a = runBotMatch(7)
	local b = runBotMatch(7)
	for i = 1, 4 do
		eq(a.seats[i].score, b.seats[i].score, "seat " .. i)
	end
	local c = runBotMatch(8)
	eq(c.phase, "Finished")
end)

test("full match: bots use all unit types and the center", function()
	local usedTypes: { [string]: boolean } = {}
	local centerPoints = 0
	local deliveries = 0
	for seed = 1, 6 do
		local sim = MatchSim.new({ matchId = "x", seed = seed, seats = seats() })
		local brains = {}
		for i = 1, 4 do
			brains[i] = BotBrain.new(i, RulesConfig.botPersonalities[(i + seed) % 3 + 1], seed, 0)
		end
		while sim.phase == "Running" do
			for i = 1, 4 do
				BotBrain.think(brains[i], sim)
			end
			MatchSim.step(sim)
			for _, event in MatchSim.drainEvents(sim) do
				if event.kind == "spawn" and event.a then
					local squad = sim.squadById[event.a]
					if squad then
						usedTypes[squad.unitType] = true
					end
				end
			end
		end
		for _, seat in sim.seats do
			centerPoints += seat.stats.centerPoints
			deliveries += seat.stats.deliveries
		end
	end
	truthy(usedTypes.Guard and usedTypes.Ranger and usedTypes.Rider, "all three types recruited")
	truthy(centerPoints > 0, "center is played")
	truthy(deliveries > 0, "bots deliver cargo")
end)

test("locale: every key exists in EN and RU", function()
	local missing = Locale.missingKeys()
	eq(#missing, 0, "missing: " .. table.concat(missing, ", "))
	eq(Locale.get("ru", "order.ReturnBase"), "На базу")
	eq(Locale.get("en", "beacon.Contested"), "Beacon contested")
	eq(Locale.format(75), "1:15")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	for _, f in failures do
		print(" - " .. f)
	end
	error("tests failed")
end
