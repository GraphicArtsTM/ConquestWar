--!strict
-- Daily and weekly quests, the daily login streak (GDD section 8). Pure: the profile runs these
-- inside its DataStore transforms, the tests run them directly.
--
--   * 3 daily quests, new at 00:00 UTC, one free replacement a day; each gives 75 Embers and
--     300 pass xp (kept for the battle pass, stage 7).
--   * 3 weekly quests, new on Monday 00:00 UTC; each gives 200 Embers and 1500 pass xp, the
--     first of the three also a field key.
--   * Progress counts in public modes only, from the player's own qualified matches, and is
--     paid when the match result is applied (the results screen shows it). The quests of a
--     player are chosen from the pools by a seed of the user id and the period, so every server
--     shows and applies the same ones.
--   * Login streak: 7 days, claimed with a button in the lobby. A missed day starts again at
--     day 1; every full week in a row adds 250 Embers to day 7 (up to +1000).

local Rng = require("./Sim/Rng")

local Quests = {}

export type Stat =
	"matches"
	| "wins"
	| "top3"
	| "captures"
	| "deliveries"
	| "built"
	| "goldGathered"
	| "heroKills"
	| "camps"
	| "townHalls"
	| "upgrades3"
	| "score"
	| "heroManualSeconds"
	| "rankedMatches"
	| "teamWins"
	| "modes"

export type Def = { id: string, stat: Stat, goal: number }

export type Quest = {
	id: string,
	progress: number,
	done: boolean,
	modes: { string }?, -- the "modes" quest: distinct modes played
}

export type State = {
	day: number, -- the UTC day of the daily list
	daily: { Quest },
	replacedDay: number, -- the day the free replacement was used
	week: number, -- the week (from Monday) of the weekly list
	weekly: { Quest },
	passXp: number, -- battle pass xp earned before the pass exists
}

export type Login = {
	lastDay: number, -- the UTC day of the last claim (-1: never)
	streak: number, -- the day of the 7-day row that was claimed last (0: none)
	weeks: number, -- full weeks in a row before the current one
}

-- One counted match: the player's own numbers (Profile.MatchEntry has them all).
export type Counted = {
	mode: string,
	place: number,
	seats: number,
	captures: number,
	deliveries: number,
	built: number,
	goldGathered: number,
	heroKills: number,
	camps: number,
	townHalls: number,
	upgrades3: number,
	score: number,
	heroManualSeconds: number,
}

export type Done = { id: string, weekly: boolean, embers: number, passXp: number, fieldKeys: number }

Quests.daily = {
	{ id = "play2", stat = "matches", goal = 2 },
	{ id = "capture4", stat = "captures", goal = 4 },
	{ id = "deliver1", stat = "deliveries", goal = 1 },
	{ id = "build6", stat = "built", goal = 6 },
	{ id = "gold1500", stat = "goldGathered", goal = 1500 },
	{ id = "heroes2", stat = "heroKills", goal = 2 },
	{ id = "camps2", stat = "camps", goal = 2 },
	{ id = "top3", stat = "top3", goal = 1 },
	{ id = "manual3", stat = "heroManualSeconds", goal = 180 },
} :: { Def }

Quests.weekly = {
	{ id = "win3", stat = "wins", goal = 3 },
	{ id = "ranked5", stat = "rankedMatches", goal = 5 },
	{ id = "halls2", stat = "townHalls", goal = 2 },
	{ id = "camps10", stat = "camps", goal = 10 },
	{ id = "teamWins3", stat = "teamWins", goal = 3 },
	{ id = "upgrade5", stat = "upgrades3", goal = 5 },
	{ id = "influence1000", stat = "score", goal = 1000 },
	{ id = "modes3", stat = "modes", goal = 3 },
} :: { Def }

Quests.perPeriod = 3
Quests.dailyReward = { embers = 75, passXp = 300 }
Quests.weeklyReward = { embers = 200, passXp = 1500 }

local byId: { [string]: Def } = {}
for _, def in Quests.daily do
	byId[def.id] = def
