--!strict
-- The saved player profile (GDD section 11): schema, migration and the operations on it. Pure:
-- the server runs these inside DataStore UpdateAsync transforms (no yields, no network), the
-- tests run them directly. Every change is idempotent where it can repeat: a match result is
-- applied once per matchId, whatever server or retry writes it.

local Progress = require("./Progress")

local Profile = {}

Profile.schemaVersion = 1
Profile.historySize = 20
Profile.processedSize = 50

export type ModeStats = {
	matches: number,
	wins: number,
	placeSum: number,
	captures: number,
	kills: number,
	razed: number,
	deliveries: number,
	gathered: number,
}

export type HistoryRow = {
	matchId: string,
	mode: string,
	place: number,
	seats: number,
	at: number,
	xp: number,
}

export type Data = {
	schemaVersion: number,
	xp: number,
	embers: number,
	keys: { field: number, royal: number },
	unclaimedItems: number,
	titles: { string },
	lastWinDay: number,
	tutorialDone: boolean,
	stats: { [string]: ModeStats },
	history: { HistoryRow },
	processed: { string },
	createdAt: number,
}

-- What the arena reports for one player of a finished match.
export type MatchEntry = {
	matchId: string,
	mode: string,
	place: number,
	seats: number,
	qualified: boolean,
	at: number, -- unix seconds of the result
	captures: number,
	kills: number,
	razed: number,
	deliveries: number,
	gathered: number,
}

export type Applied = {
	matchId: string,
	xp: number,
	embers: number,
	firstWin: boolean,
	levelFrom: number,
	levelTo: number,
	qualified: boolean,
}

function Profile.new(now: number): Data
	return {
		schemaVersion = Profile.schemaVersion,
		xp = 0,
		embers = 0,
		keys = { field = 0, royal = 0 },
		unclaimedItems = 0,
		titles = {},
		lastWinDay = -1,
		tutorialDone = false,
		stats = {},
		history = {},
		processed = {},
		createdAt = now,
	}
end

-- Fills what an older (or damaged) record lacks; never replaces a value that is there.
local function fill(target: any, defaults: any)
	for key, value in defaults do
		if target[key] == nil then
			target[key] = if type(value) == "table" then table.clone(value) else value
		elseif type(value) == "table" and type(target[key]) == "table" and next(value) ~= nil then
			fill(target[key], value)
		end
	end
end

function Profile.migrate(data: any, now: number): Data
	if type(data) ~= "table" then
		return Profile.new(now)
	end
	fill(data, Profile.new(now))
	data.schemaVersion = math.max(data.schemaVersion, Profile.schemaVersion)
	return data :: Data
end

function Profile.level(data: Data): number
	return (Progress.levelOf(data.xp))
end

local function modeStats(data: Data, mode: string): ModeStats
	local s = data.stats[mode]
	if not s then
		s = { matches = 0, wins = 0, placeSum = 0, captures = 0, kills = 0, razed = 0, deliveries = 0, gathered = 0 }
		data.stats[mode] = s
	end
	return s
end

-- Adds xp and hands out the track rewards of every level passed.
function Profile.addXp(data: Data, xp: number): (number, number)
	local from = Profile.level(data)
	data.xp += math.max(0, math.floor(xp))
	local to = Profile.level(data)
	for level = from + 1, to do
		local r = Progress.levelReward(level)
		data.embers += r.embers
		data.keys.field += r.fieldKeys
		data.keys.royal += r.royalKeys
		data.unclaimedItems += r.items
		if r.title and not table.find(data.titles, r.title) then
			table.insert(data.titles, r.title)
		end
	end
	return from, to
end

-- Applies a match result once. Returns nil when this match was already applied.
function Profile.applyMatch(data: Data, entry: MatchEntry): Applied?
	if table.find(data.processed, entry.matchId) then
		return nil
	end
	table.insert(data.processed, entry.matchId)
	while #data.processed > Profile.processedSize do
		table.remove(data.processed, 1)
	end
	local level = Profile.level(data)
	local applied: Applied = {
		matchId = entry.matchId,
		xp = 0,
		embers = 0,
		firstWin = false,
		levelFrom = level,
		levelTo = level,
		qualified = entry.qualified,
	}
	local public = entry.mode ~= "custom" and entry.mode ~= "training"
	if public then
		local s = modeStats(data, entry.mode)
		s.matches += 1
		s.wins += if entry.place == 1 then 1 else 0
		s.placeSum += entry.place
		s.captures += entry.captures
		s.kills += entry.kills
		s.razed += entry.razed
		s.deliveries += entry.deliveries
		s.gathered += entry.gathered
	end
	if entry.qualified then
		local day = Progress.day(entry.at)
		local reward = Progress.matchReward(entry.mode, entry.place, data.lastWinDay ~= day)
		if reward.firstWin then
			data.lastWinDay = day
		end
		data.embers += reward.embers
		applied.levelFrom, applied.levelTo = Profile.addXp(data, reward.xp)
		applied.xp, applied.embers, applied.firstWin = reward.xp, reward.embers, reward.firstWin
	end
	table.insert(data.history, 1, {
		matchId = entry.matchId,
		mode = entry.mode,
		place = entry.place,
		seats = entry.seats,
		at = entry.at,
		xp = applied.xp,
	})
	while #data.history > Profile.historySize do
		table.remove(data.history)
	end
	return applied
end

-- What the client sees of its own profile.
function Profile.view(data: Data): { [string]: any }
	local level, into, need = Progress.levelOf(data.xp)
	return {
		level = level,
		step = Progress.step(level),
		xp = data.xp,
		xpInto = into,
		xpNeed = need,
		nextReward = Progress.levelReward(level + 1),
		embers = data.embers,
		keys = data.keys,
		unclaimedItems = data.unclaimedItems,
		titles = data.titles,
		stats = data.stats,
		history = data.history,
		tutorialDone = data.tutorialDone,
	}
end

return Profile
