--!strict
-- Authoritative GENERALS CONQUEST match simulation (strategy layer). Pure Luau: no Roblox
-- APIs, so the same code runs on the arena server, in the client tutorial and in the
-- headless tests (tests/run.luau).
--
-- Fixed step of 0.1 s. Order inside one step:
--   1. construction, training queues and research
--   2. workers (find work, walk, gather, carry home)
--   3. squads (orders, engagement, movement)
--   4. combat: pick attacks from one snapshot, apply all damage at once, remove the fallen
--      (a fallen Town Hall eliminates its seat)
--   5. cargo, beacons, payouts (gold + influence every 10 s)
--   6. bookkeeping (population), finish when the mode's clock runs out or one side is left
-- A mode (Shared/ModeConfig) may put seats into teams (2 v 2): allies never fight each other,
-- share beacons and win or lose together.
-- Every seat has a hero. A human may drive it (the avatar's position comes in through
-- setCommander) or let it act on its own; bots' heroes always act on their own (the smart
-- hero: see stepSmartHeroes).
-- Humans and bots use the same command functions (issueOrder, build, train, research,
-- setGoldWorkers).

local Types = require("../Types")
local RulesConfig = require("../RulesConfig")
local MapConfig = require("../MapConfig")
local ModeConfig = require("../ModeConfig")
local Grid = require("./Grid")
local WorldGen = require("./WorldGen")
local Placement = require("./Placement")
local Ranking = require("./Ranking")

type Unit = Types.Unit
type Worker = Types.Worker
type Building = Types.Building
type Seat = Types.Seat
type Beacon = Types.Beacon
type Point = Types.Point
type UnitType = Types.UnitType
type World = Types.World
type CommandReply = Types.CommandReply
type Camp = Types.Camp

export type Sim = {
	matchId: string,
	seed: number,
	tick: number,
	phase: Types.SimPhase,
	world: World,
	seats: { Seat },
	units: { Unit }, -- alive squads, ascending id
	unitById: { [number]: Unit },
	workers: { Worker },
	workerById: { [number]: Worker },
	buildings: { Building },
	buildingById: { [number]: Building },
	heroById: { [number]: Types.Hero },
	owner: { [number]: number }, -- every entity id ever issued -> seat
	nextId: number,
	beacons: { [string]: Beacon },
	beaconList: { Beacon },
	mineById: { [number]: Types.Mine },
	mineWorkers: { [number]: number },
	treeReserve: { [number]: number },
	cutThisTick: { number },
	goneTrees: { number },
	events: { Types.SimEvent },
	result: Types.MatchResult?,
	timeline: Types.Timeline,
	cargo: Types.Cargo?,
	cargoCount: number,
	speed: number, -- construction / training speed (tutorial: faster)
	blockRev: number, -- grows whenever a building appears or disappears
	searches: number, -- path searches left this tick (spread over ticks, see takeSearch)
	space: Space, -- squads, workers and buildings by bucket, rebuilt every tick
	camps: { Camp },
	campById: { [number]: Camp },
	pathCache: { [number]: { Point } }, -- long order paths by (coarse start, goal cell)
	pathCacheRev: number, -- blockRev the cache was made for
	pathCacheSize: number,
	mode: ModeConfig.Mode,
	teamOf: { [number]: number }, -- seat -> team (FFA: every seat its own team)
	matchTicks: number,
	lastMinuteTick: number,
	map: string, -- MapConfig key (MapConfig.use(sim.map) before touching map data)
	centerOpenTick: number,
	custom: ModeConfig.CustomSettings?, -- custom game settings
}

-- Spatial buckets (RulesConfig.bucketSize studs): a search for targets near a point looks at
-- the few buckets around it instead of every squad, worker and building on the map.
export type Space = {
	units: { [number]: { Unit } },
	workers: { [number]: { Worker } },
	buildings: { [number]: { Building } },
}

export type OrderTarget = {
	id: string?, -- beacon id, own base id or "CARGO"
	x: number?,
	z: number?,
	building: number?,
	camp: number?, -- neutral camp id (Attack)
	unit: number?, -- stage 9t: an enemy squad, worker or general to hunt down (Attack)
	queued: boolean?, -- Shift: walk there after the current order (MoveTo only)
}

local MatchSim = {}

local INF = math.huge
local BUCKET = RulesConfig.bucketSize
local BUCKETS = math.ceil(MapConfig.arenaSize / BUCKET) + 1
-- Squads move up to ~2 studs a tick after the buckets are filled: searches look a bit wider.
local SPACE_MARGIN = 4
local livingFoe: (sim: any, seatId: number, id: number) -> (number?, number?)
local BUILDING_REACH = 14 -- a building is filed by its center; its corners reach this far
local TICK = RulesConfig.tickSeconds
local TIMELINE_EVERY = 10 * RulesConfig.ticksPerSecond -- the summary graphs: a point every 10 s
local MAX_REPLIES = 48
local MAX_ORDER_UNITS = 40

