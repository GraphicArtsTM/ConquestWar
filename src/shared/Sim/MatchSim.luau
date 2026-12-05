--!strict
-- Authoritative Four Banners match simulation. Pure Luau: no Roblox APIs, so the same
-- code runs on the arena server and in the headless tests (tests/run.luau).
--
-- Fixed step of 0.1 s. Order inside one step (GDD section 10):
--   1. finished recruits and the one-time recovery squad
--   2. movement (including follow re-planning)
--   3. pick ready attacks from one shared snapshot
--   4. apply all damage at once, remove the fallen
--   5. cargo (expiry before delivery, then pickup) and beacons (capture / contest)
--   6. supplies and influence on payout ticks
--   7. finish after tick 3900 (the final payout is part of the result)
-- Commands from humans and bots go through the same issueOrder / recruit functions.

local Types = require("../Types")
local RulesConfig = require("../RulesConfig")
local MapConfig = require("../MapConfig")
local Graph = require("./Graph")
local Ranking = require("./Ranking")

type Squad = Types.Squad
type Seat = Types.Seat
type Beacon = Types.Beacon
type Waypoint = Types.Waypoint
type UnitType = Types.UnitType

export type Sim = {
	matchId: string,
	seed: number,
	tick: number,
	phase: Types.SimPhase,
	seats: { Seat },
	squads: { Squad }, -- alive squads, ascending id
	squadById: { [number]: Squad },
	squadOwner: { [number]: number }, -- every squad id ever issued -> seat
	beacons: { [string]: Beacon },
	beaconList: { Beacon },
	nextSquadId: number,
	events: { Types.SimEvent },
	result: Types.MatchResult?,
	cargo: Types.Cargo?,
	cargoCount: number, -- cargo events already spawned
	recruitTicks: number, -- RulesConfig.recruitTicks, shorter in the tutorial
}

local MatchSim = {}

local INF = math.huge
local TICK = RulesConfig.tickSeconds
local MAX_REPLIES = 32

