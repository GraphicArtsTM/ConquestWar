--!strict
-- Balance and timing for a GENERALS CONQUEST match. Every gameplay number lives here; the
-- simulation, the bots and the UI only read it. Times are in simulation ticks
-- (1 tick = 0.1 s) so that the server step and the rules always agree.

local Types = require("./Types")

export type UnitStats = {
	id: Types.UnitType,
	gold: number,
	wood: number,
	pop: number,
	trainTicks: number,
	trainedAt: Types.BuildingType,
	maxHp: number,
	damage: number,
	range: number,
	speed: number, -- studs per second
	counters: Types.UnitType?, -- deals x counterMultiplier damage to this type
	vsBuildings: number, -- damage multiplier against buildings
	buildingsOnly: boolean,
	figures: number, -- decorative models drawn on the client
	icon: string,
}

export type AttackStats = { damage: number, range: number, cooldown: number }

export type BuildingStats = {
	id: Types.BuildingType,
	size: number, -- footprint in cells
	maxHp: number,
	wood: number,
	gold: number,
	buildTicks: number,
	popCap: number,
	dropoff: boolean,
	zone: number, -- build zone radius around it (studs), 0 = none
	attack: AttackStats?,
	trains: { Types.TrainType },
	research: { Types.ResearchId },
	requires: Types.BuildingType?,
	limit: number?,
	buildable: boolean,
	icon: string,
}

export type ResearchStats = {
	id: Types.ResearchId,
	gold: number,
	wood: number,
	ticks: number,
	at: Types.BuildingType,
	requires: Types.ResearchId?,
	icon: string,
}

export type SideInfo = {
	id: string,
	nameKey: string,
	symbol: string,
	color: { number }, -- r, g, b 0..255 (Color3 is not available outside Roblox)
}

export type BotLevelConfig = {
	think: number,
	workers: number,
	wave: number,
	waveShift: number,
	counter: number,
	repairs: boolean,
	camps: boolean,
	upgrades: boolean,
	research: boolean,
	retreat: boolean,
	group: number,
	edge: number,
	rating: number,
	-- stage 9p: a softer start for the lower levels
	beaconDelay: number, -- ticks before idle squads are sent to take beacons
	heroDelay: number, -- ticks before the bot's hero goes for beacons
	force: number, -- fighters at home that start a wave whatever the clock says
}

local RulesConfig = {}

RulesConfig.rulesVersion = "strategy-1.4"

-- Time
RulesConfig.tickSeconds = 0.1
RulesConfig.ticksPerSecond = 10
RulesConfig.matchTicks = 7200 -- 12:00
RulesConfig.payoutIntervalTicks = 100 -- every 10 s
RulesConfig.centerOpenTick = 1200 -- 2:00 (valley; every map sets its own: MapConfig)
RulesConfig.fordSpeedFactor = 0.7 -- the isthmus ford: 30 % slower
RulesConfig.lastMinuteTick = 6600 -- 11:00
RulesConfig.countdownSeconds = 3

-- Economy
RulesConfig.startGold = 150
RulesConfig.startWood = 120
RulesConfig.startWorkers = 4
RulesConfig.startGoldWorkers = 2
RulesConfig.maxResource = 5000
RulesConfig.maxPop = 60
RulesConfig.workerGold = 25
RulesConfig.workerTrainTicks = 40
RulesConfig.workerHp = 50
RulesConfig.workerSpeed = 13
RulesConfig.workerPop = 1
RulesConfig.carryWood = 8
RulesConfig.carryGold = 6
RulesConfig.gatherWoodTicks = 7 -- per unit of wood
RulesConfig.gatherGoldTicks = 6 -- per unit of gold
RulesConfig.treeWood = 25
RulesConfig.mineGold = 2000
RulesConfig.expansionMineGold = 3000
RulesConfig.veinGold = 1500 -- the rich vein in the open field of each sector
RulesConfig.maxWorkersPerMine = 5
RulesConfig.mineDropoffReach = 200 -- workers mine only where a dropoff of theirs is this close (studs)
RulesConfig.workerSearchCells = 4000 -- BFS budget when looking for a tree / mine / dropoff
RulesConfig.workerRetryTicks = 20
RulesConfig.workerFleeRadius = 16 -- workers run home when enemy soldiers come this close
RulesConfig.workerFleeTicks = 60
RulesConfig.freeWorkerTicks = 200 -- a camp with no workers gets one for free this often
RulesConfig.storehouseEnemyGap = 40 -- a storehouse may not stand closer to enemy buildings
RulesConfig.queueLimit = 5
RulesConfig.refundShare = 1 -- share returned when a queued item is cancelled

