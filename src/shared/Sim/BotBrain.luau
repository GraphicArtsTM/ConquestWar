--!strict
-- Bot commander. Uses exactly the same commands as a human (MatchSim.issueOrder /
-- MatchSim.recruit), sees the same public state and changes at most one thing per
-- evaluation. Evaluations happen every 1.2-2.0 s with a seeded jitter, and a target is
-- kept for at least 4 s unless the squad has to retreat.

local Types = require("../Types")
local RulesConfig = require("../RulesConfig")
local MapConfig = require("../MapConfig")
local Rng = require("./Rng")
local Graph = require("./Graph")
local MatchSim = require("./MatchSim")

type Sim = MatchSim.Sim
type Squad = Types.Squad

export type Brain = {
	seat: number,
	personality: Types.BotPersonality,
	rng: Rng.Rng,
	nextTick: number,
	holdUntil: { [number]: number },
	typeCursor: number,
	requestCounter: number,
	reviewCursor: number,
	escortFor: number, -- cargo index an escort was already sent for
}

type BeaconInfo = {
	id: string,
	isCenter: boolean,
	owner: number?,
	enemyHp: number,
	myHp: number,
	enemyTypes: { [Types.UnitType]: number },
	myTargeting: { [number]: boolean }, -- my squad ids heading to / holding this beacon
}

local BotBrain = {}

local NEAR = 12 -- extra radius around a ring for "forces near this point"

