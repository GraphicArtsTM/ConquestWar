--!strict
-- Bot commander. Uses exactly the commands a human has (MatchSim.build / train /
-- research / setGoldWorkers / issueOrder); it only reads the simulation to decide.
-- Three styles change the build order and the timing of the first wave:
--   Rush    - early barracks, guards and riders, hits the weakest neighbour around 3:00;
--   Boom    - more workers, a storehouse at the corner mine, upgrades, a big late army;
--   Control - towers and rangers, holds beacons, attacks when clearly stronger.
-- Every bot: keeps houses ahead of population, balances gold/wood workers by need,
-- counters what it sees, defends its camp, retreats from lost fights, brings cargo home.
-- A difficulty level (RulesConfig.botLevels) scales how often it thinks, its economy, its
-- waves and its counters. In 2 v 2 it never targets its ally and leaves the ally's beacons.

local Types = require("../Types")
local RulesConfig = require("../RulesConfig")
local MapConfig = require("../MapConfig")
local MatchSim = require("./MatchSim")
local Placement = require("./Placement")
local Rng = require("./Rng")

type Sim = MatchSim.Sim
type Unit = Types.Unit
type Building = Types.Building
type BuildingType = Types.BuildingType

export type Brain = {
	seatId: number,
	style: Types.BotStyle,
	level: Types.BotLevel,
	cfg: RulesConfig.BotLevelConfig,
	rng: Rng.Rng,
	nextThink: number,
	plan: { BuildingType },
	planIndex: number,
	counter: number,
	workerTarget: number,
	waveTarget: number?,
	waveStartStrength: number,
	waveSince: number,
	waves: number, -- waves sent so far: each next one gathers more squads
	guard: { [number]: boolean }, -- squads that stay home while the wave is out
	defending: boolean,
	lastOrderTick: number,
	lastGoalX: number,
	lastGoalZ: number,
	towerSide: number,
	answered: { [number]: number }, -- ally seat -> tick of the last signal we answered
	assist: { x: number, z: number, untilTick: number }?, -- an ally's signal we are answering
	saidCount: number,
}

local BotBrain = {}

local PLANS: { [Types.BotStyle]: { BuildingType } } = {
	Rush = {
		"Barracks",
		"Storehouse",
		"House",
		"Tower",
		"Stable",
		"House",
		"Tower",
		"Barracks",
		"House",
		"Forge",
		"House",
	},
	Boom = { "House", "Storehouse", "Barracks", "House", "Tower", "Forge", "House", "Stable", "Tower", "House" },
	Control = { "Barracks", "Tower", "House", "Tower", "Forge", "House", "Stable", "Storehouse", "Tower", "House" },
}

local WORKERS: { [Types.BotStyle]: number } = { Rush = 18, Boom = 19, Control = 18 }
-- After its first wave a Rush bot grows its economy like the others.
local RUSH_LATE_WORKERS = 18
local WAVE_SIZE: { [Types.BotStyle]: number } = { Rush = 8, Boom = 8, Control = 6 }
local WAVE_TICK: { [Types.BotStyle]: number } = { Rush = 3000, Boom = 3800, Control = 3000 }
-- Part of the army stays home while a wave is out, so a neighbour does not walk into an
-- empty camp.
local HOME_GUARD: { [Types.BotStyle]: number } = { Rush = 0.25, Boom = 0.25, Control = 0.34 }
-- How much stronger than the victim a bot must be to send a wave (0: whenever it is ready).
local WAVE_EDGE: { [Types.BotStyle]: number } = { Rush = 1.1, Boom = 0, Control = 1.3 }