-- Beacons
RulesConfig.sideBeaconPoints = 1
RulesConfig.centerBeaconPoints = 2
RulesConfig.sideBeaconGold = 5 -- 30 gold a minute: worth about half a worker
RulesConfig.centerBeaconGold = 10
RulesConfig.sideCaptureTicks = 50 -- 5 s
RulesConfig.centerCaptureTicks = 80 -- 8 s

-- Crystal cargo: spawns in the center, carried home for gold and wood.
RulesConfig.cargoSpawnTicks = { 1500, 3300, 5100, 6300 } -- 2:30, 5:30, 8:30, 10:30
RulesConfig.cargoWarningTicks = 50
RulesConfig.cargoLifetimeTicks = 600
RulesConfig.cargoPickupRadius = 12
RulesConfig.cargoPickupTicks = 10
RulesConfig.cargoDropLockTicks = 10
RulesConfig.cargoGold = 120
RulesConfig.cargoWood = 60
RulesConfig.cargoDeliverRadius = 22
RulesConfig.carrierSpeedFactor = 0.85
RulesConfig.cargoTargetId = "CARGO"

-- Tutorial (local, no rewards): faster construction and training
RulesConfig.tutorialSpeed = 3

-- Combat
RulesConfig.attackCooldownTicks = 10 -- one attack per second
RulesConfig.counterMultiplier = 1.5
RulesConfig.workerDamageMultiplier = 1.4 -- workers are soft targets
RulesConfig.acquireRadius = 22 -- engage enemies this close (ranged: range + 8)
RulesConfig.leashRadius = 45 -- holding squads do not chase further than this
RulesConfig.retaliateTicks = 30 -- a squad remembers who hurt it for this long (3 s) ...
RulesConfig.retaliateRadius = 48 -- ... and strikes back if the attacker is this close
-- stage 8q: a squad standing idle joins the fight of a comrade (own or allied) this close
RulesConfig.assistRadius = 30
RulesConfig.assistReach = 34 -- ... against a foe no further than this from itself
-- stage 8q: target choice: a foe the squad counters, a wounded foe and the foe it already
-- fights count as this many studs closer (rangers also prefer foes already in their range)
RulesConfig.targetBias = { counter = 6, wounded = 6, keep = 3 }
-- stage 8q: riders that run at a foe from afar land a charge: the first blow hits harder
RulesConfig.charge = { distance = 6, multiplier = 1.6 }
-- Veteran squads: kills (enemy squads, heroes, workers) earn stars; each star adds damage and
-- takes some off the damage the squad receives.
RulesConfig.veterancy = {
	killsForRank = { 3, 8 }, -- ⭐ after 3 kills, ⭐⭐ after 8
	damagePerRank = 0.15,
	armorPerRank = 0.12,
}
-- Squads heal in their own camp: out of combat for a while and close to the Town Hall
-- (or a Barracks / Stable), they win back health, and fallen figures return to the ranks.
RulesConfig.heal = {
	delayTicks = 60, -- 6 s without being hit
	perSecond = 0.04, -- share of max health per second (full in ~25 s)
	hallRadius = 52,
	barracksRadius = 30,
}
-- Trophies: influence for razing enemy buildings and felling enemy heroes, so an attack can
-- win the match on points too, not only by beacons.
RulesConfig.trophies = {
	TownHall = 15,
	Tower = 3,
	Barracks = 3,
	Stable = 3,
	Forge = 3,
	Storehouse = 2,
	House = 1,
	Palisade = 0,
	Hero = 3,
} :: { [string]: number }
-- Building levels 1 -> 2 -> 3. The cost of reaching level 2 and level 3 (index 1 and 2).
-- No building may rise above its Town Hall's level: the Town Hall opens the next level.
export type LevelCost = { gold: number, wood: number, ticks: number }
RulesConfig.maxLevel = 3
RulesConfig.levels = {
	TownHall = { { gold = 150, wood = 150, ticks = 300 }, { gold = 300, wood = 250, ticks = 450 } },
	Tower = { { gold = 80, wood = 60, ticks = 200 }, { gold = 150, wood = 110, ticks = 300 } },
	-- +12% health and damage on every squad trained afterwards: priced above Weapons I
	Barracks = { { gold = 120, wood = 110, ticks = 250 }, { gold = 220, wood = 190, ticks = 350 } },
	Stable = { { gold = 120, wood = 110, ticks = 250 }, { gold = 220, wood = 190, ticks = 350 } },
	Forge = { { gold = 120, wood = 110, ticks = 250 }, { gold = 220, wood = 190, ticks = 350 } },
	-- +4 population for less than a new house (50 wood for +6) costs per head: saves space
	House = { { gold = 0, wood = 40, ticks = 120 }, { gold = 10, wood = 60, ticks = 150 } },
} :: { [string]: { LevelCost } }
-- What a level gives (index = level).
RulesConfig.levelEffects = {
	hp = { 1, 1.3, 1.6 }, -- max health of the building
	attack = { 1, 1.35, 1.7 }, -- arrows of towers and town halls
	range = { 0, 4, 8 }, -- extra reach of those arrows (studs)
	unitBonus = 0.12, -- squads from a level 2 / 3 trainer: +12% / +24% health and damage
	housePop = 4, -- extra population per house level
	hallPop = 4, -- extra population per town hall level
}
-- Beacon levels: an owned beacon can be fortified. Level 2 builds a wooden watchtower that
-- shoots, level 3 a stone tower that shoots harder and pays more gold. A captured beacon
-- loses one level. Arrows hit squads first; a hero alone takes the tower's heavy damage.
RulesConfig.beaconLevels = {
	{ gold = 60, wood = 50, ticks = 150 },
	{ gold = 120, wood = 90, ticks = 250 },
} :: { LevelCost }
RulesConfig.beaconAttack = {
	[2] = { damage = 10, range = 12, cooldown = 10 }, -- range: beyond the capture ring
	[3] = { damage = 16, range = 18, cooldown = 10 },
} :: { [number]: AttackStats }
RulesConfig.beaconLevelGold = { 0, 2, 4 } -- extra gold per payout
-- A fortified beacon is taken only with troops: a hero alone does not capture it, and the
-- capture takes longer (index = level).
RulesConfig.beaconCaptureFactor = { 1, 1.5, 2 }
-- Repair: workers fix a damaged building for wood, but not while it is under attack.
RulesConfig.repair = {
	workers = 2, -- sent per building
	perTick = 0.0015, -- share of max health per worker per tick (1.5% a second)
	woodPerHp = 0.1, -- 1 wood mends 10 health
	delayTicks = 30, -- no repair for 3 s after a hit
	reach = 4, -- studs from the wall
}
-- Neutral camps: bandits at the old ruin of each sector. Clear them with an army for a reward;
-- they come back stronger after a while.
RulesConfig.camp = {
	maxHp = 900,
	hpPerRound = 300, -- each return adds this much health
	damage = 14,
	range = 12,
	cooldown = 10,
	aggroRadius = 20, -- squads, heroes and workers this close are attacked
	respawnTicks = 2400, -- 4 minutes
	regenPerSecond = 0.03, -- heals when nobody hits it for regenDelayTicks
	regenDelayTicks = 60,
	gold = 200, -- Gold camp reward
	bannerGoldShare = 0.4, -- a Banner camp gives this share of the gold too
	rewardRadius = 30, -- squads this close to a Banner camp get the star and full health
	workerAvoid = 26, -- workers keep this far from a living camp (trees, fleeing)
	botMargin = 1.3, -- a bot attacks a camp with this much strength over the camp's
}
RulesConfig.lastMinuteMultiplier = 2 -- beacons give double influence in the last minute
RulesConfig.captureDecayPerTick = 2 -- an abandoned capture fades back this fast (ticks of progress)
RulesConfig.repathTicks = 10
RulesConfig.bucketSize = 32 -- studs: spatial buckets for target searches
RulesConfig.retargetTicks = 3 -- a squad hitting a valid target looks for a better one this often
RulesConfig.searchesPerTick = 10 -- automatic path searches per tick (the rest wait a tick)
RulesConfig.foundationHpShare = 0.15 -- a fresh foundation starts with this share of hp