local function dist(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = ax - bx, az - bz
	return math.sqrt(dx * dx + dz * dz)
end

local function emit(sim: Sim, event: Types.SimEvent)
	table.insert(sim.events, event)
end

local function newStats(): Types.SeatStats
	return {
		captures = 0,
		centerPoints = 0,
		sidePoints = 0,
		centerPayouts = 0,
		sideBeaconsLastPayout = 0,
		recruits = 0,
		usefulOrders = 0,
		usefulMinutes = {},
		controlTicks = 0,
		deliveries = 0,
		pickups = 0,
	}
end

local function markUseful(sim: Sim, seat: Seat)
	seat.stats.usefulOrders += 1
	seat.stats.usefulMinutes[math.floor(sim.tick / 600)] = true
end

-- Squads ------------------------------------------------------------------------

local function forceCount(sim: Sim, seat: Seat): number
	local n = if seat.recruit then 1 else 0
	for _, squad in sim.squads do
		if squad.seat == seat.seatId and squad.alive then
			n += 1
		end
	end
	return n
end

local function freeSlot(sim: Sim, seat: Seat): number?
	local used: { [number]: boolean } = {}
	for _, squad in sim.squads do
		if squad.seat == seat.seatId and squad.alive then
			used[squad.slot] = true
		end
	end
	if seat.recruit then
		used[seat.recruit.slot] = true
	end
	for slot = 1, RulesConfig.maxSquads do
		if not used[slot] then
			return slot
		end
	end
	return nil
end

local function spawnSquad(sim: Sim, seat: Seat, unitType: UnitType, slot: number): Squad
	local stats = RulesConfig.units[unitType]
	local base = MapConfig.node(seat.baseId)
	local ox, oz = MapConfig.slotOffset(seat.baseId, seat.seatId, slot)
	local fx, fz = MapConfig.forwardOfSeat(seat.seatId)
	local squad: Squad = {
		id = sim.nextSquadId,
		seat = seat.seatId,
		slot = slot,
		unitType = unitType,
		hp = stats.maxHp,
		maxHp = stats.maxHp,
		alive = true,
		x = base.x + ox,
		z = base.z + oz,
		faceX = fx,
		faceZ = fz,
		lastNode = seat.baseId,
		waypoints = {},
		mode = "Hold",
		targetNode = seat.baseId,
		followRepathTick = 0,
		cooldown = 0,
		moving = false,
		spawnTick = sim.tick,
	}
	sim.nextSquadId += 1
	table.insert(sim.squads, squad) -- ids grow, so the list stays sorted
	sim.squadById[squad.id] = squad
	sim.squadOwner[squad.id] = seat.seatId
	emit(sim, { kind = "spawn", a = squad.id, seat = seat.seatId, tick = sim.tick })
	return squad
end

-- Cost of reaching `destNode` from the squad's current position, through either end
-- of the road segment it is on. Returns the chosen start node too.
local function routeStart(squad: Squad, destNode: string): (string?, number)
	local candidates = { squad.lastNode }
	local first = squad.waypoints[1]
	if first and first.node and first.node ~= squad.lastNode then
		table.insert(candidates, first.node)
	end
	local bestNode: string? = nil
	local bestCost = INF
	for _, id in candidates do
		local node = MapConfig.node(id)
		local cost = dist(squad.x, squad.z, node.x, node.z) + Graph.distance(id, destNode, squad.seat)
		if cost < bestCost - 1e-9 then
			bestCost = cost
			bestNode = id
		end
	end
	return bestNode, bestCost
end

function MatchSim.routeCost(squad: Squad, destNode: string): number
	local _, cost = routeStart(squad, destNode)
	return cost
end

-- Replaces the squad's route with: [start node] -> road path -> final point.
local function planRoute(squad: Squad, destNode: string, finalX: number, finalZ: number): boolean
	local startId = routeStart(squad, destNode)
	if not startId then
		return false
	end
	local path = Graph.path(startId, destNode, squad.seat)
	if not path then
		return false
	end
	local waypoints: { Waypoint } = {}
	if #path > 1 then
		local start = MapConfig.node(startId)
		if dist(squad.x, squad.z, start.x, start.z) > 0.01 then
			table.insert(waypoints, { x = start.x, z = start.z, node = startId })
		end
		for i = 2, #path do
			local node = MapConfig.node(path[i])
			table.insert(waypoints, { x = node.x, z = node.z, node = node.id })
		end
	elseif startId ~= squad.lastNode then
		-- Turning back to the node ahead on the current segment.
		local start = MapConfig.node(startId)
		table.insert(waypoints, { x = start.x, z = start.z, node = startId })
	end
	if dist(squad.x, squad.z, finalX, finalZ) > 0.01 then
		table.insert(waypoints, { x = finalX, z = finalZ })
	end
	squad.waypoints = waypoints
	squad.moving = #waypoints > 0
	return true
end

-- Route to an arbitrary point on the road network (dropped cargo, a carrier's position).
-- The point is projected on the nearest road this seat may use. A squad already on that
-- segment walks straight to it; otherwise it goes through the cheaper end of the segment.
local function pointRoute(squad: Squad, px: number, pz: number): (string?, number, number, number)
	local a, b, qx, qz = Graph.nearestEdgePoint(px, pz, squad.seat)
	local na, nb = MapConfig.node(a), MapConfig.node(b)
	local _, _, onSegment = Graph.projectOnSegment(squad.x, squad.z, na.x, na.z, nb.x, nb.z)
	if onSegment < 1 then
		return nil, qx, qz, dist(squad.x, squad.z, qx, qz)
	end
	local costA = MatchSim.routeCost(squad, a) + dist(na.x, na.z, qx, qz)
	local costB = MatchSim.routeCost(squad, b) + dist(nb.x, nb.z, qx, qz)
	if costA <= costB then
		return a, qx, qz, costA
	end
	return b, qx, qz, costB
end

function MatchSim.pointRouteCost(squad: Squad, px: number, pz: number): number
	local _, _, _, cost = pointRoute(squad, px, pz)
	return cost
end

local function planRouteToPoint(squad: Squad, px: number, pz: number): boolean
	local endNode, qx, qz = pointRoute(squad, px, pz)
	if endNode == nil then
		squad.waypoints = { { x = qx, z = qz } }
		squad.moving = dist(squad.x, squad.z, qx, qz) > 0.01
		if not squad.moving then
			squad.waypoints = {}
		end
		return true
	end
	return planRoute(squad, endNode, qx, qz)
end

local function clampToArena(x: number, z: number): (number, number)
	local h = MapConfig.halfSize - 4
	return math.clamp(x, -h, h), math.clamp(z, -h, h)
end

-- Fan position next to the commander, tied to the nearest allowed road node.
local function followPoint(sim: Sim, squad: Squad): (string, number, number)
	local seat = sim.seats[squad.seat]
	local cx, cz = seat.commanderX, seat.commanderZ
	local nodeId = Graph.nearestNode(cx, cz, squad.seat)
	local node = MapConfig.node(nodeId)
	local toNodeX, toNodeZ = node.x - cx, node.z - cz
	local angle
	if toNodeX * toNodeX + toNodeZ * toNodeZ < 1 then
		local fx, fz = MapConfig.forwardOfSeat(squad.seat)
		angle = math.atan2(-fz, -fx)
	else
		angle = math.atan2(toNodeZ, toNodeX)
	end
	angle += (squad.slot - 2) * 0.8
	local px = cx + math.cos(angle) * RulesConfig.followFanRadius
	local pz = cz + math.sin(angle) * RulesConfig.followFanRadius
	local dx, dz = px - node.x, pz - node.z
	local d = math.sqrt(dx * dx + dz * dz)
	if d > RulesConfig.followMaxOffset then
		px = node.x + dx / d * RulesConfig.followMaxOffset
		pz = node.z + dz / d * RulesConfig.followMaxOffset
	end
	px, pz = clampToArena(px, pz)
	return nodeId, px, pz
end

local function currentGoal(squad: Squad): (number, number)
	local last = squad.waypoints[#squad.waypoints]
	if last then
		return last.x, last.z
	end
	return squad.x, squad.z
end

local function isCarrier(sim: Sim, squad: Squad): boolean
	local cargo = sim.cargo
	return cargo ~= nil and cargo.carrier == squad.id
end
MatchSim.isCarrier = isCarrier

local function moveSquad(sim: Sim, squad: Squad)
	local speed = RulesConfig.units[squad.unitType].speed
	if isCarrier(sim, squad) then
		speed *= RulesConfig.carrierSpeedFactor
	end
	local budget = speed * TICK
	while budget > 1e-6 and #squad.waypoints > 0 do
		local wp = squad.waypoints[1]
		local dx, dz = wp.x - squad.x, wp.z - squad.z
		local d = math.sqrt(dx * dx + dz * dz)
		if d > 1e-6 then
			squad.faceX, squad.faceZ = dx / d, dz / d
		end
		if d <= budget then
			squad.x, squad.z = wp.x, wp.z
			budget -= d
			if wp.node then
				squad.lastNode = wp.node
			end
			table.remove(squad.waypoints, 1)
		else
			squad.x += dx / d * budget
			squad.z += dz / d * budget
			budget = 0
		end
	end
	squad.moving = #squad.waypoints > 0
end

local function inSafeZone(x: number, z: number): boolean
	for _, baseId in MapConfig.baseIdBySeat do
		local base = MapConfig.node(baseId)
		if dist(x, z, base.x, base.z) <= MapConfig.baseSafeRadius then
			return true
		end
	end
	return false
end
MatchSim.inSafeZone = inSafeZone

-- Construction ----------------------------------------------------------------------

function MatchSim.new(params: Types.SimParams): Sim
	assert(#params.seats == 4, "a match has exactly four seats")
	local sim: Sim = {
		matchId = params.matchId,
		seed = params.seed,
		tick = 0,
		phase = "Running",
		seats = {},
		squads = {},
		squadById = {},
		squadOwner = {},
		beacons = {},
		beaconList = {},
		nextSquadId = 101,
		events = {},
		result = nil,
		cargo = nil,
		cargoCount = 0,
		recruitTicks = RulesConfig.recruitTicks,
	}
	for i, init in params.seats do
		local baseId = MapConfig.baseIdBySeat[i]
		local base = MapConfig.node(baseId)
		local seat: Seat = {
			seatId = i,
			mode = init.mode,
			userId = init.userId,
			name = init.name,
			side = init.side,
			baseId = baseId,
			score = 0,
			supplies = RulesConfig.startSupplies,
			recruit = nil,
			noForceTicks = 0,
			recoveryUsed = false,
			commanderX = base.x,
			commanderZ = base.z,
			stats = newStats(),
			recruitReplies = {},
			recruitReplyOrder = {},
		}
		table.insert(sim.seats, seat)
	end
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local isCenter = node.kind == "Center"
		local beacon: Beacon = {
			id = id,
			isCenter = isCenter,
			radius = node.radius,
			captureTicks = if isCenter then RulesConfig.centerCaptureTicks else RulesConfig.sideCaptureTicks,
			points = if isCenter then RulesConfig.centerBeaconPoints else RulesConfig.sideBeaconPoints,
			owner = nil,
			progressSeat = nil,
			progress = 0,
			status = if isCenter then "Locked" else "Neutral",
			scoring = false,
		}
		sim.beacons[id] = beacon
		table.insert(sim.beaconList, beacon)
	end
	-- Every camp starts with one free squad of guards.
	for _, seat in sim.seats do
		spawnSquad(sim, seat, RulesConfig.startUnit, 1)
	end
	return sim
end

-- Commands (shared by humans and bots) ------------------------------------------

local VALID_ORDERS = { MoveTo = true, Follow = true, ReturnBase = true }

function MatchSim.isValidTarget(seatId: number, targetId: string): boolean
	return MapConfig.isBeacon(targetId) or targetId == MapConfig.baseIdBySeat[seatId]
end

-- The cargo marker is a target while it lies on the ground or is carried by another side.
-- (A tap on your own carrier only selects its card on the client.)
function MatchSim.cargoTargetable(sim: Sim, seatId: number): boolean
	local cargo = sim.cargo
	if not cargo then
		return false
	end
	if cargo.carrier then
		local carrier = sim.squadById[cargo.carrier]
		return carrier ~= nil and carrier.seat ~= seatId
	end
	return true
end

function MatchSim.issueOrder(
	sim: Sim,
	seatId: number,
	squadIds: { number },
	kind: Types.OrderKind,
	targetId: string?
): (boolean, string?)
	if sim.phase ~= "Running" then
		return false, "phase"
	end
	local seat = sim.seats[seatId]
	if not seat then
		return false, "badRequest"
	end
	if not VALID_ORDERS[kind] then
		return false, "badKind"
	end
	if #squadIds < 1 or #squadIds > RulesConfig.maxSquads then
		return false, "noSquads"
	end
	local list: { Squad } = {}
	local seen: { [number]: boolean } = {}
	for _, id in squadIds do
		if sim.squadOwner[id] ~= seatId then
			return false, "notOwner"
		end
		local squad = sim.squadById[id]
		if squad and squad.alive and not seen[id] then
			seen[id] = true
			table.insert(list, squad)
		end
	end
	if #list == 0 then
		return false, "noSquads"
	end

	local toCargo = kind == "MoveTo" and targetId == RulesConfig.cargoTargetId
	if toCargo then
		if not MatchSim.cargoTargetable(sim, seatId) then
			return false, "badTarget"
		end
	elseif kind == "MoveTo" then
		if type(targetId) ~= "string" or not MatchSim.isValidTarget(seatId, targetId) then
			return false, "badTarget"
		end
		if targetId == seat.baseId then
			kind = "ReturnBase"
		end
	end

	local changed = false
	for _, squad in list do
		local oldMode, oldTarget = squad.mode, squad.targetNode
		if toCargo then
			-- Goes to the cargo's current position; does not chase a moving carrier.
			local cargo = sim.cargo :: Types.Cargo
			if planRouteToPoint(squad, cargo.x, cargo.z) then
				squad.mode = "MoveTo"
				squad.targetNode = RulesConfig.cargoTargetId
			end
		elseif kind == "MoveTo" then
			local dest = targetId :: string
			local node = MapConfig.node(dest)
			local ox, oz = MapConfig.slotOffset(dest, seatId, squad.slot)
			if planRoute(squad, dest, node.x + ox, node.z + oz) then
				squad.mode = "MoveTo"
				squad.targetNode = dest
			end
		elseif kind == "ReturnBase" then
			local node = MapConfig.node(seat.baseId)
			local ox, oz = MapConfig.slotOffset(seat.baseId, seatId, squad.slot)
			if planRoute(squad, seat.baseId, node.x + ox, node.z + oz) then
				squad.mode = "ReturnBase"
				squad.targetNode = seat.baseId
			end
		else -- Follow
			local nodeId, px, pz = followPoint(sim, squad)
			if planRoute(squad, nodeId, px, pz) then
				squad.mode = "Follow"
				squad.targetNode = nodeId
				squad.followRepathTick = sim.tick + RulesConfig.followRepathTicks
			end
		end
		if squad.mode ~= oldMode or squad.targetNode ~= oldTarget then
			changed = true
		end
	end
	if changed then
		markUseful(sim, seat)
	end
	return true, nil
end

local function recruitInner(sim: Sim, seat: Seat, unitType: any, requestId: string): Types.CommandReply
	if sim.phase ~= "Running" then
		return { ok = false, err = "phase" }
	end
	if not RulesConfig.isUnitType(unitType) then
		return { ok = false, err = "badRequest" }
	end
	if seat.recruit then
		return { ok = false, err = "busy" }
	end
	if forceCount(sim, seat) >= RulesConfig.maxSquads then
		return { ok = false, err = "limit" }
	end
	local stats = RulesConfig.units[unitType :: UnitType]
	if seat.supplies < stats.cost then
		return { ok = false, err = "supplies" }
	end
	local slot = freeSlot(sim, seat)
	if not slot then
		return { ok = false, err = "limit" }
	end
	seat.supplies -= stats.cost
	seat.recruit = {
		unitType = unitType :: UnitType,
		readyTick = sim.tick + sim.recruitTicks,
		slot = slot,
		requestId = requestId,
	}
	seat.noForceTicks = 0
	seat.stats.recruits += 1
	markUseful(sim, seat)
	return { ok = true, err = nil }
end

-- Idempotent per requestId: a repeated request returns the first answer and is not charged twice.
function MatchSim.recruit(sim: Sim, seatId: number, unitType: any, requestId: string): (boolean, string?)
	local seat = sim.seats[seatId]
	if not seat then
		return false, "badRequest"
	end
	local cached = seat.recruitReplies[requestId]
	if cached then
		return cached.ok, cached.err
	end
	local reply = recruitInner(sim, seat, unitType, requestId)
	seat.recruitReplies[requestId] = reply
	table.insert(seat.recruitReplyOrder, requestId)
	if #seat.recruitReplyOrder > MAX_REPLIES then
		local old = table.remove(seat.recruitReplyOrder, 1)
		if old then
			seat.recruitReplies[old] = nil
		end
	end
	return reply.ok, reply.err
end

-- The arena server feeds the validated avatar position here before every step.
function MatchSim.setCommander(sim: Sim, seatId: number, x: number, z: number)
	local seat = sim.seats[seatId]
	if seat then
		seat.commanderX, seat.commanderZ = clampToArena(x, z)
	end
end

function MatchSim.setSeatMode(sim: Sim, seatId: number, mode: Types.SeatMode)
	local seat = sim.seats[seatId]
	if seat then
		seat.mode = mode
	end
end

function MatchSim.recruitState(sim: Sim, seatId: number): (boolean, string?)
	-- Same checks as recruiting, without a type: for the HUD and the bots.
	local seat = sim.seats[seatId]
	if sim.phase ~= "Running" then
		return false, "phase"
	end
	if seat.recruit then
		return false, "busy"
	end
	if forceCount(sim, seat) >= RulesConfig.maxSquads then
		return false, "limit"
	end
	return true, nil
end

function MatchSim.forceCount(sim: Sim, seatId: number): number
	return forceCount(sim, sim.seats[seatId])
end

-- Step -----------------------------------------------------------------------------

local function stepRecruits(sim: Sim)
	for _, seat in sim.seats do
		local recruit = seat.recruit
		if recruit and sim.tick >= recruit.readyTick then
			seat.recruit = nil
			spawnSquad(sim, seat, recruit.unitType, recruit.slot)
		end
		if not seat.recoveryUsed and seat.noForceTicks >= RulesConfig.recoveryTicks then
			local slot = freeSlot(sim, seat)
			if slot and forceCount(sim, seat) == 0 then
				seat.recoveryUsed = true
				seat.noForceTicks = 0
				spawnSquad(sim, seat, RulesConfig.startUnit, slot)
				emit(sim, { kind = "recovery", seat = seat.seatId, tick = sim.tick })
			end
		end
	end
end

local function stepMovement(sim: Sim)
	for _, squad in sim.squads do
		if squad.mode == "Follow" and sim.tick >= squad.followRepathTick then
			squad.followRepathTick = sim.tick + RulesConfig.followRepathTicks
			local nodeId, px, pz = followPoint(sim, squad)
			local gx, gz = currentGoal(squad)
			if nodeId ~= squad.targetNode or dist(gx, gz, px, pz) > 1.5 then
				if planRoute(squad, nodeId, px, pz) then
					squad.targetNode = nodeId
				end
			end
		end
		moveSquad(sim, squad)
	end
end

type Attack = { attacker: Squad, target: Squad, damage: number }

local function stepCombat(sim: Sim)
	local attacks: { Attack } = {}
	-- Snapshot of who is in a safe circle, taken before any damage.
	local safe: { [number]: boolean } = {}
	for _, squad in sim.squads do
		safe[squad.id] = inSafeZone(squad.x, squad.z)
		if squad.cooldown > 0 then
			squad.cooldown -= 1
		end
	end
	for _, attacker in sim.squads do
		if attacker.cooldown <= 0 and not safe[attacker.id] then
			local stats = RulesConfig.units[attacker.unitType]
			local best: Squad? = nil
			local bestD = INF
			for _, target in sim.squads do
				if target.seat ~= attacker.seat and not safe[target.id] then
					local d = dist(attacker.x, attacker.z, target.x, target.z)
					-- Nearest enemy in range; equal distance -> lower id (list is id-sorted).
					if d <= stats.range and d < bestD then
						best = target
						bestD = d
					end
				end
			end
			if best then
				local damage = stats.damage
				if stats.counters == best.unitType then
					damage *= RulesConfig.counterMultiplier
				end
				table.insert(attacks, { attacker = attacker, target = best, damage = damage })
				attacker.cooldown = RulesConfig.attackCooldownTicks
			end
		end
	end
	-- Apply simultaneously: two squads may destroy each other.
	for _, attack in attacks do
		attack.target.hp = math.max(0, attack.target.hp - attack.damage)
		emit(sim, {
			kind = "attack",
			a = attack.attacker.id,
			b = attack.target.id,
			amount = attack.damage,
			tick = sim.tick,
		})
	end
	local survivors: { Squad } = {}
	for _, squad in sim.squads do
		if squad.hp <= 0 then
			local cargo = sim.cargo
			if cargo and cargo.carrier == squad.id then
				-- The cargo falls next to the fallen carrier, snapped onto its road segment.
				local _, _, qx, qz = Graph.nearestEdgePoint(squad.x, squad.z, nil)
				cargo.carrier = nil
				cargo.x, cargo.z = qx, qz
				cargo.pickupSeat = nil
				cargo.pickupProgress = 0
				cargo.lockedUntil = sim.tick + RulesConfig.cargoDropLockTicks
				emit(sim, { kind = "cargoDrop", a = squad.id, seat = squad.seat, tick = sim.tick })
			end
			squad.alive = false
			sim.squadById[squad.id] = nil
			emit(sim, { kind = "death", a = squad.id, seat = squad.seat, tick = sim.tick })
		else
			table.insert(survivors, squad)
		end
	end
	sim.squads = survivors
end

local function stepCargo(sim: Sim)
	local nextIndex = sim.cargoCount + 1
	local spawnTick = RulesConfig.cargoSpawnTicks[nextIndex]
	if spawnTick and sim.tick == spawnTick - RulesConfig.cargoWarningTicks then
		emit(sim, { kind = "cargoWarning", amount = nextIndex, tick = sim.tick })
	end
	if spawnTick and sim.tick >= spawnTick and sim.cargo == nil then
		local center = MapConfig.node("C")
		sim.cargoCount = nextIndex
		sim.cargo = {
			index = nextIndex,
			x = center.x,
			z = center.z,
			spawnTick = sim.tick,
			expireTick = sim.tick + RulesConfig.cargoLifetimeTicks,
			carrier = nil,
			pickupSeat = nil,
			pickupProgress = 0,
			lockedUntil = sim.tick,
		}
		emit(sim, { kind = "cargoSpawn", amount = nextIndex, node = "C", tick = sim.tick })
	end
	local cargo = sim.cargo
	if not cargo then
		return
	end
	-- Expiry wins over a delivery in the same tick.
	if sim.tick >= cargo.expireTick then
		sim.cargo = nil
		emit(sim, { kind = "cargoExpired", amount = cargo.index, tick = sim.tick })
		return
	end
	if cargo.carrier then
		local carrier = sim.squadById[cargo.carrier]
		if not carrier then
			cargo.carrier = nil -- defensive: drops are handled when the carrier falls
			return
		end
		cargo.x, cargo.z = carrier.x, carrier.z
		local seat = sim.seats[carrier.seat]
		local base = MapConfig.node(seat.baseId)
		if dist(carrier.x, carrier.z, base.x, base.z) <= MapConfig.baseSafeRadius then
			seat.supplies = math.min(RulesConfig.maxSupplies, seat.supplies + RulesConfig.cargoSupplies)
			seat.stats.deliveries += 1
			sim.cargo = nil
			emit(sim, {
				kind = "cargoDelivered",
				a = carrier.id,
				seat = seat.seatId,
				amount = RulesConfig.cargoSupplies,
				tick = sim.tick,
			})
		end
		return
	end
	if sim.tick < cargo.lockedUntil then
		return
	end
	-- Pickup: exactly one side inside the circle for a full second.
	local sides = 0
	local only: number? = nil
	local seen: { [number]: boolean } = {}
	for _, squad in sim.squads do
		if not seen[squad.seat] and dist(squad.x, squad.z, cargo.x, cargo.z) <= RulesConfig.cargoPickupRadius then
			seen[squad.seat] = true
			sides += 1
			only = squad.seat
		end
	end
	if sides ~= 1 then
		cargo.pickupSeat = nil
		cargo.pickupProgress = 0
		return
	end
	if cargo.pickupSeat ~= only then
		cargo.pickupSeat = only
		cargo.pickupProgress = 0
	end
	cargo.pickupProgress += 1
	if cargo.pickupProgress >= RulesConfig.cargoPickupTicks then
		-- The nearest squad of that side carries it; ties go to the lower id (list order).
		local best: Squad? = nil
		local bestD = INF
		for _, squad in sim.squads do
			if squad.seat == only then
				local d = dist(squad.x, squad.z, cargo.x, cargo.z)
				if d < bestD then
					best, bestD = squad, d
				end
			end
		end
		if best then
			cargo.carrier = best.id
			cargo.pickupSeat = nil
			cargo.pickupProgress = 0
			sim.seats[best.seat].stats.pickups += 1
			emit(sim, { kind = "cargoPickup", a = best.id, seat = best.seat, tick = sim.tick })
		end
	end
end

local function stepBeacons(sim: Sim)
	-- The center opens at 1:30 (tick 900); capture progress counts from the next tick,
	-- so a full 6 s capture completes at 1:36 exactly.
	local centerLocked = sim.tick <= RulesConfig.centerOpenTick
	if sim.tick == RulesConfig.centerOpenTick then
		emit(sim, { kind = "centerOpen", node = "C", tick = sim.tick })
	end
	for _, beacon in sim.beaconList do
		if beacon.isCenter and centerLocked then
			beacon.status = "Locked"
			beacon.progress = 0
			beacon.progressSeat = nil
			beacon.scoring = false
			continue
		end
		local node = MapConfig.node(beacon.id)
		local present: { [number]: boolean } = {}
		local sides = 0
		local only: number? = nil
		for _, squad in sim.squads do
			if not present[squad.seat] and dist(squad.x, squad.z, node.x, node.z) <= beacon.radius then
				present[squad.seat] = true
				sides += 1
				only = squad.seat
			end
		end
		if sides >= 2 then
			beacon.status = "Contested"
			beacon.progress = 0
			beacon.progressSeat = nil
			beacon.scoring = false
		elseif sides == 1 and only ~= beacon.owner then
			local challenger = only :: number
			if beacon.progressSeat ~= challenger then
				beacon.progressSeat = challenger
				beacon.progress = 0
			end
			beacon.progress += 1
			beacon.status = "Capturing"
			beacon.scoring = false -- the previous owner is paused while being captured
			if beacon.progress >= beacon.captureTicks then
				beacon.owner = challenger
				beacon.progress = 0
				beacon.progressSeat = nil
				beacon.status = "Owned"
				beacon.scoring = true
				sim.seats[challenger].stats.captures += 1
				emit(sim, { kind = "capture", seat = challenger, node = beacon.id, tick = sim.tick })
			end
		else
			-- Empty, or only the owner's squads: the flag stays and keeps paying.
			beacon.progress = 0
			beacon.progressSeat = nil
			beacon.status = if beacon.owner then "Owned" else "Neutral"
			beacon.scoring = beacon.owner ~= nil
		end
	end
end

local function stepPayout(sim: Sim)
	if sim.tick % RulesConfig.payoutIntervalTicks ~= 0 then
		return
	end
	local sideCount = { 0, 0, 0, 0 }
	for _, seat in sim.seats do
		seat.supplies = math.min(RulesConfig.maxSupplies, seat.supplies + RulesConfig.suppliesPerPayout)
	end
	for _, beacon in sim.beaconList do
		local owner = beacon.owner
		if owner and beacon.scoring then
			local seat = sim.seats[owner]
			seat.score += beacon.points
			if beacon.isCenter then
				seat.stats.centerPayouts += 1
				seat.stats.centerPoints += beacon.points
			else
				seat.stats.sidePoints += beacon.points
				sideCount[owner] += 1
			end
		end
	end
	for i, seat in sim.seats do
		seat.stats.sideBeaconsLastPayout = sideCount[i]
	end
	emit(sim, { kind = "payout", tick = sim.tick })
end

local function stepBookkeeping(sim: Sim)
	for _, seat in sim.seats do
		if seat.mode == "Human" then
			seat.stats.controlTicks += 1
		end
		if not seat.recoveryUsed and forceCount(sim, seat) == 0 then
			seat.noForceTicks += 1
		else
			seat.noForceTicks = 0
		end
	end
	if sim.tick == RulesConfig.lastMinuteTick then
		emit(sim, { kind = "lastMinute", tick = sim.tick })
	end
end

function MatchSim.step(sim: Sim)
	if sim.phase ~= "Running" then
		return
	end
	sim.tick += 1
	stepRecruits(sim)
	stepMovement(sim)
	stepCombat(sim)
	stepCargo(sim)
	stepBeacons(sim)
	stepPayout(sim)
	stepBookkeeping(sim)
	if sim.tick >= RulesConfig.matchTicks then
		sim.phase = "Finished"
		for _, seat in sim.seats do
			seat.recruit = nil -- the order book closes with the match
		end
		sim.cargo = nil -- cargo and its markers disappear with the match
		sim.result = Ranking.compute(sim.seats, sim.tick)
		emit(sim, { kind = "finished", tick = sim.tick })
	end
end

function MatchSim.drainEvents(sim: Sim): { Types.SimEvent }
	local events = sim.events
	sim.events = {}
	return events
end

-- Network view -------------------------------------------------------------------

local function round1(v: number): number
	return math.floor(v * 10 + 0.5) / 10
end

function MatchSim.toNetState(sim: Sim): Types.NetState
	local seats: { Types.NetSeat } = {}
	for _, seat in sim.seats do
		local recruit = seat.recruit
		table.insert(seats, {
			seatId = seat.seatId,
			mode = seat.mode,
			userId = seat.userId,
			name = seat.name,
			side = seat.side,
			score = seat.score,
			supplies = seat.supplies,
			recruitType = if recruit then recruit.unitType else nil,
			recruitReadyTick = if recruit then recruit.readyTick else nil,
			recruitTotalTicks = sim.recruitTicks,
			recoveryUsed = seat.recoveryUsed,
		})
	end
	local squads: { Types.NetSquad } = {}
	for _, squad in sim.squads do
		table.insert(squads, {
			id = squad.id,
			seat = squad.seat,
			slot = squad.slot,
			unitType = squad.unitType,
			hp = round1(squad.hp),
			maxHp = squad.maxHp,
			x = round1(squad.x),
			z = round1(squad.z),
			fx = round1(squad.faceX * 10) / 10,
			fz = round1(squad.faceZ * 10) / 10,
			mode = squad.mode,
			target = squad.targetNode,
			moving = squad.moving,
		})
	end
	local beacons: { Types.NetBeacon } = {}
	for _, beacon in sim.beaconList do
		table.insert(beacons, {
			id = beacon.id,
			owner = beacon.owner,
			status = beacon.status,
			progress = beacon.progress / beacon.captureTicks,
			progressSeat = beacon.progressSeat,
			scoring = beacon.scoring,
		})
	end
	return {
		matchId = sim.matchId,
		tick = sim.tick,
		phase = sim.phase,
		seats = seats,
		squads = squads,
		beacons = beacons,
		cargo = if sim.cargo
			then {
				index = sim.cargo.index,
				x = round1(sim.cargo.x),
				z = round1(sim.cargo.z),
				expireTick = sim.cargo.expireTick,
				carrier = sim.cargo.carrier,
				pickupSeat = sim.cargo.pickupSeat,
				pickupProgress = sim.cargo.pickupProgress / RulesConfig.cargoPickupTicks,
				lockedUntil = sim.cargo.lockedUntil,
			}
			else nil,
	}
end

return MatchSim