function BotBrain.new(
	seatId: number,
	style: Types.BotStyle,
	seed: number,
	tick: number,
	level: Types.BotLevel?,
	ease: boolean? -- the mode's bots play softer (RulesConfig.botEase, stage 8s)
): Brain
	local lvl: Types.BotLevel = level or RulesConfig.defaultBotLevel
	local cfg =
		RulesConfig.easedLevel(RulesConfig.botLevels[lvl] or RulesConfig.botLevels[RulesConfig.defaultBotLevel], ease)
	return {
		seatId = seatId,
		style = style,
		level = lvl,
		cfg = cfg,
		rng = Rng.new(seed + seatId * 1013),
		-- staggered so the bots do not all think on one tick; the order turns with the seed, else
		-- seat 1 always gave the first orders of the match and placed better on average (8x)
		nextThink = tick + ((seatId + seed) % 4 + 1) * 3,
		plan = PLANS[style],
		planIndex = 1,
		counter = 0,
		workerTarget = math.floor(WORKERS[style] * cfg.workers + 0.5),
		waveTarget = nil,
		waveStartStrength = 0,
		waveSince = 0,
		waves = 0,
		guard = {},
		defending = false,
		lastOrderTick = -1000,
		lastGoalX = 0,
		lastGoalZ = 0,
		towerSide = 1,
		answered = {},
		assist = nil,
		saidCount = 0,
	}
end

local function dist(ax: number, az: number, bx: number, bz: number): number
	return math.sqrt((ax - bx) ^ 2 + (az - bz) ^ 2)
end

-- A tiny lean round the table (stage 9m): of two goals equally far from the hall, a bot takes
-- the one toward the next seat clockwise. Sunscar Canyon's camps are exact rotations of each
-- other, so the list order used to break the tie: seats 1 and 2 both ran for the north gorge
-- while seat 4 took its two beacons unopposed (6% wins for seat 2, 43% for seat 4).
local function clockwiseLean(x: number, z: number, hall: Building): number
	local a = math.atan2(z, x) - math.atan2(hall.z, hall.x)
	return (a % (2 * math.pi)) * 0.001
end

local function requestId(brain: Brain): string
	brain.counter += 1
	return "bot" .. brain.seatId .. "-" .. brain.counter
end

local function strengthOf(units: { Unit }): number
	local s = 0
	for _, u in units do
		local value = if u.unitType == "Ram" then 0.4 else 1
		s += value * (0.4 + 0.6 * u.hp / u.maxHp)
	end
	return s
end

-- A camp in the units of strengthOf: about one full squad per 300 health, more each round.
function BotBrain.campStrength(camp: Types.Camp): number
	return camp.hp / 300 * (1 + 0.15 * camp.round)
end

local function myUnits(sim: Sim, seatId: number): { Unit }
	local list = {}
	for _, u in sim.units do
		if u.seat == seatId then
			table.insert(list, u)
		end
	end
	return list
end

local function ids(units: { Unit }): { number }
	local list = {}
	for _, u in units do
		table.insert(list, u.id)
	end
	return list
end

local function countBuildings(sim: Sim, seatId: number, btype: BuildingType): (number, number)
	local all, built = 0, 0
	for _, b in sim.buildings do
		if b.seat == seatId and b.btype == btype then
			all += 1
			if b.built then
				built += 1
			end
		end
	end
	return all, built
end

-- Economy ---------------------------------------------------------------------------------

local function manageWorkers(brain: Brain, sim: Sim, hall: Building)
	local seat = sim.seats[brain.seatId]
	local workers = 0
	for _, w in sim.workers do
		if w.seat == brain.seatId then
			workers += 1
		end
	end
	local queued = 0
	for _, item in hall.queue do
		if item.kind == "Worker" then
			queued += 1
		end
	end
	if workers + queued < brain.workerTarget and #hall.queue < 2 and seat.pop + 1 <= seat.popCap then
		if seat.gold >= RulesConfig.workerGold then
			MatchSim.train(sim, brain.seatId, hall.id, "Worker", requestId(brain))
		end
	end
	-- Balance gold and wood by what is short. Military needs more gold, buildings wood.
	local ratio = 0.45
	if seat.gold < seat.wood * 0.6 then
		ratio = 0.6
	elseif seat.wood < seat.gold * 0.6 then
		ratio = 0.3
	end
	local want = math.floor(workers * ratio + 0.5)
	if want ~= seat.goldWorkers then
		MatchSim.setGoldWorkers(sim, brain.seatId, want)
	end
end