-- Commander / follow
RulesConfig.followRepathTicks = 15
RulesConfig.followFanRadius = 8
RulesConfig.commanderMaxSpeed = 26
RulesConfig.commanderWalkSpeed = 20

-- Bots
RulesConfig.botThinkTicks = 10
-- Bot difficulty (GDD section 6). Soldier is the plain bot; the others change how often it
-- thinks, how big its economy and waves are, when the first wave goes and how well it
-- counters. No level ever gets extra resources, speed or sight.
--   think: ticks between decisions; workers / wave: multipliers of the style's numbers;
--   waveShift: ticks added to the first wave; counter: chance to train the counter unit;
--   repairs / camps / upgrades / research: uses that part of the game;
--   retreat: badly wounded squads go home to heal; group: fewest idle squads it sends out
--   to a beacon together; edge: how much stronger than the victim it must be to send a wave
--   (0 = whenever the wave is gathered; the style may ask more); rating: nominal rating.
-- The levels were measured with `python3 scripts/balance.py levels` (stage 8c).
-- Stage 8s: a mode with `botEase` (the quick free-for-all) softens whatever level it got:
-- slower thinking, a smaller economy and waves, a later first wave, fewer counters. The
-- nominal rating drops by `rating` so the hidden skill is not inflated by the easier bots.
RulesConfig.botEase = {
	think = 1.3, -- multiplier of the ticks between decisions
	workers = 0.9,
	wave = 0.9,
	waveShift = 600, -- ticks added to the first wave
	counter = 0.8, -- multiplier of the counter chance
	rating = 100,
}

