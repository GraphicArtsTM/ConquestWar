--!strict
-- Shared types: simulation state (server authority) and the network protocol payloads.
-- Strategy layer: workers gather gold and wood, buildings on a cell grid, squads move
-- freely by grid pathfinding, a seat is eliminated when its Town Hall falls.

export type UnitType = "Guard" | "Ranger" | "Rider" | "Ram"
export type TrainType = UnitType | "Worker"
export type BuildingType = "TownHall" | "House" | "Storehouse" | "Barracks" | "Stable" | "Forge" | "Tower" | "Palisade"
export type ResearchId =
	"Axes"
	| "Picks"
	| "Weapons1"
	| "Weapons2"
	| "Armor1"
	| "Armor2"
	| "Masonry"
	| "HeroSword1"
	| "HeroSword2"
	| "HeroArmor1"
	| "HeroArmor2"
	| "HeroVitality1"
	| "HeroVitality2"
export type Resource = "Gold" | "Wood"
export type OrderKind = "MoveTo" | "Follow" | "ReturnBase" | "Attack" | "Hold"
export type SquadMode = "Hold" | "MoveTo" | "Follow" | "ReturnBase" | "Attack"
export type WorkerState = "Idle" | "ToRes" | "Gather" | "ToDrop" | "Repair"
export type SeatMode = "Human" | "Bot" | "TakeoverBot"
export type BotStyle = "Rush" | "Boom" | "Control"
export type BotLevel = "Recruit" | "Soldier" | "Veteran" | "Master" | "Warlord"
export type SimPhase = "Running" | "Finished"
export type NodeKind = "Base" | "Beacon" | "Center"
export type BeaconStatus = "Locked" | "Neutral" | "Owned" | "Capturing" | "Contested"

-- Fixed points of the arena (camps and beacons). Everything else comes from WorldGen.
export type MapNode = {
	id: string,
	x: number,
	z: number,
	kind: NodeKind,
	seat: number?,
	radius: number,
	nameKey: string,
}

export type Point = { x: number, z: number }

-- Generated terrain of one match (identical on server and clients for the same seed).
export type Mine = {
	id: number, -- negative ids are used in the occupancy grid
	cx: number, -- footprint min corner (cells)
	cz: number,
	size: number,
	x: number, -- world center
	z: number,
	gold: number,
	expansion: boolean,
}

export type World = {
	seed: number,
	map: string, -- MapConfig key
	-- shallow ford cells: open ground (terrain 0) that slows everyone down
	slow: { [number]: boolean },
	-- frozen water of a winter map (stage 7u): slow open ground drawn as ice
	ice: { [number]: boolean },
	w: number, -- cells per side
	cell: number, -- studs per cell
	half: number, -- half arena size in studs
	terrain: { number }, -- 0 open, 1 tree, 2 rock, 3 water; index = cz * w + cx + 1
	wood: { [number]: number }, -- wood left per tree cell
	occ: { number }, -- 0 free, >0 building id, <0 mine id
	mines: { Mine },
	townHalls: { { cx: number, cz: number } }, -- seat -> Town Hall footprint min corner
	treeCount: number,
}

export type QueuedOrder = { x: number, z: number, tag: string }

export type Unit = {
	id: number,
	seat: number,
	unitType: UnitType,
	hp: number,
	maxHp: number,
	alive: boolean,
	x: number,
	z: number,
	faceX: number,
	faceZ: number,
	path: { Point },
	mode: SquadMode,
	goalX: number,
	goalZ: number,
	targetTag: string, -- beacon id, "BASE", "CARGO", "POINT", "FOLLOW", "B" (attack building)
	attackBuilding: number?, -- building (or neutral camp) id for the Attack order
	orders: { QueuedOrder }, -- Shift-queued waypoints, walked after the current order
	engage: number?, -- unit/worker/building being fought (entity id)
	repathTick: number,
	pathRev: number,
	cooldown: number,
	moving: boolean,
	arrived: boolean, -- the order path is finished (holding position, leash applies)
	spawnTick: number,
	lastHitBy: number?, -- who hurt this squad last (strikes back at an attacker it cannot see)
	lastHitTick: number,
	kills: number, -- enemy squads, heroes and workers it finished
	rank: number, -- veterancy: 0, 1 or 2 stars
	tier: number, -- 0, 1 or 2: trained in a level 1 / 2 / 3 building (more health and damage)
	charge: number?, -- riders: studs ridden at a foe since the last blow (a long run hits harder)
}