local function anchorFor(brain: Brain, sim: Sim, hall: Building, btype: BuildingType): (number, number)
	local fx, fz = MapConfig.forwardOfSeat(brain.seatId)
	local sx, sz = -fz, fx -- sideways
	local r = brain.rng
	if btype == "House" then
		local side = (r:nextFloat() * 2 - 1) * 26
		return hall.x - fx * 14 + sx * side, hall.z - fz * 14 + sz * side
	elseif btype == "Tower" then
		brain.towerSide = -brain.towerSide
		return hall.x + fx * 34 + sx * 18 * brain.towerSide, hall.z + fz * 34 + sz * 18 * brain.towerSide
	elseif btype == "Storehouse" then
		-- Next to the nearest corner mine that still has gold; once the camp's mines are dry
		-- (stage 9l), next to the nearest mine with gold of any kind.
		local starved = MatchSim.goldStarved(sim, brain.seatId)
		local best, bestD = nil, math.huge
		for _, mine in sim.world.mines do
			if (mine.expansion or starved) and mine.gold > 0 then
				local d = dist(hall.x, hall.z, mine.x, mine.z)
				if d < bestD then
					best, bestD = mine, d
				end
			end
		end
		if best then
			local d = math.max(1, bestD)
			return best.x + (hall.x - best.x) / d * 12, best.z + (hall.z - best.z) / d * 12
		end
		return hall.x + fx * 30, hall.z + fz * 30
	end
	local side = (r:nextFloat() * 2 - 1) * 22
	return hall.x + fx * 26 + sx * side, hall.z + fz * 26 + sz * side
end

local function tryBuild(brain: Brain, sim: Sim, hall: Building, btype: BuildingType): boolean
	local seat = sim.seats[brain.seatId]
	local stats = RulesConfig.buildings[btype]
	if seat.gold < stats.gold or seat.wood < stats.wood then
		return false
	end
	local x, z = anchorFor(brain, sim, hall, btype)
	local cx, cz = Placement.findSpot(sim.world, sim.buildings :: any, brain.seatId, btype, x, z, 12)
	if not cx or not cz then
		return false
	end
	local ok = MatchSim.build(sim, brain.seatId, btype, cx, cz, requestId(brain))
	return ok
end

local function manageBuildings(brain: Brain, sim: Sim, hall: Building)
	local seat = sim.seats[brain.seatId]
	-- Houses ahead of population.
	local houses, housesBuilt = countBuildings(sim, brain.seatId, "House")
	local housesPending = houses - housesBuilt
	if seat.popCap < RulesConfig.maxPop and seat.popCap - seat.pop <= 4 and housesPending == 0 then
		if tryBuild(brain, sim, hall, "House") then
			return
		end
	end
	-- Stage 9l: the mines near the camp ran dry, so a Storehouse goes up at another mine (one
	-- at a time), else the gold workers stand idle for the rest of the match.
	local stores, storesBuilt = countBuildings(sim, brain.seatId, "Storehouse")
	if stores == storesBuilt and MatchSim.goldStarved(sim, brain.seatId) then
		if tryBuild(brain, sim, hall, "Storehouse") then
			return
		end
	end
	local nextType = brain.plan[brain.planIndex]
	if nextType then
		local stats = RulesConfig.buildings[nextType]
		if stats.requires then
			local _, built = countBuildings(sim, brain.seatId, stats.requires)
			if built == 0 then
				return
			end
		end
		-- Built, or rich but still not possible (no room): move on in the plan.
		if tryBuild(brain, sim, hall, nextType) or (seat.wood > 400 and seat.gold > 300) then
			brain.planIndex += 1
		end
		return
	end
	-- Plan finished: extra production and towers when rich.
	if seat.wood > 300 and seat.gold > 200 then
		local towers = countBuildings(sim, brain.seatId, "Tower")
		if brain.style == "Control" and towers < 5 then
			tryBuild(brain, sim, hall, "Tower")
		else
			local barracks = countBuildings(sim, brain.seatId, "Barracks")
			if barracks < 3 then
				tryBuild(brain, sim, hall, "Barracks")
			end
		end
	end
end

local RESEARCH_ORDER: { Types.ResearchId } = { "Weapons1", "Armor1", "Masonry", "Weapons2", "Armor2" }

