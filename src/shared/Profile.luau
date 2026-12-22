--!strict
-- The saved player profile (GDD section 11): schema, migration and the operations on it. Pure:
-- the server runs these inside DataStore UpdateAsync transforms (no yields, no network), the
-- tests run them directly. Every change is idempotent where it can repeat: a match result is
-- applied once per matchId, whatever server or retry writes it.

local Achievements = require("./Achievements")
local Catalog = require("./Catalog")
local Collection = require("./Collection")
local Boxes = require("./Boxes")
local Pass = require("./Pass")
local Elo = require("./Elo")
local Group = require("./Group")
local Events = require("./Events")
local Mastery = require("./Mastery")
local Progress = require("./Progress")
local Quests = require("./Quests")
local Tutorial = require("./Tutorial")

local Profile = {}

-- 2: Embers were denominated 10:1 (small numbers, no inflation); older balances are divided once.
-- 3: Embers doubled (a little more to earn, prices doubled too); older balances doubled once.
Profile.schemaVersion = 3
Profile.historySize = 20
Profile.processedSize = 50
Profile.recentSize = 10 -- people met in public matches, newest first (stage 7p)
Profile.palsSize = 20 -- party mates with their numbers together (stage 7q)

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
	rating: number?, -- the rating change of a ranked match
	left: boolean?, -- left a ranked match (counted as the last place)
	map: string?, -- the map of the match (stage 7v)
}

-- The banner rating (Shared/Elo) and the hidden skill of quick modes.
export type Rating = {
	season: number,
	value: number,
	peak: number,
	played: number, -- ranked matches this season (the first 5 calibrate)
	skill: number, -- hidden, quick modes; never reset
	leaves: { number }, -- unix times of ranked leaves in the last 7 days
	-- past seasons; `title` is the season title earned (calibrated players only)
	seasons: { { season: number, value: number, peak: number, played: number, title: string? } },
}

-- A ranked match as the arena saw it: the player's place for the rating (a leaver is last)
-- and the other people and bots with their ratings at the start.
export type Rated = {
	kind: string, -- "ffa" | "duel"
	place: number,
	opponents: { Elo.Opponent },
	left: boolean, -- left or stood idle: the last place and the leave penalty
}

-- The hidden skill input of a quick match.
export type Skill = {
	kind: string, -- "ffa" | "team"
	place: number,
	opponents: { Elo.Opponent }?, -- ffa
	mate: number?, -- team: the teammate's skill (nil: a bot, counted at its nominal rating)
	theirTeam: number?, -- team: the other team's average skill
	won: boolean?,
}

export type RatingChange = {
	season: number,
	from: number,
	to: number,
	change: number,
	levelFrom: number,
	levelTo: number,
	calibrating: boolean,
	left: boolean,
}

export type PresentChoice = { key: string, to: number, name: string, at: number, bought: boolean? }

export type Data = {
	schemaVersion: number,
	xp: number,
	embers: number,
	keys: { field: number, royal: number, event: number },
	unclaimedItems: number,
	titles: { string },
	lastWinDay: number,
	tutorialDone: boolean,
	tutorialReward: boolean, -- the training's reward was given (stage 9h), once per account
	groupReward: boolean, -- the community reward was given (stage 9q), once per account
	groupAskedAt: number, -- unix seconds of the last "join the community" window (9q; 0: never)
	stats: { [string]: ModeStats },
	history: { HistoryRow },
	processed: { string },
	createdAt: number,
	quests: Quests.State,
	login: Quests.Login,
	boostUntil: number, -- unix seconds: matches give +50% xp until then (login day 5)
	returnUntil: number, -- unix seconds: back after 14+ days away, +50% match xp until then
	lastSeen: number, -- unix seconds of the last profile load (0: before stage 7e)
	returnedAt: number, -- unix seconds of the last return bonus (0: never)
	codes: { string }, -- the promo codes redeemed (each once per account)
	invitedBy: number, -- the friend whose invite brought this player (0: none)
	inviteRewarded: boolean, -- this player's invite reward (level 5) was given
	friends: { number }, -- invited friends whose level 5 rewarded this player
	-- lifetime numbers the mode stats do not keep (achievements), counted from stage 7g on
	totals: { townHalls: number, heroKills: number, gold: number, friendWins: number },
	seasonMatches: { season: number, count: number }, -- public matches in that rating season
	achievements: { string }, -- the achievements earned (Shared/Achievements ids)
	-- the starter pack (stage 7h): offered for 7 days from the first public match, once
	firstMatchAt: number, -- unix seconds of the first public match (0: none yet)
	starterBought: boolean,
	starterUntil: number, -- unix seconds: the starter pack's x2 match xp lasts until then
	mastery: { [string]: number }, -- mastery points of each troop type and the hero (stage 7i)
	top100: { number }, -- seasons in whose top 100 the player was seen (stage 7j)
	collections: { string }, -- collection sets completed (Shared/Collection ids)
	month: { key: number, days: number, rewarded: boolean }, -- the month calendar (stage 7j)
	eventKeys: { day: number, count: number }, -- event keys from matches on that UTC day (7l)
	eventTrail: { id: string, points: number, steps: number }, -- the event trail (stage 7r)
	-- weekly event tasks (stage 7t): progress by task id in that UTC week, and the done ones
	eventTasks: { id: string, week: number, progress: { [string]: number }, done: { string } },
	community: { id: string, claimed: number }, -- "All together" goals given (stage 7t)
	mapStats: { [string]: { matches: number, wins: number } }, -- public matches per map (7v)
	-- rewarded ads watched on a UTC day (stage 7x)
	ads: { day: number, count: number },
	-- presents for friends (stage 7x): the friends chosen before the purchase prompts (kept in the
	-- profile, so a receipt processed on another server still knows the friend), oldest first;
	-- `bought` once Roblox's window closed with a purchase. Stage 8p: a receipt binds one of
	-- them to its PurchaseId at once, so a later choice or a second purchase never moves a
	-- present to another friend, and a retry of the receipt finds the same friend.
	presentQueue: { PresentChoice },
	presentBound: { [string]: PresentChoice }, -- PurchaseId -> the friend of that receipt
	presentsSent: number,
	presentsGot: number,
	-- player settings kept with the profile (stages 7l, 7m): Profile.settingRules
	settings: { classicLooks: boolean, snow: boolean, volume: number, music: number },
	recent: { RecentRow }, -- people met in public matches, newest first (stage 7p)
	gifts: { string }, -- ids of the gifts of a day already given (stage 7s)
	lastGift: { id: string, at: number }, -- the last gift given (the menu shows it a day)
	-- party mates (stage 7q): userId as a string -> the public matches and wins together
	pals: { [string]: { name: string, matches: number, wins: number, at: number } },
	rating: Rating,
	owned: { string }, -- bought or claimed cosmetics (free ones are owned by everyone)
	equipped: { [string]: string }, -- slot -> item id (or a title for "title")
	ops: { string }, -- the last shop operations done (a retried request never pays twice)
	receipts: { string }, -- the last Robux PurchaseIds granted (a retried receipt never pays twice)
	packsBought: { string }, -- Embers packs bought at least once (the first gives double)
	shards: number, -- from repeats in boxes; the Forge turns them into chosen items
	pity: { [string]: number }, -- boxes of each kind opened since its last legendary
	-- the battle pass of the current season: xp, the levels whose rewards were given on each
	-- track, premium; `seen` is the lifetime quest/login pass xp already counted into it;
	-- `bonus`: the bonus chests after the last level given (stage 8r)
	pass: {
		season: number,
		xp: number,
		seen: number,
		free: number,
		premiumLevel: number,
		premium: boolean,
		bonus: number,
	},
}

-- What the arena reports for one player of a finished match.
-- What one match gave on the event trail (stage 7r): the points, the total, and the rewards of
-- the steps reached (already given).
export type CommunityGain = { goal: number, eventKeys: number?, embers: number?, item: string? }

export type TrailGain = {
	points: number,
	total: number,
	steps: { { points: number, eventKeys: number?, embers: number?, item: string? } },
}

-- A person met in a public match (stage 7p): an ally (same team, or the party mate) or a rival.
export type RecentRow = { userId: number, name: string, at: number, ally: boolean, mode: string }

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
	rated: Rated?, -- ranked modes
	skill: Skill?, -- quick modes
	left: boolean?, -- left the match for good (ranked: a rating-only entry)
	premium: boolean?, -- a Roblox Premium member (checked by the server): +10% match Embers
	community: number?, -- the shared count of the running event (server stats; stage 7t)
	mastery: { [string]: number }?, -- mastery points earned in this match by kind (stage 7i)
	withFriend: boolean?, -- the lobby party mate played this match too (stage 7p): +10% xp
	mate: { userId: number, name: string }?, -- that party mate (stage 7q: numbers together)
	met: { { userId: number, name: string, ally: boolean } }?, -- the other people (stage 7p)
	map: string?, -- MapConfig key of the match (stage 7v)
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
	-- the xp bonus used: "boost" (login day), "return", "double" (weekend) or "starter" (pack)
	xpBonus: string?,
	premiumEmbers: number?, -- the Roblox Premium Embers (already in `embers`)
	quests: { Quests.Done }, -- quests completed by this match (their Embers are in `embers`)
	rating: RatingChange?,
	pass: PassGain?, -- battle pass levels reached by this match
	achievements: { string }?, -- achievements earned by this match (their rewards are given)
	mastery: { { kind: string, from: number, to: number } }?, -- mastery levels reached
	eventKey: boolean?, -- an event key came with this match (stage 7l)
	friendXp: number?, -- the xp the party mate bonus added (already in `xp`; stage 7p)
	trail: TrailGain?, -- event trail points and steps reached by this match (stage 7r)
	eventTasks: { string }?, -- weekly event tasks done by this match (their keys given; stage 7t)
	community: { { goal: number, eventKeys: number?, embers: number?, item: string? } }?, -- 7t
}