-- The level's settings, softened by RulesConfig.botEase when `ease` is set.
function RulesConfig.easedLevel(cfg: { [string]: any }, ease: boolean?): { [string]: any }
	if not ease then
		return cfg
	end
	local e = RulesConfig.botEase
	local copy = table.clone(cfg)
	copy.think = math.floor(cfg.think * e.think + 0.5)
	copy.workers = cfg.workers * e.workers
	copy.wave = cfg.wave * e.wave
	copy.waveShift = cfg.waveShift + e.waveShift
	copy.counter = cfg.counter * e.counter
	copy.rating = cfg.rating - e.rating
	return copy
end

-- Stage 9p: every level is softer than in 8c (players lost even to Recruits): slower thinking, a
-- smaller economy, later and smaller waves, and the lower levels wait before taking beacons
-- with squads and the hero. Measured with `python3 scripts/balance.py novice`.
RulesConfig.botLevels = {
	Recruit = {
		think = 45,
		workers = 0.5,
		wave = 0.6,
		waveShift = 2400,
		counter = 0.1,
		repairs = false,
		camps = false,
		upgrades = false,
		research = false,
		retreat = false,
		group = 1,
		edge = 1.3,
		beaconDelay = 1800,
		heroDelay = 2400,
		force = 18,
		rating = 800,
	},
	Soldier = {
		think = 18,
		workers = 0.75,
		wave = 0.8,
		waveShift = 1200,
		counter = 0.4,
		repairs = true,
		camps = true,
		upgrades = true,
		research = true,
		retreat = true,
		group = 2,
		edge = 0,
		beaconDelay = 900,
		heroDelay = 1500,
		force = 15,
		rating = 1050,
	},
	Veteran = {
		think = 9,
		workers = 0.95,
		wave = 0.95,
		waveShift = 600,
		counter = 0.7,
		repairs = true,
		camps = true,
		upgrades = true,
		research = true,
		retreat = true,
		group = 3,
		edge = 1.2,
		beaconDelay = 450,
		heroDelay = 900,
		force = 13,
		rating = 1350,
	},
	Master = {
		think = 7,
		workers = 1.05,
		wave = 1.0,
		waveShift = 400,
		counter = 0.8,
		repairs = true,
		camps = true,
		upgrades = true,
		research = true,
		retreat = true,
		group = 3,
		edge = 1.2,
		beaconDelay = 300,
		heroDelay = 600,
		force = 13,
		rating = 1650,
	},
	Warlord = {
		think = 5,
		workers = 1.2,
		wave = 1.1,
		waveShift = -300,
		counter = 0.95,
		repairs = true,
		camps = true,
		upgrades = true,
		research = true,
		retreat = true,
		group = 3,
		edge = 1.25,
		beaconDelay = 0,
		heroDelay = 0,
		force = 12,
		rating = 1950,
	},
} :: { [Types.BotLevel]: BotLevelConfig }
RulesConfig.botLevelOrder = { "Recruit", "Soldier", "Veteran", "Master", "Warlord" } :: { Types.BotLevel }
RulesConfig.defaultBotLevel = "Soldier" :: Types.BotLevel
RulesConfig.botStyles = { "Rush", "Boom", "Control" } :: { Types.BotStyle }