local function manageResearch(brain: Brain, sim: Sim, hall: Building)
	local seat = sim.seats[brain.seatId]
	local reserve = if brain.style == "Boom" then 120 else 220
	if not hall.research and seat.gold > reserve and seat.wood > reserve then
		for _, rid in { "Axes", "Picks" } :: { Types.ResearchId } do
			if not seat.upgrades[rid] then
				MatchSim.research(sim, brain.seatId, hall.id, rid, requestId(brain))
				break
			end
		end
	end
	if seat.gold < 260 or seat.wood < 200 then
		return
	end
	for _, b in sim.buildings do
		if b.seat == brain.seatId and b.btype == "Forge" and b.built and not b.research then
			for _, rid in RESEARCH_ORDER do
				local stats = RulesConfig.researches[rid]
				if not seat.upgrades[rid] and (not stats.requires or seat.upgrades[stats.requires]) then
					if MatchSim.research(sim, brain.seatId, b.id, rid, requestId(brain)) then
						return
					end
				end
			end
		end
	end
end

-- Levels: Town Hall first (it opens the next level for the rest), then production, towers
-- and held beacons. Only with money to spare after the cost, so the army does not starve.
local UPGRADE_ORDER: { [Types.BotStyle]: { string } } = {
	Rush = { "TownHall", "Beacon", "Barracks", "Stable", "Forge", "Tower", "House" },
	Boom = { "TownHall", "Beacon", "Barracks", "House", "Stable", "Forge", "Tower" },
	Control = { "TownHall", "Beacon", "Tower", "Barracks", "Stable", "Forge", "House" },
}

local function manageUpgrades(brain: Brain, sim: Sim)
	local seat = sim.seats[brain.seatId]
	local startTick = if brain.style == "Boom" then 1200 else 2400
	if sim.tick < startTick then
		return
	end
	local reserve = 160
	for _, kind in UPGRADE_ORDER[brain.style] do
		local targets: { any } = {}
		if kind == "Beacon" then
			for _, beacon in sim.beaconList do
				if beacon.owner == brain.seatId then
					table.insert(targets, beacon.id)
				end
			end
		else
			for _, b in sim.buildings do
				if b.seat == brain.seatId and b.btype == kind and b.built then
					table.insert(targets, b.id)
				end
			end
		end
		for _, target in targets do
			local cost, why = MatchSim.upgradeInfo(sim, brain.seatId, target)
			if cost and not why and seat.gold >= cost.gold + reserve and seat.wood >= cost.wood + reserve then
				if MatchSim.upgrade(sim, brain.seatId, target, requestId(brain)) then
					return
				end
			end
		end
	end
end

-- Damaged Town Hall and towers get mended when there is wood to spare.
local function manageRepairs(brain: Brain, sim: Sim)
	local seat = sim.seats[brain.seatId]
	if seat.wood < 120 then
		return
	end
	for _, b in sim.buildings do
		if
			b.seat == brain.seatId
			and b.built
			and not b.repair
			and (b.btype == "TownHall" or b.btype == "Tower")
			and b.hp < b.maxHp * 0.6
		then
			MatchSim.setRepair(sim, brain.seatId, b.id, true)
		end
	end
end

