--!strict
-- Balance and timing for a Four Banners match. Every gameplay number lives here,
-- the simulation and the bots only read it. Times are expressed in simulation ticks
-- (1 tick = 0.1 s) so that the server step and the rules always agree.

local Types = require("./Types")

export type UnitStats = {
	id: Types.UnitType,
	cost: number,
	maxHp: number,
	damage: number,
	range: number,
	speed: number, -- studs per second
	counters: Types.UnitType, -- deals x counterMultiplier damage to this type
	figures: number, -- decorative models drawn on the client
	icon: string,
}

export type SideInfo = {
	id: string,
	nameKey: string,
	symbol: string,
	color: { number }, -- r, g, b 0..255 (Color3 is not available outside Roblox)
}

local RulesConfig = {}

RulesConfig.rulesVersion = "slice-1.0"

-- Time
RulesConfig.tickSeconds = 0.1
RulesConfig.ticksPerSecond = 10
RulesConfig.matchTicks = 3900 -- 6:30
RulesConfig.payoutIntervalTicks = 100 -- every 10 s, from 0:10 to 6:30 inclusive
RulesConfig.centerOpenTick = 900 -- 1:30
RulesConfig.lastMinuteTick = 3300 -- 5:30
RulesConfig.countdownSeconds = 3

-- Supplies
RulesConfig.startSupplies = 32
RulesConfig.suppliesPerPayout = 6
RulesConfig.maxSupplies = 90

-- Army
RulesConfig.maxSquads = 3 -- alive + being recruited
RulesConfig.recruitTicks = 20 -- 2 s
RulesConfig.recoveryTicks = 100 -- 10 s without troops and without an order -> free guards, once per match
RulesConfig.startUnit = "Guard" :: Types.UnitType

-- Beacons
RulesConfig.sideBeaconPoints = 1
RulesConfig.centerBeaconPoints = 2
RulesConfig.sideCaptureTicks = 40 -- 4 s
RulesConfig.centerCaptureTicks = 60 -- 6 s

-- Crystal cargo (stage 2): four events per match, one cargo at a time.
RulesConfig.cargoSpawnTicks = { 550, 1450, 2350, 3250 } -- 0:55, 2:25, 3:55, 5:25
RulesConfig.cargoWarningTicks = 50 -- warning 5 s before each cargo
RulesConfig.cargoLifetimeTicks = 500 -- 50 s from spawn, including transport
RulesConfig.cargoPickupRadius = 12
RulesConfig.cargoPickupTicks = 10 -- one side alone in the circle for 1 s
RulesConfig.cargoDropLockTicks = 10 -- dropped cargo can be picked up again after 1 s
RulesConfig.cargoSupplies = 24
RulesConfig.carrierSpeedFactor = 0.85
RulesConfig.cargoTargetId = "CARGO" -- order target id for the current cargo marker

-- Tutorial (local, no rewards): simplified recruit delay
RulesConfig.tutorialRecruitTicks = 10

-- Combat
RulesConfig.attackCooldownTicks = 10 -- one attack per second
RulesConfig.counterMultiplier = 1.5

-- Commander / follow
RulesConfig.followRepathTicks = 10 -- about once per second
RulesConfig.followFanRadius = 7
RulesConfig.followMaxOffset = 30 -- how far from its road node a following squad may stand
RulesConfig.commanderMaxSpeed = 26 -- plausibility cap for the server-side commander position

-- Bots
RulesConfig.botDecisionMinTicks = 12 -- 1.2 s
RulesConfig.botDecisionMaxTicks = 20 -- 2.0 s
RulesConfig.botMinHoldTicks = 40 -- keep a target at least 4 s

-- Lobby (single-place slice)
RulesConfig.queueWaitSeconds = 22
RulesConfig.rejoinWindowSeconds = 75

-- Network
RulesConfig.protocolVersion = 1
RulesConfig.orderRatePerSecond = 6
RulesConfig.orderBurst = 10

RulesConfig.unitOrder = { "Guard", "Ranger", "Rider" } :: { Types.UnitType }

RulesConfig.units = {
	Guard = {
		id = "Guard",
		cost = 22,
		maxHp = 180,
		damage = 18,
		range = 8,
		speed = 14,
		counters = "Rider",
		figures = 5,
		icon = "🛡",
	},
	Ranger = {
		id = "Ranger",
		cost = 26,
		maxHp = 120,
		damage = 16,
		range = 28,
		speed = 14,
		counters = "Guard",
		figures = 5,
		icon = "🏹",
	},
	Rider = {
		id = "Rider",
		cost = 30,
		maxHp = 140,
		damage = 20,
		range = 8,
		speed = 18,
		counters = "Ranger",
		figures = 3,
		icon = "🐎",
	},
} :: { [Types.UnitType]: UnitStats }

-- Which unit type beats the given one (used by bots and the recruit panel).
RulesConfig.counteredBy = {
	Guard = "Ranger",
	Ranger = "Rider",
	Rider = "Guard",
} :: { [Types.UnitType]: Types.UnitType }

-- Four sides. The server assigns them to seats by a random permutation before the start.
RulesConfig.sides = {
	{ id = "Blue", nameKey = "side.Blue", symbol = "◆", color = { 58, 120, 232 } },
	{ id = "Amber", nameKey = "side.Amber", symbol = "☀", color = { 240, 164, 36 } },
	{ id = "Green", nameKey = "side.Green", symbol = "▲", color = { 64, 178, 86 } },
	{ id = "Purple", nameKey = "side.Purple", symbol = "☾", color = { 152, 88, 214 } },
} :: { SideInfo }

RulesConfig.botPersonalities = { "Flanker", "Centrist", "Raider" } :: { Types.BotPersonality }

function RulesConfig.unit(unitType: Types.UnitType): UnitStats
	return RulesConfig.units[unitType]
end

function RulesConfig.isUnitType(value: any): boolean
	return value == "Guard" or value == "Ranger" or value == "Rider"
end

return RulesConfig
