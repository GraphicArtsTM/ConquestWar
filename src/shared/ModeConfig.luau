--!strict
-- Match modes (GDD section 6). One table per mode: seats, teams, match length, queue and
-- bot rules. The simulation reads only the team layout and the match length; the server
-- reads the queue rules; the client reads the names and the team layout.

local RulesConfig = require("./RulesConfig")

export type ModeId = "quick_ffa" | "quick_2v2" | "ranked_ffa" | "ranked_duel" | "custom" | "training"

export type Mode = {
	id: ModeId,
	nameKey: string,
	seats: number,
	-- team of every seat (index = seat id); nil = every seat for itself
	teams: { number }?,
	matchTicks: number,
	ranked: boolean,
	-- the local queue offers this mode (the others need the online part, ROADMAP stage 4)
	queueable: boolean,
	-- a quick-match player may take a bot's seat while the match is young
	joinInProgress: boolean,
	-- most bots a match of this mode may start with (nil = any number)
	maxBots: number?,
}

local ModeConfig = {}

local MINUTE = 60 * RulesConfig.ticksPerSecond

-- Allies sit in neighbouring camps: N + E against S + W. A 180-degree turn maps one team
-- onto the other, so both teams have the same map.
local TEAMS_2V2 = { 1, 1, 2, 2 }

ModeConfig.modes = {
	quick_ffa = {
		id = "quick_ffa",
		nameKey = "mode.quick_ffa",
		seats = 4,
		teams = nil,
		matchTicks = 12 * MINUTE,
		ranked = false,
		queueable = true,
		joinInProgress = true,
		maxBots = nil,
	},
	quick_2v2 = {
		id = "quick_2v2",
		nameKey = "mode.quick_2v2",
		seats = 4,
		teams = TEAMS_2V2,
		matchTicks = 14 * MINUTE,
		ranked = false,
		queueable = true,
		joinInProgress = true,
		maxBots = nil,
	},
	ranked_ffa = {
		id = "ranked_ffa",
		nameKey = "mode.ranked_ffa",
		seats = 4,
		teams = nil,
		matchTicks = 12 * MINUTE,
		ranked = true,
		queueable = false,
		joinInProgress = false,
		maxBots = 1, -- 2 after a long wait of two players (GDD section 6)
	},
	ranked_duel = {
		id = "ranked_duel",
		nameKey = "mode.ranked_duel",
		seats = 2,
		teams = nil,
		matchTicks = 10 * MINUTE,
		ranked = true,
		queueable = false, -- needs the duel map (ROADMAP stage 3, part 2)
		joinInProgress = false,
		maxBots = 0,
	},
	custom = {
		id = "custom",
		nameKey = "mode.custom",
		seats = 4,
		teams = nil,
		matchTicks = 12 * MINUTE,
		ranked = false,
		queueable = false,
		joinInProgress = false,
		maxBots = nil,
	},
	training = {
		id = "training",
		nameKey = "mode.training",
		seats = 4,
		teams = nil,
		matchTicks = 12 * MINUTE,
		ranked = false,
		queueable = false,
		joinInProgress = false,
		maxBots = nil,
	},
} :: { [ModeId]: Mode }

ModeConfig.defaultMode = "quick_ffa" :: ModeId
ModeConfig.queueOrder = { "quick_ffa", "quick_2v2" } :: { ModeId }

-- Join in progress: the server routes a player to a bot's seat until 0:45 and accepts the
-- arrival until 1:00 (in the single place both happen at once, so 0:45 is the limit).
ModeConfig.joinRouteTicks = 45 * RulesConfig.ticksPerSecond
ModeConfig.joinCloseTicks = 60 * RulesConfig.ticksPerSecond

-- The side beacon between two allied camps gives this share of its influence.
ModeConfig.rearBeaconShare = 0.5

-- Side beacon -> the two camps (seats) it lies between.
ModeConfig.beaconNeighbours = {
	O_NE = { 1, 2 },
	O_SE = { 2, 3 },
	O_SW = { 3, 4 },
	O_NW = { 4, 1 },
} :: { [string]: { number } }

function ModeConfig.get(id: any): Mode
	local mode = if type(id) == "string" then (ModeConfig.modes :: any)[id] else nil
	return mode or ModeConfig.modes[ModeConfig.defaultMode]
end

function ModeConfig.isMode(id: any): boolean
	return type(id) == "string" and (ModeConfig.modes :: any)[id] ~= nil
end

-- Team of a seat: in a mode without teams every seat is its own team.
function ModeConfig.teamOf(mode: Mode, seatId: number): number
	local teams = mode.teams
	if teams and teams[seatId] then
		return teams[seatId]
	end
	return 100 + seatId
end

function ModeConfig.hasTeams(mode: Mode): boolean
	return mode.teams ~= nil
end

-- A side beacon both of whose neighbours are allies (the "rear" beacon of a team).
function ModeConfig.isRearBeacon(mode: Mode, beaconId: string): boolean
	local pair = ModeConfig.beaconNeighbours[beaconId]
	if not pair or not mode.teams then
		return false
	end
	return ModeConfig.teamOf(mode, pair[1]) == ModeConfig.teamOf(mode, pair[2])
end

function ModeConfig.lastMinuteTick(mode: Mode): number
	return mode.matchTicks - MINUTE
end

return ModeConfig
