--!strict
-- The saved player profile (GDD section 11): schema, migration and the operations on it. Pure:
-- the server runs these inside DataStore UpdateAsync transforms (no yields, no network), the
-- tests run them directly. Every change is idempotent where it can repeat: a match result is
-- applied once per matchId, whatever server or retry writes it.

local Progress = require("./Progress")
local Quests = require("./Quests")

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
	quests: number?, -- quests this match completed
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
	quests: Quests.State,
	login: Quests.Login,
	boostUntil: number, -- unix seconds: matches give +50% xp until then (login day 5)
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
	-- for the quests (older arenas may not send them: counted as 0)
	built: number?,
	goldGathered: number?,
	heroKills: number?,
	camps: number?,
	townHalls: number?,
	upgrades3: number?,
	score: number?,
	heroManualSeconds: number?,
}

export type Applied = {
	matchId: string,
	xp: number,
	embers: number,
	firstWin: boolean,
	levelFrom: number,
	levelTo: number,
	qualified: boolean,
	boosted: boolean, -- the login boost raised the xp
	quests: { Quests.Done }, -- quests completed by this match (their Embers are in `embers`)
}

export type LoginClaim = {
	day: number,
	reward: Quests.LoginReward,
	levelFrom: number,
	levelTo: number,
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
		quests = Quests.newState(),
		login = Quests.newLogin(),
		boostUntil = 0,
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

-- Applies a match result once. Returns nil when this match was already applied. `userId`
-- chooses the player's quests (Shared/Quests).
function Profile.applyMatch(data: Data, entry: MatchEntry, userId: number?): Applied?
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
		boosted = false,
		quests = {},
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
		local xp = reward.xp
		if entry.at < data.boostUntil and xp > 0 then
			xp = math.floor(xp * Quests.boostFactor + 0.5)
			applied.boosted = true
		end
		local embers = reward.embers
		if public then
			-- quests: the player's own qualified public matches only
			applied.quests = Quests.count(data.quests, userId or 0, {
				mode = entry.mode,
				place = entry.place,
				seats = entry.seats,
				captures = entry.captures,
				deliveries = entry.deliveries,
				built = entry.built or 0,
				goldGathered = entry.goldGathered or 0,
				heroKills = entry.heroKills or 0,
				camps = entry.camps or 0,
				townHalls = entry.townHalls or 0,
				upgrades3 = entry.upgrades3 or 0,
				score = entry.score or 0,
				heroManualSeconds = entry.heroManualSeconds or 0,
			}, entry.at)
			for _, done in applied.quests do
				embers += done.embers
				data.keys.field += done.fieldKeys
			end
		end
		data.embers += embers
		applied.levelFrom, applied.levelTo = Profile.addXp(data, xp)
		applied.xp, applied.embers, applied.firstWin = xp, embers, reward.firstWin
	end
	table.insert(data.history, 1, {
		matchId = entry.matchId,
		mode = entry.mode,
		place = entry.place,
		seats = entry.seats,
		at = entry.at,
		xp = applied.xp,
		quests = if #applied.quests > 0 then #applied.quests else nil,
	})
	while #data.history > Profile.historySize do
		table.remove(data.history)
	end
	return applied
end

-- Claims today's login reward. Returns nil when it was already claimed today.
function Profile.claimLogin(data: Data, now: number): LoginClaim?
	local day, reward = Quests.claimLogin(data.login, now)
	if not day or not reward then
		return nil
	end
	data.embers += reward.embers
	data.quests.passXp += reward.passXp
	data.keys.field += reward.fieldKeys
	data.keys.royal += reward.royalKeys
	data.unclaimedItems += reward.items
	if reward.boostMinutes > 0 then
		data.boostUntil = math.max(data.boostUntil, now) + reward.boostMinutes * 60
	end
	local from, to = Profile.addXp(data, reward.xp)
	return { day = day, reward = reward, levelFrom = from, levelTo = to }
end

-- The free daily replacement of daily quest `index`: (new id) or (nil, reason).
function Profile.replaceQuest(data: Data, userId: number, index: number, now: number): (string?, string?)
	return Quests.replace(data.quests, userId, index, now)
end

local function questRows(list: { Quests.Quest }): { any }
	local rows = {}
	for _, q in list do
		local def = Quests.def(q.id)
		if def then
			table.insert(rows, { id = q.id, progress = q.progress, goal = def.goal, done = q.done })
		end
	end
	return rows
end

-- What the client sees of its own profile. With `now` (and the user id), the quests and the
-- login row are shown as they stand at that time (a new day shows the new quests at once).
function Profile.view(data: Data, userId: number?, now: number?): { [string]: any }
	local level, into, need = Progress.levelOf(data.xp)
	local quests = table.clone(data.quests)
	local login = nil
	if now then
		Quests.refresh(quests, userId or 0, now)
		local nextDay, weeks = Quests.nextLogin(data.login, now)
		local shownDay = nextDay or data.login.streak
		local shownWeeks = if nextDay then weeks else data.login.weeks
		local row = {}
		for d = 1, 7 do
			row[d] = Quests.loginReward(d, shownWeeks)
		end
		login = {
			canClaim = nextDay ~= nil,
			day = shownDay, -- the cell to claim (or the one claimed today)
			weeks = shownWeeks,
			row = row,
			untilNext = Quests.untilNextDay(now),
		}
	end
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
		quests = {
			daily = questRows(quests.daily),
			weekly = questRows(quests.weekly),
			canReplace = quests.replacedDay ~= quests.day,
			untilDay = if now then Quests.untilNextDay(now) else nil,
			untilWeek = if now then Quests.untilNextWeek(now) else nil,
			passXp = quests.passXp,
		},
		login = login,
		boostLeft = if now then math.max(0, data.boostUntil - now) else 0,
	}
end

return Profile
