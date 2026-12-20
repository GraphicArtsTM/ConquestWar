--!strict
-- Match modes (GDD section 6). One table per mode: seats, teams, match length, queue and
-- bot rules. The simulation reads only the team layout and the match length; the server
-- reads the queue rules; the client reads the names and the team layout.

local RulesConfig = require("./RulesConfig")
local MapConfig = require("./MapConfig")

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
	-- MapConfig key of the arena
	map: string,
	-- the maps a match of this mode is played on, chosen by the server per match (stage 7u);
	-- nil = only `map`
	maps: { string }?,
	-- local queue only: a bot fills the empty seat after this many seconds (nil = never).
	-- The ranked duel has none online (a duel against a bot would farm rating); Studio
	-- uses RulesConfig.botFill.studioFirst so the mode can be tried alone.
	botAfter: number?,
	-- the bots of this mode play a little softer (RulesConfig.botEase, stage 8s)
	botEase: boolean?,
}

-- Settings of a custom game (the host's screen). Sent with the lobby state, the snapshot and
-- the results so every client resolves the same rules.
export type CustomSettings = {
	map: string, -- MapConfig key
	format: string, -- "ffa" | "teams" (valley only) | "duel" (isthmus only)
	minutes: number,
	botLevel: string, -- RulesConfig.botLevelOrder
	richStart: boolean, -- twice the starting gold and wood
	fastBuild: boolean, -- construction, training and research x1.5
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
		map = "valley",
		-- the Frost Vale (stage 7u) and Sunscar Canyon (stage 9m) come now and then
		maps = { "valley", "frost", "canyon" },
		botAfter = nil,
		botEase = true, -- stage 8s: the plain free-for-all is the relaxed mode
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
		map = "valley",
		maps = { "valley", "frost", "canyon" },
		botAfter = nil,
	},
	ranked_ffa = {
		id = "ranked_ffa",
		nameKey = "mode.ranked_ffa",
		seats = 4,
		teams = nil,
		matchTicks = 12 * MINUTE,
		ranked = true,
		-- stage 8s: the main ranked mode, in the menu; bots fill a group that waited (one after
		-- 40 s, two after 2 minutes; a lone searcher nobody else joins gets three after 90 s)
		queueable = true,
		joinInProgress = false,
		maxBots = 3,
		map = "valley",
		-- ranked keeps to the summer maps: the valley and the canyon (stage 9m), no ice
		maps = { "valley", "canyon" },
		botAfter = nil,
	},
	ranked_duel = {
		id = "ranked_duel",
		nameKey = "mode.ranked_duel",
		seats = 2,
		teams = nil,
		matchTicks = 10 * MINUTE,
		ranked = true, -- the rating itself comes with ROADMAP stage 6
		queueable = true,
		joinInProgress = false,
		-- stage 8s: a lone searcher nobody else joins plays a bot (few people at the start;
		-- the bot counts half in the rating, Elo.botWeight)
		maxBots = 1,
		map = "isthmus",
		botAfter = nil,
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
		map = "valley",
		botAfter = nil,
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
		map = "valley",
		botAfter = nil,
	},
} :: { [ModeId]: Mode }

ModeConfig.defaultMode = "quick_ffa" :: ModeId
-- stage 8s: the 4-player ranked mode is the main one; the duel is the extra
ModeConfig.queueOrder = { "quick_ffa", "quick_2v2", "ranked_ffa", "ranked_duel" } :: { ModeId }

-- Join in progress: the server routes a player to a bot's seat until 0:45 and accepts the
-- arrival until 1:00 (in the single place both happen at once, so 0:45 is the limit).
ModeConfig.joinRouteTicks = 45 * RulesConfig.ticksPerSecond
ModeConfig.joinCloseTicks = 60 * RulesConfig.ticksPerSecond

-- The side beacon between two allied camps gives this share of its influence.
ModeConfig.rearBeaconShare = 0.5

-- Side beacon -> the two camps (seats) it lies between, on the valley and Frost Vale (every map
-- keeps its own list: MapConfig `neighbours`; this one stays for old callers).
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

-- A side beacon both of whose neighbours are allies (the "rear" beacon of a team), on the
-- active map.
function ModeConfig.isRearBeacon(mode: Mode, beaconId: string): boolean
	local pair = MapConfig.current.neighbours[beaconId]
	if not pair or not mode.teams then
		return false
	end
	return ModeConfig.teamOf(mode, pair[1]) == ModeConfig.teamOf(mode, pair[2])
end

function ModeConfig.lastMinuteTick(mode: Mode): number
	return mode.matchTicks - MINUTE
end

-- Custom game ---------------------------------------------------------------------------------

ModeConfig.customMinutes = { 8, 10, 12, 14, 16 }
-- formats each map offers (first = default)
ModeConfig.customFormats = {
	valley = { "ffa", "teams" },
	isthmus = { "duel" },
	frost = { "ffa", "teams" },
	canyon = { "ffa", "teams" },
} :: { [string]: { string } }

function ModeConfig.defaultCustom(): CustomSettings
	return {
		map = "valley",
		format = "ffa",
		minutes = 12,
		botLevel = RulesConfig.defaultBotLevel,
		richStart = false,
		fastBuild = false,
	}
end

-- Cleans settings that came over the network: anything unknown falls back to the default,
-- and the format always fits the map.
function ModeConfig.sanitizeCustom(raw: any): CustomSettings
	local out = ModeConfig.defaultCustom()
	if type(raw) ~= "table" then
		return out
	end
	if ModeConfig.customFormats[raw.map] then
		out.map = raw.map
	end
	local formats = ModeConfig.customFormats[out.map]
	out.format = if table.find(formats, raw.format) then raw.format else formats[1]
	if table.find(ModeConfig.customMinutes, raw.minutes) then
		out.minutes = raw.minutes
	end
	if table.find(RulesConfig.botLevelOrder, raw.botLevel) then
		out.botLevel = raw.botLevel
	end
	out.richStart = raw.richStart == true
	out.fastBuild = raw.fastBuild == true
	return out
end

-- The maps of a mode (stage 7u).
function ModeConfig.mapsOf(mode: Mode): { string }
	return mode.maps or { mode.map }
end

-- How often the server picks each map of a mode's pool (stage 9m): the valley most, the canyon
-- nearly as often, the Frost Vale now and then. Shares are normalised over the mode's maps.
ModeConfig.mapWeights = { valley = 0.4, canyon = 0.35, frost = 0.25 } :: { [string]: number }

-- The map of a new match for `roll` in [0, 1).
function ModeConfig.pickMap(mode: Mode, roll: number): string
	local maps = ModeConfig.mapsOf(mode)
	local total = 0
	for _, key in maps do
		total += ModeConfig.mapWeights[key] or 0.3
	end
	local at = math.clamp(roll, 0, 0.999999) * total
	for _, key in maps do
		at -= ModeConfig.mapWeights[key] or 0.3
		if at < 0 then
			return key
		end
	end
	return maps[#maps]
end

-- The rules of a match: the mode itself, or for a custom game the mode built from its settings.
function ModeConfig.resolve(id: any, custom: any): Mode
	local mode = ModeConfig.get(id)
	if mode.id ~= "custom" then
		return mode
	end
	local c = ModeConfig.sanitizeCustom(custom)
	local out = table.clone(mode)
	out.map = c.map
	out.matchTicks = c.minutes * MINUTE
	if c.format == "duel" then
		out.seats, out.teams = 2, nil
	elseif c.format == "teams" then
		out.seats, out.teams = 4, TEAMS_2V2
	else
		out.seats, out.teams = 4, nil
	end
	return out
end

return ModeConfig