-- Battle pass levels reached by one change (their rewards are already in the profile).
export type PassGain = { from: number, to: number, xp: number, reward: Pass.Reward, bonus: number? }

export type LoginClaim = {
	day: number,
	reward: Quests.LoginReward,
	levelFrom: number,
	levelTo: number,
	pass: PassGain?,
	month: boolean?, -- the month calendar's reward came with this claim
	monthItem: string?, -- ... with the item of the month (nil: owned, Embers instead)
	eventKey: boolean?, -- an event key came with this claim (stage 7l)
}

function Profile.new(now: number): Data
	return {
		schemaVersion = Profile.schemaVersion,
		xp = 0,
		embers = 0,
		keys = { field = 0, royal = 0, event = 0 },
		unclaimedItems = 0,
		titles = {},
		lastWinDay = -1,
		tutorialDone = false,
		tutorialReward = false,
		groupReward = false,
		groupAskedAt = 0,
		stats = {},
		history = {},
		processed = {},
		createdAt = now,
		quests = Quests.newState(),
		login = Quests.newLogin(),
		boostUntil = 0,
		returnUntil = 0,
		lastSeen = 0,
		returnedAt = 0,
		codes = {},
		invitedBy = 0,
		inviteRewarded = false,
		friends = {},
		totals = { townHalls = 0, heroKills = 0, gold = 0, friendWins = 0 },
		seasonMatches = { season = (Elo.seasonOf(now)), count = 0 },
		achievements = {},
		firstMatchAt = 0,
		starterBought = false,
		starterUntil = 0,
		mastery = { Guard = 0, Ranger = 0, Rider = 0, Ram = 0, Hero = 0 },
		top100 = {},
		collections = {},
		month = { key = 0, days = 0, rewarded = false },
		eventKeys = { day = -1, count = 0 },
		eventTrail = { id = "", points = 0, steps = 0 },
		eventTasks = { id = "", week = -1, progress = {}, done = {} },
		community = { id = "", claimed = 0 },
		mapStats = {},
		ads = { day = -1, count = 0 },
		presentQueue = {},
		presentBound = {},
		presentsSent = 0,
		presentsGot = 0,
		settings = { classicLooks = false, snow = true, volume = 75, music = 50 },
		recent = {},
		gifts = {},
		lastGift = { id = "", at = 0 },
		pals = {},
		rating = {
			season = (Elo.seasonOf(now)),
			value = Elo.start,
			peak = Elo.start,
			played = 0,
			skill = Elo.start,
			leaves = {},
			seasons = {},
		},
		owned = {},
		equipped = {},
		ops = {},
		receipts = {},
		packsBought = {},
		shards = 0,
		pity = { field = 0, royal = 0, event = 0 },
		pass = {
			season = (Elo.seasonOf(now)),
			xp = 0,
			seen = 0,
			free = 0,
			premiumLevel = 0,
			premium = false,
			bonus = 0,
		},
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
	data.commends, data.commendFrom = nil, nil -- commends (stage 7w) were removed
	-- the one chosen present of stage 7x becomes the first of the queue (stage 8p)
	local out = data.presentOut
	data.presentOut = nil
	if type(out) == "table" and type(out.to) == "number" and out.to > 0 and type(out.key) == "string" then
		data.presentQueue = {
			{ key = out.key, to = out.to, name = tostring(out.name or "?"), at = tonumber(out.at) or now },
		}
	end
	local from = if type(data.schemaVersion) == "number" then data.schemaVersion else Profile.schemaVersion
	if from < 2 and type(data.embers) == "number" then
		data.embers = math.ceil(data.embers / 10) -- rounded up: nobody loses a part of an Ember
	end
	if from < 3 and type(data.embers) == "number" then
		data.embers *= 2
	end
	if data.firstMatchAt == nil and type(data.history) == "table" then
		-- profiles from before stage 7h: the oldest match kept (the starter pack's week)
		local first = 0
		for _, row in data.history do
			if type(row) == "table" and type(row.at) == "number" and (first == 0 or row.at < first) then
				first = row.at
			end
		end
		data.firstMatchAt = first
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

-- Rating ----------------------------------------------------------------------------------------

Profile.leaveWindow = 7 * 86400
Profile.leavesForPause = 3
Profile.leavePause = 30 * 60

-- The season title of a peak rating: "season:<n>:<level name>" (the client spells it out).
function Profile.seasonTitle(season: number, peak: number): string
	return "season:" .. season .. ":" .. Elo.levelName((Elo.levelOf(peak)))
end

-- Season rewards by the peak level, for players who finished the calibration (GDD section 6,
-- cosmetic only): the title "<level> of season N"; a portrait frame from level 5, a banner
-- trim from level 8 (items, granted once the shop exists).
local function seasonReward(data: Data, entry: { [string]: any })
	if entry.played < Elo.calibrationMatches then
		return
	end
	local title = Profile.seasonTitle(entry.season, entry.peak)
	entry.title = title
	if not table.find(data.titles, title) then
		table.insert(data.titles, title)
	end
	local level = Elo.levelOf(entry.peak)
	if level >= 5 then
		data.unclaimedItems += 1
	end
	if level >= 8 then
		data.unclaimedItems += 1
	end
end

-- Brings the rating to the season of `now`: a new season keeps the old one in `seasons` (with
-- its reward), softly resets the number and starts the calibration again. Returns true when it
-- changed.
function Profile.syncSeason(data: Data, now: number): boolean
	local r = data.rating
	local season = Elo.seasonOf(now)
	if r.season >= season then
		return false
	end
	if r.played > 0 then
		local entry = { season = r.season, value = r.value, peak = r.peak, played = r.played }
		seasonReward(data, entry)
		table.insert(r.seasons, entry)
		while #r.seasons > 20 do
			table.remove(r.seasons, 1)
		end
	end
	r.season = season
	r.value = Elo.softReset(r.value)
	r.peak = r.value
	r.played = 0
	return true
end

-- The rating and hidden skill as they stand at `now` (without changing the data): what the
-- arena takes for a player's opponents and the matchmaker for the search window.
function Profile.currentRating(data: Data, now: number): (number, number)
	local r = data.rating
	local value = r.value
	if r.season < Elo.seasonOf(now) then
		value = Elo.softReset(value)
	end
	return value, r.skill
end

local function pruneLeaves(r: Rating, now: number)
	for i = #r.leaves, 1, -1 do
		if now - r.leaves[i] > Profile.leaveWindow then
			table.remove(r.leaves, i)
		end
	end
end

-- Seconds of the ranked search pause left (0: none): 3 leaves in 7 days pause it for 30 min
-- after the last one.
function Profile.rankedPause(data: Data, now: number): number
	local leaves = data.rating.leaves
	local recent, last = 0, 0
	for _, at in leaves do
		if now - at <= Profile.leaveWindow then
			recent += 1
			last = math.max(last, at)
		end
	end
	if recent < Profile.leavesForPause then
		return 0
	end
	return math.max(0, last + Profile.leavePause - now)
end

local function applyRated(data: Data, rated: Rated, at: number): RatingChange
	Profile.syncSeason(data, at)
	local r = data.rating
	local from = r.value
	local calibrating = r.played < Elo.calibrationMatches
	local change = Elo.change(from, rated.place, rated.opponents, rated.kind, {
		calibrating = calibrating,
		left = rated.left,
	})
	r.value = Elo.apply(from, change)
	r.peak = math.max(r.peak, r.value)
	r.played += 1
	if rated.left then
		table.insert(r.leaves, at)
		pruneLeaves(r, at)
	end
	return {
		season = r.season,
		from = from,
		to = r.value,
		change = r.value - from,
		levelFrom = (Elo.levelOf(from)),
		levelTo = (Elo.levelOf(r.value)),
		calibrating = calibrating,
		left = rated.left,
	}
end

local function applySkill(data: Data, skill: Skill)
	local r = data.rating
	local change = 0
	if skill.kind == "team" then
		local mine = (r.skill + (skill.mate or r.skill)) / 2
		change = Elo.teamChange(mine, skill.theirTeam or Elo.start, skill.won == true)
	else
		change = Elo.change(r.skill, skill.place, skill.opponents or {}, "ffa")
	end
	r.skill = Elo.apply(r.skill, change)
end

-- Shop and looks ----------------------------------------------------------------------------------

Profile.opsSize = 50

function Profile.owns(data: Data, id: string): boolean
	return Catalog.isFree(id) or table.find(data.owned, id) ~= nil
end

export type Purchase = { itemId: string, price: number, token: boolean }

-- Buys an item for Embers (the showcase price of the day) or takes it for an item token
-- (common and rare items only). `opId` makes a retry harmless: an operation that was already
-- done answers "done" and changes nothing. Returns (purchase) or (nil, reason).
function Profile.buy(data: Data, itemId: string, opId: string, now: number, token: boolean?): (Purchase?, string?)
	if table.find(data.ops, opId) then
		return nil, "done"
	end
	local item = Catalog.get(itemId)
	if not item or item.rarity == "free" then
		return nil, "badRequest"
	elseif Profile.owns(data, itemId) then
		return nil, "owned"
	elseif item.exclusive then
		return nil, "exclusive" -- only from an offer (stage 7h)
	elseif not Catalog.forEmbers(item) then
		return nil, "robux" -- legendary: Robux only (stage 7b)
	end
	local price = 0
	if token then
		if not Catalog.tokenTakes(item) then
			return nil, "badRequest"
		elseif data.unclaimedItems <= 0 then
			return nil, "noTokens"
		end
		data.unclaimedItems -= 1
	else
		price = Catalog.priceOn(itemId, Progress.day(now)) :: number
		if data.embers < price then
			return nil, "embers"
		end
		data.embers -= price
	end
	table.insert(data.owned, itemId)
	table.insert(data.ops, opId)
	while #data.ops > Profile.opsSize do
		table.remove(data.ops, 1)
	end
	local sets = Profile.earnCollections(data)
	return { itemId = itemId, price = price, token = token == true, sets = if #sets > 0 then sets else nil }, nil
end

-- Battle pass (stage 7d) ---------------------------------------------------------------------------

local function give(data: Data, r: Pass.Reward, now: number)
	data.embers += r.embers
	data.keys.field += r.fieldKeys
	data.keys.royal += r.royalKeys
	data.unclaimedItems += r.items
	data.shards += r.shards
	-- stage 8r: the pass's own looks (one owned from an earlier season turns into shards) and
	-- +50% xp boosts that add up
	for _, id in r.looks do
		if Profile.owns(data, id) then
			data.shards += Pass.ownedShards
		elseif Catalog.get(id) then
			table.insert(data.owned, id)
		end
	end
	if r.boostMinutes > 0 then
		data.boostUntil = math.max(data.boostUntil, now) + r.boostMinutes * 60
	end
end

-- A new season starts a new pass (xp, levels and premium of the old one end with it).
function Profile.syncPass(data: Data, now: number)
	local season = (Elo.seasonOf(now))
	local p = data.pass
	if season > p.season then
		p.season, p.xp, p.free, p.premiumLevel, p.premium, p.bonus = season, 0, 0, 0, false, 0
	end
end

-- Adds pass xp: `extra` (match or login xp) plus the quest/login pass xp earned since the last
-- call; gives the rewards of every level reached (premium too when bought). Returns the gain, or
-- nil when no xp was added.
function Profile.passProgress(data: Data, now: number, extra: number?): PassGain?
	Profile.syncPass(data, now)
	local p = data.pass
	local earned = data.quests.passXp
	local xp = math.max(0, earned - p.seen) + math.max(0, extra or 0)
	p.seen = math.max(p.seen, earned)
	if xp <= 0 then
		return nil
	end
	local from = (Pass.levelOf(p.xp))
	p.xp += xp
	local to = (Pass.levelOf(p.xp))
	local reward = Pass.between("free", p.free, to)
	p.free = math.max(p.free, to)
	if p.premium then
		Pass.add(reward, Pass.between("premium", p.premiumLevel, to))
		p.premiumLevel = math.max(p.premiumLevel, to)
	end
	-- the bonus chests after the last level (stage 8r)
	local chests = Pass.bonusCount(p.xp)
	local bonus = 0
	while p.bonus < chests do
		p.bonus += 1
		bonus += 1
		Pass.add(reward, Pass.bonus(p.bonus))
	end
	give(data, reward, now)
	return { from = from, to = to, xp = xp, reward = reward, bonus = if bonus > 0 then bonus else nil }
end

-- Turns the premium track on for the current season and gives every premium reward already
-- passed. Returns the reward given, or nil when premium is on already.
local function premiumOn(data: Data, now: number): Pass.Reward?
	Profile.syncPass(data, now)
	local p = data.pass
	if p.premium then
		return nil
	end
	p.premium = true
	local level = (Pass.levelOf(p.xp))
	local reward = Pass.between("premium", p.premiumLevel, level)
	p.premiumLevel = math.max(p.premiumLevel, level)
	give(data, reward, now)
	return reward
end

-- Buys the premium track for Embers: ({ price, reward }) or (nil, "done" | "owned" | "embers").
function Profile.buyPass(data: Data, now: number, opId: string): ({ price: number, reward: Pass.Reward }?, string?)
	if table.find(data.ops, opId) then
		return nil, "done"
	end
	Profile.syncPass(data, now)
	if data.pass.premium then
		return nil, "owned"
	elseif data.embers < Pass.premiumEmbers then
		return nil, "embers"
	end
	data.embers -= Pass.premiumEmbers
	local reward = premiumOn(data, now) :: Pass.Reward
	table.insert(data.ops, opId)
	while #data.ops > Profile.opsSize do
		table.remove(data.ops, 1)
	end
	return { price = Pass.premiumEmbers, reward = reward }, nil
end

-- Robux purchases (stage 7b) -----------------------------------------------------------------------

Profile.receiptsSize = 100

export type Grant = {
	key: string,
	embers: number, -- Embers added (a pack, or the compensation of an owned item)
	itemId: string?, -- a Robux item given
	doubled: boolean, -- the first purchase of this pack
	compensated: boolean, -- the item (or this season's premium) was owned already: Embers instead
	pass: boolean?, -- the premium pass of the season was turned on
	starter: boolean?, -- the starter pack was given (its item, Embers and x2 xp)
	ad: boolean?, -- the reward of a watched ad (stage 7x)
	present: boolean?, -- a present from a friend (stage 7x)
	from: string?, -- the friend's name
	sentTo: string?, -- a present delivered to this friend (the buyer's grant)
	sets: { string }?, -- collection sets completed by it
}

-- Grants a Robux product (ProcessReceipt). `purchaseId` is Roblox's: a receipt processed again
-- (a lost answer, a second server) answers "done" and changes nothing. Returns (grant) or
-- (nil, "done" | "badRequest").
function Profile.grantProduct(data: Data, key: string, purchaseId: string, now: number?): (Grant?, string?)
	if table.find(data.receipts, purchaseId) then
		return nil, "done"
	end
	local kind, thing = Catalog.product(key)
	if not kind then
		return nil, "badRequest"
	end
	local grant: Grant = { key = key, embers = 0, itemId = nil, doubled = false, compensated = false }
	if kind == "pack" then
		grant.doubled = not table.find(data.packsBought, key)
		grant.embers = thing.embers * (if grant.doubled then 2 else 1)
		if grant.doubled then
			table.insert(data.packsBought, key)
		end
	elseif kind == "starter" then
		if data.starterBought then
			-- bought twice in a race (the prompt is refused once bought): Embers instead
			grant.compensated = true
			grant.embers = thing.embers
		else
			data.starterBought = true
			grant.starter = true
			grant.embers = thing.embers
			if not Profile.owns(data, thing.itemId) then
				table.insert(data.owned, thing.itemId)
				grant.itemId = thing.itemId
			end
			local at = now or 0
			data.starterUntil = math.max(data.starterUntil, at) + thing.boostDays * 86400
		end
	elseif kind == "pass" or (kind == "present" and thing.pass) then
		-- the premium track of the season the receipt is processed in (a present with no friend
		-- known goes to the buyer: the purchase is never lost)
		if premiumOn(data, now or 0) == nil then
			grant.compensated = true
			grant.embers = Pass.premiumEmbers
		else
			grant.pass = true
		end
	elseif kind == "present" then
		grant.embers = thing.embers
	elseif Profile.owns(data, key) then
		grant.compensated = true
		grant.embers = Catalog.ownedCompensation
	else
		grant.itemId = key
		table.insert(data.owned, key)
	end
	data.embers += grant.embers
	table.insert(data.receipts, purchaseId)
	while #data.receipts > Profile.receiptsSize do
		table.remove(data.receipts, 1)
	end
	local sets = Profile.earnCollections(data)
	grant.sets = if #sets > 0 then sets else nil
	return grant, nil
end

-- Rewarded ads and presents (stage 7x) -------------------------------------------------------------

-- Ads still to watch today (UTC).
function Profile.adsLeft(data: Data, now: number): number
	local today = Progress.day(now)
	local used = if data.ads.day == today then data.ads.count else 0
	return math.max(0, Catalog.adReward.perDay - used)
end

-- The reward of a watched ad (a receipt of the ad channel): Embers, never the first-purchase
-- bonus. Roblox showed the ad, so it is given even past the daily limit (the server checks the
-- limit before showing one). Returns (grant) or (nil, "done").
function Profile.grantAd(data: Data, purchaseId: string, now: number): (Grant?, string?)
	if table.find(data.receipts, purchaseId) then
		return nil, "done"
	end
	local today = Progress.day(now)
	if data.ads.day ~= today then
		data.ads = { day = today, count = 0 }
	end
	data.ads.count += 1
	local embers = Catalog.adReward.embers
	data.embers += embers
	table.insert(data.receipts, purchaseId)
	while #data.receipts > Profile.receiptsSize do
		table.remove(data.receipts, 1)
	end
	return { key = "ad", embers = embers, doubled = false, compensated = false, ad = true }, nil
end

Profile.presentQueueSize = 8
Profile.presentKeepSeconds = 3 * 86400 -- a choice whose receipt never came is forgotten

local function prunePresents(data: Data, now: number)
	local keep = {}
	for _, c in data.presentQueue do
		if now - c.at < Profile.presentKeepSeconds then
			table.insert(keep, c)
		end
	end
	while #keep > Profile.presentQueueSize do
		table.remove(keep, 1)
	end
	data.presentQueue = keep
end

-- The buyer chose the friend of a present: kept until its receipt. A choice of the same product
-- whose window never closed with a purchase is replaced (one purchase window at a time).
function Profile.choosePresent(data: Data, key: string, to: number, name: string, now: number): boolean
	if Catalog.product(key) ~= "present" or to <= 0 then
		return false
	end
	prunePresents(data, now)
	local keep = {}
	for _, c in data.presentQueue do
		if c.key ~= key or c.bought then
			table.insert(keep, c)
		end
	end
	table.insert(keep, { key = key, to = to, name = string.sub(name, 1, 40), at = now, bought = false })
	data.presentQueue = keep
	prunePresents(data, now)
	return true
end

-- Roblox's purchase window of a present closed (stage 8p): bought, the choice waits for its
-- receipt; not bought, it is dropped. Returns whether anything changed.
function Profile.presentPrompted(data: Data, key: string, bought: boolean): boolean
	for i = #data.presentQueue, 1, -1 do
		local c = data.presentQueue[i]
		if c.key == key and not c.bought then
			if bought then
				c.bought = true
			else
				table.remove(data.presentQueue, i)
			end
			return true
		end
	end
	return false
end

-- The friend a present receipt goes to (stage 8p): the friend bound to this PurchaseId, else the
-- oldest bought choice of the product, else its open choice (the receipt came before the window
-- closed); the choice taken is bound to the PurchaseId. (nil, nil): none chosen, the buyer gets
-- it; (nil, "done"): this receipt was processed. Changes `data` only when it binds.
function Profile.bindPresent(data: Data, key: string, purchaseId: string): (PresentChoice?, string?)
	if table.find(data.receipts, purchaseId) then
		return nil, "done"
	end
	local bound = data.presentBound[purchaseId]
	if bound then
		return bound, nil
	end
	local pick: number? = nil
	for i, c in data.presentQueue do
		if c.key == key and c.bought then
			pick = i
			break
		end
	end
	if not pick then
		for i = #data.presentQueue, 1, -1 do
			local c = data.presentQueue[i]
			if c.key == key and c.to > 0 then
				pick = i
				break
			end
		end
	end
	if not pick then
		return nil, nil
	end
	local choice = table.remove(data.presentQueue, pick) :: PresentChoice
	data.presentBound[purchaseId] = choice
	return choice, nil
end

-- The friend of a product's next receipt, without binding (the shop's view and the tests).
function Profile.presentTarget(data: Data, key: string): (number?, string?)
	local first: PresentChoice? = nil
	for _, c in data.presentQueue do
		if c.key == key and (c.bought or first == nil) then
			first = c
			if c.bought then
				break
			end
		end
	end
	if first then
		return first.to, first.name
	end
	return nil, nil
end

-- The friend receives a present (keyed by the buyer's PurchaseId: a retry never gives twice).
-- Returns (grant) or (nil, "done" | "badRequest").
function Profile.receivePresent(
	data: Data,
	key: string,
	purchaseId: string,
	from: string,
	now: number
): (Grant?, string?)
	local kind = Catalog.product(key)
	if kind ~= "present" then
		return nil, "badRequest"
	end
	local grant, why = Profile.grantProduct(data, key, purchaseId, now)
	if grant then
		grant.present = true
		grant.from = string.sub(from, 1, 40)
		data.presentsGot += 1
	end
	return grant, why
end

-- The buyer's side once the friend has it: the receipt is done, the choice cleared.
function Profile.presentSent(data: Data, key: string, purchaseId: string, name: string): (Grant?, string?)
	if table.find(data.receipts, purchaseId) then
		return nil, "done"
	end
	table.insert(data.receipts, purchaseId)
	while #data.receipts > Profile.receiptsSize do
		table.remove(data.receipts, 1)
	end
	data.presentBound[purchaseId] = nil
	data.presentsSent += 1
	return { key = key, embers = 0, doubled = false, compensated = false, sentTo = name }, nil
end

-- Boxes and the Forge (stage 7c) -------------------------------------------------------------------

local function remember(data: Data, opId: string)
	table.insert(data.ops, opId)
	while #data.ops > Profile.opsSize do
		table.remove(data.ops, 1)
	end
end

export type Opened = { kind: string, picks: { Boxes.Pick }, shards: number, untilPity: number }

-- Opens a box with its key: new items are owned, repeats become shards. `roll(n)` gives 1..n (the
-- server's randomness). `opId` makes a retried request harmless. Returns (opened) or
-- (nil, "done" | "badRequest" | "noKey").
function Profile.openBox(
	data: Data,
	kind: string,
	opId: string,
	roll: (number) -> number,
	now: number?
): (Opened?, string?)
	if table.find(data.ops, opId) then
		return nil, "done"
	end
	local box = Boxes.boxes[kind]
	if not box then
		return nil, "badRequest"
	end
	-- the event box opens only during its event (stage 7l)
	local event = if box.event and now then Events.eventAt(now) else nil
	if box.event and not event then
		return nil, "eventOver"
	end
	local keys = data.keys :: any
	if (keys[box.key] or 0) <= 0 then
		return nil, "noKey"
	end
	keys[box.key] -= 1
	local picks, pity = Boxes.open(kind, function(id)
		return Profile.owns(data, id)
	end, data.pity[kind] or 0, roll, if event then event.id else nil, now)
	data.pity[kind] = pity
	local shards = 0
	for _, pick in picks do
		if pick.repeated then
			shards += pick.shards
		else
			table.insert(data.owned, pick.id)
		end
	end
	data.shards += shards
	remember(data, opId)
	local sets = Profile.earnCollections(data)
	return {
		kind = kind,
		picks = picks,
		shards = shards,
		untilPity = Boxes.untilPity(kind, pity),
		sets = if #sets > 0 then sets else nil,
	},
		nil
end

-- Forges a chosen common, rare or epic item for shards. Returns ({ itemId, price }) or
-- (nil, "done" | "badRequest" | "owned" | "shards").
function Profile.forge(
	data: Data,
	itemId: string,
	opId: string,
	now: number?
): ({ itemId: string, price: number }?, string?)
	if table.find(data.ops, opId) then
		return nil, "done"
	end
	local price = Boxes.forgePrice(itemId, now)
	if not price then
		return nil, "badRequest"
	elseif Profile.owns(data, itemId) then
		return nil, "owned"
	elseif data.shards < price then
		return nil, "shards"
	end
	data.shards -= price
	table.insert(data.owned, itemId)
	remember(data, opId)
	local sets = Profile.earnCollections(data)
	return { itemId = itemId, price = price, sets = if #sets > 0 then sets else nil }, nil
end

-- Puts on an item (emblem, frame) or a title the profile holds; `id` nil takes the slot's
-- item off (the default look). Returns (true) or (nil, reason).
function Profile.equip(data: Data, slot: string, id: string?): (boolean?, string?)
	if slot == "title" then
		if id ~= nil and not table.find(data.titles, id) then
			return nil, "badRequest"
		end
	elseif slot == "emblem" or slot == "frame" or slot == "capture" or slot == "army" then
		local item = Catalog.get(id)
		if id ~= nil and (not item or item.slot ~= slot or not Profile.owns(data, id)) then
			return nil, "badRequest"
		end
	else
		return nil, "badRequest"
	end
	(data.equipped :: { [string]: string? })[slot] = id -- nil: the slot is cleared
	return true, nil
end

-- What others see of the player in a match: { emblem, frame, title } (defaults filled in; an
-- item no longer owned falls back to the default).
function Profile.looks(data: Data): { [string]: string? }
	local looks = {}
	for _, slot in { "emblem", "frame", "capture", "army" } do
		local id = data.equipped[slot]
		looks[slot] = if id and Profile.owns(data, id) then id else Catalog.defaults[slot]
	end
	local title = data.equipped.title
	looks.title = if title and table.find(data.titles, title) then title else nil
	return looks
end

-- A player's public card (stage 7n): what anyone may see of a profile — level, looks, the
-- season's rating, public matches and wins, how many achievements and sets, the best mastery.
-- Nothing about the wallet, purchases or settings.
function Profile.card(data: Data, now: number): { [string]: any }
	local rating = Profile.currentRating(data, now)
	local season = Elo.seasonOf(now)
	local matches, wins = 0, 0
	for mode, s in data.stats do
		if mode ~= "custom" and mode ~= "training" then
			matches += s.matches
			wins += s.wins
		end
	end
	local bestKind, bestLevel = nil, 0
	for _, kind in Mastery.kinds do
		local level = Mastery.levelOf(data.mastery[kind] or 0)
		if level > bestLevel then
			bestKind, bestLevel = kind, level
		end
	end
	return {
		level = Profile.level(data),
		looks = Profile.looks(data),
		rating = rating,
		ratingLevel = (Elo.levelOf(rating)),
		calibrating = (if data.rating.season == season then data.rating.played else 0) < Elo.calibrationMatches,
		peak = data.rating.peak,
		ratedThisSeason = if data.rating.season == season then data.rating.played else 0,
		matches = matches,
		wins = wins,
		achievements = #data.achievements,
		achievementsTotal = #Achievements.list,
		collections = #data.collections,
		collectionsTotal = #Collection.sets,
		mastery = if bestKind then { kind = bestKind, level = bestLevel } else nil,
		legend = #data.top100,
	}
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

-- The training was finished (stage 9h): its reward once per account, and the training counts
-- as done. Returns (reward with the levels passed) or (nil, "claimed").
export type TutorialGain = {
	embers: number,
	fieldKeys: number,
	xp: number,
	title: string,
	levelFrom: number,
	levelTo: number,
}
function Profile.claimTutorial(data: Data): (TutorialGain?, string?)
	data.tutorialDone = true
	if data.tutorialReward then
		return nil, "claimed"
	end
	data.tutorialReward = true
	local r = Tutorial.reward
	data.embers += r.embers
	data.keys.field += r.fieldKeys
	if not table.find(data.titles, r.title) then
		table.insert(data.titles, r.title)
	end
	local from, to = Profile.addXp(data, r.xp)
	return {
		embers = r.embers,
		fieldKeys = r.fieldKeys,
		xp = r.xp,
		title = r.title,
		levelFrom = from,
		levelTo = to,
	},
		nil
end

-- The community reward (stage 9q): Embers and the community emblem once per account. The server
-- calls it only after its own membership check. Returns (gain) or (nil, "claimed").
export type GroupGain = { embers: number, item: string? }
function Profile.claimGroup(data: Data): (GroupGain?, string?)
	if data.groupReward then
		return nil, "claimed"
	end
	data.groupReward = true
	data.embers += Group.embers
	local item: string? = nil
	if not Profile.owns(data, Group.item) and Catalog.get(Group.item) then
		table.insert(data.owned, Group.item)
		item = Group.item
	end
	return { embers = Group.embers, item = item }, nil
end

-- Whether the "join the community" window may show now (stage 9q): the reward not taken yet,
-- the training behind the player and the last window at least Group.askEvery ago.
function Profile.groupAskDue(data: Data, now: number): boolean
	return not data.groupReward and data.tutorialDone and now - data.groupAskedAt >= Group.askEvery
end

-- The window was shown (stage 9q): the next one waits Group.askEvery. False when not due.
function Profile.markGroupAsked(data: Data, now: number): boolean
	if not Profile.groupAskDue(data, now) then
		return false
	end
	data.groupAskedAt = now
	return true
end

-- Applies a match result once. Returns nil when this match was already applied. `userId`
-- chooses the player's quests (Shared/Quests).
function Profile.applyMatch(data: Data, entry: MatchEntry, userId: number?): Applied?
	if table.find(data.processed, entry.matchId) then
		return nil
	end
	Profile.claimGifts(data, entry.at) -- playing right through New Year's night counts too
	local shared = if entry.community then Profile.claimCommunity(data, entry.at, entry.community) else {}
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
	if entry.rated then
		applied.rating = applyRated(data, entry.rated, entry.at)
	elseif entry.skill and entry.qualified then
		applySkill(data, entry.skill)
	end
	local public = entry.mode ~= "custom" and entry.mode ~= "training"
	if public and not entry.left and data.firstMatchAt <= 0 then
		data.firstMatchAt = entry.at -- the starter pack's week starts
	end
	if public and not entry.left then
		local s = modeStats(data, entry.mode)
		s.matches += 1
		s.wins += if entry.place == 1 then 1 else 0
		s.placeSum += entry.place
		s.captures += entry.captures
		s.kills += entry.kills
		s.razed += entry.razed
		s.deliveries += entry.deliveries
		s.gathered += entry.gathered
		data.totals.townHalls += entry.townHalls or 0
		data.totals.heroKills += entry.heroKills or 0
		data.totals.gold += entry.goldGathered or 0
		local season = (Elo.seasonOf(entry.at))
		if data.seasonMatches.season ~= season then
			data.seasonMatches.season, data.seasonMatches.count = season, 0
		end
		data.seasonMatches.count += 1
		if entry.qualified then
			applied.mastery = Profile.addMastery(data, entry.mastery)
			-- an event key (stage 7l): Events.eventKeysPerDay a day from matches
			if Events.eventAt(entry.at) then
				local day = Progress.day(entry.at)
				if data.eventKeys.day ~= day then
					data.eventKeys.day, data.eventKeys.count = day, 0
				end
				if data.eventKeys.count < Events.eventKeysPerDay then
					data.eventKeys.count += 1
					data.keys.event += 1
					applied.eventKey = true
				end
				applied.trail = Profile.addTrail(data, entry.at, entry.place == 1)
				local tasks = Profile.countEventTasks(data, entry.at, {
					matches = 1,
					wins = if entry.place == 1 then 1 else 0,
					captures = entry.captures,
				})
				if #tasks > 0 then
					applied.eventTasks = tasks
				end
			end
		end
	end
	if entry.qualified then
		local day = Progress.day(entry.at)
		local reward = Progress.matchReward(entry.mode, entry.place, data.lastWinDay ~= day)
		if reward.firstWin then
			data.lastWinDay = day
		end
		local xp = reward.xp
		-- the largest xp bonus of the moment (they never stack)
		local factor, bonus = 1, nil
		if entry.at < data.boostUntil then
			factor, bonus = Quests.boostFactor, "boost"
		end
		if entry.at < data.returnUntil and Events.returnFactor > factor then
			factor, bonus = Events.returnFactor, "return"
		end
		if Events.doubleXp(entry.at) and Events.doubleFactor > factor then
			factor, bonus = Events.doubleFactor, "double"
		end
		if entry.at < data.starterUntil and Events.doubleFactor > factor then
			factor, bonus = Events.doubleFactor, "starter"
		end
		if bonus and xp > 0 then
			xp = math.floor(xp * factor + 0.5)
			applied.boosted = true
			applied.xpBonus = bonus
		end
		if entry.withFriend and public and xp > 0 then
			local more = math.floor(xp * Events.friendFactor + 0.5) - xp
			if more > 0 then
				xp += more
				applied.friendXp = more
			end
		end
		local embers = reward.embers
		if entry.premium then
			local extra = Events.premiumBonus(reward.embers)
			if extra > 0 then
				embers += extra
				applied.premiumEmbers = extra
			end
		end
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
		applied.pass = Profile.passProgress(data, entry.at, xp)
	end
	if public and entry.met then
		Profile.addRecent(data, entry.met, entry.mode, entry.at, userId)
	end
	if public and not entry.left and entry.mate and entry.mate.userId ~= userId then
		local won = entry.place == 1
		Profile.addPal(data, entry.mate.userId, entry.mate.name, won, entry.at)
		if won then
			data.totals.friendWins += 1
		end
	end
	if public and not entry.left and type(entry.map) == "string" then
		-- matches and wins per map (stage 7v): the career line and "Ice Conqueror"
		local m = data.mapStats[entry.map]
		if not m then
			m = { matches = 0, wins = 0 }
			data.mapStats[entry.map] = m
		end
		m.matches += 1
		if entry.place == 1 then
			m.wins += 1
		end
	end
	if #shared > 0 then
		applied.community = shared
	end
	local earned = Profile.earnAchievements(data, entry.at)
	if #earned > 0 then
		applied.achievements = earned
	end
	table.insert(data.history, 1, {
		matchId = entry.matchId,
		mode = entry.mode,
		place = entry.place,
		seats = entry.seats,
		at = entry.at,
		xp = applied.xp,
		quests = if #applied.quests > 0 then #applied.quests else nil,
		rating = if applied.rating then applied.rating.change else nil,
		left = if entry.left then true else nil,
		map = entry.map,
	})
	while #data.history > Profile.historySize do
		table.remove(data.history)
	end
	return applied
end

-- Puts the people met in a match on top of the recent list (one row a person, newest first,
-- at most Profile.recentSize; never the player themself).
function Profile.addRecent(
	data: Data,
	met: { { userId: number, name: string, ally: boolean } },
	mode: string,
	at: number,
	selfId: number?
)
	for i = #met, 1, -1 do
		local person = met[i]
		if
			type(person) == "table"
			and type(person.userId) == "number"
			and person.userId > 0
			and person.userId ~= selfId
		then
			for j = #data.recent, 1, -1 do
				if data.recent[j].userId == person.userId then
					table.remove(data.recent, j)
				end
			end
			table.insert(data.recent, 1, {
				userId = person.userId,
				name = string.sub(tostring(person.name), 1, 40),
				at = at,
				ally = person.ally == true,
				mode = mode,
			})
		end
	end
	while #data.recent > Profile.recentSize do
		table.remove(data.recent)
	end
end

-- Event trail points for one qualified public match (stage 7r); gives the rewards of the steps
-- reached. Nil when no event (or no trail) runs.
function Profile.addTrail(data: Data, now: number, won: boolean): TrailGain?
	local event = Events.eventAt(now)
	local steps = event and Events.trails[event.id]
	if not event or not steps then
		return nil
	end
	local trail = data.eventTrail
	if trail.id ~= event.id then
		trail.id, trail.points, trail.steps = event.id, 0, 0
	end
	local points = if won then Events.trailPoints.win else Events.trailPoints.match
	trail.points += points
	local gain: TrailGain = { points = points, total = trail.points, steps = {} }
	while trail.steps < #steps and trail.points >= steps[trail.steps + 1].points do
		trail.steps += 1
		local step = steps[trail.steps]
		local given = { points = step.points, eventKeys = step.eventKeys, embers = step.embers, item = step.item }
		data.keys.event += step.eventKeys or 0
		data.embers += step.embers or 0
		if step.item then
			if Profile.owns(data, step.item) then
				data.embers += Events.trailOwnedEmbers
				given.item, given.embers = nil, (given.embers or 0) + Events.trailOwnedEmbers
			else
				table.insert(data.owned, step.item)
			end
		end
		table.insert(gain.steps, given)
	end
	return gain
end

-- Weekly event tasks (stage 7t): adds a match's numbers in the running event's week; gives the
-- keys of the tasks done now. Returns their ids.
function Profile.countEventTasks(data: Data, now: number, add: { [string]: number }): { string }
	local event = Events.eventAt(now)
	local tasks = event and Events.eventTasks[event.id]
	if not event or not tasks then
		return {}
	end
	local state = data.eventTasks
	local week = Quests.week(now)
	if state.id ~= event.id or state.week ~= week then
		state.id, state.week, state.progress, state.done = event.id, week, {}, {}
	end
	local done = {}
	for _, task in tasks do
		if not table.find(state.done, task.id) then
			local value = (state.progress[task.id] or 0) + (add[task.stat] or 0)
			state.progress[task.id] = value
			if value >= task.goal then
				table.insert(state.done, task.id)
				data.keys.event += Events.eventTaskKeys
				table.insert(done, task.id)
			end
		end
	end
	return done
end

-- "All together" (stage 7t): gives the shared goals of the running event that `total` reached and
-- this profile did not get yet. Returns the steps given.
-- Whether a shared goal is reached that this player was not given yet (stage 7u: the server
-- checks the players in the lobby without a write).
function Profile.communityDue(data: Data, now: number, total: number): boolean
	local event = Events.eventAt(now)
	local steps = event and Events.community[event.id]
	if not event or not steps then
		return false
	end
	local claimed = if data.community.id == event.id then data.community.claimed else 0
	local step = steps[claimed + 1]
	return step ~= nil and total >= step.goal
end

function Profile.claimCommunity(data: Data, now: number, total: number): { CommunityGain }
	local event = Events.eventAt(now)
	local steps = event and Events.community[event.id]
	if not event or not steps or type(total) ~= "number" then
		return {}
	end
	local state = data.community
	if state.id ~= event.id then
		state.id, state.claimed = event.id, 0
	end
	local given: { CommunityGain } = {}
	while state.claimed < #steps and total >= steps[state.claimed + 1].goal do
		state.claimed += 1
		local step = steps[state.claimed]
		local gain: CommunityGain =
			{ goal = step.goal, eventKeys = step.eventKeys, embers = step.embers, item = step.item }
		data.keys.event += step.eventKeys or 0
		data.embers += step.embers or 0
		if step.item then
			if Profile.owns(data, step.item) then
				data.embers += Events.giftOwnedEmbers
				gain.item, gain.embers = nil, (gain.embers or 0) + Events.giftOwnedEmbers
			else
				table.insert(data.owned, step.item)
			end
		end
		table.insert(given, gain)
	end
	return given
end

-- Counts one public match with the party mate `userId` (stage 7q); keeps the Profile.palsSize
-- mates played with most recently.
function Profile.addPal(data: Data, userId: number, name: string, won: boolean, at: number)
	local key = tostring(userId)
	local pal = data.pals[key]
	if not pal then
		pal = { name = "", matches = 0, wins = 0, at = 0 }
		data.pals[key] = pal
	end
	pal.name = string.sub(tostring(name), 1, 40)
	pal.matches += 1
	pal.wins += if won then 1 else 0
	pal.at = at
	local count, oldestKey, oldestAt = 0, nil, math.huge
	for k, p in data.pals do
		count += 1
		if p.at < oldestAt then
			oldestKey, oldestAt = k, p.at
		end
	end
	if count > Profile.palsSize and oldestKey then
		data.pals[oldestKey] = nil
	end
end

-- Claims today's login reward. Returns nil when it was already claimed today.
function Profile.claimLogin(data: Data, now: number): LoginClaim?
	Profile.claimGifts(data, now) -- someone who stays in the lobby gets the gift of the day too
	local day, reward = Quests.claimLogin(data.login, now)
	if not day or not reward then
		return nil
	end
	-- the month calendar: claims on Events.monthDays days of a month give a reward once
	local month = Events.monthOf(now)
	if data.month.key ~= month then
		data.month.key, data.month.days, data.month.rewarded = month, 0, false
	end
	data.month.days += 1
	local monthReward = false
	local monthItem: string? = nil
	if data.month.days >= Events.monthDays and not data.month.rewarded then
		data.month.rewarded = true
		monthReward = true
		data.embers += Events.monthEmbers
		data.keys.royal += Events.monthRoyalKeys
		-- the item of the month (stage 7k); Embers instead when it is owned already
		local itemId = Events.monthItemOf(month)
		if Profile.owns(data, itemId) then
			data.embers += Events.monthOwnedEmbers
		else
			table.insert(data.owned, itemId)
			monthItem = itemId
		end
	end
	local eventKey = Events.eventAt(now) ~= nil
	if eventKey then
		data.keys.event += 1 -- the event's key of the day (stage 7l)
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
	local pass = Profile.passProgress(data, now, reward.xp)
	return {
		day = day,
		reward = reward,
		levelFrom = from,
		levelTo = to,
		pass = pass,
		month = if monthReward then true else nil,
		monthItem = monthItem,
		eventKey = if eventKey then true else nil,
	}
end

-- A visit (every profile load): back after Events.returnDays or more away gives a Royal key and
-- a week of +50% match xp. Returns true when this visit is such a return. Profiles from before
-- the visit time was kept use their last known activity instead.
-- Gives the gifts of a day whose window is open and that were not given yet (stage 7s). Returns
-- their ids.
function Profile.claimGifts(data: Data, now: number): { string }
	local given = {}
	for _, gift in Events.gifts do
		if now >= gift.from and now < gift.to and not table.find(data.gifts, gift.id) then
			table.insert(data.gifts, gift.id)
			data.keys.event += gift.eventKeys or 0
			data.embers += gift.embers or 0
			if gift.item then
				if Profile.owns(data, gift.item) then
					data.embers += Events.giftOwnedEmbers
				else
					table.insert(data.owned, gift.item)
				end
			end
			data.lastGift.id, data.lastGift.at = gift.id, now
			table.insert(given, gift.id)
		end
	end
	return given
end

function Profile.touch(data: Data, now: number, community: number?): boolean
	Profile.claimGifts(data, now)
	if community then
		Profile.claimCommunity(data, now, community) -- "All together" goals reached while away
	end
	Profile.closeEvent(data, now)
	local last = data.lastSeen
	if last <= 0 then
		local latest = data.history[1]
		last = math.max(
			data.createdAt or 0,
			if latest then latest.at else 0,
			if data.login.lastDay >= 0 then data.login.lastDay * 86400 else 0
		)
	end
	data.lastSeen = math.max(data.lastSeen, now)
	if last <= 0 or now - last < Events.returnDays * 86400 then
		return false
	end
	data.keys.royal += Events.returnRoyalKeys
	data.returnUntil = now + Events.returnBoostDays * 86400
	data.returnedAt = now
	return true
end

-- Event keys left when no event runs turn into shards (stage 7l). Returns the shards given.
function Profile.closeEvent(data: Data, now: number): number
	if data.keys.event <= 0 or Events.eventAt(now) then
		return 0
	end
	local shards = data.keys.event * Events.eventKeyShards
	data.keys.event = 0
	data.shards += shards
	return shards
end

-- Player settings (stages 7l, 7m): "classicLooks" — others' emblems and frames shown as the
-- default ones in a match (readability first); "snow" — the event snow; "volume" — the sound
-- volume in percent (Profile.volumeSteps).
Profile.volumeSteps = { 0, 25, 50, 75, 100 }

-- Returns (true) or (nil, "badRequest").
function Profile.setSetting(data: Data, key: string, value: any): (boolean?, string?)
	local settings = data.settings :: any
	local toggle = (key == "classicLooks" or key == "snow") and type(value) == "boolean"
	local level = (key == "volume" or key == "music")
		and type(value) == "number"
		and table.find(Profile.volumeSteps, value) ~= nil
	if not toggle and not level then
		return nil, "badRequest"
	end
	settings[key] = value
	return true, nil
end

-- Mastery (stage 7i) ---------------------------------------------------------------------------

-- Adds a match's mastery points; every level reached gives Embers and, at 5 and 10, a title.
-- Returns the kinds whose level rose, or nil.
function Profile.addMastery(data: Data, points: { [string]: number }?): { { kind: string, from: number, to: number } }?
	if not points then
		return nil
	end
	local ups = {}
	for _, kind in Mastery.kinds do
		local add = math.max(0, math.floor(tonumber(points[kind]) or 0))
		if add > 0 then
			local before = data.mastery[kind] or 0
			local from = Mastery.levelOf(before)
			data.mastery[kind] = before + add
			local to = Mastery.levelOf(before + add)
			for level = from + 1, to do
				data.embers += Mastery.levelEmbers
				local title = Mastery.title(kind, level)
				if title and not table.find(data.titles, title) then
					table.insert(data.titles, title)
				end
			end
			if to > from then
				table.insert(ups, { kind = kind, from = from, to = to })
			end
		end
	end
	return if #ups > 0 then ups else nil
end

-- The mastery level of each kind (shown next to squads in battle).
function Profile.masteryLevels(data: Data): { [string]: number }
	local levels = {}
	for _, kind in Mastery.kinds do
		levels[kind] = Mastery.levelOf(data.mastery[kind] or 0)
	end
	return levels
end

local function masteryView(data: Data): { any }
	local rows = {}
	for _, kind in Mastery.kinds do
		local points = data.mastery[kind] or 0
		local level = Mastery.levelOf(points)
		table.insert(rows, { kind = kind, points = points, level = level, nextAt = Mastery.nextAt(level) })
	end
	return rows
end

-- Starter pack (stage 7h) -----------------------------------------------------------------------

-- Seconds the starter pack is still offered (0: not offered: bought, no public match yet, or
-- its week is over).
function Profile.starterLeft(data: Data, now: number): number
	if data.starterBought or data.firstMatchAt <= 0 then
		return 0
	end
	return math.max(0, data.firstMatchAt + Catalog.starterPack.offerDays * 86400 - now)
end

-- Achievements (stage 7g) ----------------------------------------------------------------------

-- The numbers the achievements look at, as of `now` (a past season's matches count as 0).
function Profile.achievementCounts(data: Data, now: number): Achievements.Counts
	local function wins(mode: string): number
		local s = data.stats[mode]
		return if s then s.wins else 0
	end
	local captures, deliveries, allWins = 0, 0, 0
	for _, s in data.stats do
		captures += s.captures
		deliveries += s.deliveries
		allWins += s.wins
	end
	local season = (Elo.seasonOf(now))
	return {
		captures = captures,
		deliveries = deliveries,
		wins = allWins,
		townHalls = data.totals.townHalls,
		heroKills = data.totals.heroKills,
		gold = data.totals.gold,
		wins2v2 = wins("quick_2v2"),
		winsDuel = wins("ranked_duel"),
		seasonMatches = if data.seasonMatches.season == season then data.seasonMatches.count else 0,
		top100 = if #data.top100 > 0 then 1 else 0,
		friendWins = data.totals.friendWins,
		frostWins = if data.mapStats.frost then data.mapStats.frost.wins else 0,
	}
end

-- Gives every achievement reached and not earned yet (title and reward). Returns their ids.
function Profile.earnAchievements(data: Data, now: number): { string }
	local earned = {}
	for _, def in Achievements.newly(Profile.achievementCounts(data, now), data.achievements) do
		table.insert(data.achievements, def.id)
		table.insert(earned, def.id)
		data.embers += def.embers
		data.keys.royal += def.royalKeys
		local title = Achievements.title(def.id)
		if not table.find(data.titles, title) then
			table.insert(data.titles, title)
		end
	end
	return earned
end

local function achievementsView(data: Data, now: number?): { any }
	local counts = Profile.achievementCounts(data, now or 0)
	local rows = {}
	for _, def in Achievements.list do
		table.insert(rows, {
			id = def.id,
			value = math.min(def.target, Achievements.value(def, counts)),
			target = def.target,
			done = table.find(data.achievements, def.id) ~= nil,
			embers = def.embers,
			royalKeys = def.royalKeys,
		})
	end
	return rows
end

-- The season leaderboard saw the player in its top 100 (stage 7j): the "Legend" achievement.
-- Returns the achievements earned (empty when it was known already).
function Profile.markTop100(data: Data, season: number, now: number): { string }
	if not table.find(data.top100, season) then
		table.insert(data.top100, season)
	end
	return Profile.earnAchievements(data, now)
end

-- Collection book (stage 7j) ---------------------------------------------------------------------

-- Gives every collection set completed and not given yet (title and Embers). Returns their ids.
function Profile.earnCollections(data: Data): { string }
	local done = {}
	local function owns(id: string): boolean
		return Profile.owns(data, id)
	end
	for _, set in Collection.sets do
		if not table.find(data.collections, set.id) and Collection.progress(set, owns) >= #set.items then
			table.insert(data.collections, set.id)
			table.insert(done, set.id)
			data.embers += set.embers
			local title = Collection.title(set.id)
			if not table.find(data.titles, title) then
				table.insert(data.titles, title)
			end
		end
		-- the set's frame (stage 7k; also for sets completed before it existed)
		local frame = Collection.frame(set.id)
		if table.find(data.collections, set.id) and Catalog.get(frame) and not table.find(data.owned, frame) then
			table.insert(data.owned, frame)
		end
	end
	return done
end

local function collectionView(data: Data): { any }
	local rows = {}
	local function owns(id: string): boolean
		return Profile.owns(data, id)
	end
	for _, set in Collection.sets do
		table.insert(rows, {
			id = set.id,
			have = Collection.progress(set, owns),
			total = #set.items,
			done = table.find(data.collections, set.id) ~= nil,
			embers = set.embers,
			items = set.items,
		})
	end
	return rows
end

-- The running event (stage 7l): its id, the time left, today's match keys; nil when none.
-- The gift of a day that came within the last Events.giftShownSeconds (stage 7s), or nil.
local function giftView(data: Data, now: number?): any
	if not now or data.lastGift.id == "" or now - data.lastGift.at > Events.giftShownSeconds then
		return nil
	end
	for _, gift in Events.gifts do
		if gift.id == data.lastGift.id then
			return { id = gift.id, eventKeys = gift.eventKeys, embers = gift.embers, item = gift.item }
		end
	end
	return nil
end

local function eventTasksView(data: Data, eventId: string, now: number): any
	local tasks = Events.eventTasks[eventId]
	if not tasks then
		return nil
	end
	local state = data.eventTasks
	local current = state.id == eventId and state.week == Quests.week(now)
	local rows = {}
	for _, task in tasks do
		table.insert(rows, {
			id = task.id,
			goal = task.goal,
			value = if current then math.min(task.goal, state.progress[task.id] or 0) else 0,
			done = current and table.find(state.done, task.id) ~= nil,
		})
	end
	return { rows = rows, keys = Events.eventTaskKeys, untilWeek = Quests.untilNextWeek(now) }
end

local function eventView(data: Data, now: number?): any
	local event = if now then Events.eventAt(now) else nil
	if not event or not now then
		return nil
	end
	local day = Progress.day(now)
	local trail = Events.trails[event.id]
	local mine = data.eventTrail
	return {
		id = event.id,
		left = event.to - now,
		keys = data.keys.event,
		matchKeys = if data.eventKeys.day == day then data.eventKeys.count else 0,
		perDay = Events.eventKeysPerDay,
		-- weekly tasks and the shared goal (stage 7t); the shared count itself the server adds
		tasks = eventTasksView(data, event.id, now),
		community = if Events.community[event.id]
			then {
				steps = Events.community[event.id],
				claimed = if data.community.id == event.id then data.community.claimed else 0,
			}
			else nil,
		-- the trail (stage 7r): its steps and how far the player came
		trail = if trail
			then {
				steps = trail,
				points = if mine.id == event.id then mine.points else 0,
				reached = if mine.id == event.id then mine.steps else 0,
			}
			else nil,
	}
end

-- The bundle of the week (stage 7k) -----------------------------------------------------------------

local function bundlePrice(data: Data, set: Collection.Set): number
	return Collection.bundlePrice(set, function(id: string): boolean
		return Profile.owns(data, id)
	end, function(id: string): number?
		local item = Catalog.get(id)
		return if item then Catalog.priceOf(item) else nil
	end)
end

local function bundleView(data: Data, now: number): any
	local set = Collection.bundleOf(Quests.week(now))
	local full = 0
	local missing = 0
	for _, id in set.items do
		local item = Catalog.get(id)
		full += if item then Catalog.priceOf(item) or 0 else 0
		if not Profile.owns(data, id) then
			missing += 1
		end
	end
	return {
		id = set.id,
		items = set.items,
		price = bundlePrice(data, set),
		full = full,
		missing = missing,
		embers = set.embers,
		frame = Collection.frame(set.id),
		left = Quests.untilNextWeek(now),
	}
end

export type BundlePurchase = { setId: string, items: { string }, price: number, sets: { string }? }

-- Buys the missing parts of this week's bundle (the whole collection set) at the bundle price.
-- Returns (purchase) or (nil, reason): "done", "badRequest" (not this week's set), "owned"
-- (nothing missing), "embers".
function Profile.buyBundle(data: Data, setId: string, opId: string, now: number): (BundlePurchase?, string?)
	if table.find(data.ops, opId) then
		return nil, "done"
	end
	local set = Collection.bundleOf(Quests.week(now))
	if set.id ~= setId then
		return nil, "badRequest"
	end
	local items = {}
	for _, id in set.items do
		if not Profile.owns(data, id) then
			table.insert(items, id)
		end
	end
	if #items == 0 then
		return nil, "owned"
	end
	local price = bundlePrice(data, set)
	if data.embers < price then
		return nil, "embers"
	end
	data.embers -= price
	for _, id in items do
		table.insert(data.owned, id)
	end
	remember(data, opId)
	local sets = Profile.earnCollections(data)
	return { setId = set.id, items = items, price = price, sets = if #sets > 0 then sets else nil }, nil
end

-- Invite a friend (stage 7f) -------------------------------------------------------------------

-- Records the friend whose invite brought a new player: only once, only for a new profile
-- (Events.inviteNewDays old at most, below Events.inviteLevel), never oneself.
function Profile.setInviter(data: Data, inviterId: number, selfId: number, now: number): boolean
	if data.invitedBy ~= 0 or inviterId <= 0 or inviterId == selfId then
		return false
	elseif now - (data.createdAt or now) > Events.inviteNewDays * 86400 then
		return false
	elseif Profile.level(data) >= Events.inviteLevel then
		return false
	end
	data.invitedBy = inviterId
	return true
end

-- The inviter to reward now (the invited player reached the level), or nil.
function Profile.inviteDue(data: Data): number?
	if data.invitedBy > 0 and not data.inviteRewarded and Profile.level(data) >= Events.inviteLevel then
		return data.invitedBy
	end
	return nil
end

-- The inviter's side: a Royal key for friend `friendId`, once per friend and up to
-- Events.inviteMax friends. Returns true when given (false: given before, or the limit).
function Profile.rewardInviter(data: Data, friendId: number): boolean
	if table.find(data.friends, friendId) or #data.friends >= Events.inviteMax then
		return false
	end
	table.insert(data.friends, friendId)
	data.keys.royal += Events.inviteRoyalKeys
	return true
end

-- The invited player's side (after the inviter's): a Royal key, once.
function Profile.rewardInvited(data: Data): boolean
	if not Profile.inviteDue(data) then
		return false
	end
	data.inviteRewarded = true
	data.keys.royal += Events.inviteRoyalKeys
	return true
end

-- Promo codes (stage 7e) ------------------------------------------------------------------------

export type CodeReward = { embers: number?, fieldKeys: number? }

-- Redeems promo code `code` (normalized, checked by the server) with `reward`: (reward) or
-- (nil, "used"). Once per account; the list keeps the last Events.codesSize codes.
function Profile.redeemCode(data: Data, code: string, reward: CodeReward): (CodeReward?, string?)
	if table.find(data.codes, code) then
		return nil, "used"
	end
	table.insert(data.codes, code)
	while #data.codes > Events.codesSize do
		table.remove(data.codes, 1)
	end
	data.embers += math.max(0, reward.embers or 0)
	data.keys.field += math.max(0, reward.fieldKeys or 0)
	return { embers = reward.embers, fieldKeys = reward.fieldKeys }, nil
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

local function ratingView(data: Data, now: number?): { [string]: any }
	-- the season of `now` as the next write will make it (without changing the data)
	local r = data.rating
	local season, value, peak, played = r.season, r.value, r.peak, r.played
	if now and season < Elo.seasonOf(now) then
		season = Elo.seasonOf(now)
		value = Elo.softReset(value)
		peak, played = value, 0
	end
	local level, min, nextMin = Elo.levelOf(value)
	local _, _, ends = Elo.seasonOf(now or 0)
	return {
		season = season,
		value = value,
		peak = peak,
		played = played,
		calibrationLeft = math.max(0, Elo.calibrationMatches - played),
		level = level,
		name = Elo.levelName(level),
		levelMin = min,
		levelNext = nextMin,
		seasonLeft = if now then math.max(0, ends - now) else nil,
		pause = if now then Profile.rankedPause(data, now) else 0,
		seasons = r.seasons, -- past seasons with their titles
	}
end

-- What the client sees of its own profile. With `now` (and the user id), the quests and the
-- login row are shown as they stand at that time (a new day shows the new quests at once).
-- The pass as the client shows it (the season of `now`, without changing the stored one).
local function passView(data: Data, now: number?)
	local p = data.pass
	local season, _, ends = Elo.seasonOf(now or 0)
	local current = p.season == season
	local xp = if current then p.xp else 0
	local level, into = Pass.levelOf(xp)
	return {
		season = season,
		level = level,
		into = into,
		need = Pass.xpPerLevel,
		levels = Pass.levels,
		premium = current and p.premium,
		price = Pass.premiumEmbers,
		-- the bonus chests after the last level (stage 8r): opened, and xp into the next one
		bonus = if current then p.bonus else 0,
		bonusInto = math.max(0, xp - Pass.levels * Pass.xpPerLevel) % Pass.bonusXp,
		bonusNeed = Pass.bonusXp,
		endsIn = if now then math.max(0, ends - now) else nil,
	}
end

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
		mapStats = data.mapStats, -- per map (stage 7v)
		history = data.history,
		recent = data.recent,
		pals = data.pals,
		tutorialDone = data.tutorialDone,
		tutorialReward = data.tutorialReward,
		group = {
			rewarded = data.groupReward,
			ask = if now then Profile.groupAskDue(data, now) else false,
			embers = Group.embers,
			item = Group.item,
		},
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
		returnLeft = if now then math.max(0, data.returnUntil - now) else 0,
		gift = giftView(data, now),
		achievements = achievementsView(data, now),
		collections = collectionView(data),
		month = {
			days = if now and data.month.key == Events.monthOf(now) then data.month.days else 0,
			need = Events.monthDays,
			rewarded = now ~= nil and data.month.key == Events.monthOf(now) and data.month.rewarded,
			embers = Events.monthEmbers,
			item = if now then Events.monthItemOf(Events.monthOf(now)) else nil,
		},
		bundle = if now then bundleView(data, now) else nil,
		mastery = masteryView(data),
		adsLeft = if now then Profile.adsLeft(data, now) else 0, -- stage 7x
		presentsSent = data.presentsSent,
		starter = {
			left = if now then Profile.starterLeft(data, now) else 0,
			bought = data.starterBought,
			boostLeft = if now then math.max(0, data.starterUntil - now) else 0,
		},
		invite = {
			friends = #data.friends,
			max = Events.inviteMax,
			level = Events.inviteLevel,
			-- the invited player's own progress to the shared reward
			pending = if data.invitedBy > 0 and not data.inviteRewarded then true else nil,
		},
		doubleLeft = if now then (Events.doubleUntil(now) or now) - now else 0,
		rating = ratingView(data, now),
		shop = {
			offers = Catalog.showcase(Progress.day(now or 0)),
			untilNext = if now then 86400 - now % 86400 else nil,
			owned = data.owned,
			tokens = data.unclaimedItems,
			packsBought = data.packsBought,
			shards = data.shards,
			pity = data.pity,
		},
		looks = Profile.looks(data),
		pass = passView(data, now),
		settings = data.settings,
		event = eventView(data, now),
	}
end

return Profile