-- Lobby (single-place slice)
RulesConfig.queueWaitSeconds = 22 -- longest wait for people before the bots fill the rest
-- Quick match: when nobody else comes, bots arrive one by one like players (GDD section 6).
RulesConfig.botFill = {
	firstMin = 6, -- seconds after the oldest search before the first bot
	firstMax = 10,
	gapMin = 1.5, -- between two bots
	gapMax = 4,
	studioFirst = 1, -- Studio: faster, for testing alone
	studioGap = 0.4,
}
-- 2 v 2: help for the ally.
RulesConfig.gift = {
	amount = 100,
	cooldownTicks = 300, -- 30 s
}
-- Quick phrases (no free text: every line is a fixed, localized phrase) and signals to allies.
RulesConfig.talk = {
	phrases = { "hello", "gl", "gg", "ok", "no", "thanks", "sorry", "nice" },
	cooldownTicks = 20, -- 2 s between phrases
	signals = { "attack", "defend", "help" },
	signalCooldownTicks = 40, -- 4 s between signals
	signalLifeTicks = 300, -- a signal stays on the map (and bots answer it) for 30 s
	botAnswerTicks = 30, -- an ally bot answers within ~3 s
}
RulesConfig.rejoinWindowSeconds = 75
-- Modes open by player level (Shared/Progress). Off in the closed beta: everyone tries everything.
RulesConfig.enforceUnlocks = false