local function dist(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = ax - bx, az - bz
	return math.sqrt(dx * dx + dz * dz)
end

function BotBrain.new(seat: number, personality: Types.BotPersonality, seed: number, startTick: number): Brain
	local rng = Rng.new(seed * 7919 + seat * 104729)
	return {
		seat = seat,
		personality = personality,
		rng = rng,
		nextTick = startTick + rng:int(RulesConfig.botDecisionMinTicks, RulesConfig.botDecisionMaxTicks),
		holdUntil = {},
		typeCursor = rng:int(1, 3),
		requestCounter = 0,
		reviewCursor = 0,
		escortFor = 0,
	}
end

local function gather(sim: Sim, seatId: number): { [string]: BeaconInfo }
	local infos: { [string]: BeaconInfo } = {}
	for _, beacon in sim.beaconList do
		local node = MapConfig.node(beacon.id)
		local info: BeaconInfo = {
			id = beacon.id,
			isCenter = beacon.isCenter,
			owner = beacon.owner,
			enemyHp = 0,
			myHp = 0,
			enemyTypes = {},
			myTargeting = {},
		}
		for _, squad in sim.squads do
			local near = dist(squad.x, squad.z, node.x, node.z) <= beacon.radius + NEAR
			if squad.seat == seatId then
				if near then
					info.myHp += squad.hp
				end
				if squad.mode == "MoveTo" and squad.targetNode == beacon.id then
					info.myTargeting[squad.id] = true
				end
			elseif near then
				info.enemyHp += squad.hp
				info.enemyTypes[squad.unitType] = (info.enemyTypes[squad.unitType] or 0) + 1
			end
		end
		infos[beacon.id] = info
	end
	return infos
end

local function leaderSeat(sim: Sim): number?
	local best: number? = nil
	local bestScore = -1
	for _, seat in sim.seats do
		if seat.score > bestScore then
			bestScore = seat.score
			best = seat.seatId
		elseif seat.score == bestScore then
			best = nil -- no single leader
		end
	end
	if bestScore <= 0 then
		return nil
	end
	return best
end

local function targetValue(brain: Brain, sim: Sim, squad: Squad, info: BeaconInfo, leader: number?): number
	local stats = RulesConfig.units[squad.unitType]
	local cost = MatchSim.routeCost(squad, info.id)
	if cost == math.huge then
		return 0
	end
	local value = if info.isCenter then 2 else 1

	if info.isCenter and sim.tick < RulesConfig.centerOpenTick then
		local eta = cost / stats.speed
		local waitSeconds = (RulesConfig.centerOpenTick - sim.tick) * RulesConfig.tickSeconds
		if waitSeconds > eta + 8 then
			value = 0.2 -- not worth standing in front of a locked center yet
		end
	end

	if brain.personality == "Flanker" and not info.isCenter then
		value *= 1.5
	elseif brain.personality == "Centrist" and info.isCenter then
		value *= 1.7
	end

	-- How much this point needs another squad.
	local others = 0
	for id in info.myTargeting do
		if id ~= squad.id then
			others += 1
		end
	end
	if info.owner == brain.seat then
		if info.enemyHp > 0 then
			value *= 1.3 -- defend
		elseif others >= 1 then
			value *= 0.1
		else
			value *= 0.45
		end
	elseif info.owner == nil then
		value *= 1.0
	else
		value *= 1.1
		if brain.personality == "Raider" then
			value *= 1.35
		end
		if leader and info.owner == leader then
			value *= 1.35 -- slow down the leader
		end
	end

	-- Threat versus what we would bring.
	local ours = info.myHp + (if info.myTargeting[squad.id] then 0 else squad.hp)
	if info.enemyHp > 0 then
		local ratio = info.enemyHp / math.max(ours, 1)
		if ratio > 1.6 then
			value *= 0.35
		elseif ratio > 1.0 then
			value *= 0.7
		end
		if (info.enemyTypes[stats.counters] or 0) > 0 then
			value *= 1.25
		end
		if (info.enemyTypes[RulesConfig.counteredBy[squad.unitType]] or 0) > 0 then
			value *= 0.8
		end
		value *= 1 / (1 + 0.3 * others)
	else
		value *= 1 / (1 + 0.7 * others)
	end

	value /= 1 + cost / 120
	if squad.mode == "MoveTo" and squad.targetNode == info.id then
		value *= 1.2 -- stickiness
	end
	return value
end

local CARGO = RulesConfig.cargoTargetId

-- Value of going for the cargo. A cargo on the ground counts only if the squad can reach
-- it AND bring it home (at carrier speed) before it expires. An enemy carrier nearby is
-- worth intercepting.
local function cargoValue(brain: Brain, sim: Sim, squad: Squad): number
	local cargo = sim.cargo
	if not cargo then
		return 0
	end
	local stats = RulesConfig.units[squad.unitType]
	local cost = MatchSim.pointRouteCost(squad, cargo.x, cargo.z)
	if cost == math.huge then
		return 0
	end
	local raider = brain.personality == "Raider"
	if cargo.carrier then
		local carrier = sim.squadById[cargo.carrier]
		if not carrier or carrier.seat == brain.seat or cost > 140 then
			return 0
		end
		return (if raider then 1.5 else 1.0) / (1 + cost / 120)
	end
	local seat = sim.seats[brain.seat]
	local nearest = Graph.nearestNode(cargo.x, cargo.z, brain.seat)
	local node = MapConfig.node(nearest)
	local homeDistance = dist(cargo.x, cargo.z, node.x, node.z) + Graph.distance(nearest, seat.baseId, brain.seat)
	local toCargo = cost / stats.speed + RulesConfig.cargoPickupTicks * RulesConfig.tickSeconds
	local home = homeDistance / (stats.speed * RulesConfig.carrierSpeedFactor)
	local secondsLeft = (cargo.expireTick - sim.tick) * RulesConfig.tickSeconds
	if toCargo + home + 4 > secondsLeft then
		return 0
	end
	local value = if raider then 2.4 else 1.4
	local others = 0
	local enemyHp, myHp = 0, squad.hp
	for _, other in sim.squads do
		if other.seat == brain.seat then
			if other.id ~= squad.id and other.mode == "MoveTo" and other.targetNode == CARGO then
				others += 1
			end
		elseif dist(other.x, other.z, cargo.x, cargo.z) <= 30 then
			enemyHp += other.hp
		end
	end
	if enemyHp > myHp * 1.5 then
		value *= 0.4
	end
	value *= 1 / (1 + 0.8 * others)
	value /= 1 + cost / 120
	if squad.mode == "MoveTo" and squad.targetNode == CARGO then
		value *= 1.2
	end
	return value
end

local function bestTarget(brain: Brain, sim: Sim, squad: Squad, infos: { [string]: BeaconInfo }): (string?, number)
	local leader = leaderSeat(sim)
	local bestId: string? = nil
	local bestValue = cargoValue(brain, sim, squad) * (0.92 + brain.rng:nextFloat() * 0.16)
	if bestValue > 0 then
		bestId = CARGO
	end
	for _, id in MapConfig.beaconIds do
		-- Small seeded jitter so equal routes do not always resolve the same way.
		local value = targetValue(brain, sim, squad, infos[id], leader) * (0.92 + brain.rng:nextFloat() * 0.16)
		if value > bestValue then
			bestValue = value
			bestId = id
		end
	end
	return bestId, bestValue
end

local function order(brain: Brain, sim: Sim, squad: Squad, kind: Types.OrderKind, target: string?): boolean
	local ok = MatchSim.issueOrder(sim, brain.seat, { squad.id }, kind, target)
	if ok then
		brain.holdUntil[squad.id] = sim.tick + RulesConfig.botMinHoldTicks
	end
	return ok
end

local function pickRecruitType(brain: Brain, infos: { [string]: BeaconInfo }): Types.UnitType
	-- Counter the most common enemy type near the points this bot cares about.
	local counts: { [Types.UnitType]: number } = {}
	for _, info in infos do
		local relevant = info.owner == brain.seat or next(info.myTargeting) ~= nil
		if relevant then
			for unitType, n in info.enemyTypes do
				counts[unitType] = (counts[unitType] or 0) + n
			end
		end
	end
	local bestType: Types.UnitType? = nil
	local bestCount = 0
	for _, unitType in RulesConfig.unitOrder do
		local n = counts[unitType] or 0
		if n > bestCount then
			bestCount = n
			bestType = unitType
		end
	end
	if bestType then
		return RulesConfig.counteredBy[bestType]
	end
	-- Nothing visible: alternate types.
	brain.typeCursor = brain.typeCursor % #RulesConfig.unitOrder + 1
	return RulesConfig.unitOrder[brain.typeCursor]
end

local function enemyHpAround(sim: Sim, seatId: number, x: number, z: number, radius: number): (number, number)
	local enemy, mine = 0, 0
	for _, squad in sim.squads do
		if dist(squad.x, squad.z, x, z) <= radius then
			if squad.seat == seatId then
				mine += squad.hp
			else
				enemy += squad.hp
			end
		end
	end
	return enemy, mine
end

-- Called by the server every tick; acts only when the evaluation timer expires.
function BotBrain.think(brain: Brain, sim: Sim)
	if sim.phase ~= "Running" or sim.tick < brain.nextTick then
		return
	end
	brain.nextTick = sim.tick + brain.rng:int(RulesConfig.botDecisionMinTicks, RulesConfig.botDecisionMaxTicks)

	local seat = sim.seats[brain.seat]
	local mine: { Squad } = {}
	for _, squad in sim.squads do
		if squad.seat == brain.seat then
			table.insert(mine, squad)
		end
	end
	local infos = gather(sim, brain.seat)

	-- 0. Our squad carries the cargo: take it home; send the nearest other squad along.
	local cargo = sim.cargo
	if cargo and cargo.carrier then
		local carrier = sim.squadById[cargo.carrier]
		if carrier and carrier.seat == brain.seat then
			if carrier.mode ~= "ReturnBase" then
				if order(brain, sim, carrier, "ReturnBase", nil) then
					return
				end
			elseif brain.escortFor ~= cargo.index then
				brain.escortFor = cargo.index
				local escort: Squad? = nil
				local escortD = 40
				for _, squad in mine do
					if squad.id ~= carrier.id and squad.mode ~= "ReturnBase" then
						local d = dist(squad.x, squad.z, carrier.x, carrier.z)
						if d < escortD then
							escort, escortD = squad, d
						end
					end
				end
				if escort and order(brain, sim, escort, "ReturnBase", nil) then
					return
				end
			end
		end
	end

	-- 1. Retreat a badly hurt squad that is outnumbered.
	for _, squad in mine do
		if squad.hp / squad.maxHp < 0.35 and squad.mode ~= "ReturnBase" then
			local enemy, ours = enemyHpAround(sim, brain.seat, squad.x, squad.z, 30)
			if enemy > ours * 1.3 then
				local refuge: string? = nil
				local refugeCost = math.huge
				for _, id in MapConfig.beaconIds do
					local info = infos[id]
					if not info.isCenter and info.owner == brain.seat and info.enemyHp == 0 then
						local cost = MatchSim.routeCost(squad, id)
						if cost < refugeCost then
							refugeCost = cost
							refuge = id
						end
					end
				end
				if refuge and refuge ~= squad.targetNode then
					if order(brain, sim, squad, "MoveTo", refuge) then
						return
					end
				elseif not refuge then
					if order(brain, sim, squad, "ReturnBase", nil) then
						return
					end
				end
			end
		end
	end

	-- 2. Send idle squads (fresh recruits, squads back at camp) out.
	for _, squad in mine do
		-- There is no healing, so a squad that retreated to camp goes back out once its hold expires.
		local idle = squad.mode == "Hold"
			or (squad.mode == "ReturnBase" and not squad.moving and sim.tick >= (brain.holdUntil[squad.id] or 0))
		if idle then
			local target = bestTarget(brain, sim, squad, infos)
			if target and order(brain, sim, squad, "MoveTo", target) then
				return
			end
		end
	end

	-- 3. Recruit when there is room.
	local canRecruit = MatchSim.recruitState(sim, brain.seat)
	if canRecruit then
		local wanted = pickRecruitType(brain, infos)
		local unitType: Types.UnitType? = nil
		if seat.supplies >= RulesConfig.units[wanted].cost then
			unitType = wanted
		elseif #mine == 0 then
			-- Without any army, take whatever is affordable now.
			for _, candidate in RulesConfig.unitOrder do
				if seat.supplies >= RulesConfig.units[candidate].cost then
					unitType = candidate
					break
				end
			end
		end
		if unitType then
			brain.requestCounter += 1
			local ok = MatchSim.recruit(sim, brain.seat, unitType, "bot-" .. brain.requestCounter)
			if ok then
				return
			end
		end
	end

	-- 4. Review one squad per evaluation, round-robin.
	if #mine > 0 then
		brain.reviewCursor = brain.reviewCursor % #mine + 1
		local squad = mine[brain.reviewCursor]
		if sim.tick >= (brain.holdUntil[squad.id] or 0) and squad.mode ~= "ReturnBase" then
			local target, value = bestTarget(brain, sim, squad, infos)
			local current = 0
			if squad.mode == "MoveTo" and squad.targetNode == CARGO then
				current = cargoValue(brain, sim, squad)
			elseif squad.mode == "MoveTo" and squad.targetNode and infos[squad.targetNode] then
				current = targetValue(brain, sim, squad, infos[squad.targetNode], leaderSeat(sim))
			end
			if target and target ~= squad.targetNode and value > current * 1.3 then
				order(brain, sim, squad, "MoveTo", target)
			end
		end
	end
end

return BotBrain