-- What to train: counter the most common enemy type nearby, else the style's taste.
local function pickUnit(brain: Brain, sim: Sim, choices: { Types.TrainType }): Types.TrainType?
	local hall = MatchSim.townHallOf(sim, brain.seatId)
	local counts: { [string]: number } = {}
	local best, bestN = nil, 0
	for _, u in sim.units do
		if MatchSim.isFoe(sim, u.seat, brain.seatId) and hall and dist(u.x, u.z, hall.x, hall.z) < 260 then
			counts[u.unitType] = (counts[u.unitType] or 0) + 1
			if counts[u.unitType] > bestN then
				best, bestN = u.unitType, counts[u.unitType]
			end
		end
	end
	if best then
		local counter = RulesConfig.counteredBy[best :: Types.UnitType]
		if table.find(choices, counter) and brain.rng:nextFloat() < brain.cfg.counter then
			return counter
		end
	end
	local taste: { [Types.BotStyle]: { Types.TrainType } } = {
		Rush = { "Guard", "Rider", "Ranger", "Rider" },
		Boom = { "Guard", "Ranger", "Rider", "Ranger" },
		Control = { "Ranger", "Guard", "Ranger", "Rider" },
	}
	-- Wood piling up while gold runs short: rangers cost the least gold.
	local seat = sim.seats[brain.seatId]
	if table.find(choices, "Ranger") and seat.wood >= 120 and seat.wood > seat.gold * 2 then
		return "Ranger"
	end
	local list = taste[brain.style]
	for _ = 1, 4 do
		local kind = list[brain.rng:int(1, #list)]
		if table.find(choices, kind) then
			return kind
		end
	end
	return choices[1]
end

local function manageArmy(brain: Brain, sim: Sim)
	local seat = sim.seats[brain.seatId]
	-- Keep some wood for the build plan in the early game.
	local woodReserve = if brain.planIndex <= #brain.plan then 60 else 0
	local rams = 0
	for _, u in sim.units do
		if u.seat == brain.seatId and u.unitType == "Ram" then
			rams += 1
		end
	end
	for _, b in sim.buildings do
		if b.seat == brain.seatId and b.built and #b.queue < 2 then
			local trains = RulesConfig.buildings[b.btype].trains
			if #trains > 0 and trains[1] ~= "Worker" then
				local kind: Types.TrainType?
				if b.btype == "Forge" then
					kind = if rams < 2 and brain.waveTarget ~= nil then "Ram" else nil
				else
					kind = pickUnit(brain, sim, trains)
				end
				if kind then
					local gold, wood, pop = RulesConfig.trainCost(kind)
					if seat.gold >= gold and seat.wood >= wood + woodReserve and seat.pop + pop <= seat.popCap then
						MatchSim.train(sim, brain.seatId, b.id, kind, requestId(brain))
					end
				end
			end
		end
	end
end

-- Military -------------------------------------------------------------------------------------

local function order(brain: Brain, sim: Sim, units: { Unit }, kind: Types.OrderKind, target: MatchSim.OrderTarget?)
	if #units == 0 then
		return
	end
	MatchSim.issueOrder(sim, brain.seatId, ids(units), kind, target)
	brain.lastOrderTick = sim.tick
end

local function threatNearCamp(brain: Brain, sim: Sim, hall: Building): (number?, number?, number)
	local sx, sz, n = 0, 0, 0
	for _, u in sim.units do
		if MatchSim.isFoe(sim, u.seat, brain.seatId) then
			local near = dist(u.x, u.z, hall.x, hall.z) < 75
			if not near then
				for _, b in sim.buildings do
					if b.seat == brain.seatId and dist(u.x, u.z, b.x, b.z) < 34 then
						near = true
						break
					end
				end
			end
			if near then
				sx += u.x
				sz += u.z
				n += 1
			end
		end
	end
	if n == 0 then
		return nil, nil, 0
	end
	return sx / n, sz / n, n
end

local function enemyStrength(sim: Sim, seatId: number): number
	local s = strengthOf(myUnits(sim, seatId))
	for _, b in sim.buildings do
		if b.seat == seatId and b.btype == "Tower" and b.built then
			s += 2
		end
	end
	return s
end

-- The wave targets of the bots of each match (weak keys: a finished match lets go). Bots
-- spread their waves instead of all falling on the same weak camp at once.
local waveTargets: { [Sim]: { [number]: number? } } = setmetatable({}, { __mode = "k" }) :: any

local function setWaveTarget(brain: Brain, sim: Sim, target: number?)
	brain.waveTarget = target
	local list = waveTargets[sim]
	if not list then
		list = {}
		waveTargets[sim] = list
	end
	list[brain.seatId] = target
end

-- How many other bots of the match are sending a wave at the seat right now.
local function attackersOf(brain: Brain, sim: Sim, seatId: number): number
	local list = waveTargets[sim]
	if not list then
		return 0
	end
	local n = 0
	for botSeat, target in list do
		local other = sim.seats[botSeat]
		-- a seat a person took over keeps no bot wave
		if botSeat ~= brain.seatId and target == seatId and other.alive and other.mode ~= "Human" then
			n += 1
		end
	end
	return n
end

local function chooseVictim(brain: Brain, sim: Sim): number?
	local best, bestScore = nil, math.huge
	for _, seat in sim.seats do
		if MatchSim.isFoe(sim, seat.seatId, brain.seatId) and seat.alive then
			local neighbour = math.abs(seat.seatId - brain.seatId) % 2 == 1
			-- Bots fight each other too: a human camp is a slightly less tempting target, and a
			-- camp another bot is already attacking much less (no ganging up on one seat).
			local score = enemyStrength(sim, seat.seatId)
				+ (if neighbour then 0 else 3)
				+ (if seat.mode == "Human" then 2 else 0)
				+ 6 * attackersOf(brain, sim, seat.seatId)
				-- Ties go round the table (the next seat clockwise first), not to the lowest seat id:
				-- that sent seats 1 and 3 both at seat 2 and cost it the game far more often.
				+ ((seat.seatId - brain.seatId) % #sim.seats) * 0.01
			if score < bestScore then
				best, bestScore = seat.seatId, score
			end
		end
	end
	return best
end

-- A request id of the bot's own command. The tick is part of it: a seat's reply cache outlives
-- its brain (a takeover bot gets a fresh brain after every disconnect), and an id seen before
-- would just return the cached old reply instead of acting.
local function botRequestId(brain: Brain, sim: Sim): string
	brain.saidCount += 1
	return "bot" .. brain.seatId .. "t" .. sim.tick .. "n" .. brain.saidCount
end

local function say(brain: Brain, sim: Sim, phrase: string)
	MatchSim.say(sim, brain.seatId, phrase, botRequestId(brain, sim))
end

-- Team modes: answer an ally's fresh signal ("ok" and the free squads go there, "no" with no army).
local function readSignals(brain: Brain, sim: Sim, fighters: { Unit })
	local talk = RulesConfig.talk
	for _, other in sim.seats do
		local s = other.signal
		if
			s
			and other.seatId ~= brain.seatId
			and brain.answered[other.seatId] ~= s.tick
			and MatchSim.isAlly(sim, brain.seatId, other.seatId)
			and sim.tick - s.tick >= talk.botAnswerTicks
		then
			brain.answered[other.seatId] = s.tick
			if sim.tick - s.tick <= talk.signalLifeTicks then
				if #fighters > 0 then
					brain.assist = { x = s.x, z = s.z, untilTick = s.tick + talk.signalLifeTicks }
					setWaveTarget(brain, sim, nil)
					brain.lastOrderTick = -1000
					say(brain, sim, "ok")
				else
					say(brain, sim, "no")
				end
			end
		end
	end
end

local function manageMilitary(brain: Brain, sim: Sim, hall: Building)
	local army = myUnits(sim, brain.seatId)
	local cargo = sim.cargo
	-- Our carrier goes home, whatever else happens.
	local fighters: { Unit } = {}
	for _, u in army do
		if cargo and cargo.carrier == u.id then
			if u.mode ~= "ReturnBase" then
				order(brain, sim, { u }, "ReturnBase", nil)
			end
		else
			table.insert(fighters, u)
		end
	end
	if #fighters == 0 then
		return
	end
	local strength = strengthOf(fighters)

	-- 1. Defend the camp.
	local tx, tz, threats = threatNearCamp(brain, sim, hall)
	if tx and tz and threats > 0 then
		if not brain.defending and threats >= 2 and MatchSim.hasAlly(sim, brain.seatId) then
			-- ask the allies for help (their bots answer, players see the mark)
			MatchSim.signal(sim, brain.seatId, "help", tx, tz, botRequestId(brain, sim))
		end
		brain.defending = true
		if sim.tick - brain.lastOrderTick >= 40 or dist(tx, tz, brain.lastGoalX, brain.lastGoalZ) > 20 then
			brain.lastGoalX, brain.lastGoalZ = tx, tz
			local defenders = {}
			for _, u in fighters do
				if u.unitType ~= "Ram" then
					table.insert(defenders, u)
				end
			end
			order(brain, sim, defenders, "MoveTo", { x = tx, z = tz })
		end
		return
	end
	if brain.defending then
		brain.defending = false
		brain.lastOrderTick = -1000
	end

	-- 2. An ally's signal: the squads (but rams) hold the marked point until it fades.
	readSignals(brain, sim, fighters)
	local assist = brain.assist
	if assist then
		if sim.tick >= assist.untilTick then
			brain.assist = nil
			brain.lastOrderTick = -1000
		else
			if sim.tick - brain.lastOrderTick >= 60 then
				local going = {}
				for _, u in fighters do
					if u.unitType ~= "Ram" and dist(u.x, u.z, assist.x, assist.z) > 14 then
						table.insert(going, u)
					end
				end
				if #going > 0 then
					order(brain, sim, going, "MoveTo", { x = assist.x, z = assist.z })
				end
			end
			return
		end
	end

	-- 3. An attack wave in progress.
	if brain.waveTarget then
		local victim = sim.seats[brain.waveTarget]
		local victimHall = MatchSim.townHallOf(sim, brain.waveTarget)
		if not victim.alive or not victimHall then
			setWaveTarget(brain, sim, nil)
		elseif strength < brain.waveStartStrength * 0.4 then
			setWaveTarget(brain, sim, nil)
			order(brain, sim, fighters, "ReturnBase", nil)
			return
		elseif sim.tick - brain.lastOrderTick >= 60 then
			local rams, others = {}, {}
			for _, u in fighters do
				if u.unitType == "Ram" then
					table.insert(rams, u)
				elseif not brain.guard[u.id] then
					table.insert(others, u)
				end
			end
			-- Rams go for the nearest tower, then the Town Hall.
			local ramTarget: Building? = nil
			local bestD = math.huge
			for _, b in sim.buildings do
				if b.seat == brain.waveTarget and (b.btype == "Tower" or b.btype == "TownHall") then
					local d = dist(b.x, b.z, hall.x, hall.z) + (if b.btype == "TownHall" then 60 else 0)
					if d < bestD then
						ramTarget, bestD = b, d
					end
				end
			end
			if ramTarget then
				order(brain, sim, rams, "Attack", { building = ramTarget.id })
			end
			order(brain, sim, others, "MoveTo", { x = victimHall.x, z = victimHall.z })
			return
		else
			return
		end
	end

	-- 4. Start a wave?
	-- every wave after the first gathers half a first wave more, up to twice the first
	local grow = 1 + math.min(1, 0.5 * brain.waves)
	local waveSize = math.max(2, math.floor(WAVE_SIZE[brain.style] * brain.cfg.wave * grow + 0.5))
	if
		(#fighters >= waveSize and sim.tick >= WAVE_TICK[brain.style] + brain.cfg.waveShift)
		or #fighters >= brain.cfg.force
	then
		local victim = chooseVictim(brain, sim)
		-- Control waits to be clearly stronger, Rush to be a little stronger; Boom just goes
		local need = math.max(WAVE_EDGE[brain.style], brain.cfg.edge)
		if victim and (need == 0 or strength > enemyStrength(sim, victim) * need) then
			setWaveTarget(brain, sim, victim)
			-- the squads nearest the Town Hall stay as its guard
			brain.guard = {}
			local keep = math.floor(#fighters * HOME_GUARD[brain.style])
			if keep > 0 then
				local byHome = table.clone(fighters)
				table.sort(byHome, function(a, b)
					return dist(a.x, a.z, hall.x, hall.z) < dist(b.x, b.z, hall.x, hall.z)
				end)
				for i = 1, keep do
					brain.guard[byHome[i].id] = true
				end
			end
			brain.waveStartStrength = strength
			brain.waveSince = sim.tick
			brain.waves += 1
			if brain.style == "Rush" then
				brain.workerTarget =
					math.max(brain.workerTarget, math.floor(RUSH_LATE_WORKERS * brain.cfg.workers + 0.5))
			end
			brain.lastOrderTick = -1000
			return
		end
	end

	-- 5. Cargo on the ground: the nearest pair of squads fetch it.
	if cargo and not cargo.carrier and sim.tick - brain.lastOrderTick >= 30 then
		table.sort(fighters, function(a, b)
			return dist(a.x, a.z, cargo.x, cargo.z) < dist(b.x, b.z, cargo.x, cargo.z)
		end)
		local pair = { fighters[1], fighters[2] }
		local d = dist(fighters[1].x, fighters[1].z, cargo.x, cargo.z)
		if d < 220 and fighters[1].targetTag ~= "CARGO" then
			order(brain, sim, pair, "MoveTo", { id = RulesConfig.cargoTargetId })
			return
		end
	end

	-- 6. Hold beacons: go for the nearest one we do not own.
	if sim.tick - brain.lastOrderTick < 80 then
		return
	end
	local best: string? = nil
	local bestD = math.huge
	for _, beacon in sim.beaconList do
		local mine = beacon.owner ~= nil and not MatchSim.isFoe(sim, beacon.owner, brain.seatId)
		if not mine and beacon.status ~= "Locked" then
			local node = MapConfig.node(beacon.id)
			local d = dist(node.x, node.z, hall.x, hall.z)
				+ (if beacon.isCenter then 30 else 0)
				+ clockwiseLean(node.x, node.z, hall)
			if d < bestD then
				best, bestD = beacon.id, d
			end
		end
	end
	-- Badly wounded squads go home to heal first; healing ones stay until they are fit.
	local wounded, idle = {}, {}
	for _, u in fighters do
		local atHome = dist(u.x, u.z, hall.x, hall.z) <= RulesConfig.heal.hallRadius
		if u.arrived and u.unitType ~= "Ram" then
			if brain.cfg.retreat and u.hp < u.maxHp * 0.4 and not atHome then
				table.insert(wounded, u)
			elseif not atHome or u.hp >= u.maxHp * 0.75 then
				table.insert(idle, u)
			end
		end
	end
	if #wounded > 0 then
		order(brain, sim, wounded, "ReturnBase", nil)
	end
	-- A strong enough idle group clears the nearest neutral camp for its reward. Squads that
	-- hold one of our beacons stay there; the camp's strength grows each time it comes back.
	local free: { Unit } = {}
	for _, u in idle do
		local guarding = false
		for _, beacon in sim.beaconList do
			if beacon.owner == brain.seatId then
				local node = MapConfig.node(beacon.id)
				if dist(u.x, u.z, node.x, node.z) <= beacon.radius + 6 then
					guarding = true
					break
				end
			end
		end
		if not guarding then
			table.insert(free, u)
		end
	end
	if #free >= 3 and brain.cfg.camps then
		local camp: Types.Camp? = nil
		local campD = 200
		for _, c in sim.camps do
			if c.alive then
				local d = dist(c.x, c.z, hall.x, hall.z) + clockwiseLean(c.x, c.z, hall)
				if d < campD then
					camp, campD = c, d
				end
			end
		end
		if camp and strengthOf(free) >= BotBrain.campStrength(camp) * RulesConfig.camp.botMargin then
			order(brain, sim, free, "Attack", { camp = camp.id })
			return
		end
	end
	-- Control and Rush keep one squad at home.
	if brain.style ~= "Boom" and #idle > 1 then
		table.remove(idle, 1)
	end
	-- Squads go out in groups: alone they die one by one at the beacons.
	if best and #idle >= brain.cfg.group and sim.tick >= brain.cfg.beaconDelay then
		order(brain, sim, idle, "MoveTo", { id = best })
	end
end

-- For tests: the victim a wave would go for now, and marking a bot's wave target.
BotBrain.chooseVictim = chooseVictim
BotBrain.clockwiseLean = clockwiseLean
BotBrain.setWaveTarget = setWaveTarget

function BotBrain.think(brain: Brain, sim: Sim)
	if sim.phase ~= "Running" or sim.tick < brain.nextThink then
		return
	end
	MapConfig.use(sim.map)
	brain.nextThink = sim.tick + brain.cfg.think
	local seat = sim.seats[brain.seatId]
	if not seat.alive then
		return
	end
	-- the hero of a softer level leaves the beacons alone for a while (stage 9p)
	seat.heroHoldUntil = brain.cfg.heroDelay
	local hall = MatchSim.townHallOf(sim, brain.seatId)
	if not hall then
		return
	end
	-- a fresh brain on a seat (a takeover bot) starts without the old brain's wave
	local targets = waveTargets[sim]
	if targets and targets[brain.seatId] ~= brain.waveTarget then
		targets[brain.seatId] = brain.waveTarget
	end
	manageWorkers(brain, sim, hall)
	manageBuildings(brain, sim, hall)
	if brain.cfg.research then
		manageResearch(brain, sim, hall)
	end
	if brain.cfg.upgrades then
		manageUpgrades(brain, sim)
	end
	if brain.cfg.repairs then
		manageRepairs(brain, sim)
	end
	manageArmy(brain, sim)
	manageMilitary(brain, sim, hall)
end

return BotBrain