-- Network
-- Hero: the player's avatar fights too, about as well as one squad. Towers and Town Halls
-- shoot squads first and the hero only when no squad is in reach, but then very hard: a
-- hero walking alone into an enemy base dies, a hero coming with an army survives.
RulesConfig.hero = {
	maxHp = 300,
	damage = 13,
	range = 8,
	cooldown = 10,
	vsBuildings = 0.5,
	towerMultiplier = 4, -- tower and Town Hall arrows against the hero
	respawnTicks = 120,
	autoSpeed = 15, -- studs/s of a hero acting on its own (the avatar walks 20 and keeps up)
	-- The smart hero (bots always; a player's hero while the player lets it act alone).
	-- Twice a second it picks the first task that applies:
	--   Heal (hurt) > Defend (enemies at the Town Hall) > Fight (a foe close by) >
	--   Army (with the main group when it is out in the field) > Beacon (an easy one) >
	--   Army (at home) > Guard (in front of the Town Hall).
	-- It never walks alone into the reach of enemy towers, halls or fortified beacons.
	brain = {
		thinkTicks = 5,
		retreatAt = 0.35, -- share of health: go home
		healedAt = 0.9, -- back to work
		defendRadius = 45, -- enemy squads this close to the own Town Hall
		fightRadius = 22, -- foes this close are attacked
		armyRadius = 20, -- squads this close to each other are one group
		fieldDistance = 40, -- a group further than this from home is "in the field"
		behind = 5, -- the hero walks this far behind its group's centre
		beaconReach = 150, -- beacons this far from home are worth a walk
		escortRadius = 14, -- an own squad this close takes the arrows for the hero
		towerMargin = 4,
	},
	regenPerTick = 0.1, -- 1 hp/s after 5 s without damage
	regenDelayTicks = 50,
	homeRegenPerTick = 1.5, -- 15 hp/s next to the own Town Hall
	homeRadius = 30,
	bountyGold = 40, -- paid to whoever kills a hero
	-- Swordplay: the hero strikes while walking; the foe in front of it is preferred, and
	-- it sticks to its foe. Every third blow in a row is a heavy blow that also cleaves the
	-- enemy squads standing next to the target.
	facingBonus = 5, -- studs: a foe straight ahead counts as this much closer
	comboHits = 3,
	comboWindowTicks = 25, -- a pause longer than this (after the cooldown) breaks the combo
	heavyMultiplier = 1.8,
	cleaveRadius = 6,
	cleaveShare = 0.5,
}

RulesConfig.protocolVersion = 3
RulesConfig.orderRatePerSecond = 8
RulesConfig.orderBurst = 14

RulesConfig.unitOrder = { "Guard", "Ranger", "Rider", "Ram" } :: { Types.UnitType }

RulesConfig.units = {
	Guard = {
		id = "Guard",
		gold = 55,
		wood = 15,
		pop = 3,
		trainTicks = 80,
		trainedAt = "Barracks",
		maxHp = 180,
		damage = 18,
		range = 8,
		speed = 13,
		counters = "Rider",
		vsBuildings = 0.8, -- 14 a blow: a Town Hall falls to an army, not to a raid
		buildingsOnly = false,
		figures = 5,
		icon = "🛡",
	},
	Ranger = {
		id = "Ranger",
		gold = 35,
		wood = 45,
		pop = 3,
		trainTicks = 80,
		trainedAt = "Barracks",
		maxHp = 130,
		damage = 16,
		range = 26,
		speed = 13,
		counters = "Guard",
		vsBuildings = 0.45,
		buildingsOnly = false,
		figures = 5,
		icon = "🏹",
	},
	Rider = {
		id = "Rider",
		gold = 65,
		wood = 20,
		pop = 3,
		trainTicks = 90,
		trainedAt = "Stable",
		maxHp = 165,
		damage = 20,
		range = 8,
		speed = 19,
		counters = "Ranger",
		vsBuildings = 0.65,
		buildingsOnly = false,
		figures = 3,
		icon = "🐎",
	},
	Ram = {
		id = "Ram",
		gold = 40,
		wood = 100,
		pop = 3,
		trainTicks = 120,
		trainedAt = "Forge",
		maxHp = 420,
		damage = 50,
		range = 6,
		speed = 8,
		counters = nil,
		vsBuildings = 1,
		buildingsOnly = true,
		figures = 1,
		icon = "🐏",
	},
} :: { [Types.UnitType]: UnitStats }

RulesConfig.buildingOrder = {
	"House",
	"Storehouse",
	"Barracks",
	"Tower",
	"Palisade",
	"Stable",
	"Forge",
} :: { Types.BuildingType }

RulesConfig.buildings = {
	TownHall = {
		id = "TownHall",
		size = 5,
		maxHp = 2400,
		wood = 0,
		gold = 0,
		buildTicks = 0,
		popCap = 10,
		dropoff = true,
		zone = 48,
		attack = { damage = 18, range = 30, cooldown = 10 },
		trains = { "Worker" },
		research = {
			"Axes",
			"Picks",
			"HeroSword1",
			"HeroSword2",
			"HeroArmor1",
			"HeroArmor2",
			"HeroVitality1",
			"HeroVitality2",
		},
		requires = nil,
		limit = 1,
		buildable = false,
		icon = "🏰",
	},
	House = {
		id = "House",
		size = 2,
		maxHp = 350,
		wood = 50,
		gold = 0,
		buildTicks = 120,
		popCap = 6,
		dropoff = false,
		zone = 0,
		attack = nil,
		trains = {},
		research = {},
		requires = nil,
		limit = nil,
		buildable = true,
		icon = "🏠",
	},
	Storehouse = {
		id = "Storehouse",
		size = 3,
		maxHp = 600,
		wood = 90,
		gold = 0,
		buildTicks = 150,
		popCap = 0,
		dropoff = true,
		zone = 30,
		attack = nil,
		trains = {},
		research = {},
		requires = nil,
		limit = nil,
		buildable = true,
		icon = "📦",
	},
	Barracks = {
		id = "Barracks",
		size = 4,
		maxHp = 1000,
		wood = 130,
		gold = 0,
		buildTicks = 250,
		popCap = 0,
		dropoff = false,
		zone = 20,
		attack = nil,
		trains = { "Guard", "Ranger" },
		research = {},
		requires = nil,
		limit = nil,
		buildable = true,
		icon = "⚔",
	},
	Stable = {
		id = "Stable",
		size = 4,
		maxHp = 900,
		wood = 110,
		gold = 70,
		buildTicks = 250,
		popCap = 0,
		dropoff = false,
		zone = 0,
		attack = nil,
		trains = { "Rider" },
		research = {},
		requires = "Barracks",
		limit = nil,
		buildable = true,
		icon = "🐎",
	},
	Forge = {
		id = "Forge",
		size = 3,
		maxHp = 900,
		wood = 120,
		gold = 90,
		buildTicks = 250,
		popCap = 0,
		dropoff = false,
		zone = 0,
		attack = nil,
		trains = { "Ram" },
		research = { "Weapons1", "Weapons2", "Armor1", "Armor2", "Masonry" },
		requires = "Barracks",
		limit = nil,
		buildable = true,
		icon = "⚒",
	},
	Tower = {
		id = "Tower",
		size = 2,
		maxHp = 800,
		wood = 60,
		gold = 60,
		buildTicks = 220,
		popCap = 0,
		dropoff = false,
		zone = 20,
		attack = { damage = 12, range = 30, cooldown = 10 },
		trains = {},
		research = {},
		requires = nil,
		limit = 6,
		buildable = true,
		icon = "🗼",
	},
	Palisade = {
		id = "Palisade",
		size = 1,
		maxHp = 220,
		wood = 8,
		gold = 0,
		buildTicks = 30,
		popCap = 0,
		dropoff = false,
		zone = 0,
		attack = nil,
		trains = {},
		research = {},
		requires = nil,
		limit = nil,
		buildable = true,
		icon = "🧱",
	},
} :: { [Types.BuildingType]: BuildingStats }

RulesConfig.researches = {
	Axes = { id = "Axes", gold = 60, wood = 90, ticks = 300, at = "TownHall", requires = nil, icon = "⚒" },
	Picks = { id = "Picks", gold = 90, wood = 60, ticks = 300, at = "TownHall", requires = nil, icon = "⛏" },
	Weapons1 = { id = "Weapons1", gold = 100, wood = 60, ticks = 350, at = "Forge", requires = nil, icon = "🗡" },
	Weapons2 = {
		id = "Weapons2",
		gold = 160,
		wood = 100,
		ticks = 450,
		at = "Forge",
		requires = "Weapons1",
		icon = "🗡",
	},
	Armor1 = { id = "Armor1", gold = 100, wood = 60, ticks = 350, at = "Forge", requires = nil, icon = "🛡" },
	Armor2 = { id = "Armor2", gold = 160, wood = 100, ticks = 450, at = "Forge", requires = "Armor1", icon = "🛡" },
	Masonry = { id = "Masonry", gold = 80, wood = 120, ticks = 350, at = "Forge", requires = nil, icon = "🧱" },
	HeroSword1 = { id = "HeroSword1", gold = 80, wood = 40, ticks = 250, at = "TownHall", requires = nil, icon = "⚔" },
	HeroSword2 = {
		id = "HeroSword2",
		gold = 150,
		wood = 80,
		ticks = 350,
		at = "TownHall",
		requires = "HeroSword1",
		icon = "⚔",
	},
	HeroArmor1 = {
		id = "HeroArmor1",
		gold = 70,
		wood = 50,
		ticks = 250,
		at = "TownHall",
		requires = nil,
		icon = "🛡",
	},
	HeroArmor2 = {
		id = "HeroArmor2",
		gold = 130,
		wood = 90,
		ticks = 350,
		at = "TownHall",
		requires = "HeroArmor1",
		icon = "🛡",
	},
	HeroVitality1 = {
		id = "HeroVitality1",
		gold = 70,
		wood = 30,
		ticks = 250,
		at = "TownHall",
		requires = nil,
		icon = "❤",
	},
	HeroVitality2 = {
		id = "HeroVitality2",
		gold = 130,
		wood = 60,
		ticks = 350,
		at = "TownHall",
		requires = "HeroVitality1",
		icon = "❤",
	},
} :: { [Types.ResearchId]: ResearchStats }

-- Every research id in a fixed order (network, HUD).
RulesConfig.researchOrder = {
	"Axes",
	"Picks",
	"Weapons1",
	"Weapons2",
	"Armor1",
	"Armor2",
	"Masonry",
	"HeroSword1",
	"HeroSword2",
	"HeroArmor1",
	"HeroArmor2",
	"HeroVitality1",
	"HeroVitality2",
} :: { Types.ResearchId }

-- Effects of researches (multipliers).
RulesConfig.effects = {
	axesWood = 1.3, -- faster wood gathering
	picksGold = 1.3,
	weapons1 = 1.15,
	weapons2 = 1.3, -- total, replaces weapons1
	armor1 = 0.87,
	armor2 = 0.75,
	masonryHp = 1.3,
	masonryTower = 1.25,
	heroSword1 = 1.3,
	heroSword2 = 1.65, -- total, replaces heroSword1
	heroArmor1 = 0.8,
	heroArmor2 = 0.62,
	heroVitality1 = 1.35,
	heroVitality2 = 1.75,
}

-- Which unit type beats the given one (used by bots and the HUD).
RulesConfig.counteredBy = {
	Guard = "Ranger",
	Ranger = "Rider",
	Rider = "Guard",
	Ram = "Rider",
} :: { [Types.UnitType]: Types.UnitType }

-- Four sides. The server assigns them to seats by a random permutation before the start.
RulesConfig.sides = {
	{ id = "Blue", nameKey = "side.Blue", symbol = "◆", color = { 58, 120, 232 } },
	{ id = "Amber", nameKey = "side.Amber", symbol = "☀", color = { 240, 164, 36 } },
	{ id = "Green", nameKey = "side.Green", symbol = "▲", color = { 64, 178, 86 } },
	{ id = "Purple", nameKey = "side.Purple", symbol = "●", color = { 152, 88, 214 } },
} :: { SideInfo }

function RulesConfig.unit(unitType: Types.UnitType): UnitStats
	return RulesConfig.units[unitType]
end

function RulesConfig.isUnitType(value: any): boolean
	return value == "Guard" or value == "Ranger" or value == "Rider" or value == "Ram"
end

function RulesConfig.isTrainType(value: any): boolean
	return value == "Worker" or RulesConfig.isUnitType(value)
end

function RulesConfig.isBuildingType(value: any): boolean
	return type(value) == "string" and RulesConfig.buildings[value :: any] ~= nil
end

function RulesConfig.isResearch(value: any): boolean
	return type(value) == "string" and RulesConfig.researches[value :: any] ~= nil
end

-- Cost of something that can be queued: (gold, wood, pop, ticks).
function RulesConfig.trainCost(kind: Types.TrainType): (number, number, number, number)
	if kind == "Worker" then
		return RulesConfig.workerGold, 0, RulesConfig.workerPop, RulesConfig.workerTrainTicks
	end
	local stats = RulesConfig.units[kind :: Types.UnitType]
	return stats.gold, stats.wood, stats.pop, stats.trainTicks
end

return RulesConfig