-- A neutral camp of guards (bandits at the old ruin of each sector). It attacks squads,
-- heroes and workers that come close; whoever clears it gets its reward. It returns later.
export type CampKind = "Gold" | "Banner"
export type Camp = {
	id: number,
	x: number,
	z: number,
	kind: CampKind, -- Gold: gold for the seat; Banner: a veteran star and full health for its squads
	hp: number,
	maxHp: number,
	alive: boolean,
	cooldown: number,
	respawnTick: number,
	lastHitTick: number,
	round: number, -- how many times it has come back (stronger each time)
	damageBy: { [number]: number }, -- damage dealt by each seat since the camp was last whole
}

export type Worker = {
	id: number,
	seat: number,
	hp: number,
	alive: boolean,
	x: number,
	z: number,
	faceX: number,
	faceZ: number,
	path: { Point },
	state: WorkerState,
	job: Resource,
	carry: number,
	carryType: Resource?,
	treeCell: number?, -- reserved tree (cell index)
	mineId: number?,
	timer: number,
	retryTick: number,
	fleeUntil: number, -- the worker hides at a dropoff until this tick
	repairId: number?, -- building it is repairing (state "Repair")
	pathRev: number,
	moving: boolean,
}

export type QueueItem = {
	kind: TrainType,
	job: Resource?, -- a worker's job chosen in the Town Hall (stage 9k): "Gold" or "Wood"
	ticksLeft: number,
	total: number,
	requestId: string?,
}

export type Building = {
	id: number,
	seat: number,
	btype: BuildingType,
	cx: number,
	cz: number,
	size: number,
	x: number, -- world center
	z: number,
	hp: number,
	maxHp: number,
	alive: boolean,
	built: boolean,
	progress: number, -- construction ticks done
	buildTicks: number,
	queue: { QueueItem },
	research: ResearchId?,
	researchLeft: number,
	researchTotal: number,
	cooldown: number,
	rallyX: number,
	rallyZ: number,
	level: number, -- 1..3
	upgradeLeft: number, -- ticks until the next level (0 = not upgrading)
	upgradeTotal: number,
	repair: boolean, -- workers come and repair it for wood
	lastHitTick: number,
}

export type SeatStats = {
	captures: number,
	centerPoints: number,
	sidePoints: number,
	centerPayouts: number,
	sideBeaconsLastPayout: number,
	gathered: number,
	built: number,
	trained: number,
	kills: number,
	razed: number,
	deliveries: number,
	pickups: number,
	usefulOrders: number,
	usefulMinutes: { [number]: boolean },
	controlTicks: number, -- ticks this seat was driven by its human
	goldGathered: number, -- the gold part of `gathered`
	heroKills: number, -- enemy heroes slain
	townHalls: number, -- enemy Town Halls razed
	camps: number, -- neutral camps cleared
	upgrades3: number, -- buildings and beacons brought to level 3
	heroManualTicks: number, -- ticks the human drove the hero by hand
	-- mastery points (stage 7i) by who landed the blow: 1 per enemy unit or hero slain, 3 per
	-- enemy building razed
	masteryGuard: number,
	masteryRanger: number,
	masteryRider: number,
	masteryRam: number,
	masteryHero: number,
}