local function dist(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = ax - bx, az - bz
	return math.sqrt(dx * dx + dz * dz)
end

-- Spatial buckets -------------------------------------------------------------------------------

local function bucketCoord(v: number): number
	return math.clamp(math.floor((v + MapConfig.halfSize) / BUCKET), 0, BUCKETS - 1)
end

local function file<T>(index: { [number]: { T } }, x: number, z: number, item: T)
	local key = bucketCoord(x) * BUCKETS + bucketCoord(z) + 1
	local list = index[key]
	if not list then
		list = {}
		index[key] = list
	end
	table.insert(list, item)
end

local function newSpace(): Space
	return { units = {}, workers = {}, buildings = {} }
end

-- Refiles everything (once a tick). Lists are kept and cleared, so no garbage piles up.
local function indexSpace(sim: Sim)
	local space = sim.space
	for _, list in space.units do
		table.clear(list)
	end
	for _, list in space.workers do
		table.clear(list)
	end
	for _, list in space.buildings do
		table.clear(list)
	end
	for _, u in sim.units do
		file(space.units, u.x, u.z, u)
	end
	for _, w in sim.workers do
		file(space.workers, w.x, w.z, w)
	end
	for _, b in sim.buildings do
		file(space.buildings, b.x, b.z, b)
	end
end

-- Everything filed within `radius` (plus a margin) of a point, into `out` (cleared first).
-- Bucket order, then filing order: deterministic.
local function near<T>(index: { [number]: { T } }, x: number, z: number, radius: number, out: { T }): { T }
	table.clear(out)
	local r = radius + SPACE_MARGIN
	local x0, x1 = bucketCoord(x - r), bucketCoord(x + r)
	local z0, z1 = bucketCoord(z - r), bucketCoord(z + r)
	for bx = x0, x1 do
		for bz = z0, z1 do
			local list = index[bx * BUCKETS + bz + 1]
			if list then
				for _, item in list do
					table.insert(out, item)
				end
			end
		end
	end
	return out
end

-- Scratch lists for `near` (one per caller kind, never nested).
local nearUnits: { Unit } = {}
local nearWorkers: { Worker } = {}
local nearBuildings: { Building } = {}
local nearUnits2: { Unit } = {}

-- Enemies: different teams. Anything without a team (neutral camps, seat 0) is everyone's enemy.
local function foe(sim: Sim, a: number, b: number): boolean
	if a == b then
		return false
	end
	local ta, tb = sim.teamOf[a], sim.teamOf[b]
	return ta == nil or tb == nil or ta ~= tb
end

local function emit(sim: Sim, event: Types.SimEvent)
	table.insert(sim.events, event)
end

-- The numbers of a seat that quests and the career count (the human's own part, see ownStats).
local OWN_STATS = {
	"captures",
	"deliveries",
	"gathered",
	"kills",
	"razed",
	"built",
	"goldGathered",
	"heroKills",
	"townHalls",
	"camps",
	"upgrades3",
	"masteryGuard",
	"masteryRanger",
	"masteryRider",
	"masteryRam",
	"masteryHero",
}

local function ownSnapshot(seat: Seat): { [string]: number }
	local stats = seat.stats :: any
	local s = { score = seat.score }
	for _, key in OWN_STATS do
		s[key] = stats[key]
	end
	return s
end

local function newStats(): Types.SeatStats
	return {
		captures = 0,
		centerPoints = 0,
		sidePoints = 0,
		centerPayouts = 0,
		sideBeaconsLastPayout = 0,
		gathered = 0,
		built = 0,
		trained = 0,
		kills = 0,
		razed = 0,
		deliveries = 0,
		pickups = 0,
		usefulOrders = 0,
		usefulMinutes = {},
		controlTicks = 0,
		goldGathered = 0,
		heroKills = 0,
		townHalls = 0,
		camps = 0,
		upgrades3 = 0,
		heroManualTicks = 0,
		masteryGuard = 0,
		masteryRanger = 0,
		masteryRider = 0,
		masteryRam = 0,
		masteryHero = 0,
	}
end

local function markUseful(sim: Sim, seat: Seat)
	seat.stats.usefulOrders += 1
	seat.stats.usefulMinutes[math.floor(sim.tick / 600)] = true
end

local function newId(sim: Sim, seatId: number): number
	local id = sim.nextId
	sim.nextId += 1
	sim.owner[id] = seatId
	return id
end

local function clampToArena(x: number, z: number): (number, number)
	local h = MapConfig.halfSize - MapConfig.cellSize * 1.5
	return math.clamp(x, -h, h), math.clamp(z, -h, h)
end

-- Upgrades ------------------------------------------------------------------------------

local function weaponsMult(seat: Seat): number
	if seat.upgrades.Weapons2 then
		return RulesConfig.effects.weapons2
	elseif seat.upgrades.Weapons1 then
		return RulesConfig.effects.weapons1
	end
	return 1
end

local function armorMult(seat: Seat): number
	if seat.upgrades.Armor2 then
		return RulesConfig.effects.armor2
	elseif seat.upgrades.Armor1 then
		return RulesConfig.effects.armor1
	end
	return 1
end

local function heroDamage(seat: Seat): number
	local mult = if seat.upgrades.HeroSword2
		then RulesConfig.effects.heroSword2
		elseif seat.upgrades.HeroSword1 then RulesConfig.effects.heroSword1
		else 1
	return RulesConfig.hero.damage * mult
end

local function heroArmor(seat: Seat): number
	if seat.upgrades.HeroArmor2 then
		return RulesConfig.effects.heroArmor2
	elseif seat.upgrades.HeroArmor1 then
		return RulesConfig.effects.heroArmor1
	end
	return 1
end

local function heroMaxHp(seat: Seat): number
	local mult = if seat.upgrades.HeroVitality2
		then RulesConfig.effects.heroVitality2
		elseif seat.upgrades.HeroVitality1 then RulesConfig.effects.heroVitality1
		else 1
	return RulesConfig.hero.maxHp * mult
end

-- Grid occupancy -------------------------------------------------------------------------

local function setOcc(sim: Sim, b: Building, value: number)
	for z = b.cz, b.cz + b.size - 1 do
		for x = b.cx, b.cx + b.size - 1 do
			sim.world.occ[MapConfig.index(x, z)] = value
		end
	end
	sim.blockRev += 1
end

-- Path searches are the heaviest work of a tick. When many squads or workers need a new
-- path at the same moment (a camp razed, a faction eliminated, a big fight over), the
-- searches are spread over the next ticks instead of stalling the server for seconds.
-- Player and bot orders are never delayed: only the automatic re-planning is.
local function takeSearch(sim: Sim): boolean
	if sim.searches > 0 then
		sim.searches -= 1
		return true
	end
	return false
end

-- Moves an entity standing on a blocked cell to the nearest free one.
local function unstick(sim: Sim, e: { x: number, z: number, path: { Point }, pathRev: number })
	if Grid.walkableAt(sim.world, e.x, e.z) then
		return
	end
	local cx, cz = MapConfig.cellOf(e.x, e.z)
	local nx, nz = Grid.nearestWalkable(sim.world, cx, cz, 10)
	if nx and nz then
		e.x, e.z = MapConfig.cellCenter(nx, nz)
	end
	e.path = {}
	e.pathRev = -1
end

-- Free cell next to a building, on the side facing (towardX, towardZ).
local function exitPoint(sim: Sim, b: Building, towardX: number, towardZ: number): (number, number)
	local dx, dz = towardX - b.x, towardZ - b.z
	local d = math.sqrt(dx * dx + dz * dz)
	if d < 1e-6 then
		dx, dz, d = 0, 1, 1
	end
	local reach = b.size * MapConfig.cellSize / 2 + 3
	local px, pz = b.x + dx / d * reach, b.z + dz / d * reach
	local cx, cz = MapConfig.cellOf(px, pz)
	local nx, nz = Grid.nearestWalkable(sim.world, cx, cz, 10)
	if nx and nz then
		return MapConfig.cellCenter(nx, nz)
	end
	return px, pz
end

-- Buildings ------------------------------------------------------------------------------

-- Max health of a building: base, Masonry, level.
local function buildingMaxHp(seat: Seat, btype: Types.BuildingType, level: number): number
	local maxHp = RulesConfig.buildings[btype].maxHp * RulesConfig.levelEffects.hp[level]
	if seat.upgrades.Masonry then
		maxHp *= RulesConfig.effects.masonryHp
	end
	return maxHp
end

-- Sets a new max health and keeps the share of health the building had.
local function rescaleHp(b: Building, maxHp: number)
	local ratio = if b.maxHp > 0 then b.hp / b.maxHp else 1
	b.maxHp = maxHp
	b.hp = maxHp * ratio
end

local function addBuilding(
	sim: Sim,
	seat: Seat,
	btype: Types.BuildingType,
	cx: number,
	cz: number,
	built: boolean
): Building
	local stats = RulesConfig.buildings[btype]
	local x, z = MapConfig.rectCenter(cx, cz, stats.size)
	local maxHp = buildingMaxHp(seat, btype, 1)
	-- Rally point: in front of the building, towards the arena center.
	local rx, rz = 0, 0
	local d = dist(x, z, 0, 0)
	if d > 1 then
		local reach = stats.size * MapConfig.cellSize / 2 + 14
		rx, rz = x - x / d * reach, z - z / d * reach
	end
	local b: Building = {
		id = newId(sim, seat.seatId),
		seat = seat.seatId,
		btype = btype,
		cx = cx,
		cz = cz,
		size = stats.size,
		x = x,
		z = z,
		hp = if built then maxHp else math.max(1, maxHp * RulesConfig.foundationHpShare),
		maxHp = maxHp,
		alive = true,
		built = built,
		progress = if built then stats.buildTicks else 0,
		buildTicks = stats.buildTicks,
		queue = {},
		research = nil,
		researchLeft = 0,
		researchTotal = 0,
		cooldown = 0,
		rallyX = rx,
		rallyZ = rz,
		level = 1,
		upgradeLeft = 0,
		upgradeTotal = 0,
		repair = false,
		lastHitTick = -math.huge,
	}
	table.insert(sim.buildings, b)
	sim.buildingById[b.id] = b
	setOcc(sim, b, b.id)
	for _, u in sim.units do
		unstick(sim, u)
	end
	for _, w in sim.workers do
		unstick(sim, w)
	end
	return b
end
MatchSim.addBuilding = addBuilding -- tests and tools (the training's enemy watchtower)

local function removeBuilding(sim: Sim, b: Building)
	if not b.alive then
		return
	end
	b.alive = false
	sim.buildingById[b.id] = nil
	setOcc(sim, b, 0)
	b.queue = {}
end

-- Units and workers ------------------------------------------------------------------------

local function spawnUnit(sim: Sim, seat: Seat, unitType: UnitType, x: number, z: number, tier: number?): Unit
	local stats = RulesConfig.units[unitType]
	local t = tier or 0
	local maxHp = stats.maxHp * (1 + t * RulesConfig.levelEffects.unitBonus)
	local fx, fz = MapConfig.forwardOfSeat(seat.seatId)
	local u: Unit = {
		id = newId(sim, seat.seatId),
		seat = seat.seatId,
		unitType = unitType,
		hp = maxHp,
		maxHp = maxHp,
		alive = true,
		x = x,
		z = z,
		faceX = fx,
		faceZ = fz,
		path = {},
		mode = "Hold",
		goalX = x,
		goalZ = z,
		targetTag = "POINT",
		attackBuilding = nil,
		engage = nil,
		repathTick = 0,
		pathRev = sim.blockRev,
		cooldown = 0,
		moving = false,
		arrived = true,
		spawnTick = sim.tick,
		lastHitBy = nil,
		lastHitTick = -math.huge,
		kills = 0,
		rank = 0,
		tier = t,
		orders = {},
	}
	table.insert(sim.units, u)
	sim.unitById[u.id] = u
	emit(sim, { kind = "spawn", a = u.id, seat = seat.seatId, tick = sim.tick })
	return u
end
MatchSim.spawnUnit = spawnUnit -- tests and tools

local function countGoldJobs(sim: Sim, seatId: number): (number, number)
	local gold, total = 0, 0
	for _, w in sim.workers do
		if w.seat == seatId then
			total += 1
			if w.job == "Gold" then
				gold += 1
			end
		end
	end
	return gold, total
end

-- `job`: the one chosen when it was trained (stage 9k); the wanted number of gold workers
-- follows it, so the next rebalance keeps it at that job. Else the seat's split decides.
local function spawnWorker(sim: Sim, seat: Seat, x: number, z: number, job: string?): Worker
	local gold = countGoldJobs(sim, seat.seatId)
	if job == "Gold" then
		seat.goldWorkers = math.max(seat.goldWorkers, gold + 1)
	elseif job == "Wood" then
		seat.goldWorkers = math.min(seat.goldWorkers, gold)
	end
	local w: Worker = {
		id = newId(sim, seat.seatId),
		seat = seat.seatId,
		hp = RulesConfig.workerHp,
		alive = true,
		x = x,
		z = z,
		faceX = 0,
		faceZ = 1,
		path = {},
		state = "Idle",
		job = if gold < seat.goldWorkers then "Gold" else "Wood",
		carry = 0,
		carryType = nil,
		treeCell = nil,
		mineId = nil,
		timer = 0,
		retryTick = 0,
		fleeUntil = 0,
		repairId = nil,
		pathRev = sim.blockRev,
		moving = false,
	}
	table.insert(sim.workers, w)
	sim.workerById[w.id] = w
	emit(sim, { kind = "worker", a = w.id, seat = seat.seatId, tick = sim.tick })
	return w
end

local function releaseWork(sim: Sim, w: Worker)
	if w.treeCell then
		local n = sim.treeReserve[w.treeCell]
		if n then
			sim.treeReserve[w.treeCell] = if n > 1 then n - 1 else nil
		end
		w.treeCell = nil
	end
	if w.mineId then
		local n = sim.mineWorkers[w.mineId] or 0
		sim.mineWorkers[w.mineId] = math.max(0, n - 1)
		w.mineId = nil
	end
	w.repairId = nil
end

-- Workers mending a building go back to their work.
local function releaseRepairers(sim: Sim, b: Building)
	for _, w in sim.workers do
		if w.repairId == b.id then
			w.repairId = nil
			w.state = "Idle"
			w.path = {}
			w.moving = false
		end
	end
end

local function townHallOf(sim: Sim, seatId: number): Building?
	for _, b in sim.buildings do
		if b.seat == seatId and b.btype == "TownHall" and b.alive then
			return b
		end
	end
	return nil
end
MatchSim.townHallOf = townHallOf

-- Construction -----------------------------------------------------------------------------

function MatchSim.new(params: Types.SimParams): Sim
	local mode = ModeConfig.resolve(params.mode, params.custom)
	local custom = if mode.id == "custom" then ModeConfig.sanitizeCustom(params.custom) else nil
	-- the server picks one of the mode's maps (stage 7u); anything else falls back to its own
	local mapKey = if params.map and table.find(ModeConfig.mapsOf(mode), params.map) then params.map else mode.map
	local map = MapConfig.use(mapKey)
	assert(
		#params.seats == mode.seats and mode.seats == map.seats,
		string.format("%s on %s takes %d seats, got %d", mode.id, map.key, map.seats, #params.seats)
	)
	local world = WorldGen.generate(params.seed)
	local sim: Sim = {
		matchId = params.matchId,
		seed = params.seed,
		tick = 0,
		phase = "Running",
		world = world,
		seats = {},
		units = {},
		unitById = {},
		workers = {},
		workerById = {},
		buildings = {},
		buildingById = {},
		heroById = {},
		owner = {},
		nextId = 101,
		beacons = {},
		beaconList = {},
		mineById = {},
		mineWorkers = {},
		treeReserve = {},
		cutThisTick = {},
		goneTrees = {},
		events = {},
		result = nil,
		cargo = nil,
		cargoCount = 0,
		timeline = { every = TIMELINE_EVERY, ticks = {}, army = {}, gold = {}, score = {} },
		speed = 1,
		blockRev = 0,
		searches = RulesConfig.searchesPerTick,
		space = newSpace(),
		camps = {},
		campById = {},
		pathCache = {},
		pathCacheRev = -1,
		pathCacheSize = 0,
		mode = mode,
		teamOf = {},
		matchTicks = mode.matchTicks,
		lastMinuteTick = ModeConfig.lastMinuteTick(mode),
		map = map.key,
		centerOpenTick = map.centerOpenTick,
		custom = custom,
	}
	if custom and custom.fastBuild then
		sim.speed = 1.5
	end
	local startFactor = if custom and custom.richStart then 2 else 1
	for _, mine in world.mines do
		sim.mineById[mine.id] = mine
		sim.mineWorkers[mine.id] = 0
	end
	for i, init in params.seats do
		local base = MapConfig.node(MapConfig.baseIdBySeat[i])
		local fx, fz = MapConfig.forwardOfSeat(i) -- the hero starts in front of its Town Hall
		sim.teamOf[i] = ModeConfig.teamOf(mode, i)
		local seat: Seat = {
			seatId = i,
			team = sim.teamOf[i],
			giftReadyTick = 0,
			talkReadyTick = 0,
			signalReadyTick = 0,
			mode = init.mode,
			userId = init.userId,
			name = init.name,
			side = init.side,
			baseId = MapConfig.baseIdBySeat[i],
			score = 0,
			gold = RulesConfig.startGold * startFactor,
			wood = RulesConfig.startWood * startFactor,
			pop = 0,
			popCap = 0,
			goldWorkers = RulesConfig.startGoldWorkers,
			alive = true,
			eliminatedTick = nil,
			upgrades = {},
			commanderX = base.x + fx * 20,
			commanderZ = base.z + fz * 20,
			commanderFaceX = fx,
			commanderFaceZ = fz,
			hero = {
				id = 0,
				seat = i,
				hp = RulesConfig.hero.maxHp,
				maxHp = RulesConfig.hero.maxHp,
				alive = true,
				cooldown = 0,
				engage = nil,
				respawnTick = 0,
				lastHurtTick = 0,
				combo = 0,
				lastSwingTick = -1000,
				lastTarget = nil,
				task = nil,
				path = {},
				pathRev = 0,
				goalX = nil,
				goalZ = nil,
				stop = 3,
				retreating = false,
				searchTick = -1000,
			},
			hasHero = init.hero ~= false,
			heroAuto = init.heroAuto ~= false,
			stats = newStats(),
			notOwn = {},
			replies = {},
			replyOrder = {},
		}
		seat.notOwn = ownSnapshot(seat) -- all zero
		-- a bot from the first tick (a player who has not arrived yet, or a plain bot)
		seat.botFrom = if seat.mode ~= "Human" then ownSnapshot(seat) else nil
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
			gold = if isCenter then RulesConfig.centerBeaconGold else RulesConfig.sideBeaconGold,
			owner = nil,
			progressSeat = nil,
			progress = 0,
			status = if isCenter then "Locked" else "Neutral",
			scoring = false,
			level = 1,
			upgradeLeft = 0,
			upgradeTotal = 0,
			cooldown = 0,
			rear = ModeConfig.isRearBeacon(mode, id),
			rearTurn = false,
		}
		sim.beacons[id] = beacon
		table.insert(sim.beaconList, beacon)
	end
	-- Every camp: Town Hall, workers around it and one squad of guards in front.
	for _, seat in sim.seats do
		local th = MapConfig.townHalls[seat.seatId]
		local hall = addBuilding(sim, seat, "TownHall", th.cx, th.cz, true)
		for k = 1, RulesConfig.startWorkers do
			local angle = (k - 0.5) / RulesConfig.startWorkers * math.pi * 2
			local px, pz = hall.x + math.cos(angle) * 16, hall.z + math.sin(angle) * 16
			local cx, cz = MapConfig.cellOf(px, pz)
			local nx, nz = Grid.nearestWalkable(world, cx, cz, 6)
			if nx and nz then
				px, pz = MapConfig.cellCenter(nx, nz)
			end
			spawnWorker(sim, seat, px, pz)
		end
		local gx, gz = exitPoint(sim, hall, hall.rallyX, hall.rallyZ)
		spawnUnit(sim, seat, "Guard", gx, gz)
	end
	for _, seat in sim.seats do
		seat.hero.id = newId(sim, seat.seatId)
		sim.heroById[seat.hero.id] = seat.hero
	end
	-- Neutral camps at the old ruin of every sector (no owner: sim.owner stays empty for them).
	for _, lm in WorldGen.layout(params.seed).landmarks do
		local x, z = lm.x, lm.z
		local cx, cz = MapConfig.cellOf(x, z)
		local nx, nz = Grid.nearestWalkable(world, cx, cz, 6)
		if nx and nz then
			x, z = MapConfig.cellCenter(nx, nz)
		end
		local id = sim.nextId
		sim.nextId += 1
		local camp: Camp = {
			id = id,
			x = x,
			z = z,
			kind = "Gold",
			hp = RulesConfig.camp.maxHp,
			maxHp = RulesConfig.camp.maxHp,
			alive = true,
			cooldown = 0,
			respawnTick = 0,
			lastHitTick = -math.huge,
			round = 0,
			damageBy = {},
		}
		table.insert(sim.camps, camp)
		sim.campById[id] = camp
	end
	MatchSim.updatePopulation(sim)
	sim.events = {}
	return sim
end

-- Population --------------------------------------------------------------------------------

function MatchSim.updatePopulation(sim: Sim)
	local used = { 0, 0, 0, 0 }
	local cap = { 0, 0, 0, 0 }
	for _, w in sim.workers do
		used[w.seat] += RulesConfig.workerPop
	end
	for _, u in sim.units do
		used[u.seat] += RulesConfig.units[u.unitType].pop
	end
	for _, b in sim.buildings do
		for _, item in b.queue do
			local _, _, pop = RulesConfig.trainCost(item.kind)
			used[b.seat] += pop
		end
		if b.built then
			cap[b.seat] += RulesConfig.buildings[b.btype].popCap
			if b.btype == "House" then
				cap[b.seat] += (b.level - 1) * RulesConfig.levelEffects.housePop
			elseif b.btype == "TownHall" then
				cap[b.seat] += (b.level - 1) * RulesConfig.levelEffects.hallPop
			end
		end
	end
	for i, seat in sim.seats do
		seat.pop = used[i]
		seat.popCap = math.min(RulesConfig.maxPop, cap[i])
	end
end

-- Commands (shared by humans and bots) ------------------------------------------------------

local function remember(seat: Seat, requestId: string, reply: CommandReply)
	seat.replies[requestId] = reply
	table.insert(seat.replyOrder, requestId)
	if #seat.replyOrder > MAX_REPLIES then
		local old = table.remove(seat.replyOrder, 1)
		if old then
			seat.replies[old] = nil
		end
	end
end

local function commandSeat(sim: Sim, seatId: number): (Seat?, string?)
	if sim.phase ~= "Running" then
		return nil, "phase"
	end
	local seat = sim.seats[seatId]
	if not seat then
		return nil, "badRequest"
	end
	if not seat.alive then
		return nil, "eliminated"
	end
	return seat, nil
end

-- Spread offsets for a group heading to one point.
local function groupOffset(index: number, count: number): (number, number)
	if count <= 1 or index == 1 then
		return 0, 0
	end
	local ring = if index <= 7 then 1 else 2
	local first = if ring == 1 then 2 else 8
	local slots = if ring == 1 then 6 else 12
	local angle = (index - first) / slots * math.pi * 2
	local r = ring * 9
	return math.cos(angle) * r, math.sin(angle) * r
end

-- Long order paths are kept until a building appears or disappears: waves from a camp to the
-- same beacon (or back home) reuse the first squad's route when it starts in plain view.
local PATH_CACHE_LIMIT = 512
local PATH_CACHE_MIN_CELLS = 20

local function orderPath(sim: Sim, sx: number, sz: number, gx: number, gz: number): { Point }
	if sim.pathCacheRev ~= sim.blockRev then
		table.clear(sim.pathCache)
		sim.pathCacheSize = 0
		sim.pathCacheRev = sim.blockRev
	end
	local scx, scz = MapConfig.cellOf(sx, sz)
	local gcx, gcz = MapConfig.cellOf(gx, gz)
	if math.abs(scx - gcx) + math.abs(scz - gcz) < PATH_CACHE_MIN_CELLS then
		return Grid.findPath(sim.world, sx, sz, gx, gz)
	end
	local key = ((scx // 3) * 64 + scz // 3) * 16384 + gcz * MapConfig.gridSize + gcx
	local hit = sim.pathCache[key]
	if hit and #hit > 0 and Grid.lineClear(sim.world, sx, sz, hit[1].x, hit[1].z) then
		return table.clone(hit)
	end
	local path = Grid.findPath(sim.world, sx, sz, gx, gz)
	if #path > 0 and sim.pathCacheSize < PATH_CACHE_LIMIT then
		sim.pathCache[key] = table.clone(path)
		sim.pathCacheSize += 1
	end
	return path
end

local function setPath(sim: Sim, u: Unit, gx: number, gz: number)
	gx, gz = clampToArena(gx, gz)
	u.goalX, u.goalZ = gx, gz
	local path = orderPath(sim, u.x, u.z, gx, gz)
	u.path = path
	u.pathRev = sim.blockRev
	u.moving = #path > 0
	u.arrived = #path == 0
end

-- A group order needs one search, not one per squad: a squad standing near the group's
-- leader takes the leader's route and leaves it only for its own spot at the end, when that
-- spot is in plain view of the last turn. Otherwise it plans its own path.
local function setGroupPath(sim: Sim, u: Unit, gx: number, gz: number, lead: Unit?)
	if lead and lead ~= u and #lead.path > 1 and dist(u.x, u.z, lead.x, lead.z) <= 24 then
		local cgx, cgz = clampToArena(gx, gz)
		local route = lead.path
		local n = #route
		local turn, last = route[n - 1], route[n]
		local ex, ez = cgx, cgz
		if not Grid.lineClear(sim.world, turn.x, turn.z, cgx, cgz) and dist(last.x, last.z, cgx, cgz) < 12 then
			ex, ez = last.x, last.z -- the goal is a building: the leader's end point is as good
		end
		if
			Grid.lineClear(sim.world, u.x, u.z, route[1].x, route[1].z)
			and Grid.lineClear(sim.world, turn.x, turn.z, ex, ez)
		then
			local path = table.create(n)
			for i = 1, n - 1 do
				path[i] = { x = route[i].x, z = route[i].z }
			end
			path[n] = { x = ex, z = ez }
			u.goalX, u.goalZ = cgx, cgz
			u.path = path
			u.pathRev = sim.blockRev
			u.moving = true
			u.arrived = false
			return
		end
	end
	setPath(sim, u, gx, gz)
end

local function baseGoal(sim: Sim, seat: Seat, index: number, count: number): (number, number)
	local hall = townHallOf(sim, seat.seatId)
	local base = MapConfig.node(seat.baseId)
	local hx, hz = base.x, base.z
	if hall then
		hx, hz = exitPoint(sim, hall, hall.rallyX, hall.rallyZ)
	end
	local ox, oz = groupOffset(index, count)
	return hx + ox, hz + oz
end

function MatchSim.issueOrder(
	sim: Sim,
	seatId: number,
	unitIds: { number },
	kind: Types.OrderKind,
	target: OrderTarget?
): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	if kind ~= "MoveTo" and kind ~= "Follow" and kind ~= "ReturnBase" and kind ~= "Attack" and kind ~= "Hold" then
		return false, "badKind"
	end
	if #unitIds < 1 or #unitIds > MAX_ORDER_UNITS then
		return false, "noSquads"
	end
	local list: { Unit } = {}
	local seen: { [number]: boolean } = {}
	for _, id in unitIds do
		if sim.owner[id] ~= seatId then
			return false, "notOwner"
		end
		local u = sim.unitById[id]
		if u and u.alive and not seen[id] then
			seen[id] = true
			table.insert(list, u)
		end
	end
	if #list == 0 then
		return false, "noSquads"
	end
	local t: OrderTarget = target or ({} :: any)
	local gx, gz = 0, 0
	local tag = "POINT"
	local attackId: number? = nil
	if kind == "MoveTo" then
		if t.id == RulesConfig.cargoTargetId then
			local cargo = sim.cargo
			if not cargo or (cargo.carrier and sim.owner[cargo.carrier] == seatId) then
				return false, "badTarget"
			end
			gx, gz = cargo.x, cargo.z
			tag = "CARGO"
		elseif t.id == seat.baseId then
			kind = "ReturnBase"
		elseif t.id ~= nil then
			if not MapConfig.isBeacon(t.id) then
				return false, "badTarget"
			end
			local node = MapConfig.node(t.id)
			gx, gz = node.x, node.z
			tag = t.id
		elseif t.x ~= nil and t.z ~= nil then
			if t.x ~= t.x or t.z ~= t.z or math.abs(t.x) > MapConfig.halfSize or math.abs(t.z) > MapConfig.halfSize then
				return false, "badTarget"
			end
			gx, gz = t.x, t.z
		else
			return false, "badTarget"
		end
	elseif kind == "Attack" then
		if t.unit then
			-- stage 9t: the RTS focus fire: this enemy (squad, worker or general) until it falls
			local id = t.unit
			local x, z = livingFoe(sim, seatId, id)
			if not x or not z then
				return false, "badTarget"
			end
			gx, gz = x, z
			tag = "U"
			attackId = id
		elseif t.camp then
			local camp = sim.campById[t.camp]
			if not camp or not camp.alive then
				return false, "badTarget"
			end
			gx, gz = camp.x, camp.z
			tag = "N"
			attackId = camp.id
		else
			local b = if t.building then sim.buildingById[t.building] else nil
			if not b or not foe(sim, b.seat, seatId) then
				return false, "badTarget"
			end
			gx, gz = b.x, b.z
			tag = "B"
			attackId = b.id
		end
	end
	local count = #list
	-- Shift: squads busy with an order walk there afterwards; idle ones go at once.
	if t.queued and kind == "MoveTo" and tag ~= "CARGO" then
		local now: { Unit } = {}
		for index, u in list do
			local busy = not u.arrived or #u.orders > 0
			if busy then
				if #u.orders < 8 then
					local ox, oz = groupOffset(index, count)
					local qx, qz = clampToArena(gx + ox, gz + oz)
					table.insert(u.orders, { x = qx, z = qz, tag = tag })
				end
			else
				table.insert(now, u)
			end
		end
		list = now
		count = #list
	end
	local lead: Unit? = nil
	for index, u in list do
		u.engage = nil
		u.attackBuilding = nil
		if not t.queued then
			u.orders = {}
		end
		if kind == "ReturnBase" then
			local bx, bz = baseGoal(sim, seat, index, count)
			u.mode = "ReturnBase"
			u.targetTag = "BASE"
			setGroupPath(sim, u, bx, bz, lead)
			lead = lead or u
		elseif kind == "Follow" then
			u.mode = "Follow"
			u.targetTag = "FOLLOW"
			u.repathTick = 0 -- plan on the next step
		elseif kind == "Attack" and tag == "U" and RulesConfig.units[u.unitType].buildingsOnly then
			-- a ram cannot fight squads: it only goes there with the others
			u.mode = "MoveTo"
			u.targetTag = "POINT"
			local ox, oz = groupOffset(index, count)
			local qx, qz = clampToArena(gx + ox, gz + oz)
			setPath(sim, u, qx, qz)
		elseif kind == "Attack" then
			u.mode = "Attack"
			u.targetTag = tag
			u.attackBuilding = attackId
			setGroupPath(sim, u, gx, gz, lead)
			lead = lead or u
		elseif kind == "Hold" then
			-- Stop: stand here and defend this spot (the leash keeps the squad near it).
			u.mode = "Hold"
			u.targetTag = "POINT"
			u.goalX, u.goalZ = u.x, u.z
			u.path = {}
			u.pathRev = sim.blockRev
			u.moving = false
			u.arrived = true
		else
			local ox, oz = groupOffset(index, count)
			if tag == "CARGO" then
				ox, oz = ox * 0.5, oz * 0.5
			end
			u.mode = "MoveTo"
			u.targetTag = tag
			setGroupPath(sim, u, gx + ox, gz + oz, lead)
			lead = lead or u
		end
	end
	markUseful(sim, seat)
	return true, nil
end

local function payCheck(seat: Seat, gold: number, wood: number): boolean
	return seat.gold >= gold and seat.wood >= wood
end

local function cached(seat: Seat, requestId: string): CommandReply?
	return seat.replies[requestId]
end

function MatchSim.canPlace(
	sim: Sim,
	seatId: number,
	btype: Types.BuildingType,
	cx: number,
	cz: number
): (boolean, string?)
	return Placement.check(sim.world, sim.buildings :: any, seatId, btype, cx, cz)
end

function MatchSim.build(
	sim: Sim,
	seatId: number,
	btype: any,
	cx: number,
	cz: number,
	requestId: string
): (boolean, string?, number?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err, nil
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err, old.id
	end
	local reply: CommandReply
	local badCells = type(cx) ~= "number" or type(cz) ~= "number" or cx % 1 ~= 0 or cz % 1 ~= 0
	if not RulesConfig.isBuildingType(btype) or not RulesConfig.buildings[btype].buildable or badCells then
		reply = { ok = false, err = "badRequest" }
	else
		local stats = RulesConfig.buildings[btype :: Types.BuildingType]
		local ok, why = MatchSim.canPlace(sim, seatId, btype, cx, cz)
		if not ok then
			reply = { ok = false, err = why }
		elseif not payCheck(seat, stats.gold, stats.wood) then
			reply = { ok = false, err = "resources" }
		else
			seat.gold -= stats.gold
			seat.wood -= stats.wood
			local b = addBuilding(sim, seat, btype, cx, cz, false)
			emit(sim, { kind = "placed", a = b.id, seat = seatId, text = btype, tick = sim.tick })
			markUseful(sim, seat)
			reply = { ok = true, err = nil, id = b.id }
		end
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err, reply.id
end

function MatchSim.train(
	sim: Sim,
	seatId: number,
	buildingId: number,
	kind: any,
	requestId: string,
	job: any?
): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	local b = sim.buildingById[buildingId]
	local badJob = job ~= nil and (kind ~= "Worker" or (job ~= "Gold" and job ~= "Wood"))
	if not RulesConfig.isTrainType(kind) or badJob then
		reply = { ok = false, err = "badRequest" }
	elseif not b or b.seat ~= seatId then
		reply = { ok = false, err = "notOwner" }
	elseif not b.built then
		reply = { ok = false, err = "notBuilt" }
	elseif not table.find(RulesConfig.buildings[b.btype].trains, kind) then
		reply = { ok = false, err = "badKind" }
	elseif #b.queue >= RulesConfig.queueLimit then
		reply = { ok = false, err = "queueFull" }
	else
		local gold, wood, pop, ticks = RulesConfig.trainCost(kind)
		MatchSim.updatePopulation(sim)
		if seat.pop + pop > seat.popCap then
			reply = { ok = false, err = "pop" }
		elseif not payCheck(seat, gold, wood) then
			reply = { ok = false, err = "resources" }
		else
			seat.gold -= gold
			seat.wood -= wood
			table.insert(b.queue, { kind = kind, job = job, ticksLeft = ticks, total = ticks, requestId = requestId })
			seat.pop += pop
			markUseful(sim, seat)
			reply = { ok = true, err = nil }
		end
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- Removes the last queued item and refunds it.
function MatchSim.cancelTrain(sim: Sim, seatId: number, buildingId: number): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local b = sim.buildingById[buildingId]
	if not b or b.seat ~= seatId then
		return false, "notOwner"
	end
	local item = table.remove(b.queue)
	if not item then
		return false, "badRequest"
	end
	local gold, wood = RulesConfig.trainCost(item.kind)
	seat.gold = math.min(RulesConfig.maxResource, seat.gold + math.floor(gold * RulesConfig.refundShare))
	seat.wood = math.min(RulesConfig.maxResource, seat.wood + math.floor(wood * RulesConfig.refundShare))
	MatchSim.updatePopulation(sim)
	return true, nil
end

-- Rally point of a building that trains: new squads walk there.
function MatchSim.setRally(sim: Sim, seatId: number, buildingId: number, x: number, z: number): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local b = sim.buildingById[buildingId]
	if not b or b.seat ~= seatId then
		return false, "notOwner"
	end
	local trains = RulesConfig.buildings[b.btype].trains
	if not trains or #trains == 0 then
		return false, "badTarget"
	end
	if
		type(x) ~= "number"
		or type(z) ~= "number"
		or x ~= x
		or z ~= z
		or math.abs(x) > MapConfig.halfSize
		or math.abs(z) > MapConfig.halfSize
	then
		return false, "badTarget"
	end
	b.rallyX, b.rallyZ = clampToArena(x, z)
	return true, nil
end

local function researchBusy(sim: Sim, seatId: number, rid: Types.ResearchId): boolean
	for _, b in sim.buildings do
		if b.seat == seatId and b.research == rid then
			return true
		end
	end
	return false
end

function MatchSim.research(
	sim: Sim,
	seatId: number,
	buildingId: number,
	rid: any,
	requestId: string
): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	local b = sim.buildingById[buildingId]
	if not RulesConfig.isResearch(rid) then
		reply = { ok = false, err = "badRequest" }
	elseif not b or b.seat ~= seatId then
		reply = { ok = false, err = "notOwner" }
	elseif not b.built then
		reply = { ok = false, err = "notBuilt" }
	else
		local stats = RulesConfig.researches[rid :: Types.ResearchId]
		if stats.at ~= b.btype then
			reply = { ok = false, err = "badRequest" }
		elseif seat.upgrades[rid] or researchBusy(sim, seatId, rid) then
			reply = { ok = false, err = "done" }
		elseif b.research then
			reply = { ok = false, err = "busy" }
		elseif stats.requires and not seat.upgrades[stats.requires] then
			reply = { ok = false, err = "requires" }
		elseif not payCheck(seat, stats.gold, stats.wood) then
			reply = { ok = false, err = "resources" }
		else
			seat.gold -= stats.gold
			seat.wood -= stats.wood
			b.research = rid
			b.researchLeft = stats.ticks
			b.researchTotal = stats.ticks
			markUseful(sim, seat)
			reply = { ok = true, err = nil }
		end
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- What raising a building or beacon to its next level costs, or why it cannot rise.
-- target: a building id (number) or a beacon id (string).
function MatchSim.upgradeInfo(sim: Sim, seatId: number, target: any): (RulesConfig.LevelCost?, string?)
	if type(target) == "number" then
		local b = sim.buildingById[target]
		if not b or b.seat ~= seatId then
			return nil, "notOwner"
		end
		local costs = RulesConfig.levels[b.btype]
		if not costs then
			return nil, "badTarget"
		elseif not b.built then
			return nil, "notBuilt"
		elseif b.level >= RulesConfig.maxLevel then
			return nil, "maxLevel"
		elseif b.upgradeLeft > 0 then
			return nil, "busy"
		end
		if b.btype ~= "TownHall" then
			local hall = townHallOf(sim, seatId)
			if not hall or hall.level <= b.level then
				return costs[b.level], "hallLevel"
			end
		end
		return costs[b.level], nil
	elseif type(target) == "string" then
		local beacon = sim.beacons[target]
		if not beacon then
			return nil, "badTarget"
		elseif beacon.owner ~= seatId then
			return nil, "notOwner"
		elseif beacon.level >= RulesConfig.maxLevel then
			return nil, "maxLevel"
		elseif beacon.upgradeLeft > 0 then
			return nil, "busy"
		end
		return RulesConfig.beaconLevels[beacon.level], nil
	end
	return nil, "badRequest"
end

-- Starts raising a building or an owned beacon to its next level.
function MatchSim.upgrade(sim: Sim, seatId: number, target: any, requestId: string): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	local cost, why = MatchSim.upgradeInfo(sim, seatId, target)
	if why or not cost then
		reply = { ok = false, err = why or "badRequest" }
	elseif not payCheck(seat, cost.gold, cost.wood) then
		reply = { ok = false, err = "resources" }
	else
		seat.gold -= cost.gold
		seat.wood -= cost.wood
		local holder: { upgradeLeft: number, upgradeTotal: number } = if type(target) == "number"
			then sim.buildingById[target] :: any
			else sim.beacons[target] :: any
		holder.upgradeLeft = cost.ticks
		holder.upgradeTotal = cost.ticks
		markUseful(sim, seat)
		reply = { ok = true, err = nil }
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- Repair on / off: the nearest workers come and mend the building for wood.
function MatchSim.setRepair(sim: Sim, seatId: number, buildingId: any, on: any): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local b = if type(buildingId) == "number" then sim.buildingById[buildingId] else nil
	if not b or b.seat ~= seatId then
		return false, "notOwner"
	elseif not b.built then
		return false, "notBuilt"
	end
	if on == true then
		if b.hp >= b.maxHp then
			return false, "full"
		end
		b.repair = true
		markUseful(sim, seat)
	else
		b.repair = false
		releaseRepairers(sim, b)
	end
	return true, nil
end

-- Desired number of workers on gold; the rest cut wood. Workers switch at once.
function MatchSim.setGoldWorkers(sim: Sim, seatId: number, count: any): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	if type(count) ~= "number" or count ~= count then
		return false, "badRequest"
	end
	local _, total = countGoldJobs(sim, seatId)
	seat.goldWorkers = math.clamp(math.floor(count), 0, math.max(total, 0))
	MatchSim.rebalanceJobs(sim, seatId)
	return true, nil
end

function MatchSim.rebalanceJobs(sim: Sim, seatId: number)
	local seat = sim.seats[seatId]
	local gold = countGoldJobs(sim, seatId)
	local want = seat.goldWorkers
	-- Prefer switching workers that carry nothing.
	for pass = 1, 2 do
		for i = #sim.workers, 1, -1 do
			local w = sim.workers[i]
			if w.seat == seatId and (pass == 2 or w.carry == 0) then
				if gold > want and w.job == "Gold" then
					w.job = "Wood"
					gold -= 1
					releaseWork(sim, w)
					if w.carry == 0 then
						w.state = "Idle"
						w.path = {}
					end
				elseif gold < want and w.job == "Wood" then
					w.job = "Gold"
					gold += 1
					releaseWork(sim, w)
					if w.carry == 0 then
						w.state = "Idle"
						w.path = {}
					end
				end
			end
		end
	end
end

-- A hero that acts on its own (bots, or a player who let it): the sim moves it.
local function heroDriven(seat: Seat): boolean
	return seat.hasHero and (seat.mode ~= "Human" or seat.heroAuto)
end
MatchSim.heroDriven = heroDriven

-- The arena server feeds the validated avatar position here before every step.
-- fx, fz: where the avatar looks; without them the direction of the last step is used.
-- Ignored while the hero acts on its own (the sim walks it then).
function MatchSim.setCommander(sim: Sim, seatId: number, x: number, z: number, fx: number?, fz: number?)
	local seat = sim.seats[seatId]
	if seat and not heroDriven(seat) then
		local ox, oz = seat.commanderX, seat.commanderZ
		seat.commanderX, seat.commanderZ = clampToArena(x, z)
		local dx, dz = fx, fz
		if dx == nil or dz == nil or dx ~= dx or dz ~= dz then
			dx, dz = seat.commanderX - ox, seat.commanderZ - oz
		end
		local len = math.sqrt(dx * dx + dz * dz)
		if len > 0.05 then
			seat.commanderFaceX, seat.commanderFaceZ = dx / len, dz / len
		end
	end
end

-- The player takes the hero over (false) or lets it act on its own (true).
function MatchSim.setHeroAuto(sim: Sim, seatId: number, on: any): (boolean, string?)
	local seat = sim.seats[seatId]
	if not seat then
		return false, "badRequest"
	end
	if type(on) ~= "boolean" then
		return false, "badRequest"
	end
	seat.heroAuto = on
	local h = seat.hero
	h.path = {}
	h.goalX, h.goalZ = nil, nil
	h.task = nil
	h.retreating = false
	return true, nil
end

function MatchSim.setSeatMode(sim: Sim, seatId: number, mode: Types.SeatMode)
	local seat = sim.seats[seatId]
	if not seat then
		return
	end
	local wasHuman = seat.mode == "Human"
	if wasHuman and mode ~= "Human" then
		seat.botFrom = ownSnapshot(seat) -- a bot starts driving: its part is counted apart
	elseif not wasHuman and mode == "Human" and seat.botFrom then
		local now = ownSnapshot(seat)
		for key, value in now do
			seat.notOwn[key] = (seat.notOwn[key] or 0) + value - (seat.botFrom[key] or 0)
		end
		seat.botFrom = nil
	end
	seat.mode = mode
end

-- What the seat's current human did themself: the seat's totals minus everything bots did on it
-- (while the player was away, before they arrived, or before they took the seat over).
function MatchSim.ownStats(seat: Seat): { [string]: number }
	local now = ownSnapshot(seat)
	local own = {}
	for key, value in now do
		local bot = (seat.notOwn[key] or 0) + (if seat.botFrom then value - (seat.botFrom[key] or 0) else 0)
		own[key] = math.max(0, value - bot)
	end
	return own
end

-- A player takes over a bot's seat (quick match, first minute): everything the bot built
-- stays. The feed shows the bot leaving and the player taking its place.
function MatchSim.claimSeat(sim: Sim, seatId: number, userId: number, name: string): boolean
	local seat = sim.seats[seatId]
	if not seat or not seat.alive or seat.mode == "Human" or sim.phase ~= "Running" then
		return false
	end
	local old = seat.name
	seat.mode = "Human"
	-- the newcomer gets the bot's army and buildings, but not its deeds
	seat.notOwn = ownSnapshot(seat)
	seat.botFrom = nil
	seat.userId = userId
	seat.name = name
	seat.heroAuto = true -- the newcomer starts with the smart hero, as everyone does
	emit(sim, { kind = "seatLeft", seat = seatId, text = old, tick = sim.tick })
	emit(sim, { kind = "seatJoined", seat = seatId, text = name, tick = sim.tick })
	return true
end

-- 2 v 2: send an ally 100 gold or 100 wood (cooldown RulesConfig.gift.cooldownTicks).
function MatchSim.gift(sim: Sim, seatId: number, toSeat: any, resource: any, requestId: string): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	local target = if type(toSeat) == "number" then sim.seats[toSeat] else nil
	local amount = RulesConfig.gift.amount
	if resource ~= "gold" and resource ~= "wood" then
		reply = { ok = false, err = "badRequest" }
	elseif not target or not target.alive or not MatchSim.isAlly(sim, seatId, target.seatId) then
		reply = { ok = false, err = "badTarget" }
	elseif sim.tick < seat.giftReadyTick then
		reply = { ok = false, err = "cooldown" }
	elseif (seat :: any)[resource] < amount then
		reply = { ok = false, err = "resources" }
	else
		local t = target :: any
		local give = math.min(amount, RulesConfig.maxResource - t[resource])
		if give <= 0 then
			reply = { ok = false, err = "allyFull" }
		else
			(seat :: any)[resource] -= give
			t[resource] += give
			seat.giftReadyTick = sim.tick + RulesConfig.gift.cooldownTicks
			markUseful(sim, seat)
			emit(
				sim,
				{ kind = "gift", seat = seatId, b = target.seatId, amount = give, text = resource, tick = sim.tick }
			)
			reply = { ok = true }
		end
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- A quick phrase: everyone in the match sees it in the feed.
function MatchSim.say(sim: Sim, seatId: number, phrase: any, requestId: string): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	if type(phrase) ~= "string" or not table.find(RulesConfig.talk.phrases, phrase) then
		reply = { ok = false, err = "badRequest" }
	elseif sim.tick < seat.talkReadyTick then
		reply = { ok = false, err = "cooldown" }
	else
		seat.talkReadyTick = sim.tick + RulesConfig.talk.cooldownTicks
		emit(sim, { kind = "say", seat = seatId, text = phrase, tick = sim.tick })
		reply = { ok = true }
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- Team modes: mark a point for the allies ("attack" here, "defend" here, "help" here).
-- Ally bots answer: their free squads head to the point (BotBrain).
function MatchSim.signal(sim: Sim, seatId: number, kind: any, x: any, z: any, requestId: string): (boolean, string?)
	local seat, err = commandSeat(sim, seatId)
	if not seat then
		return false, err
	end
	local old = cached(seat, requestId)
	if old then
		return old.ok, old.err
	end
	local reply: CommandReply
	if
		type(kind) ~= "string"
		or not table.find(RulesConfig.talk.signals, kind)
		or type(x) ~= "number"
		or type(z) ~= "number"
		or x ~= x
		or z ~= z
	then
		reply = { ok = false, err = "badRequest" }
	elseif not MatchSim.hasAlly(sim, seatId) then
		reply = { ok = false, err = "badTarget" }
	elseif sim.tick < seat.signalReadyTick then
		reply = { ok = false, err = "cooldown" }
	else
		local half = MapConfig.halfSize
		local px = math.floor(math.clamp(x, -half, half) * 10 + 0.5) / 10
		local pz = math.floor(math.clamp(z, -half, half) * 10 + 0.5) / 10
		seat.signalReadyTick = sim.tick + RulesConfig.talk.signalCooldownTicks
		seat.signal = { kind = kind, x = px, z = pz, tick = sim.tick }
		emit(sim, { kind = "signal", seat = seatId, text = kind, x = px, z = pz, tick = sim.tick })
		reply = { ok = true }
	end
	remember(seat, requestId, reply)
	return reply.ok, reply.err
end

-- Movement ----------------------------------------------------------------------------------

type Mover = {
	x: number,
	z: number,
	faceX: number,
	faceZ: number,
	path: { Point },
	moving: boolean,
	pathRev: number,
}

-- The shallow ford slows everyone who wades through it.
local function slowAt(sim: Sim, x: number, z: number): number
	local cx, cz = MapConfig.cellOf(x, z)
	return if sim.world.slow[MapConfig.index(cx, cz)] then RulesConfig.fordSpeedFactor else 1
end
MatchSim.slowAt = slowAt

local function moveAlong(m: Mover, speed: number)
	local budget = speed * TICK
	local path = m.path
	while budget > 1e-6 and #path > 0 do
		local wp = path[1]
		local dx, dz = wp.x - m.x, wp.z - m.z
		local d = math.sqrt(dx * dx + dz * dz)
		if d > 1e-6 then
			m.faceX, m.faceZ = dx / d, dz / d
		end
		if d <= budget then
			m.x, m.z = wp.x, wp.z
			budget -= d
			table.remove(path, 1)
		else
			m.x += dx / d * budget
			m.z += dz / d * budget
			budget = 0
		end
	end
	m.moving = #path > 0
end

-- After a building appeared: is the remaining path still free?
local function pathBlocked(sim: Sim, m: Mover): boolean
	local px, pz = m.x, m.z
	for _, wp in m.path do
		if not Grid.lineClear(sim.world, px, pz, wp.x, wp.z) then
			return true
		end
		px, pz = wp.x, wp.z
	end
	return false
end

-- Workers ------------------------------------------------------------------------------------

local function isOwnDropoff(sim: Sim, seatId: number, occValue: number): boolean
	if occValue <= 0 then
		return false
	end
	local b = sim.buildingById[occValue]
	return b ~= nil and b.seat == seatId and b.built and RulesConfig.buildings[b.btype].dropoff
end

local function touchesDropoff(sim: Sim, seatId: number, cell: number): boolean
	local cx, cz = MapConfig.cellOfIndex(cell)
	local occ = sim.world.occ
	for dz = -1, 1 do
		for dx = -1, 1 do
			local x, z = cx + dx, cz + dz
			if MapConfig.inGrid(x, z) and isOwnDropoff(sim, seatId, occ[MapConfig.index(x, z)]) then
				return true
			end
		end
	end
	return false
end

local ORTHO = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }

-- A living bandit camp within `radius` of a point.
local function campNear(sim: Sim, x: number, z: number, radius: number): boolean
	for _, camp in sim.camps do
		if camp.alive and dist(camp.x, camp.z, x, z) < radius then
			return true
		end
	end
	return false
end

local function findTree(sim: Sim, w: Worker): boolean
	local world = sim.world
	local found: number? = nil
	local path, _ = Grid.searchFrom(world, w.x, w.z, function(cell: number): boolean
		local cx, cz = MapConfig.cellOfIndex(cell)
		for _, d in ORTHO do
			local x, z = cx + d[1], cz + d[2]
			if MapConfig.inGrid(x, z) then
				local i = MapConfig.index(x, z)
				if world.terrain[i] == 1 and (sim.treeReserve[i] or 0) < 2 then
					local tx, tz = MapConfig.cellCenter(x, z)
					if not campNear(sim, tx, tz, RulesConfig.camp.workerAvoid) then
						found = i
						return true
					end
				end
			end
		end
		return false
	end, RulesConfig.workerSearchCells)
	local tree = found
	if not path or not tree then
		return false
	end
	w.treeCell = tree
	sim.treeReserve[tree] = (sim.treeReserve[tree] or 0) + 1
	w.path = path
	w.pathRev = sim.blockRev
	w.state = "ToRes"
	w.moving = #path > 0
	return true
end

-- Distance from a point to the seat's nearest finished dropoff (Town Hall, Storehouse).
function MatchSim.dropoffDistance(sim: Sim, seatId: number, x: number, z: number): number
	local best = math.huge
	for _, b in sim.buildings do
		if b.seat == seatId and b.alive and b.built and RulesConfig.buildings[b.btype].dropoff then
			best = math.min(best, dist(b.x, b.z, x, z))
		end
	end
	return best
end

-- True when no mine with gold is in reach of the seat's dropoffs: the gold workers have nothing
-- to dig until a Storehouse goes up next to another mine (stage 9l: the bots use it).
function MatchSim.goldStarved(sim: Sim, seatId: number): boolean
	for _, mine in sim.world.mines do
		if mine.gold > 0 and MatchSim.dropoffDistance(sim, seatId, mine.x, mine.z) <= RulesConfig.mineDropoffReach then
			return false
		end
	end
	return true
end

-- The mine to work: one with a dropoff of mine near it (a Storehouse next to a far mine makes
-- it worth it), the cheapest by the carry trip (mine -> dropoff, there and back) plus the walk
-- there. Stage 9k: it used to be the mine nearest the worker, and none farther than 200 studs
-- from him, so once the camp's mines ran dry a Storehouse at a distant mine did nothing and the
-- gold workers went on cutting wood.
local function findMine(sim: Sim, w: Worker): boolean
	local candidates = {}
	local cost = {}
	for _, mine in sim.world.mines do
		if mine.gold > 0 and not campNear(sim, mine.x, mine.z, RulesConfig.camp.workerAvoid) then
			local trip = MatchSim.dropoffDistance(sim, w.seat, mine.x, mine.z)
			if trip <= RulesConfig.mineDropoffReach then
				table.insert(candidates, mine)
				cost[mine.id] = 2 * trip + dist(w.x, w.z, mine.x, mine.z)
			end
		end
	end
	if #candidates == 0 then
		return false
	end
	table.sort(candidates, function(a, b)
		local fa = (sim.mineWorkers[a.id] or 0) >= RulesConfig.maxWorkersPerMine
		local fb = (sim.mineWorkers[b.id] or 0) >= RulesConfig.maxWorkersPerMine
		if fa ~= fb then
			return not fa
		end
		if cost[a.id] ~= cost[b.id] then
			return cost[a.id] < cost[b.id]
		end
		return a.id > b.id
	end)
	for i = 1, math.min(3, #candidates) do
		local mine = candidates[i]
		-- a far mine (a Storehouse there) may need a search over the whole map
		local budget = if dist(w.x, w.z, mine.x, mine.z) < 150
			then RulesConfig.workerSearchCells * 2
			else MapConfig.gridSize * MapConfig.gridSize
		local path = Grid.searchFrom(sim.world, w.x, w.z, function(cell: number): boolean
			return Grid.touchesOcc(sim.world, cell, mine.id)
		end, budget)
		if path then
			w.mineId = mine.id
			sim.mineWorkers[mine.id] = (sim.mineWorkers[mine.id] or 0) + 1
			w.path = path
			w.pathRev = sim.blockRev
			w.state = "ToRes"
			w.moving = #path > 0
			return true
		end
	end
	return false
end

local function goDrop(sim: Sim, w: Worker): boolean
	local seatId = w.seat
	local path = Grid.searchFrom(sim.world, w.x, w.z, function(cell: number): boolean
		return touchesDropoff(sim, seatId, cell)
	end, RulesConfig.workerSearchCells * 3)
	if not path then
		return false
	end
	w.path = path
	w.pathRev = sim.blockRev
	w.state = "ToDrop"
	w.moving = #path > 0
	return true
end

local function findWork(sim: Sim, w: Worker)
	releaseWork(sim, w)
	if w.carry > 0 then
		if goDrop(sim, w) then
			return
		end
		w.retryTick = sim.tick + RulesConfig.workerRetryTicks
		return
	end
	local ok = false
	if w.job == "Gold" then
		ok = findMine(sim, w) or findTree(sim, w)
	else
		ok = findTree(sim, w)
	end
	if not ok then
		w.state = "Idle"
		w.retryTick = sim.tick + RulesConfig.workerRetryTicks
	end
end

local function cutTree(sim: Sim, cell: number)
	local world = sim.world
	world.terrain[cell] = 0
	world.wood[cell] = nil
	world.treeCount -= 1
	sim.treeReserve[cell] = nil
	table.insert(sim.cutThisTick, cell)
	table.insert(sim.goneTrees, cell)
end

-- Is an enemy squad close enough to scare this worker away?
local function enemyNear(sim: Sim, w: Worker, radius: number): boolean
	if campNear(sim, w.x, w.z, RulesConfig.camp.aggroRadius + 2) then
		return true -- bandits: run like from soldiers
	end
	for _, u in near(sim.space.units, w.x, w.z, radius, nearUnits) do
		if foe(sim, u.seat, w.seat) and math.abs(u.x - w.x) < radius and math.abs(u.z - w.z) < radius then
			if dist(u.x, u.z, w.x, w.z) < radius then
				return true
			end
		end
	end
	return false
end

local function stepWorker(sim: Sim, w: Worker)
	local seat = sim.seats[w.seat]
	-- Workers run for the nearest dropoff (Town Hall, Storehouse) when soldiers come close.
	if (sim.tick + w.id) % 5 == 0 and enemyNear(sim, w, RulesConfig.workerFleeRadius) then
		local fleeing = sim.tick < w.fleeUntil
		w.fleeUntil = sim.tick + RulesConfig.workerFleeTicks
		if not fleeing then
			releaseWork(sim, w)
			if not goDrop(sim, w) then
				w.state = "Idle"
				w.path = {}
			end
		end
	end
	if w.pathRev ~= sim.blockRev and #w.path > 0 then
		w.pathRev = sim.blockRev
		if pathBlocked(sim, w) then
			if w.state ~= "Repair" then
				w.state = "Idle"
			end
			w.path = {} -- (a repairer plans again below)
		end
	end
	if w.state == "Repair" then
		local cfg = RulesConfig.repair
		local b = if w.repairId then sim.buildingById[w.repairId] else nil
		if not b or not b.repair or b.hp >= b.maxHp then
			w.repairId = nil
			w.state = "Idle"
			w.path = {}
			w.moving = false
			return
		end
		if Grid.distanceToRect(w.x, w.z, b.cx, b.cz, b.size) > cfg.reach then
			if #w.path > 0 then
				moveAlong(w :: any, RulesConfig.workerSpeed * slowAt(sim, w.x, w.z))
			elseif sim.tick >= w.retryTick and takeSearch(sim) then
				w.retryTick = sim.tick + RulesConfig.workerRetryTicks
				w.path = Grid.findPath(sim.world, w.x, w.z, b.x, b.z, 4000)
				w.pathRev = sim.blockRev
			else
				w.moving = false
			end
			return
		end
		w.moving = false
		w.path = {}
		local d = dist(w.x, w.z, b.x, b.z)
		if d > 1e-6 then
			w.faceX, w.faceZ = (b.x - w.x) / d, (b.z - w.z) / d
		end
		if sim.tick - b.lastHitTick < cfg.delayTicks then
			return -- no mending under fire
		end
		local gain = math.min(b.maxHp - b.hp, b.maxHp * cfg.perTick)
		local cost = gain * cfg.woodPerHp
		if seat.wood < cost then
			return -- waits for wood
		end
		seat.wood -= cost
		b.hp += gain
		return
	end
	if w.state == "Idle" then
		w.moving = false
		if sim.tick >= w.retryTick and sim.tick >= w.fleeUntil and takeSearch(sim) then
			findWork(sim, w)
		end
		return
	end
	if w.state == "ToRes" or w.state == "ToDrop" then
		if #w.path > 0 then
			moveAlong(w :: any, RulesConfig.workerSpeed * slowAt(sim, w.x, w.z))
			if #w.path > 0 then
				return
			end
		end
		w.moving = false
		if w.state == "ToRes" then
			w.state = "Gather"
			w.timer = 0
		else
			-- Arrived next to a dropoff: unload.
			local cx, cz = MapConfig.cellOf(w.x, w.z)
			if w.carry > 0 and touchesDropoff(sim, w.seat, MapConfig.index(cx, cz)) then
				if w.carryType == "Gold" then
					seat.gold = math.min(RulesConfig.maxResource, seat.gold + w.carry)
				else
					seat.wood = math.min(RulesConfig.maxResource, seat.wood + w.carry)
				end
				seat.stats.gathered += w.carry
				if w.carryType == "Gold" then
					seat.stats.goldGathered += w.carry
				end
				w.carry = 0
				w.carryType = nil
			end
			w.state = "Idle"
			if sim.tick >= w.fleeUntil then
				findWork(sim, w)
			end
		end
		return
	end
	-- Gather
	local world = sim.world
	local cap, needed, mult
	local res: Types.Resource
	if w.treeCell then
		res = "Wood"
		cap = RulesConfig.carryWood
		needed = RulesConfig.gatherWoodTicks
		mult = if seat.upgrades.Axes then RulesConfig.effects.axesWood else 1
		if world.terrain[w.treeCell] ~= 1 then
			-- Someone else finished this tree.
			if w.carry >= cap or w.carry > 0 and not findTree(sim, w) then
				releaseWork(sim, w)
				if not goDrop(sim, w) then
					w.state = "Idle"
				end
			elseif w.carry == 0 then
				findWork(sim, w)
			end
			return
		end
		local tx, tz = MapConfig.cellOfIndex(w.treeCell)
		local x, z = MapConfig.cellCenter(tx, tz)
		local d = dist(w.x, w.z, x, z)
		if d > 1e-6 then
			w.faceX, w.faceZ = (x - w.x) / d, (z - w.z) / d
		end
	elseif w.mineId then
		res = "Gold"
		cap = RulesConfig.carryGold
		needed = RulesConfig.gatherGoldTicks
		mult = if seat.upgrades.Picks then RulesConfig.effects.picksGold else 1
		local mine = sim.mineById[w.mineId]
		if not mine or mine.gold <= 0 then
			releaseWork(sim, w)
			if w.carry > 0 then
				if not goDrop(sim, w) then
					w.state = "Idle"
				end
			else
				findWork(sim, w)
			end
			return
		end
		local d = dist(w.x, w.z, mine.x, mine.z)
		if d > 1e-6 then
			w.faceX, w.faceZ = (mine.x - w.x) / d, (mine.z - w.z) / d
		end
	else
		findWork(sim, w)
		return
	end
	if w.carryType ~= res then
		w.carry = 0
		w.carryType = res
	end
	w.timer += mult
	if w.timer >= needed then
		w.timer -= needed
		w.carry += 1
		if res == "Wood" then
			local cell = w.treeCell :: number
			local left = (world.wood[cell] or 0) - 1
			if left <= 0 then
				cutTree(sim, cell)
				w.treeCell = nil
			else
				world.wood[cell] = left
			end
		else
			local mine = sim.mineById[w.mineId :: number]
			mine.gold -= 1
			if mine.gold <= 0 then
				emit(sim, { kind = "mineEmpty", a = mine.id, tick = sim.tick })
			end
		end
	end
	if w.carry >= cap or (res == "Wood" and w.treeCell == nil and w.carry > 0) then
		local keepMine = w.mineId
		if res == "Wood" then
			releaseWork(sim, w)
		else
			-- Keep the mine slot while carrying: the worker comes back to it.
			w.mineId = nil
			sim.mineWorkers[keepMine :: number] = math.max(0, (sim.mineWorkers[keepMine :: number] or 1) - 1)
		end
		if not goDrop(sim, w) then
			w.state = "Idle"
			w.retryTick = sim.tick + RulesConfig.workerRetryTicks
		end
	end
end

-- Squads -------------------------------------------------------------------------------------

-- A hero fights while it lives and its seat is in the game.
local function heroActive(sim: Sim, hero: Types.Hero): boolean
	local seat = sim.seats[hero.seat]
	return hero.alive and seat.alive and seat.hasHero
end
MatchSim.heroActive = heroActive

local function heroPos(sim: Sim, hero: Types.Hero): (number, number)
	local seat = sim.seats[hero.seat]
	return seat.commanderX, seat.commanderZ
end

local function acquireRadius(stats: RulesConfig.UnitStats): number
	return math.max(RulesConfig.acquireRadius, stats.range + 8)
end

-- Distance from a unit to an entity it may fight (unit, worker or building).
local function targetDistance(sim: Sim, u: Unit, id: number): number?
	local o = sim.unitById[id]
	if o then
		return dist(u.x, u.z, o.x, o.z)
	end
	local w = sim.workerById[id]
	if w then
		return dist(u.x, u.z, w.x, w.z)
	end
	local b = sim.buildingById[id]
	if b then
		return Grid.distanceToRect(u.x, u.z, b.cx, b.cz, b.size)
	end
	local h = sim.heroById[id]
	if h and heroActive(sim, h) then
		local hx, hz = heroPos(sim, h)
		return dist(u.x, u.z, hx, hz)
	end
	local camp = sim.campById[id]
	if camp and camp.alive then
		return dist(u.x, u.z, camp.x, camp.z)
	end
	return nil
end

local function targetPosition(sim: Sim, id: number): (number?, number?)
	local o = sim.unitById[id]
	if o then
		return o.x, o.z
	end
	local w = sim.workerById[id]
	if w then
		return w.x, w.z
	end
	local b = sim.buildingById[id]
	if b then
		return b.x, b.z
	end
	local h = sim.heroById[id]
	if h and heroActive(sim, h) then
		return heroPos(sim, h)
	end
	local camp = sim.campById[id]
	if camp and camp.alive then
		return camp.x, camp.z
	end
	return nil, nil
end

-- Stage 9t: where a living enemy squad, worker or general of `seatId` stands (nil: none, or
-- not an enemy, or fallen). The target of an Attack order on a moving foe.
livingFoe = function(sim: Sim, seatId: number, id: number): (number?, number?)
	local o = sim.unitById[id]
	if o then
		if o.alive and o.hp > 0 and foe(sim, o.seat, seatId) then
			return o.x, o.z
		end
		return nil, nil
	end
	local w = sim.workerById[id]
	if w then
		if w.hp > 0 and foe(sim, w.seat, seatId) then
			return w.x, w.z
		end
		return nil, nil
	end
	local h = sim.heroById[id]
	if h and heroActive(sim, h) and foe(sim, h.seat, seatId) then
		return heroPos(sim, h)
	end
	return nil, nil
end

local function chooseTarget(sim: Sim, u: Unit): number?
	local stats = RulesConfig.units[u.unitType]
	if u.mode == "ReturnBase" then
		return nil
	end
	if u.attackBuilding then
		local b = sim.buildingById[u.attackBuilding]
		if b then
			return b.id
		end
		local camp = sim.campById[u.attackBuilding]
		if camp and camp.alive then
			return camp.id
		end
		-- stage 9t: an enemy squad, worker or general chased on order
		if livingFoe(sim, u.seat, u.attackBuilding) then
			return u.attackBuilding
		end
		u.attackBuilding = nil
		u.mode = "MoveTo"
		u.targetTag = "POINT"
		u.goalX, u.goalZ = u.x, u.z
	end
	local radius = acquireRadius(stats)
	local holding = u.arrived
	local function leashOk(x: number, z: number): boolean
		return not holding or dist(u.goalX, u.goalZ, x, z) <= RulesConfig.leashRadius
	end
	if not stats.buildingsOnly then
		local best: number? = nil
		local bestD = radius
		-- stage 8q: not simply the nearest squad: one it counters, a wounded one (finish it
		-- before it gets away) and the one it already fights count as closer; archers prefer
		-- foes they can already shoot over walking into the enemy line
		local bias = RulesConfig.targetBias
		local bestScore = INF
		for _, o in near(sim.space.units, u.x, u.z, radius, nearUnits) do
			if foe(sim, o.seat, u.seat) and o.hp > 0 then
				local d = dist(u.x, u.z, o.x, o.z)
				if d <= radius and leashOk(o.x, o.z) then
					local score = d - (1 - o.hp / o.maxHp) * bias.wounded
					if stats.counters == o.unitType then
						score -= bias.counter
					end
					if o.id == u.engage then
						score -= bias.keep
					end
					if d > stats.range and stats.range > 12 then
						score += d - stats.range
					end
					if score < bestScore then
						best, bestScore = o.id, score
					end
				end
			end
		end
		if best then
			return best
		end
		for _, seat in sim.seats do
			local h = seat.hero
			if foe(sim, seat.seatId, u.seat) and heroActive(sim, h) then
				local d = dist(u.x, u.z, seat.commanderX, seat.commanderZ)
				if d <= bestD and leashOk(seat.commanderX, seat.commanderZ) then
					best, bestD = h.id, d
				end
			end
		end
		if best then
			return best
		end
		for _, w in near(sim.space.workers, u.x, u.z, radius, nearWorkers) do
			if foe(sim, w.seat, u.seat) and w.hp > 0 then
				local d = dist(u.x, u.z, w.x, w.z)
				if d <= bestD and leashOk(w.x, w.z) then
					best, bestD = w.id, d
				end
			end
		end
		if best then
			return best
		end
	end
	-- Struck by something it cannot see (a tower or archers out of sight): a squad that stands
	-- (holding a spot, or following the commander) strikes back, as long as that does not drag
	-- it off its post. A squad on the march keeps marching, so a move order is always a way out
	-- of tower fire. Rams only answer buildings.
	if u.lastHitBy and (holding or u.mode == "Follow") and sim.tick - u.lastHitTick <= RulesConfig.retaliateTicks then
		local id = u.lastHitBy
		local isBuilding = sim.buildingById[id] ~= nil
		local d = targetDistance(sim, u, id)
		local tx, tz = targetPosition(sim, id)
		if
			d
			and tx
			and tz
			and d <= RulesConfig.retaliateRadius
			and (isBuilding or not stats.buildingsOnly)
			and leashOk(tx, tz)
		then
			return id
		end
	end
	-- stage 8q: a squad standing by joins a comrade's fight close by (own or allied) instead of
	-- watching it lose: it goes for whoever hurts that comrade, squads and heroes only (a tower
	-- does not pull the whole army under its arrows)
	if not stats.buildingsOnly and (holding or u.mode == "Follow") then
		local best: number? = nil
		local bestD = RulesConfig.assistReach
		for _, o in near(sim.space.units, u.x, u.z, RulesConfig.assistRadius, nearUnits) do
			local by = o.lastHitBy
			if
				by
				and o ~= u
				and o.hp > 0
				and not foe(sim, o.seat, u.seat)
				and sim.tick - o.lastHitTick <= RulesConfig.retaliateTicks
				and dist(u.x, u.z, o.x, o.z) <= RulesConfig.assistRadius
				and (sim.unitById[by] or sim.heroById[by])
			then
				local d = targetDistance(sim, u, by)
				local tx, tz = targetPosition(sim, by)
				if d and tx and tz and d < bestD and leashOk(tx, tz) then
					local attacker = sim.unitById[by]
					local owner = if attacker then attacker.seat else sim.heroById[by].seat
					if foe(sim, owner, u.seat) then
						best, bestD = by, d
					end
				end
			end
		end
		if best then
			return best
		end
	end
	-- Buildings: rams always, others when idle (this is how walls get broken through).
	if stats.buildingsOnly or holding then
		local best: number? = nil
		local bestD = radius
		for _, b in near(sim.space.buildings, u.x, u.z, radius + BUILDING_REACH, nearBuildings) do
			if foe(sim, b.seat, u.seat) and b.alive then
				local d = Grid.distanceToRect(u.x, u.z, b.cx, b.cz, b.size)
				if d <= bestD and leashOk(b.x, b.z) then
					best, bestD = b.id, d
				end
			end
		end
		return best
	end
	return nil
end

-- The nearest enemy building within reach (used by a squad that cannot get closer to its
-- real target: walls and houses around a Town Hall are broken through, not stared at).
local function blockingBuilding(sim: Sim, u: Unit, reach: number): Building?
	local best: Building? = nil
	local bestD = reach
	for _, b in near(sim.space.buildings, u.x, u.z, reach + BUILDING_REACH, nearBuildings) do
		if foe(sim, b.seat, u.seat) and b.alive then
			local d = Grid.distanceToRect(u.x, u.z, b.cx, b.cz, b.size)
			if d <= bestD then
				best, bestD = b, d
			end
		end
	end
	return best
end

local function carrierOf(sim: Sim, u: Unit): boolean
	local cargo = sim.cargo
	return cargo ~= nil and cargo.carrier == u.id
end
MatchSim.isCarrier = carrierOf

local function followGoal(sim: Sim, u: Unit, index: number): (number, number)
	local seat = sim.seats[u.seat]
	local cx, cz = seat.commanderX, seat.commanderZ
	local angle = index * 2.1
	return cx + math.cos(angle) * RulesConfig.followFanRadius, cz + math.sin(angle) * RulesConfig.followFanRadius
end

local function stepUnit(sim: Sim, u: Unit, index: number)
	local stats = RulesConfig.units[u.unitType]
	local speed = stats.speed * slowAt(sim, u.x, u.z)
	if carrierOf(sim, u) then
		speed *= RulesConfig.carrierSpeedFactor
	end
	if u.cooldown > 0 then
		u.cooldown -= 1
	end
	if u.mode == "Follow" and sim.tick >= u.repathTick then
		local gx, gz = followGoal(sim, u, index)
		if
			dist(gx, gz, u.goalX, u.goalZ) > 5
			or u.pathRev ~= sim.blockRev
			or (#u.path == 0 and dist(u.x, u.z, gx, gz) > 6)
		then
			if takeSearch(sim) then
				u.repathTick = sim.tick + RulesConfig.followRepathTicks
				setPath(sim, u, gx, gz)
			end -- else: planned on one of the next ticks
		else
			u.repathTick = sim.tick + RulesConfig.followRepathTicks
		end
	end
	-- A squad already hitting a valid target in reach keeps it; it looks for a better one
	-- only every few ticks (spread by id), which saves most of the searches in a big fight.
	local targetId: number? = nil
	local keep = u.engage
	if
		keep
		and u.mode ~= "ReturnBase"
		and (u.attackBuilding == nil or u.attackBuilding == keep)
		and (sim.tick + u.id) % RulesConfig.retargetTicks ~= 0
	then
		local d = targetDistance(sim, u, keep)
		if d and d <= stats.range then
			targetId = keep
		end
	end
	if not targetId then
		targetId = chooseTarget(sim, u)
	end
	u.engage = targetId
	if targetId then
		local d = targetDistance(sim, u, targetId) or INF
		if d <= stats.range then
			-- In range: stand and fight (combat step). Face the target. (stage 8q: it no longer
			-- counts as marching, so it fights in battle order, not in a column)
			u.moving = false
			local tx, tz = targetPosition(sim, targetId)
			if tx and tz then
				local dd = dist(u.x, u.z, tx, tz)
				if dd > 1e-6 then
					u.faceX, u.faceZ = (tx - u.x) / dd, (tz - u.z) / dd
				end
			end
			return
		end
		-- Close in: straight when the way is free, otherwise by path (re-planned once a second).
		local tx, tz = targetPosition(sim, targetId)
		if tx and tz then
			local isBuilding = sim.buildingById[targetId] ~= nil
			if not isBuilding and Grid.lineClear(sim.world, u.x, u.z, tx, tz) then
				u.path = { { x = tx, z = tz } }
			elseif (sim.tick >= u.repathTick or #u.path == 0) and takeSearch(sim) then
				u.repathTick = sim.tick + RulesConfig.repathTicks
				u.path = Grid.findPath(sim.world, u.x, u.z, tx, tz, 4000)
			end
			if isBuilding and #u.path == 0 then
				-- No way closer (houses or a palisade around it): break what stands in the way.
				local blocker = blockingBuilding(sim, u, stats.range)
				if blocker then
					u.engage = blocker.id
					u.moving = false
					local dd = dist(u.x, u.z, blocker.x, blocker.z)
					if dd > 1e-6 then
						u.faceX, u.faceZ = (blocker.x - u.x) / dd, (blocker.z - u.z) / dd
					end
					return
				end
			end
			u.pathRev = -1 -- the order path is re-planned after the fight
			local ox, oz = u.x, u.z
			moveAlong(u :: any, speed)
			if u.unitType == "Rider" and not isBuilding then
				u.charge = (u.charge or 0) + dist(ox, oz, u.x, u.z)
			end
			if (targetDistance(sim, u, targetId) or INF) <= stats.range then
				u.moving = false -- arrived at the foe: it fights from this tick on
			end
		end
		return
	end
	-- No fight: follow the order.
	if u.pathRev ~= sim.blockRev then
		if #u.path > 0 and u.pathRev ~= -1 and not pathBlocked(sim, u) then
			u.pathRev = sim.blockRev
		elseif dist(u.x, u.z, u.goalX, u.goalZ) > 4 then
			if not takeSearch(sim) then
				u.moving = false
				return -- re-planned on one of the next ticks; not "arrived" meanwhile
			end
			setPath(sim, u, u.goalX, u.goalZ)
		else
			u.pathRev = sim.blockRev
			u.path = {}
		end
	end
	if #u.path > 0 then
		moveAlong(u :: any, speed)
	else
		u.moving = false
		u.arrived = true
		if u.mode == "ReturnBase" then
			u.mode = "Hold"
		end
		-- Shift-queued waypoints: on to the next one.
		local nextOrder = u.orders[1]
		if nextOrder and takeSearch(sim) then
			table.remove(u.orders, 1)
			u.mode = "MoveTo"
			u.targetTag = nextOrder.tag
			u.attackBuilding = nil
			setPath(sim, u, nextOrder.x, nextOrder.z)
		end
	end
end

-- Combat --------------------------------------------------------------------------------------

-- seat / node: set for arrows from a beacon (attacker 0 then).
-- `kind`: the attacking unit's type, kept with the blow (the unit may fall in the same tick)
type Hit = {
	attacker: number,
	target: number,
	damage: number,
	seat: number?,
	node: string?,
	heavy: boolean?,
	kind: string?,
	charge: boolean?,
}

local function hitSeat(sim: Sim, hit: Hit): number?
	return hit.seat or sim.owner[hit.attacker]
end

local function damageAgainst(
	sim: Sim,
	attackerSeat: Seat,
	base: number,
	targetId: number,
	vsBuildings: number,
	counters: UnitType?
): number
	local o = sim.unitById[targetId]
	if o then
		local dmg = base * weaponsMult(attackerSeat) * armorMult(sim.seats[o.seat])
		if counters and counters == o.unitType then
			dmg *= RulesConfig.counterMultiplier
		end
		return dmg
	end
	local w = sim.workerById[targetId]
	if w then
		return base * weaponsMult(attackerSeat) * RulesConfig.workerDamageMultiplier
	end
	local h = sim.heroById[targetId]
	if h then
		return base * weaponsMult(attackerSeat) * heroArmor(sim.seats[h.seat])
	end
	if sim.campById[targetId] then
		return base * weaponsMult(attackerSeat)
	end
	return base * weaponsMult(attackerSeat) * vsBuildings
end

-- A beacon that changes hands (or is freed) loses one level and any upgrade in progress.
local function demoteBeacon(beacon: Beacon)
	beacon.level = math.max(1, beacon.level - 1)
	beacon.upgradeLeft = 0
	beacon.upgradeTotal = 0
	beacon.cooldown = 0
end

local function eliminate(sim: Sim, seat: Seat)
	if not seat.alive then
		return
	end
	seat.alive = false
	seat.eliminatedTick = sim.tick
	for _, b in sim.buildings do
		if b.seat == seat.seatId and b.alive then
			removeBuilding(sim, b)
			emit(sim, { kind = "razed", a = b.id, seat = seat.seatId, tick = sim.tick })
		end
	end
	for _, u in sim.units do
		if u.seat == seat.seatId then
			u.hp = 0
		end
	end
	for _, w in sim.workers do
		if w.seat == seat.seatId then
			w.hp = 0
		end
	end
	for _, beacon in sim.beaconList do
		if beacon.owner == seat.seatId then
			demoteBeacon(beacon)
			beacon.owner = nil
			beacon.scoring = false
			beacon.status = if beacon.isCenter and sim.tick <= sim.centerOpenTick then "Locked" else "Neutral"
		end
	end
	emit(sim, { kind = "eliminated", seat = seat.seatId, tick = sim.tick })
end

local function dropCargo(sim: Sim, u: Unit)
	local cargo = sim.cargo
	if cargo and cargo.carrier == u.id then
		local cx, cz = MapConfig.cellOf(u.x, u.z)
		local nx, nz = Grid.nearestWalkable(sim.world, cx, cz, 6)
		local x, z = u.x, u.z
		if nx and nz then
			x, z = MapConfig.cellCenter(nx, nz)
		end
		cargo.carrier = nil
		cargo.x, cargo.z = x, z
		cargo.pickupSeat = nil
		cargo.pickupProgress = 0
		cargo.lockedUntil = sim.tick + RulesConfig.cargoDropLockTicks
		emit(sim, { kind = "cargoDrop", a = u.id, seat = u.seat, tick = sim.tick })
	end
end

-- What a hero swings at: the nearest enemy squad, hero or worker in reach, else a building.
-- What the hero hits: its last foe while that one stays in reach; otherwise the best foe in
-- reach, where a foe in front of the hero (where the avatar looks or walks) counts as closer.
-- Squads first, then heroes, workers and camps; buildings only when nothing else is near.
local function heroTarget(sim: Sim, hero: Types.Hero, hx: number, hz: number): number?
	local cfg = RulesConfig.hero
	local range = cfg.range
	local seat = sim.seats[hero.seat]
	local fx, fz = seat.commanderFaceX, seat.commanderFaceZ
	local function score(x: number, z: number): number?
		local d = dist(hx, hz, x, z)
		if d > range + 2 then
			return nil
		end
		if d > 1e-6 then
			local facing = ((x - hx) * fx + (z - hz) * fz) / d -- -1 behind .. 1 straight ahead
			return d - facing * cfg.facingBonus
		end
		return d - cfg.facingBonus
	end
	-- stick to the current foe
	local last = hero.lastTarget
	if last then
		local o = sim.unitById[last]
		local w = sim.workerById[last]
		local other = sim.heroById[last]
		local camp = sim.campById[last]
		local x, z = nil, nil
		if o and o.hp > 0 then
			x, z = o.x, o.z
		elseif w and w.hp > 0 then
			x, z = w.x, w.z
		elseif other and heroActive(sim, other) then
			x, z = heroPos(sim, other)
		elseif camp and camp.alive then
			x, z = camp.x, camp.z
		end
		if x and z and dist(hx, hz, x, z) <= range + 2 then
			return last
		end
	end
	local best: number? = nil
	local bestS = math.huge
	local function consider(id: number, x: number, z: number)
		local sc = score(x, z)
		if sc and sc < bestS then
			best, bestS = id, sc
		end
	end
	for _, o in near(sim.space.units, hx, hz, range + 2, nearUnits2) do
		if foe(sim, o.seat, hero.seat) and o.hp > 0 then
			consider(o.id, o.x, o.z)
		end
	end
	if best then
		return best
	end
	for _, other in sim.seats do
		if foe(sim, other.seatId, hero.seat) and heroActive(sim, other.hero) then
			consider(other.hero.id, other.commanderX, other.commanderZ)
		end
	end
	if best then
		return best
	end
	for _, w in near(sim.space.workers, hx, hz, range + 2, nearWorkers) do
		if foe(sim, w.seat, hero.seat) and w.hp > 0 then
			consider(w.id, w.x, w.z)
		end
	end
	for _, camp in sim.camps do
		if camp.alive then
			consider(camp.id, camp.x, camp.z)
		end
	end
	if best then
		return best
	end
	local bestD = range
	for _, b in near(sim.space.buildings, hx, hz, range + BUILDING_REACH, nearBuildings) do
		if foe(sim, b.seat, hero.seat) and b.alive then
			local d = Grid.distanceToRect(hx, hz, b.cx, b.cz, b.size)
			if d <= bestD then
				best, bestD = b.id, d
			end
		end
	end
	return best
end

local function heroHitDamage(sim: Sim, seat: Seat, targetId: number): number
	local base = heroDamage(seat)
	local o = sim.unitById[targetId]
	if o then
		return base * armorMult(sim.seats[o.seat])
	end
	if sim.workerById[targetId] then
		return base * RulesConfig.workerDamageMultiplier
	end
	local h = sim.heroById[targetId]
	if h then
		return base * heroArmor(sim.seats[h.seat])
	end
	if sim.campById[targetId] then
		return base
	end
	return base * RulesConfig.hero.vsBuildings
end

-- A squad that finished an enemy: count it, and promote it at the kill thresholds.
-- Mastery points (stage 7i) to the troop type (or the hero) that landed a blow.
local function creditMastery(sim: Sim, seat: Seat, hit: Hit, points: number)
	local key = nil
	if hit.kind then
		key = "mastery" .. hit.kind
	elseif sim.heroById[hit.attacker] then
		key = "masteryHero"
	end
	local stats = seat.stats :: any
	if key and stats[key] ~= nil then
		stats[key] += points
	end
end

local function creditKill(sim: Sim, attackerId: number)
	local u = sim.unitById[attackerId]
	if not u or u.hp <= 0 then
		return
	end
	u.kills += 1
	local thresholds = RulesConfig.veterancy.killsForRank
	local rank = 0
	for i, need in thresholds do
		if u.kills >= need then
			rank = i
		end
	end
	if rank > u.rank then
		u.rank = rank
		emit(sim, { kind = "rankUp", a = u.id, seat = u.seat, amount = rank, tick = sim.tick })
	end
end

local function stepCombat(sim: Sim)
	local hits: { Hit } = {}
	for _, u in sim.units do
		local targetId = u.engage
		if targetId and u.cooldown <= 0 then
			local stats = RulesConfig.units[u.unitType]
			local d = targetDistance(sim, u, targetId)
			if d and d <= stats.range then
				local damage =
					damageAgainst(sim, sim.seats[u.seat], stats.damage, targetId, stats.vsBuildings, stats.counters)
				damage *= 1 + u.rank * RulesConfig.veterancy.damagePerRank
				damage *= 1 + u.tier * RulesConfig.levelEffects.unitBonus
				-- stage 8q: a rider that ran at its foe lands a charge
				local charge = (u.charge or 0) >= RulesConfig.charge.distance and sim.buildingById[targetId] == nil
				if charge then
					damage *= RulesConfig.charge.multiplier
				end
				u.charge = 0
				table.insert(hits, {
					attacker = u.id,
					target = targetId,
					damage = damage,
					kind = u.unitType :: string,
					charge = charge,
				})
				u.cooldown = RulesConfig.attackCooldownTicks
			end
		end
	end
	-- Heroes swing at the foe in front of them, also on the move. Blows in a row make a combo:
	-- every third one is a heavy blow that also cleaves the enemy squads around the target.
	local heroCfg = RulesConfig.hero
	for _, seat in sim.seats do
		local h = seat.hero
		h.engage = nil
		if heroActive(sim, h) then
			local target = heroTarget(sim, h, seat.commanderX, seat.commanderZ)
			h.engage = target
			h.lastTarget = target
			if target and h.cooldown <= 0 then
				if sim.tick - h.lastSwingTick > heroCfg.cooldown + heroCfg.comboWindowTicks then
					h.combo = 0
				end
				h.combo += 1
				h.lastSwingTick = sim.tick
				local heavy = h.combo >= heroCfg.comboHits
				local damage = heroHitDamage(sim, seat, target)
				if heavy then
					h.combo = 0
					damage *= heroCfg.heavyMultiplier
					local tx, tz = targetPosition(sim, target)
					if tx and tz then
						for _, o in near(sim.space.units, tx, tz, heroCfg.cleaveRadius, nearUnits2) do
							if
								o.id ~= target
								and foe(sim, o.seat, seat.seatId)
								and o.hp > 0
								and dist(tx, tz, o.x, o.z) <= heroCfg.cleaveRadius
							then
								table.insert(hits, {
									attacker = h.id,
									target = o.id,
									damage = heroHitDamage(sim, seat, o.id) * heroCfg.cleaveShare,
								})
							end
						end
					end
				end
				table.insert(hits, { attacker = h.id, target = target, damage = damage, heavy = heavy })
				h.cooldown = heroCfg.cooldown
			end
		end
	end
	-- Towers and Town Halls shoot the nearest enemy: squads first, then a hero, then workers.
	for _, b in sim.buildings do
		local attack = RulesConfig.buildings[b.btype].attack
		if attack and b.built and b.alive then
			if b.cooldown > 0 then
				b.cooldown -= 1
			else
				local best: number? = nil
				local bestD = INF
				local reach = attack.range + b.size * MapConfig.cellSize / 2 + RulesConfig.levelEffects.range[b.level]
				for _, u in near(sim.space.units, b.x, b.z, reach, nearUnits2) do
					if foe(sim, u.seat, b.seat) and u.hp > 0 then
						local d = dist(b.x, b.z, u.x, u.z)
						if d <= reach and d < bestD then
							best, bestD = u.id, d
						end
					end
				end
				if not best then
					for _, seat in sim.seats do
						if foe(sim, seat.seatId, b.seat) and heroActive(sim, seat.hero) then
							local d = dist(b.x, b.z, seat.commanderX, seat.commanderZ)
							if d <= reach and d < bestD then
								best, bestD = seat.hero.id, d
							end
						end
					end
				end
				if not best then
					for _, w in near(sim.space.workers, b.x, b.z, reach, nearWorkers) do
						if foe(sim, w.seat, b.seat) and w.hp > 0 then
							local d = dist(b.x, b.z, w.x, w.z)
							if d <= reach and d < bestD then
								best, bestD = w.id, d
							end
						end
					end
				end
				if best then
					local seat = sim.seats[b.seat]
					local dmg = attack.damage * RulesConfig.levelEffects.attack[b.level]
					if b.btype == "Tower" and seat.upgrades.Masonry then
						dmg *= RulesConfig.effects.masonryTower
					end
					local o = sim.unitById[best]
					local h = sim.heroById[best]
					if o then
						dmg *= armorMult(sim.seats[o.seat])
					elseif h then
						dmg *= RulesConfig.hero.towerMultiplier * heroArmor(sim.seats[h.seat])
					else
						dmg *= RulesConfig.workerDamageMultiplier
					end
					table.insert(hits, { attacker = b.id, target = best, damage = dmg })
					b.cooldown = attack.cooldown
				end
			end
		end
	end
	-- Fortified beacons (level 2+) shoot squads on and around them, then a hero.
	-- A hero alone takes the heavy tower damage: beacons are taken with troops.
	for _, beacon in sim.beaconList do
		local owner = beacon.owner
		local attack = RulesConfig.beaconAttack[beacon.level]
		if not owner or not attack or beacon.status == "Locked" then
			continue
		end
		if beacon.cooldown > 0 then
			beacon.cooldown -= 1
			continue
		end
		local node = MapConfig.node(beacon.id)
		local reach = beacon.radius + attack.range
		local best: number? = nil
		local bestD = INF
		for _, u in near(sim.space.units, node.x, node.z, reach, nearUnits2) do
			if foe(sim, u.seat, owner) and u.hp > 0 then
				local d = dist(node.x, node.z, u.x, u.z)
				if d <= reach and d < bestD then
					best, bestD = u.id, d
				end
			end
		end
		if not best then
			for _, seat in sim.seats do
				if foe(sim, seat.seatId, owner) and heroActive(sim, seat.hero) then
					local d = dist(node.x, node.z, seat.commanderX, seat.commanderZ)
					if d <= reach and d < bestD then
						best, bestD = seat.hero.id, d
					end
				end
			end
		end
		if best then
			local dmg = attack.damage
			local o = sim.unitById[best]
			local h = sim.heroById[best]
			if o then
				dmg *= armorMult(sim.seats[o.seat])
			elseif h then
				dmg *= RulesConfig.hero.towerMultiplier * heroArmor(sim.seats[h.seat])
			end
			table.insert(hits, { attacker = 0, target = best, damage = dmg, seat = owner, node = beacon.id })
			beacon.cooldown = attack.cooldown
		end
	end
	-- Neutral camps strike whoever comes close: squads first, then a hero, then workers.
	local campCfg = RulesConfig.camp
	for _, camp in sim.camps do
		if not camp.alive then
			continue
		end
		if camp.cooldown > 0 then
			camp.cooldown -= 1
			continue
		end
		local reach = campCfg.aggroRadius
		local best: number? = nil
		local bestD = reach
		for _, u in near(sim.space.units, camp.x, camp.z, reach, nearUnits2) do
			if u.hp > 0 then
				local d = dist(camp.x, camp.z, u.x, u.z)
				if d <= bestD then
					best, bestD = u.id, d
				end
			end
		end
		if not best then
			for _, seat in sim.seats do
				if heroActive(sim, seat.hero) then
					local d = dist(camp.x, camp.z, seat.commanderX, seat.commanderZ)
					if d <= bestD then
						best, bestD = seat.hero.id, d
					end
				end
			end
		end
		if not best then
			for _, w in near(sim.space.workers, camp.x, camp.z, reach, nearWorkers) do
				if w.hp > 0 then
					local d = dist(camp.x, camp.z, w.x, w.z)
					if d <= bestD then
						best, bestD = w.id, d
					end
				end
			end
		end
		if best then
			local dmg = campCfg.damage * (1 + 0.15 * camp.round)
			local o = sim.unitById[best]
			local h = sim.heroById[best]
			if o then
				dmg *= armorMult(sim.seats[o.seat])
			elseif h then
				dmg *= heroArmor(sim.seats[h.seat])
			else
				dmg *= RulesConfig.workerDamageMultiplier
			end
			table.insert(hits, { attacker = camp.id, target = best, damage = dmg })
			camp.cooldown = campCfg.cooldown
		end
	end
	-- Apply simultaneously.
	for _, hit in hits do
		local kind = "attack"
		local o = sim.unitById[hit.target]
		if o then
			hit.damage *= 1 - o.rank * RulesConfig.veterancy.armorPerRank
			o.hp = math.max(0, o.hp - hit.damage)
			if hit.node == nil and foe(sim, sim.owner[hit.attacker] or 0, o.seat) then
				o.lastHitBy = hit.attacker
				o.lastHitTick = sim.tick
			end
		else
			local w = sim.workerById[hit.target]
			local h = sim.heroById[hit.target]
			if w then
				w.hp = math.max(0, w.hp - hit.damage)
			elseif h then
				if h.alive then
					h.hp = math.max(0, h.hp - hit.damage)
					h.lastHurtTick = sim.tick
				end
			else
				local b = sim.buildingById[hit.target]
				local camp = sim.campById[hit.target]
				if b then
					b.hp = math.max(0, b.hp - hit.damage)
					b.lastHitTick = sim.tick
					kind = "hitBuilding"
				elseif camp and camp.alive then
					local dealt = math.min(camp.hp, hit.damage)
					camp.hp = math.max(0, camp.hp - hit.damage)
					camp.lastHitTick = sim.tick
					local by = hitSeat(sim, hit)
					if by then
						camp.damageBy[by] = (camp.damageBy[by] or 0) + dealt
					end
				end
			end
		end
		emit(sim, {
			kind = kind,
			a = hit.attacker,
			b = hit.target,
			amount = hit.damage,
			node = hit.node,
			seat = hit.seat,
			text = if hit.heavy then "heavy" elseif hit.charge then "charge" else nil,
			tick = sim.tick,
		})
	end
	-- Remove the fallen. Buildings first: a fallen Town Hall eliminates the whole seat.
	for _, b in sim.buildings do
		if b.alive and b.hp <= 0 then
			removeBuilding(sim, b)
			local killer: number? = nil
			local blow: Hit? = nil
			for _, hit in hits do
				if hit.target == b.id then
					killer = hitSeat(sim, hit)
					blow = hit
				end
			end
			if killer and foe(sim, killer, b.seat) then
				local ks = sim.seats[killer]
				ks.stats.razed += 1
				if blow then
					creditMastery(sim, ks, blow, 3)
				end
				if b.btype == "TownHall" then
					ks.stats.townHalls += 1
				end
				local trophy = RulesConfig.trophies[b.btype] or 0
				if trophy > 0 and ks.alive then
					ks.score += trophy
					emit(sim, { kind = "trophy", seat = killer, amount = trophy, text = b.btype, tick = sim.tick })
				end
			end
			emit(sim, { kind = "razed", a = b.id, seat = b.seat, text = b.btype, tick = sim.tick })
			if b.btype == "TownHall" then
				eliminate(sim, sim.seats[b.seat])
			end
		end
	end
	local liveBuildings: { Building } = {}
	for _, b in sim.buildings do
		if b.alive then
			table.insert(liveBuildings, b)
		end
	end
	sim.buildings = liveBuildings
	for _, camp in sim.camps do
		if camp.alive and camp.hp <= 0 then
			camp.alive = false
			camp.respawnTick = sim.tick + campCfg.respawnTicks
			-- The reward goes to whoever did the most of the work, not to the last arrow.
			local winner: number? = nil
			for _, hit in hits do
				if hit.target == camp.id then
					winner = hitSeat(sim, hit) or winner
				end
			end
			local most = 0
			for seatId, amount in camp.damageBy do
				if amount > most or (amount == most and seatId == winner) then
					winner, most = seatId, amount
				end
			end
			camp.damageBy = {}
			local seat = if winner then sim.seats[winner] else nil
			if seat and seat.alive then
				local gold = if camp.kind == "Gold"
					then campCfg.gold
					else math.floor(campCfg.gold * campCfg.bannerGoldShare)
				seat.gold = math.min(RulesConfig.maxResource, seat.gold + gold)
				seat.stats.camps += 1
				if camp.kind == "Banner" then
					-- the banner of the camp: a star and full health for the squads that took it
					for _, u in sim.units do
						if
							u.seat == seat.seatId
							and u.hp > 0
							and dist(u.x, u.z, camp.x, camp.z) <= campCfg.rewardRadius
						then
							u.hp = u.maxHp
							if u.rank < #RulesConfig.veterancy.killsForRank then
								u.rank += 1
								emit(
									sim,
									{ kind = "rankUp", a = u.id, seat = u.seat, amount = u.rank, tick = sim.tick }
								)
							end
						end
					end
				end
				emit(sim, {
					kind = "campCleared",
					a = camp.id,
					seat = seat.seatId,
					text = camp.kind,
					amount = gold,
					tick = sim.tick,
				})
			else
				emit(sim, { kind = "campCleared", a = camp.id, text = camp.kind, amount = 0, tick = sim.tick })
			end
		end
	end

	local liveUnits: { Unit } = {}
	for _, u in sim.units do
		if u.hp <= 0 then
			dropCargo(sim, u)
			u.alive = false
			sim.unitById[u.id] = nil
			for _, hit in hits do
				if hit.target == u.id then
					local killer = hitSeat(sim, hit)
					if killer and foe(sim, killer, u.seat) then
						sim.seats[killer].stats.kills += 1
						creditMastery(sim, sim.seats[killer], hit, 1)
						creditKill(sim, hit.attacker)
						break
					end
				end
			end
			emit(sim, { kind = "death", a = u.id, seat = u.seat, tick = sim.tick })
		else
			table.insert(liveUnits, u)
		end
	end
	sim.units = liveUnits
	local liveWorkers: { Worker } = {}
	for _, w in sim.workers do
		if w.hp <= 0 then
			releaseWork(sim, w)
			for _, hit in hits do
				if hit.target == w.id and foe(sim, hitSeat(sim, hit) or 0, w.seat) then
					creditKill(sim, hit.attacker)
					break
				end
			end
			w.alive = false
			sim.workerById[w.id] = nil
			emit(sim, { kind = "workerDeath", a = w.id, seat = w.seat, tick = sim.tick })
		else
			table.insert(liveWorkers, w)
		end
	end
	sim.workers = liveWorkers
	for _, seat in sim.seats do
		local h = seat.hero
		if h.alive and h.hp <= 0 then
			h.alive = false
			h.engage = nil
			h.respawnTick = sim.tick + RulesConfig.hero.respawnTicks
			for _, hit in hits do
				if hit.target == h.id then
					local killer = hitSeat(sim, hit)
					if killer and foe(sim, killer, seat.seatId) then
						creditKill(sim, hit.attacker)
						local ks = sim.seats[killer]
						ks.stats.kills += 1
						ks.stats.heroKills += 1
						creditMastery(sim, ks, hit, 1)
						ks.gold = math.min(RulesConfig.maxResource, ks.gold + RulesConfig.hero.bountyGold)
						local trophy = RulesConfig.trophies.Hero
						ks.score += trophy
						emit(sim, { kind = "trophy", seat = killer, amount = trophy, text = "Hero", tick = sim.tick })
						break
					end
				end
			end
			emit(sim, { kind = "heroDeath", a = h.id, seat = seat.seatId, tick = sim.tick })
		end
	end
end

-- In front of the own Town Hall: where a hero rises and where it stands guard. If a
-- building now stands on that spot, the nearest free cell.
local function homeSpot(sim: Sim, seat: Seat): (number, number)
	local base = MapConfig.node(seat.baseId)
	local fx, fz = MapConfig.forwardOfSeat(seat.seatId)
	local x, z = base.x + fx * 20, base.z + fz * 20
	if not Grid.walkableAt(sim.world, x, z) then
		local cx, cz = MapConfig.cellOf(x, z)
		local nx, nz = Grid.nearestWalkable(sim.world, cx, cz, 6)
		if nx and nz then
			x, z = MapConfig.cellCenter(nx, nz)
		end
	end
	return x, z
end
function MatchSim.homeSpot(sim: Sim, seatId: number): (number, number)
	return homeSpot(sim, sim.seats[seatId])
end

-- Heroes: cooldowns, healing, respawn at home.
local function stepHeroes(sim: Sim)
	for _, seat in sim.seats do
		local h = seat.hero
		local maxHp = heroMaxHp(seat)
		if maxHp ~= h.maxHp then
			h.hp = h.hp * maxHp / h.maxHp
			h.maxHp = maxHp
		end
		if not h.alive then
			if seat.alive and sim.tick >= h.respawnTick then
				h.alive = true
				h.hp = h.maxHp
				h.cooldown = 0
				-- rises in front of the own Town Hall (the server puts the avatar there too)
				seat.commanderX, seat.commanderZ = homeSpot(sim, seat)
				h.path = {}
				h.goalX, h.goalZ = nil, nil
				h.retreating = false
				h.lastTarget = nil
				emit(sim, { kind = "heroRespawn", a = h.id, seat = seat.seatId, tick = sim.tick })
			end
			continue
		end
		if h.cooldown > 0 then
			h.cooldown -= 1
		end
		if h.hp < h.maxHp then
			local hall = townHallOf(sim, seat.seatId)
			local regen = 0
			if hall and dist(hall.x, hall.z, seat.commanderX, seat.commanderZ) <= RulesConfig.hero.homeRadius then
				regen = RulesConfig.hero.homeRegenPerTick
			elseif sim.tick - h.lastHurtTick >= RulesConfig.hero.regenDelayTicks then
				regen = RulesConfig.hero.regenPerTick
			end
			h.hp = math.min(h.maxHp, h.hp + regen)
		end
	end
end

-- Smart hero ------------------------------------------------------------------------------------
-- A hero nobody drives (every bot's hero; a player's hero while the player lets it act on its
-- own) picks a task twice a second and walks there on the grid like a squad:
--   Heal    hurt: back to the Town Hall (it heals fast there) until nearly whole
--   Defend  enemy squads at the own Town Hall
--   Fight   a foe close by (squad, hero, worker), never alone under enemy towers
--   Army    with the biggest group of own squads, a little behind it
--   Beacon  the nearest easy beacon (not fortified, nobody guarding it)
--   Guard   in front of the own Town Hall
-- Squads that follow the hero are not "the army" it walks with: they escort it instead.
-- The sword works as for a driven hero: it swings at whatever is in reach (stepCombat).

local heroUnits: { Unit } = {}
local heroUnits2: { Unit } = {}
local HERO_RESEARCH_TICKS = 30 -- a goal the last search could not reach is searched again after 3 s
local HERO_REPATH_TICKS = 15 -- a moving goal off the straight line is searched at most every 1.5 s
local heroWorkers: { Worker } = {}
local heroBuildings: { Building } = {}

-- Would a hero standing here draw the arrows of enemy towers, halls or fortified beacons,
-- with no own squad close by to take them?
local function heroExposed(sim: Sim, seat: Seat, x: number, z: number): boolean
	local cfg = RulesConfig.hero.brain
	for _, u in near(sim.space.units, x, z, cfg.escortRadius, heroUnits2) do
		if u.seat == seat.seatId and u.hp > 0 and dist(u.x, u.z, x, z) <= cfg.escortRadius then
			return false
		end
	end
	for _, b in sim.buildings do
		local attack = RulesConfig.buildings[b.btype].attack
		if attack and b.alive and b.built and foe(sim, b.seat, seat.seatId) then
			local reach = attack.range
				+ b.size * MapConfig.cellSize / 2
				+ RulesConfig.levelEffects.range[b.level]
				+ cfg.towerMargin
			if dist(b.x, b.z, x, z) <= reach then
				return true
			end
		end
	end
	for _, beacon in sim.beaconList do
		local attack = RulesConfig.beaconAttack[beacon.level]
		if attack and beacon.owner and foe(sim, beacon.owner, seat.seatId) and beacon.status ~= "Locked" then
			local node = MapConfig.node(beacon.id)
			if dist(node.x, node.z, x, z) <= beacon.radius + attack.range + cfg.towerMargin then
				return true
			end
		end
	end
	return false
end

local function enemySquadNear(sim: Sim, seatId: number, x: number, z: number, radius: number): boolean
	for _, u in near(sim.space.units, x, z, radius, heroUnits2) do
		if foe(sim, u.seat, seatId) and u.hp > 0 and dist(u.x, u.z, x, z) <= radius then
			return true
		end
	end
	return false
end

-- The task and where to go (and how close to stop).
local function heroThink(sim: Sim, seat: Seat): (Types.HeroTask, number, number, number)
	local h = seat.hero
	local cfg = RulesConfig.hero.brain
	local hx, hz = seat.commanderX, seat.commanderZ
	local homeX, homeZ = homeSpot(sim, seat)
	local hall = townHallOf(sim, seat.seatId)

	if h.retreating then
		if h.hp >= h.maxHp * cfg.healedAt then
			h.retreating = false
		end
	elseif h.hp < h.maxHp * cfg.retreatAt then
		h.retreating = true
	end
	if h.retreating then
		return "Heal", homeX, homeZ, 3
	end

	if hall then
		local best: Unit? = nil
		local bestD = INF
		for _, u in near(sim.space.units, hall.x, hall.z, cfg.defendRadius, heroUnits) do
			if foe(sim, u.seat, seat.seatId) and u.hp > 0 then
				local d = dist(u.x, u.z, hall.x, hall.z)
				if d <= cfg.defendRadius and d < bestD then
					best, bestD = u, d
				end
			end
		end
		if best then
			return "Defend", best.x, best.z, 4
		end
		-- an enemy hero raiding the base alone
		for _, other in sim.seats do
			if foe(sim, other.seatId, seat.seatId) and heroActive(sim, other.hero) then
				if dist(other.commanderX, other.commanderZ, hall.x, hall.z) <= cfg.defendRadius then
					return "Defend", other.commanderX, other.commanderZ, 4
				end
			end
		end
	end

	local foeX: number?, foeZ: number? = nil, nil
	local foeD = INF
	local function consider(x: number, z: number)
		local d = dist(hx, hz, x, z)
		if d <= cfg.fightRadius and d < foeD and not heroExposed(sim, seat, x, z) then
			foeX, foeZ, foeD = x, z, d
		end
	end
	for _, u in near(sim.space.units, hx, hz, cfg.fightRadius, heroUnits) do
		if foe(sim, u.seat, seat.seatId) and u.hp > 0 then
			consider(u.x, u.z)
		end
	end
	for _, other in sim.seats do
		if foe(sim, other.seatId, seat.seatId) and heroActive(sim, other.hero) then
			consider(other.commanderX, other.commanderZ)
		end
	end
	if not foeX then
		for _, w in near(sim.space.workers, hx, hz, cfg.fightRadius, heroWorkers) do
			if foe(sim, w.seat, seat.seatId) and w.hp > 0 then
				consider(w.x, w.z)
			end
		end
	end
	if foeX and foeZ then
		return "Fight", foeX, foeZ, 4
	end
	-- Stage 9t: an enemy building in reach (the army storms a tower, a house stands alone): the
	-- general joins in, at the building's nearest side, instead of watching from behind. A
	-- defended one (a tower, a fortified beacon) only with the army beside it.
	do
		local bx: number?, bz: number? = nil, nil
		local bestD = cfg.fightRadius
		for _, b in near(sim.space.buildings, hx, hz, cfg.fightRadius + BUILDING_REACH, heroBuildings) do
			if foe(sim, b.seat, seat.seatId) and b.alive then
				local d = Grid.distanceToRect(hx, hz, b.cx, b.cz, b.size)
				if d < bestD and not heroExposed(sim, seat, b.x, b.z) then
					bx, bz = Grid.nearestOnRect(hx, hz, b.cx, b.cz, b.size)
					bestD = d
				end
			end
		end
		if bx and bz then
			return "Fight", bx, bz, RulesConfig.hero.range * 0.5
		end
	end

	-- The biggest group of own squads (not those escorting the hero).
	local groupSize = 0
	local ax: number?, az: number? = nil, nil
	for _, u in sim.units do
		if u.seat == seat.seatId and u.mode ~= "Follow" then
			local count, sx, sz = 0, 0, 0
			for _, o in near(sim.space.units, u.x, u.z, cfg.armyRadius, heroUnits) do
				if o.seat == seat.seatId and o.mode ~= "Follow" and dist(o.x, o.z, u.x, u.z) <= cfg.armyRadius then
					count += 1
					sx += o.x
					sz += o.z
				end
			end
			if count > groupSize then
				groupSize, ax, az = count, sx / count, sz / count
			end
		end
	end
	local armyX: number?, armyZ: number? = nil, nil
	if ax and az then
		local dx, dz = homeX - ax, homeZ - az
		local d = math.sqrt(dx * dx + dz * dz)
		armyX, armyZ = ax, az
		if d > cfg.behind then
			armyX, armyZ = ax + dx / d * cfg.behind, az + dz / d * cfg.behind
		end
		if d > cfg.fieldDistance then
			return "Army", armyX, armyZ, 4
		end
	end

	local beaconX: number?, beaconZ: number? = nil, nil
	local beaconD = INF
	for _, beacon in sim.beaconList do
		if
			(beacon.owner == nil or foe(sim, beacon.owner, seat.seatId))
			and beacon.level < 2
			and beacon.status ~= "Locked"
		then
			local node = MapConfig.node(beacon.id)
			local d = dist(homeX, homeZ, node.x, node.z)
			if
				d <= cfg.beaconReach
				and d < beaconD
				and not heroExposed(sim, seat, node.x, node.z)
				and not enemySquadNear(sim, seat.seatId, node.x, node.z, beacon.radius + 12)
				and not campNear(sim, node.x, node.z, 20)
			then
				beaconX, beaconZ, beaconD = node.x, node.z, d
			end
		end
	end
	if beaconX and beaconZ and sim.tick >= (seat.heroHoldUntil or 0) then
		return "Beacon", beaconX, beaconZ, 2
	end
	if armyX and armyZ then
		return "Army", armyX, armyZ, 4
	end
	return "Guard", homeX, homeZ, 3
end

local function heroSetGoal(sim: Sim, seat: Seat, gx: number, gz: number, stop: number)
	local h = seat.hero
	gx, gz = clampToArena(gx, gz)
	h.stop = stop
	local sameGoal = h.goalX ~= nil and h.goalZ ~= nil and dist(h.goalX, h.goalZ, gx, gz) < 3
	local fresh = h.pathRev == sim.blockRev
	if sameGoal and fresh and #h.path > 0 then
		return -- the same goal: keep walking the route
	end
	local x, z = seat.commanderX, seat.commanderZ
	local straight = dist(x, z, gx, gz) <= stop or Grid.lineClear(sim.world, x, z, gx, gz)
	if not straight and fresh then
		local since = sim.tick - h.searchTick
		if sameGoal and since < HERO_RESEARCH_TICKS then
			-- the last search ended short of this goal (it stands in a wood or a building):
			-- do not search the whole map again every half second
			return
		end
		if #h.path > 0 and since < HERO_REPATH_TICKS then
			return -- a moving goal (the army walks on): keep the fresh route a moment longer
		end
	end
	h.goalX, h.goalZ = gx, gz
	h.pathRev = sim.blockRev
	if dist(x, z, gx, gz) <= stop then
		h.path = {}
	elseif straight then
		h.path = { { x = gx, z = gz } }
	else
		h.searchTick = sim.tick
		h.path = orderPath(sim, x, z, gx, gz)
	end
end

local function heroWalk(sim: Sim, seat: Seat)
	local h = seat.hero
	local path = h.path
	local x, z = seat.commanderX, seat.commanderZ
	if h.goalX and h.goalZ and dist(x, z, h.goalX, h.goalZ) <= h.stop then
		table.clear(path)
	end
	local budget = RulesConfig.hero.autoSpeed * TICK * slowAt(sim, x, z)
	while budget > 1e-6 and #path > 0 do
		local wp = path[1]
		local dx, dz = wp.x - x, wp.z - z
		local d = math.sqrt(dx * dx + dz * dz)
		if d > 1e-6 then
			seat.commanderFaceX, seat.commanderFaceZ = dx / d, dz / d
		end
		if d <= budget then
			x, z = wp.x, wp.z
			budget -= d
			table.remove(path, 1)
		else
			x += dx / d * budget
			z += dz / d * budget
			budget = 0
		end
	end
	seat.commanderX, seat.commanderZ = clampToArena(x, z)
	-- Standing: look at the foe it hits.
	if #path == 0 and h.lastTarget then
		local tx, tz = targetPosition(sim, h.lastTarget)
		if tx and tz then
			local dx, dz = tx - x, tz - z
			local d = math.sqrt(dx * dx + dz * dz)
			if d > 0.1 then
				seat.commanderFaceX, seat.commanderFaceZ = dx / d, dz / d
			end
		end
	end
end

local function stepSmartHeroes(sim: Sim)
	local cfg = RulesConfig.hero.brain
	for _, seat in sim.seats do
		local h = seat.hero
		if not (seat.alive and h.alive and heroDriven(seat)) then
			h.task = nil
			continue
		end
		if h.goalX == nil or (sim.tick + seat.seatId) % cfg.thinkTicks == 0 then
			local task, gx, gz, stop = heroThink(sim, seat)
			h.task = task
			heroSetGoal(sim, seat, gx, gz, stop)
		end
		heroWalk(sim, seat)
	end
end

-- Production -----------------------------------------------------------------------------------

local function stepBuildings(sim: Sim)
	for _, b in sim.buildings do
		local seat = sim.seats[b.seat]
		if not b.built then
			local before = b.progress
			b.progress = math.min(b.buildTicks, b.progress + sim.speed)
			local gained = (b.progress - before) / math.max(1, b.buildTicks)
			b.hp = math.min(b.maxHp, b.hp + gained * b.maxHp * (1 - RulesConfig.foundationHpShare))
			if b.progress >= b.buildTicks then
				b.built = true
				seat.stats.built += 1
				emit(sim, { kind = "built", a = b.id, seat = b.seat, text = b.btype, tick = sim.tick })
			end
			continue
		end
		if b.upgradeLeft > 0 then
			b.upgradeLeft -= sim.speed
			if b.upgradeLeft <= 0 then
				b.upgradeLeft = 0
				b.upgradeTotal = 0
				b.level = math.min(RulesConfig.maxLevel, b.level + 1)
				if b.level >= 3 then
					seat.stats.upgrades3 += 1
				end
				rescaleHp(b, buildingMaxHp(seat, b.btype, b.level))
				emit(
					sim,
					{ kind = "upgraded", a = b.id, seat = b.seat, amount = b.level, text = b.btype, tick = sim.tick }
				)
			end
		end
		local item = b.queue[1]
		if item then
			item.ticksLeft -= sim.speed
			if item.ticksLeft <= 0 then
				table.remove(b.queue, 1)
				local x, z = exitPoint(sim, b, b.rallyX, b.rallyZ)
				if item.kind == "Worker" then
					spawnWorker(sim, seat, x, z, item.job)
				else
					local u = spawnUnit(sim, seat, item.kind :: UnitType, x, z, b.level - 1)
					setPath(sim, u, b.rallyX, b.rallyZ)
					u.mode = "MoveTo"
				end
				seat.stats.trained += 1
			end
		end
		if b.research then
			b.researchLeft -= sim.speed
			if b.researchLeft <= 0 then
				local rid = b.research :: Types.ResearchId
				seat.upgrades[rid] = true
				b.research = nil
				emit(sim, { kind = "research", a = b.id, seat = b.seat, text = rid, tick = sim.tick })
				if rid == "Masonry" then
					for _, other in sim.buildings do
						if other.seat == b.seat then
							rescaleHp(other, buildingMaxHp(seat, other.btype, other.level))
						end
					end
				end
			end
		end
	end
end

-- Cargo, beacons, payouts ------------------------------------------------------------------------

local function stepCargo(sim: Sim)
	local nextIndex = sim.cargoCount + 1
	local spawnTick = RulesConfig.cargoSpawnTicks[nextIndex]
	if spawnTick and sim.tick == spawnTick - RulesConfig.cargoWarningTicks then
		emit(sim, { kind = "cargoWarning", amount = nextIndex, tick = sim.tick })
	end
	if spawnTick and sim.tick >= spawnTick and sim.cargo == nil then
		sim.cargoCount = nextIndex
		sim.cargo = {
			index = nextIndex,
			x = 0,
			z = 0,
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
	if sim.tick >= cargo.expireTick then
		sim.cargo = nil
		emit(sim, { kind = "cargoExpired", amount = cargo.index, tick = sim.tick })
		return
	end
	if cargo.carrier then
		local carrier = sim.unitById[cargo.carrier]
		if not carrier then
			cargo.carrier = nil
			return
		end
		cargo.x, cargo.z = carrier.x, carrier.z
		local seat = sim.seats[carrier.seat]
		local hall = townHallOf(sim, seat.seatId)
		if
			hall
			and Grid.distanceToRect(carrier.x, carrier.z, hall.cx, hall.cz, hall.size)
				<= RulesConfig.cargoDeliverRadius - 10
		then
			seat.gold = math.min(RulesConfig.maxResource, seat.gold + RulesConfig.cargoGold)
			seat.wood = math.min(RulesConfig.maxResource, seat.wood + RulesConfig.cargoWood)
			seat.stats.deliveries += 1
			sim.cargo = nil
			emit(sim, {
				kind = "cargoDelivered",
				a = carrier.id,
				seat = seat.seatId,
				amount = RulesConfig.cargoGold,
				tick = sim.tick,
			})
		end
		return
	end
	if sim.tick < cargo.lockedUntil then
		return
	end
	local sides = 0
	local only: number? = nil
	local seen: { [number]: boolean } = {}
	for _, u in sim.units do
		-- a ram cannot carry the crystal, so it does not count as being there
		if
			u.unitType ~= "Ram"
			and not seen[sim.teamOf[u.seat]] -- allies do not block each other
			and dist(u.x, u.z, cargo.x, cargo.z) <= RulesConfig.cargoPickupRadius
		then
			seen[sim.teamOf[u.seat]] = true
			sides += 1
			only = u.seat
		end
	end
	if sides ~= 1 then
		cargo.pickupSeat = nil
		cargo.pickupProgress = 0
		return
	end
	-- the progress belongs to a team: two allies around the crystal never reset each other
	-- (which ally's unit is met first changes as units come and go)
	local team = sim.teamOf[only :: number]
	if cargo.pickupSeat == nil or sim.teamOf[cargo.pickupSeat] ~= team then
		cargo.pickupSeat = only
		cargo.pickupProgress = 0
	end
	cargo.pickupProgress += 1
	if cargo.pickupProgress >= RulesConfig.cargoPickupTicks then
		local best: Unit? = nil
		local bestD = INF
		for _, u in sim.units do
			if sim.teamOf[u.seat] == team and u.unitType ~= "Ram" then
				local d = dist(u.x, u.z, cargo.x, cargo.z)
				if d < bestD then
					best, bestD = u, d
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

-- Capture time of a beacon: longer when fortified.
local function captureNeed(beacon: Beacon): number
	return beacon.captureTicks * (RulesConfig.beaconCaptureFactor[beacon.level] or 1)
end
MatchSim.captureNeed = captureNeed

local function stepBeacons(sim: Sim)
	local centerLocked = sim.tick <= sim.centerOpenTick
	if sim.tick == sim.centerOpenTick then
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
		-- Presence is counted per team: allies on one beacon are one side, not a fight.
		-- `only` is the seat that would capture: the owner if its team holds the beacon,
		-- else the first seat of that team with troops there, else one with a hero there.
		local presentTeam: { [number]: boolean } = {}
		local troops: { [number]: boolean } = {}
		local here: { [number]: boolean } = {}
		local sides = 0
		local only: number? = nil
		local r2 = beacon.radius * beacon.radius
		for _, u in sim.units do
			if not here[u.seat] then
				local dx, dz = u.x - node.x, u.z - node.z
				if dx * dx + dz * dz <= r2 then
					here[u.seat] = true
					troops[u.seat] = true
				end
			end
		end
		-- A hero standing on the beacon counts like a squad of its side.
		for _, seat in sim.seats do
			if
				not here[seat.seatId]
				and heroActive(sim, seat.hero)
				and dist(seat.commanderX, seat.commanderZ, node.x, node.z) <= beacon.radius
			then
				here[seat.seatId] = true
			end
		end
		for _, seat in sim.seats do
			local id = seat.seatId
			if here[id] then
				local team = sim.teamOf[id]
				if not presentTeam[team] then
					presentTeam[team] = true
					sides += 1
					only = id
				elseif
					only
					and sim.teamOf[only] == team
					and (id == beacon.owner or (troops[id] and not troops[only]))
				then
					only = id
				end
			end
		end
		local ownerTeam = if beacon.owner then sim.teamOf[beacon.owner] else nil
		if sides >= 2 then
			-- A fight on the beacon freezes the capture where it is (no reset to zero).
			beacon.status = "Contested"
			beacon.scoring = false
		elseif
			sides == 1
			and sim.teamOf[only :: number] ~= ownerTeam
			and (beacon.level < 2 or troops[only :: number])
		then
			-- (a fortified beacon is not taken by a hero alone: it needs a squad)
			local challenger = only :: number
			if beacon.progressSeat ~= challenger then
				beacon.progressSeat = challenger
				beacon.progress = 0
			end
			beacon.progress += 1
			beacon.status = "Capturing"
			beacon.scoring = false
			if beacon.progress >= captureNeed(beacon) then
				if beacon.owner then
					demoteBeacon(beacon)
				end
				beacon.owner = challenger
				beacon.progress = 0
				beacon.progressSeat = nil
				beacon.status = "Owned"
				beacon.scoring = true
				sim.seats[challenger].stats.captures += 1
				emit(sim, { kind = "capture", seat = challenger, node = beacon.id, tick = sim.tick })
			end
		else
			-- Nobody there, or the owner: an unfinished capture fades back, it is not lost at once.
			beacon.progress = math.max(0, beacon.progress - RulesConfig.captureDecayPerTick)
			if beacon.progress == 0 then
				beacon.progressSeat = nil
			end
			beacon.status = if beacon.owner then "Owned" else "Neutral"
			beacon.scoring = beacon.owner ~= nil
			-- Fortifying goes on only while the owner holds the beacon in peace.
			local owner = beacon.owner
			if owner and beacon.upgradeLeft > 0 and (sides == 0 or (only ~= nil and sim.teamOf[only] == ownerTeam)) then
				beacon.upgradeLeft -= 1
				if beacon.upgradeLeft <= 0 then
					beacon.upgradeLeft = 0
					beacon.upgradeTotal = 0
					beacon.level = math.min(RulesConfig.maxLevel, beacon.level + 1)
					if beacon.level >= 3 then
						sim.seats[owner].stats.upgrades3 += 1
					end
					emit(sim, {
						kind = "upgraded",
						node = beacon.id,
						seat = owner,
						amount = beacon.level,
						tick = sim.tick,
					})
				end
			end
		end
	end
end

local function stepPayout(sim: Sim)
	if sim.tick % RulesConfig.payoutIntervalTicks ~= 0 then
		return
	end
	local sideCount = { 0, 0, 0, 0 }
	local mult = if sim.tick > sim.lastMinuteTick then RulesConfig.lastMinuteMultiplier else 1
	for _, beacon in sim.beaconList do
		local owner = beacon.owner
		if owner and beacon.scoring then
			local seat = sim.seats[owner]
			local points = beacon.points * mult
			if beacon.rear then
				-- The beacon between two allied camps gives influence every other payout
				-- (half), so a team cannot sit on a safe point (gold is paid in full).
				beacon.rearTurn = not beacon.rearTurn
				if not beacon.rearTurn then
					points = 0
				end
			end
			seat.score += points
			local gold = beacon.gold + (RulesConfig.beaconLevelGold[beacon.level] or 0)
			seat.gold = math.min(RulesConfig.maxResource, seat.gold + gold)
			if beacon.isCenter then
				seat.stats.centerPayouts += 1
				seat.stats.centerPoints += points
			else
				seat.stats.sidePoints += points
				sideCount[owner] += 1
			end
		end
	end
	for i, seat in sim.seats do
		seat.stats.sideBeaconsLastPayout = sideCount[i]
	end
	emit(sim, { kind = "payout", tick = sim.tick })
end

-- Step ---------------------------------------------------------------------------------------------

function MatchSim.aliveCount(sim: Sim): number
	local n = 0
	for _, seat in sim.seats do
		if seat.alive then
			n += 1
		end
	end
	return n
end

-- Teams with at least one seat still standing (FFA: the same as aliveCount).
function MatchSim.aliveTeams(sim: Sim): number
	local seen: { [number]: boolean } = {}
	local n = 0
	for _, seat in sim.seats do
		if seat.alive and not seen[seat.team] then
			seen[seat.team] = true
			n += 1
		end
	end
	return n
end

function MatchSim.isFoe(sim: Sim, a: number, b: number): boolean
	return foe(sim, a, b)
end

-- Does the seat have a living teammate?
function MatchSim.hasAlly(sim: Sim, seatId: number): boolean
	for _, other in sim.seats do
		if other.seatId ~= seatId and other.alive and MatchSim.isAlly(sim, seatId, other.seatId) then
			return true
		end
	end
	return false
end

function MatchSim.isAlly(sim: Sim, a: number, b: number): boolean
	return a ~= b and not foe(sim, a, b)
end

-- Squads heal at home: out of combat for a while, near their Town Hall or a Barracks / Stable.
local function stepHealing(sim: Sim)
	if sim.tick % RulesConfig.ticksPerSecond ~= 0 then
		return
	end
	local heal = RulesConfig.heal
	for _, u in sim.units do
		if u.hp < u.maxHp and u.engage == nil and sim.tick - u.lastHitTick >= heal.delayTicks then
			local home = false
			for _, b in near(sim.space.buildings, u.x, u.z, heal.hallRadius, nearBuildings) do
				if b.seat == u.seat and b.built and b.alive then
					local radius = if b.btype == "TownHall"
						then heal.hallRadius
						elseif b.btype == "Barracks" or b.btype == "Stable" then heal.barracksRadius
						else 0
					if radius > 0 and dist(u.x, u.z, b.x, b.z) <= radius then
						home = true
						break
					end
				end
			end
			if home then
				u.hp = math.min(u.maxHp, u.hp + u.maxHp * heal.perSecond)
			end
		end
	end
end

-- Neutral camps heal when left alone and come back (stronger, the other reward) after a while.
local function stepCamps(sim: Sim)
	local cfg = RulesConfig.camp
	for _, camp in sim.camps do
		if not camp.alive then
			if sim.tick >= camp.respawnTick then
				camp.round += 1
				camp.kind = if camp.kind == "Gold" then "Banner" else "Gold"
				camp.maxHp = cfg.maxHp + camp.round * cfg.hpPerRound
				camp.hp = camp.maxHp
				camp.alive = true
				camp.cooldown = 0
				camp.lastHitTick = -math.huge
				camp.damageBy = {}
				emit(sim, { kind = "campBack", a = camp.id, text = camp.kind, tick = sim.tick })
			end
		elseif camp.hp < camp.maxHp and sim.tick - camp.lastHitTick >= cfg.regenDelayTicks then
			camp.hp = math.min(camp.maxHp, camp.hp + camp.maxHp * cfg.regenPerSecond / RulesConfig.ticksPerSecond)
			if camp.hp >= camp.maxHp then
				camp.damageBy = {} -- healed up: an old attempt no longer counts
			end
		end
	end
end

-- Repair: once a second, buildings marked for repair call their nearest workers.

local function stepRepairs(sim: Sim)
	if sim.tick % RulesConfig.ticksPerSecond ~= 0 then
		return
	end
	local cfg = RulesConfig.repair
	for _, b in sim.buildings do
		if not b.repair then
			continue
		end
		if not b.alive or b.hp >= b.maxHp then
			b.repair = false
			releaseRepairers(sim, b)
			emit(sim, { kind = "repaired", a = b.id, seat = b.seat, tick = sim.tick })
			continue
		end
		local seat = sim.seats[b.seat]
		local assigned = 0
		for _, w in sim.workers do
			if w.repairId == b.id then
				assigned += 1
			end
		end
		if assigned >= cfg.workers or seat.wood < 1 then
			continue
		end
		-- Under attack or with enemy soldiers around: nobody is sent yet (they would only run
		-- back and forth). Repairers already there wait for the fight to end.
		if sim.tick - b.lastHitTick < cfg.delayTicks then
			continue
		end
		local threatened = false
		for _, u in near(sim.space.units, b.x, b.z, RulesConfig.workerFleeRadius + 8, nearUnits) do
			if foe(sim, u.seat, b.seat) and dist(u.x, u.z, b.x, b.z) < RulesConfig.workerFleeRadius + 8 then
				threatened = true
				break
			end
		end
		if threatened or campNear(sim, b.x, b.z, RulesConfig.camp.aggroRadius + 2) then
			continue
		end
		-- the nearest free workers (not hiding from soldiers, not already repairing)
		local candidates: { { w: Worker, d: number } } = {}
		for _, w in sim.workers do
			if w.seat == b.seat and w.state ~= "Repair" and sim.tick >= w.fleeUntil then
				table.insert(candidates, { w = w, d = dist(w.x, w.z, b.x, b.z) })
			end
		end
		table.sort(candidates, function(p, q)
			if p.d ~= q.d then
				return p.d < q.d
			end
			return p.w.id < q.w.id
		end)
		for i = 1, math.min(cfg.workers - assigned, #candidates) do
			local w = candidates[i].w
			releaseWork(sim, w)
			w.repairId = b.id
			w.state = "Repair"
			w.path = Grid.findPath(sim.world, w.x, w.z, b.x, b.z, 4000)
			w.pathRev = sim.blockRev
			w.moving = #w.path > 0
			w.retryTick = sim.tick + RulesConfig.workerRetryTicks
		end
	end
end

-- A camp that lost every worker gets one back for free, so a raid can hurt but never softlock.
local function grantFreeWorkers(sim: Sim)
	local has = { false, false, false, false }
	for _, w in sim.workers do
		has[w.seat] = true
	end
	for _, b in sim.buildings do
		for _, item in b.queue do
			if item.kind == "Worker" then
				has[b.seat] = true
			end
		end
	end
	for _, seat in sim.seats do
		local hall = if seat.alive and not has[seat.seatId] then townHallOf(sim, seat.seatId) else nil
		if hall then
			local x, z = exitPoint(sim, hall, hall.rallyX, hall.rallyZ)
			spawnWorker(sim, seat, x, z)
		end
	end
end

-- One point of the summary graphs for every seat: squads on the field, gold gathered, influence.
local function sampleTimeline(sim: Sim)
	local line = sim.timeline
	local army: { [number]: number } = {}
	for _, u in sim.units do
		army[u.seat] = (army[u.seat] or 0) + 1
	end
	table.insert(line.ticks, sim.tick)
	for _, seat in sim.seats do
		local id = seat.seatId
		-- string keys: a remote event drops the holes of a sparse number-keyed table
		local key = tostring(id)
		line.army[key] = line.army[key] or {}
		line.gold[key] = line.gold[key] or {}
		line.score[key] = line.score[key] or {}
		table.insert(line.army[key], army[id] or 0)
		table.insert(line.gold[key], seat.stats.goldGathered)
		table.insert(line.score[key], seat.score)
	end
end

function MatchSim.step(sim: Sim)
	if sim.phase ~= "Running" then
		return
	end
	MapConfig.use(sim.map) -- the map data of this match (tests may run several maps in turn)
	sim.tick += 1
	sim.searches = RulesConfig.searchesPerTick
	stepBuildings(sim)
	stepHeroes(sim)
	indexSpace(sim)
	stepSmartHeroes(sim)
	for _, w in sim.workers do
		stepWorker(sim, w)
	end
	local perSeat = { 0, 0, 0, 0 }
	for _, u in sim.units do
		perSeat[u.seat] += 1
		stepUnit(sim, u, perSeat[u.seat])
	end
	stepCombat(sim)
	stepHealing(sim)
	stepCamps(sim)
	stepRepairs(sim)
	if sim.tick % RulesConfig.freeWorkerTicks == 0 then
		grantFreeWorkers(sim)
	end
	stepCargo(sim)
	stepBeacons(sim)
	stepPayout(sim)
	MatchSim.updatePopulation(sim)
	if #sim.cutThisTick > 0 then
		emit(sim, { kind = "trees", cells = sim.cutThisTick, tick = sim.tick })
		sim.cutThisTick = {}
	end
	for _, seat in sim.seats do
		if seat.mode == "Human" and seat.alive then
			seat.stats.controlTicks += 1
			if not seat.heroAuto and seat.hero.alive then
				seat.stats.heroManualTicks += 1
			end
		end
	end
	if sim.tick % TIMELINE_EVERY == 0 then
		sampleTimeline(sim)
	end
	if sim.tick == sim.lastMinuteTick then
		emit(sim, { kind = "lastMinute", tick = sim.tick })
	end
	if sim.tick >= sim.matchTicks or MatchSim.aliveTeams(sim) <= 1 then
		sim.phase = "Finished"
		for _, b in sim.buildings do
			b.queue = {}
		end
		sim.cargo = nil
		if sim.tick % TIMELINE_EVERY ~= 0 then
			sampleTimeline(sim) -- the last point: the moment the match ended
		end
		local result = Ranking.compute(sim.seats, sim.tick, ModeConfig.hasTeams(sim.mode))
		result.timeline = sim.timeline
		sim.result = result
		emit(sim, { kind = "finished", tick = sim.tick })
	end
end

function MatchSim.drainEvents(sim: Sim): { Types.SimEvent }
	local events = sim.events
	sim.events = {}
	return events
end

-- Network view -------------------------------------------------------------------------------------

local function round1(v: number): number
	return math.floor(v * 10 + 0.5) / 10
end

function MatchSim.toNetState(sim: Sim): Types.NetState
	local workerCount = { 0, 0, 0, 0 }
	for _, w in sim.workers do
		workerCount[w.seat] += 1
	end
	local seats: { Types.NetSeat } = {}
	for i, seat in sim.seats do
		local upgrades = {}
		for _, rid in RulesConfig.researchOrder do
			if seat.upgrades[rid] then
				table.insert(upgrades, rid)
			end
		end
		local h = seat.hero
		local hero: Types.NetHero? = if seat.hasHero and seat.alive
			then {
				id = h.id,
				hp = math.ceil(h.hp),
				maxHp = math.ceil(h.maxHp),
				alive = h.alive,
				respawnTick = h.respawnTick,
				x = round1(seat.commanderX),
				z = round1(seat.commanderZ),
				auto = heroDriven(seat),
				task = if heroDriven(seat) then h.task else nil,
			}
			else nil
		table.insert(seats, {
			seatId = seat.seatId,
			mode = seat.mode,
			userId = seat.userId,
			name = seat.name,
			side = seat.side,
			score = seat.score,
			gold = math.floor(seat.gold),
			wood = math.floor(seat.wood),
			pop = seat.pop,
			popCap = seat.popCap,
			goldWorkers = seat.goldWorkers,
			workers = workerCount[i],
			alive = seat.alive,
			upgrades = upgrades,
			hero = hero,
		})
	end
	local squads: { Types.NetSquad } = {}
	for _, u in sim.units do
		table.insert(squads, {
			id = u.id,
			seat = u.seat,
			unitType = u.unitType,
			hp = round1(u.hp),
			maxHp = u.maxHp,
			x = round1(u.x),
			z = round1(u.z),
			fx = round1(u.faceX),
			fz = round1(u.faceZ),
			mode = u.mode,
			target = if (u.targetTag == "B" or u.targetTag == "N" or u.targetTag == "U") and u.attackBuilding
				then u.targetTag .. u.attackBuilding
				else u.targetTag,
			moving = u.moving,
			rank = u.rank,
			tier = u.tier,
		})
	end
	local workers: { Types.NetWorker } = {}
	for _, w in sim.workers do
		table.insert(workers, {
			id = w.id,
			seat = w.seat,
			x = round1(w.x),
			z = round1(w.z),
			fx = round1(w.faceX),
			fz = round1(w.faceZ),
			state = w.state,
			job = w.job,
			carry = w.carry,
			moving = w.moving,
		})
	end
	local buildings: { Types.NetBuilding } = {}
	for _, b in sim.buildings do
		local item = b.queue[1]
		table.insert(buildings, {
			id = b.id,
			seat = b.seat,
			btype = b.btype,
			cx = b.cx,
			cz = b.cz,
			hp = math.ceil(b.hp),
			maxHp = math.ceil(b.maxHp),
			built = b.built,
			progress = if b.built then 1 else b.progress / math.max(1, b.buildTicks),
			queueKind = if item then item.kind else nil,
			queueProgress = if item then 1 - item.ticksLeft / item.total else 0,
			queueLength = #b.queue,
			research = b.research,
			researchProgress = if b.research then 1 - b.researchLeft / math.max(1, b.researchTotal) else 0,
			rallyX = b.rallyX,
			rallyZ = b.rallyZ,
			level = b.level,
			repair = b.repair,
			upgradeProgress = if b.upgradeTotal > 0 then math.max(0.01, 1 - b.upgradeLeft / b.upgradeTotal) else 0,
		})
	end
	local beacons: { Types.NetBeacon } = {}
	for _, beacon in sim.beaconList do
		table.insert(beacons, {
			id = beacon.id,
			owner = beacon.owner,
			status = beacon.status,
			progress = beacon.progress / captureNeed(beacon),
			progressSeat = beacon.progressSeat,
			scoring = beacon.scoring,
			level = beacon.level,
			upgradeProgress = if beacon.upgradeTotal > 0
				then math.max(0.01, 1 - beacon.upgradeLeft / beacon.upgradeTotal)
				else 0,
		})
	end
	local camps: { Types.NetCamp } = {}
	for _, camp in sim.camps do
		table.insert(camps, {
			id = camp.id,
			x = round1(camp.x),
			z = round1(camp.z),
			kind = camp.kind,
			hp = math.ceil(camp.hp),
			maxHp = math.ceil(camp.maxHp),
			alive = camp.alive,
			respawnTick = camp.respawnTick,
		})
	end
	local mines: { Types.NetMine } = {}
	for _, mine in sim.world.mines do
		table.insert(mines, { id = mine.id, gold = mine.gold })
	end
	return {
		matchId = sim.matchId,
		tick = sim.tick,
		phase = sim.phase,
		seats = seats,
		squads = squads,
		workers = workers,
		buildings = buildings,
		beacons = beacons,
		mines = mines,
		camps = camps,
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