end
for _, def in Quests.weekly do
	byId[def.id] = def
end

function Quests.def(id: string): Def?
	return byId[id]
end

-- Periods -----------------------------------------------------------------------------------------

function Quests.day(unixSeconds: number): number
	return math.floor(unixSeconds / 86400)
end

-- Weeks start on Monday 00:00 UTC (day 0, 1970-01-01, was a Thursday).
function Quests.week(unixSeconds: number): number
	return math.floor((Quests.day(unixSeconds) + 3) / 7)
end

-- Seconds until the next daily (and weekly) change.
function Quests.untilNextDay(unixSeconds: number): number
	return (Quests.day(unixSeconds) + 1) * 86400 - unixSeconds
end

function Quests.untilNextWeek(unixSeconds: number): number
	local nextMonday = (Quests.week(unixSeconds) + 1) * 7 - 3
	return nextMonday * 86400 - unixSeconds
end

-- Choosing ----------------------------------------------------------------------------------------

-- `count` different quests from `pool` for one player and period, avoiding `except` ids.
local function pick(pool: { Def }, seed: number, count: number, except: { string }?): { Quest }
	local rng = Rng.new(seed % 2147483646 + 1)
	local ids: { string } = {}
	for _, def in pool do
		if not (except and table.find(except, def.id)) then
			table.insert(ids, def.id)
		end
	end
	local out: { Quest } = {}
	for _ = 1, math.min(count, #ids) do
		local i = rng:int(1, #ids)
		table.insert(out, { id = ids[i], progress = 0, done = false })
		table.remove(ids, i)
	end
	return out
end

local function seedOf(userId: number, period: number, salt: number): number
	return math.abs(userId * 7919 + period * 104729 + salt * 1299709)
end

function Quests.newState(): State
	return { day = -1, daily = {}, replacedDay = -1, week = -1, weekly = {}, passXp = 0 }
end

-- Brings the lists to the current day and week (new lists keep nothing of the old ones).
-- Returns true when something changed.
function Quests.refresh(state: State, userId: number, now: number): boolean
	local changed = false
	local day, week = Quests.day(now), Quests.week(now)
	if state.day < day then
		state.day = day
		state.daily = pick(Quests.daily, seedOf(userId, day, 1), Quests.perPeriod)
		changed = true
	end
	if state.week < week then
		state.week = week
		state.weekly = pick(Quests.weekly, seedOf(userId, week, 2), Quests.perPeriod)
		changed = true
	end
	return changed
end

-- The free daily replacement: a new quest in place of daily quest `index` (not done yet).
-- Returns the new quest id or nil with a reason.
function Quests.replace(state: State, userId: number, index: number, now: number): (string?, string?)
	Quests.refresh(state, userId, now)
	local quest = state.daily[index]
	if not quest then
		return nil, "badRequest"
	elseif quest.done then
		return nil, "questDone"
	elseif state.replacedDay == state.day then
		return nil, "cooldown"
	end
	local current = {}
	for _, q in state.daily do
		table.insert(current, q.id)
	end
	local fresh = pick(Quests.daily, seedOf(userId, state.day, 3), 1, current)[1]
	if not fresh then
		return nil, "badRequest"
	end
	state.daily[index] = fresh
	state.replacedDay = state.day
	return fresh.id, nil
end

-- Progress -----------------------------------------------------------------------------------------

local function amount(def: Def, m: Counted): number
	local s = def.stat
	if s == "matches" then
		return 1
	elseif s == "wins" then
		return if m.place == 1 then 1 else 0
	elseif s == "top3" then
		return if m.place <= 3 and m.seats > 2 then 1 else 0
	elseif s == "rankedMatches" then
		return if m.mode == "ranked_ffa" or m.mode == "ranked_duel" then 1 else 0
	elseif s == "teamWins" then
		return if m.mode == "quick_2v2" and m.place == 1 then 1 else 0
	elseif s == "modes" then
		return 0 -- counted as distinct modes below
	end
	return (m :: any)[s] or 0
end

local function advance(list: { Quest }, weekly: boolean, m: Counted, out: { Done }, state: State)
	for i, quest in list do
		local def = byId[quest.id]
		if def and not quest.done then
			if def.stat == "modes" then
				local modes = quest.modes or {}
				if not table.find(modes, m.mode) then
					table.insert(modes, m.mode)
				end
				quest.modes = modes
				quest.progress = #modes
			else
				quest.progress = math.min(def.goal, quest.progress + amount(def, m))
			end
			if quest.progress >= def.goal then
				quest.done = true
				local reward = if weekly then Quests.weeklyReward else Quests.dailyReward
				local done: Done = {
					id = quest.id,
					weekly = weekly,
					embers = reward.embers,
					passXp = reward.passXp,
					fieldKeys = if weekly and i == 1 then 1 else 0,
				}
				state.passXp += done.passXp
				table.insert(out, done)
			end
		end
	end
end

-- Counts one qualified public match (refreshing the lists to the match's time first). Returns
-- the quests it completed with their rewards; the caller pays the Embers and keys.
--
-- A match that ended before the lists moved on (it finished at 23:59, its result was written
-- after midnight, when the player already saw the new day's quests) counts only for the lists
-- of its own day and week: it never brings back an old list over the current one.
function Quests.count(state: State, userId: number, m: Counted, at: number): { Done }
	local day, week = Quests.day(at), Quests.week(at)
	if day > state.day or week > state.week then
		Quests.refresh(state, userId, at)
	end
	local out: { Done } = {}
	if state.day == day then
		advance(state.daily, false, m, out, state)
	end
	if state.week == week then
		advance(state.weekly, true, m, out, state)
	end
	return out
end

-- Login streak --------------------------------------------------------------------------------------

export type LoginReward = {
	embers: number,
	xp: number,
	passXp: number,
	fieldKeys: number,
	royalKeys: number,
	items: number,
	boostMinutes: number, -- +50% match xp for this long
}

Quests.boostFactor = 1.5
Quests.weekBonus = 250
Quests.weekBonusMax = 1000

local function loginReward(day: number, weeks: number): LoginReward
	local r: LoginReward = { embers = 0, xp = 0, passXp = 0, fieldKeys = 0, royalKeys = 0, items = 0, boostMinutes = 0 }
	if day == 1 then
		r.embers, r.xp = 250, 100
	elseif day == 2 then
		r.passXp, r.xp = 300, 100
	elseif day == 3 then
		r.fieldKeys = 1
	elseif day == 4 then
		r.embers, r.xp = 500, 150
	elseif day == 5 then
		r.boostMinutes = 30
	elseif day == 6 then
		r.items = 1
	else
		r.royalKeys = 1
		r.embers = 750 + math.min(weeks * Quests.weekBonus, Quests.weekBonusMax)
	end
	return r
end
Quests.loginReward = loginReward

function Quests.newLogin(): Login
	return { lastDay = -1, streak = 0, weeks = 0 }
end

-- The day of the row the next claim gives and the full weeks counted with it, or nil when
-- today's reward was already claimed.
function Quests.nextLogin(login: Login, now: number): (number?, number)
	local today = Quests.day(now)
	if login.lastDay == today then
		return nil, login.weeks
	end
	if login.lastDay == today - 1 then
		if login.streak >= 7 then
			return 1, login.weeks + 1 -- a full week in a row
		end
		return login.streak + 1, login.weeks
	end
	return 1, 0 -- a missed day (or the first claim) starts again
end

-- Claims today's reward: (row day, reward) or nil when already claimed today.
function Quests.claimLogin(login: Login, now: number): (number?, LoginReward?)
	local day, weeks = Quests.nextLogin(login, now)
	if not day then
		return nil, nil
	end
	login.lastDay = Quests.day(now)
	login.streak = day
	login.weeks = weeks
	return day, loginReward(day, weeks)
end

return Quests