-- The commander's own fighter: the player's avatar. Its position is the seat's commander
-- position; it only fights while a human drives the seat.
export type Hero = {
	id: number,
	seat: number,
	hp: number,
	maxHp: number,
	alive: boolean,
	cooldown: number,
	engage: number?, -- what it hits this tick
	respawnTick: number,
	lastHurtTick: number,
	combo: number, -- blows in the current combo (every comboHits-th one is a heavy blow)
	lastSwingTick: number,
	lastTarget: number?, -- the hero keeps hitting the same foe while it stays in reach
	-- Smart hero (a hero its player does not drive, and every bot's hero):
	task: HeroTask?, -- what it is doing now (shown over its head)
	path: { Point }, -- route to its goal
	pathRev: number,
	goalX: number?,
	goalZ: number?,
	stop: number, -- stops this close to the goal
	searchTick: number, -- when it last searched a path (a goal it cannot reach exactly is not searched every think)
	retreating: boolean, -- going home to heal
}

export type HeroTask = "Army" | "Defend" | "Fight" | "Heal" | "Beacon" | "Guard"

export type Seat = {
	seatId: number,
	team: number, -- allies share a team (ModeConfig); FFA: every seat its own
	giftReadyTick: number, -- 2 v 2: next tick a gift to the ally is allowed
	talkReadyTick: number, -- next tick a quick phrase is allowed
	signalReadyTick: number, -- next tick a signal is allowed
	signal: SeatSignal?, -- the seat's last signal to its allies
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number, -- index into RulesConfig.sides
	baseId: string,
	score: number,
	gold: number,
	wood: number,
	pop: number, -- used, including queued
	popCap: number,
	goldWorkers: number, -- desired number of workers on gold
	alive: boolean,
	eliminatedTick: number?,
	upgrades: { [string]: boolean },
	commanderX: number,
	commanderZ: number,
	commanderFaceX: number, -- where the avatar looks (unit vector): the hero hits what it faces
	commanderFaceZ: number,
	hero: Hero,
	hasHero: boolean, -- false: no hero at all (tutorial dummies, some tests)
	heroAuto: boolean, -- the player lets the hero act on its own (bots: always)
	heroHoldUntil: number?, -- stage 9p: a bot's hero takes no beacon before this tick
	stats: SeatStats,
	-- What bots did on this seat, kept apart from what its human did (quests and career
	-- count only the human's part): the totals at the moment a bot took the seat over, and
	-- the sum of the finished bot stretches. See MatchSim.ownStats.
	botFrom: { [string]: number }?,
	notOwn: { [string]: number },
	replies: { [string]: CommandReply },
	replyOrder: { string },
}

export type Beacon = {
	id: string,
	isCenter: boolean,
	radius: number,
	captureTicks: number,
	points: number,
	gold: number,
	owner: number?,
	progressSeat: number?,
	progress: number,
	status: BeaconStatus,
	scoring: boolean,
	level: number, -- 1..3; level 2+ shoots
	upgradeLeft: number,
	upgradeTotal: number,
	cooldown: number,
	rear: boolean, -- between two allied camps: influence every other payout
	rearTurn: boolean,
}

export type Cargo = {
	index: number,
	x: number,
	z: number,
	spawnTick: number,
	expireTick: number,
	carrier: number?, -- unit id
	pickupSeat: number?,
	pickupProgress: number,
	lockedUntil: number,
}

export type CommandReply = {
	ok: boolean,
	err: string?,
	id: number?,
}

export type SeatSignal = {
	kind: string, -- "attack" | "defend" | "help"
	x: number,
	z: number,
	tick: number,
}

export type SimEvent = {
	-- "attack" | "hitBuilding" | "death" | "workerDeath" | "spawn" | "worker" | "capture" | "centerOpen"
	-- | "payout" | "lastMinute" | "placed" | "built" | "razed" | "research" | "trees" | "mineEmpty"
	-- | "eliminated" | "heroDeath" | "heroRespawn" | "cargoWarning" | "cargoSpawn" | "cargoPickup" | "cargoDrop" | "cargoDelivered"
	-- | "cargoExpired" | "finished" | "rankUp" (a: squad, amount: new rank)
	-- | "trophy" (seat: who earned it, amount: influence, text: building type or "Hero")
	-- | "upgraded" (a: building id or nil, node: beacon id or nil, seat, amount: new level)
	-- "attack" from a beacon: a = 0, node = beacon id
	-- | "campCleared" (a: camp, seat: who cleared it, text: kind, amount: gold)
	-- | "campBack" (a: camp) | "repaired" (a: building, seat)
	-- | "seatLeft" / "seatJoined" (seat, text: name) — a player took a bot's seat
	-- | "gift" (seat: giver, b: ally, amount, text: "gold" | "wood")
	-- | "say" (seat, text: phrase id from RulesConfig.talk.phrases)
	-- | "signal" (seat, text: "attack" | "defend" | "help", x, z) — sent to the seat's team only
	kind: string,
	a: number?,
	b: number?,
	amount: number?,
	seat: number?,
	node: string?,
	text: string?,
	cells: { number }?,
	x: number?,
	z: number?,
	tick: number,
}

export type SeatResult = {
	seatId: number,
	team: number,
	place: number,
	score: number,
	alive: boolean,
	eliminatedTick: number?,
	centerPayouts: number,
	sideBeaconsLastPayout: number,
	centerPoints: number,
	sidePoints: number,
	captures: number,
	deliveries: number,
	gathered: number,
	kills: number,
	razed: number,
	built: number,
	goldGathered: number,
	heroKills: number,
	townHalls: number,
	camps: number,
	upgrades3: number,
	heroManualTicks: number,
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
}

-- Samples every `every` ticks (and at the end) per seat id: squads on the field, gold gathered
-- so far, influence. The results screen draws them ("Summary").
export type Timeline = {
	every: number,
	ticks: { number },
	-- by tostring(seatId)
	army: { [string]: { number } },
	gold: { [string]: { number } },
	score: { [string]: { number } },
}

export type MatchResult = {
	endTick: number,
	places: { SeatResult },
	timeline: Timeline?,
}

export type SeatInit = {
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
	hero: boolean?, -- default true
	heroAuto: boolean?, -- default true
}

export type SimParams = {
	matchId: string,
	seed: number,
	seats: { SeatInit },
	mode: string?, -- ModeConfig id, default quick_ffa (the mode picks the map)
	custom: any?, -- custom game settings (ModeConfig.CustomSettings), only with mode "custom"
	map: string?, -- one of the mode's maps (ModeConfig.mapsOf, stage 7u); nil = the mode's own
}

-- Network payloads -------------------------------------------------------------

export type NetSquad = {
	id: number,
	seat: number,
	unitType: UnitType,
	hp: number,
	maxHp: number,
	x: number,
	z: number,
	fx: number,
	fz: number,
	mode: SquadMode,
	target: string?,
	moving: boolean,
	rank: number, -- veterancy stars
	tier: number, -- trained in a level 2 / 3 building
}

export type NetWorker = {
	id: number,
	seat: number,
	x: number,
	z: number,
	fx: number,
	fz: number,
	state: WorkerState,
	job: Resource,
	carry: number,
	moving: boolean,
}

export type NetBuilding = {
	id: number,
	seat: number,
	btype: BuildingType,
	cx: number,
	cz: number,
	hp: number,
	maxHp: number,
	built: boolean,
	progress: number, -- 0..1 construction
	queueKind: TrainType?,
	queueProgress: number, -- 0..1 of the first item
	queueLength: number,
	research: ResearchId?,
	researchProgress: number,
	rallyX: number, -- where trained squads go
	rallyZ: number,
	level: number,
	upgradeProgress: number, -- 0..1 while upgrading, else 0
	repair: boolean,
}

export type NetCamp = {
	id: number,
	x: number,
	z: number,
	kind: CampKind,
	hp: number,
	maxHp: number,
	alive: boolean,
	respawnTick: number,
}

export type NetBeacon = {
	id: string,
	owner: number?,
	status: BeaconStatus,
	progress: number, -- 0..1
	progressSeat: number?,
	scoring: boolean,
	level: number,
	upgradeProgress: number,
}

export type NetSeat = {
	seatId: number,
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
	score: number,
	gold: number,
	wood: number,
	pop: number,
	popCap: number,
	goldWorkers: number,
	workers: number,
	alive: boolean,
	upgrades: { string },
	hero: NetHero?, -- every seat that has a hero
}

export type NetHero = {
	id: number,
	hp: number,
	maxHp: number,
	alive: boolean,
	respawnTick: number,
	x: number,
	z: number,
	auto: boolean, -- acts on its own (the client then walks the avatar after it)
	task: HeroTask?,
}

export type NetCargo = {
	index: number,
	x: number,
	z: number,
	expireTick: number,
	carrier: number?,
	pickupSeat: number?,
	pickupProgress: number,
	lockedUntil: number,
}

export type NetMine = {
	id: number,
	gold: number,
}

export type NetState = {
	matchId: string,
	tick: number,
	phase: SimPhase,
	seats: { NetSeat },
	squads: { NetSquad },
	workers: { NetWorker },
	buildings: { NetBuilding },
	beacons: { NetBeacon },
	mines: { NetMine },
	cargo: NetCargo?,
	camps: { NetCamp },
}

export type NetSnapshot = {
	matchId: string,
	protocol: number,
	rulesVersion: string,
	seed: number,
	yourSeat: number?,
	countdownEndsAt: number,
	timeScale: number,
	humansAtStart: number,
	mode: string?, -- ModeConfig id
	map: string?, -- MapConfig key (default valley)
	custom: any?, -- ModeConfig.CustomSettings of a custom game
	tutorial: boolean?,
	goneTrees: { number }, -- tree cells already cut down
	partySeats: { number }?, -- seats of my lobby party mates (stage 7q)
	state: NetState,
}

export type LobbyPhase = "Idle" | "Queue" | "Countdown" | "Running" | "Results"

export type NetLobbyState = {
	phase: LobbyPhase,
	queuedNames: { string },
	inQueue: boolean,
	queueDeadline: number?,
	inMatch: boolean,
	matchId: string?,
	canRejoin: boolean,
	queueMode: string?, -- the mode this player is searching for
	-- lobby (stage 8e): searching (in the mode), waited (s), window (ranked +/-, -1 any), botsIn (s)
	search: { [string]: number }?,
	matchMode: string?, -- the mode of the running match
	-- the server's custom game room: { host, isHost, member, members = { names }, settings }
	custom: any?,
}

export type NetResults = {
	matchId: string,
	yourSeat: number?,
	humansAtStart: number,
	mode: string?,
	custom: any?, -- custom game settings (rules of the match)
	map: string?, -- MapConfig key of the match (stage 7u)
	result: MatchResult,
}

return {}
