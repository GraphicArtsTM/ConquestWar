--!strict
-- Matchmaking rules (GDD section 6), with no Roblox services: the lobby's coordinator feeds it
-- the tickets of one mode's queue and the time, and gets the lineups to start now. The same
-- rules run in the headless tests.
--
--   * Quick match (FFA and 2 v 2): people first; after the oldest search waited `firstDelay`
--     seconds, bots "arrive" one by one every `gap` seconds (a person who comes meanwhile takes
--     a seat no bot has taken yet). A party (stage 7o) stays whole: one match in FFA, one team
--     in 2 v 2; a party whose other ticket has not arrived waits for it up to `partyWait`.
--     Stage 9n: a party of up to four (a whole FFA match of friends); 2 v 2 takes two.
--   * Ranked FFA: four people in each other's rating window start at once; three wait up to 40 s
--     for a fourth, then one bot joins; two start after both waited 2 minutes (two bots). When
--     the group is the whole queue (nobody else searches) three wait 25 s, two 60 s and one
--     90 s (three bots, stage 8s). Friends are kept apart when another lineup is possible.
--   * Rating windows widen with the wait, twice as fast in a thin queue (everyone in it fits one
--     match). The numbers come from the queue lab (stage 8e: tests/queue.luau, scripts/queuelab.py).
--   * Ranked duel: two people; one searcher alone in the queue meets a bot after 60 s (8s).
--   * Join in progress (quick modes): the route to a bot's seat is given until 0:45 of the match,
--     the arrival is accepted until 1:00.
-- Times are in seconds; ratings are Elo-like numbers (hidden skill in quick modes).

local ModeConfig = require("./ModeConfig")
local RulesConfig = require("./RulesConfig")

export type Ticket = {
	userId: number,
	joinedAt: number,
	rating: number?,
	party: string?, -- quick modes: tickets with the same party id play together (2 v 2: one team)
	partySize: number?, -- how many tickets the party has (a part waits for the rest a while)
	partyLead: boolean?, -- this ticket is the party leader's (the party re-forms after the match)
	friends: { number }?, -- ranked FFA: kept apart when possible
}

-- One match to start. `seats[i]` is the userId on seat i, 0 for a bot.
export type Lineup = {
	mode: ModeConfig.ModeId,
	seats: { number },
	bots: number,
}

export type QuickTiming = {
	firstDelay: number, -- seconds after the oldest search before the first bot
	gap: number, -- seconds between two bots
}

local Matchmaking = {}

Matchmaking.rules = {
	ratingWindowStart = 100,
	ratingWindowStep = 25, -- added every ratingWindowEvery seconds
	ratingWindowEvery = 10,
	ratingWindowMax = 500, -- reached by 3 minutes
	ratingWindowAnyAfter = 360, -- after 6 minutes any rating fits
	rankedThreeWait = 40, -- three people wait this long for a fourth, then one bot
	partyWait = 15, -- a party's part waits this long for the other's ticket (stage 7o)
	partyMax = 4, -- the biggest lobby party (stage 9n; Party.size on the server)
	rankedTwoWait = 120, -- two people both waited this long: two bots (240 before stage 8e)
	-- the same waits when the group is the whole queue (nobody else searches: there is nobody
	-- to wait for but newcomers); stage 8e
	rankedThreeWaitAlone = 25,
	rankedTwoWaitAlone = 60,
	-- one person and nobody else in the ranked FFA queue: three bots after this long (stage 8s:
	-- few players yet; bots count half in the rating, Shared/Elo.botWeight)
	rankedOneWaitAlone = 90,
	rankedDuelWaitAlone = 60, -- the duel: one searcher alone in the queue meets a bot (8s)
	-- a thin queue (everyone in it fits one match) widens the windows this many times faster:
	-- there is nobody closer to wait for; stage 8e
	ratingWindowThinSpeed = 2,
	declinePauses = { 60, 300, 900 }, -- a declined ready check: 1, 5, 15 minutes within a day
	defaultRating = 1000,
}

-- The rating window of a search that has waited `waited` seconds (+/- this many points).
function Matchmaking.ratingWindow(waited: number): number
	local r = Matchmaking.rules
	if waited >= r.ratingWindowAnyAfter then
		return math.huge
	end
	local steps = math.floor(math.max(waited, 0) / r.ratingWindowEvery)
	return math.min(r.ratingWindowStart + steps * r.ratingWindowStep, r.ratingWindowMax)
end

-- The pause after the n-th declined (or missed) ready check of the day.
function Matchmaking.declinePause(count: number): number
	local list = Matchmaking.rules.declinePauses
	return list[math.clamp(count, 1, #list)]
end

-- A random timing for one quick-match group (the caller passes its random numbers in 0..1).
function Matchmaking.quickTiming(r1: number, r2: number): QuickTiming
	local cfg = RulesConfig.botFill
	return {
		firstDelay = cfg.firstMin + r1 * (cfg.firstMax - cfg.firstMin),
		gap = cfg.gapMin + r2 * (cfg.gapMax - cfg.gapMin),
	}
end

-- How many bots have "arrived" in a quick-match group whose oldest search started at `since`.
function Matchmaking.botsShown(since: number, now: number, need: number, timing: QuickTiming): number
	if need <= 0 then
		return 0
	end
	local t = now - since - timing.firstDelay
	if t < 0 then
		return 0
	end
	return math.min(need, math.floor(t / timing.gap) + 1)
end

-- Join in progress: may the coordinator still route a player to a bot's seat of this match?
function Matchmaking.canRoute(modeId: ModeConfig.ModeId, matchTick: number): boolean
	return ModeConfig.get(modeId).joinInProgress and matchTick < ModeConfig.joinRouteTicks
end

-- Join in progress: may the arena still accept the routed player?
function Matchmaking.canAccept(modeId: ModeConfig.ModeId, matchTick: number): boolean
	return ModeConfig.get(modeId).joinInProgress and matchTick < ModeConfig.joinCloseTicks
end

-- Helpers ------------------------------------------------------------------------------------------

local function sorted(tickets: { Ticket }): { Ticket }
	local list = table.clone(tickets)
	table.sort(list, function(a, b)
		if a.joinedAt ~= b.joinedAt then
			return a.joinedAt < b.joinedAt
		end
		return a.userId < b.userId
	end)
	return list
end

local function without(list: { Ticket }, taken: { [number]: boolean }): { Ticket }
	local out = {}
	for _, t in list do
		if not taken[t.userId] then
			table.insert(out, t)
		end
	end
	return out
end

-- Seats for a group of people: FFA in order; 2 v 2 puts a party on one team and balances the
-- rest by people per team. 0 = a bot.
local function seatGroup(mode: ModeConfig.Mode, units: { { Ticket } }): { number }
	local seats = table.create(mode.seats, 0)
	local teams = mode.teams
	if not teams then
		local i = 1
		for _, unit in units do
			for _, t in unit do
				seats[i] = t.userId
				i += 1
			end
		end
		return seats
	end
	local function freeOn(team: number): { number }
		local free = {}
		for seatId, team2 in teams do
			if team2 == team and seats[seatId] == 0 then
				table.insert(free, seatId)
			end
		end
		return free
	end
	-- parties first (they need two seats on one team), then singles on the emptier team
	local order = table.clone(units)
	table.sort(order, function(a, b)
		return #a > #b
	end)
	for _, unit in order do
		local best, bestFree = nil, nil
		for team = 1, 2 do
			local free = freeOn(team)
			if #free >= #unit and (bestFree == nil or #free > #bestFree) then
				best, bestFree = team, free
			end
		end
		if best and bestFree then
			for i, t in unit do
				seats[bestFree[i]] = t.userId
			end
		end
	end
	return seats
end

-- The biggest party a mode seats together (stage 9n: up to four in FFA, one team in 2 v 2).
function Matchmaking.partyCap(mode: ModeConfig.Mode): number
	local cap = if mode.teams then math.floor(mode.seats / 2) else mode.seats
	return math.min(cap, Matchmaking.rules.partyMax)
end

-- Splits a queue into units: a party is one unit (up to partyCap), everyone else alone. A party
-- missing a ticket waits (no unit) until Matchmaking.rules.partyWait after its search began.
local function unitsOf(mode: ModeConfig.Mode, list: { Ticket }, now: number?): { { Ticket } }
	local units: { { Ticket } } = {}
	local byParty: { [string]: { Ticket } } = {}
	local cap = Matchmaking.partyCap(mode)
	for _, t in list do
		local party = t.party
		if party then
			local unit = byParty[party]
			if unit and #unit < cap then
				table.insert(unit, t)
			else
				local fresh: { Ticket } = { t }
				byParty[party] = fresh
				table.insert(units, fresh)
			end
		else
			table.insert(units, { t })
		end
	end
	if now then
		for i = #units, 1, -1 do
			local unit = units[i]
			local first = unit[1]
			if
				first.party
				and #unit < math.min(first.partySize or 1, cap)
				and now - first.joinedAt < Matchmaking.rules.partyWait
			then
				table.remove(units, i)
			end
		end
	end
	return units
end

-- Quick modes ---------------------------------------------------------------------------------------

-- `timing` is one timing for every group, or a function of the group's oldest ticket (the
-- lobby shows each group's bots arriving by that group's own timing).
local function assembleQuick(
	mode: ModeConfig.Mode,
	list: { Ticket },
	now: number,
	timing: QuickTiming | (Ticket) -> QuickTiming
): ({ Lineup }, { Ticket })
	local lineups: { Lineup } = {}
	local rest = list
	while #rest > 0 do
		local group: { { Ticket } } = {}
		local count = 0
		for _, unit in unitsOf(mode, rest, now) do
			if count + #unit <= mode.seats then
				table.insert(group, unit)
				count += #unit
			end
		end
		if count == 0 then
			break -- only parties still waiting for their other ticket: never a lineup of bots
		end
		local need = mode.seats - count
		-- the group's oldest search (a party part still waiting for its other ticket is not in it)
		local oldest = group[1][1]
		local groupTiming = if type(timing) == "function" then timing(oldest) else timing
		local shown = Matchmaking.botsShown(oldest.joinedAt, now, need, groupTiming)
		if count + shown < mode.seats then
			break
		end
		local taken: { [number]: boolean } = {}
		for _, unit in group do
			for _, t in unit do
				taken[t.userId] = true
			end
		end
		table.insert(lineups, { mode = mode.id, seats = seatGroup(mode, group), bots = need })
		rest = without(rest, taken)
	end
	return lineups, rest
end

-- Ranked modes ---------------------------------------------------------------------------------------

local function ratingOf(t: Ticket): number
	return t.rating or Matchmaking.rules.defaultRating
end

-- Two searches fit when each lies in the other's window. `speed` > 1 widens the windows faster
-- (a thin queue).
local function fits(a: Ticket, b: Ticket, now: number, speed: number): boolean
	local d = math.abs(ratingOf(a) - ratingOf(b))
	return d <= Matchmaking.ratingWindow((now - a.joinedAt) * speed)
		and d <= Matchmaking.ratingWindow((now - b.joinedAt) * speed)
end

local function friends(a: Ticket, b: Ticket): boolean
	return (a.friends ~= nil and table.find(a.friends, b.userId) ~= nil)
		or (b.friends ~= nil and table.find(b.friends, a.userId) ~= nil)
end

-- People who fit the anchor and each other, oldest first, up to `size`.
local function rankedGroup(anchor: Ticket, list: { Ticket }, now: number, size: number, apart: boolean): { Ticket }
	local speed = if #list <= size then Matchmaking.rules.ratingWindowThinSpeed else 1
	local group = { anchor }
	for _, t in list do
		if #group >= size then
			break
		end
		if t ~= anchor then
			local ok = true
			for _, g in group do
				if not fits(g, t, now, speed) or (apart and friends(g, t)) then
					ok = false
					break
				end
			end
			if ok then
				table.insert(group, t)
			end
		end
	end
	return group
end

-- How long a ranked group of `n` people waits before bots take the empty seats (nil = never):
-- in the FFA one seat after 40 s, two after 2 minutes (shorter when the group is the whole
-- queue); a lone person only when nobody else searches (stage 8s: 90 s in the FFA, 60 s in
-- the duel).
local function botWait(mode: ModeConfig.Mode, n: number, alone: boolean): number?
	local need = mode.seats - n
	if need < 1 or n < 1 or need > (mode.maxBots or 0) then
		return nil
	end
	local r = Matchmaking.rules
	if n == 1 then
		if not alone then
			return nil
		end
		return if mode.seats == 2 then r.rankedDuelWaitAlone else r.rankedOneWaitAlone
	elseif need == 1 then
		return if alone then r.rankedThreeWaitAlone else r.rankedThreeWait
	elseif need == 2 then
		return if alone then r.rankedTwoWaitAlone else r.rankedTwoWait
	end
	return nil
end

-- the youngest search of the group says how long the group has been together
local function togetherSince(group: { Ticket }): number
	local youngest = -math.huge
	for _, t in group do
		youngest = math.max(youngest, t.joinedAt)
	end
	return youngest
end

-- How many bots a ranked group of this size may start with now (nil = it waits).
local function rankedBots(mode: ModeConfig.Mode, group: { Ticket }, now: number, alone: boolean): number?
	local n = #group
	if n >= mode.seats then
		return 0
	end
	local wait = botWait(mode, n, alone)
	if wait and now - togetherSince(group) >= wait then
		return mode.seats - n
	end
	return nil
end

local function assembleRanked(mode: ModeConfig.Mode, list: { Ticket }, now: number): ({ Lineup }, { Ticket })
	local lineups: { Lineup } = {}
	local rest = list
	local i = 1
	while i <= #rest do
		local anchor = rest[i]
		-- friends apart first; together only when apart nothing can start
		local group = rankedGroup(anchor, rest, now, mode.seats, true)
		local bots = rankedBots(mode, group, now, #group == #rest)
		if bots == nil then
			group = rankedGroup(anchor, rest, now, mode.seats, false)
			bots = rankedBots(mode, group, now, #group == #rest)
		end
		if bots ~= nil then
			local taken: { [number]: boolean } = {}
			local units = {}
			for _, t in group do
				taken[t.userId] = true
				table.insert(units, { t })
			end
			table.insert(lineups, { mode = mode.id, seats = seatGroup(mode, units), bots = bots })
			rest = without(rest, taken)
			i = 1
		else
			i += 1
		end
	end
	return lineups, rest
end

-- Search preview (stage 8e) --------------------------------------------------------------------------

export type Preview = {
	group: { Ticket }, -- ranked: the people who fit this search right now (it first); quick: its group
	searching: number, -- searches in the mode's queue
	waited: number, -- seconds this search has waited
	window: number, -- ranked: the rating window now (+/- points; -1 = any rating), quick: 0
	botsIn: number?, -- ranked: seconds until bots fill the group if nobody comes; nil = not yet
}

-- What the lobby shows a searching player: who would play with them if the lineup started now,
-- how wide their window is, and when bots would step in. Nil when the ticket is not in the queue.
function Matchmaking.preview(modeId: ModeConfig.ModeId, tickets: { Ticket }, userId: number, now: number): Preview?
	local mode = ModeConfig.get(modeId)
	local list = sorted(tickets)
	local me = nil
	for _, t in list do
		if t.userId == userId then
			me = t
			break
		end
	end
	if not me then
		return nil
	end
	local waited = math.max(0, now - me.joinedAt)
	if not mode.ranked then
		local first = 0
		for i, t in list do
			if t == me then
				first = math.floor((i - 1) / mode.seats) * mode.seats + 1
				break
			end
		end
		local group = {}
		for i = first, math.min(first + mode.seats - 1, #list) do
			table.insert(group, list[i])
		end
		return { group = group, searching = #list, waited = waited, window = 0, botsIn = nil }
	end
	local speed = if #list <= mode.seats then Matchmaking.rules.ratingWindowThinSpeed else 1
	local window = Matchmaking.ratingWindow(waited * speed)
	local group = rankedGroup(me, list, now, mode.seats, false)
	local botsIn = nil
	local wait = botWait(mode, #group, #group == #list)
	if wait then
		botsIn = math.max(0, wait - (now - togetherSince(group)))
	end
	return {
		group = group,
		searching = #list,
		waited = waited,
		window = if window == math.huge then -1 else window,
		botsIn = botsIn,
	}
end

-- Entry point --------------------------------------------------------------------------------------

-- The lineups of one mode's queue that start now, and the searches that keep waiting.
-- `timing` is the quick-match bot timing (Matchmaking.quickTiming), or a function that gives the
-- timing of a group from its oldest ticket.
function Matchmaking.assemble(
	modeId: ModeConfig.ModeId,
	tickets: { Ticket },
	now: number,
	timing: (QuickTiming | (Ticket) -> QuickTiming)?
): ({ Lineup }, { Ticket })
	local mode = ModeConfig.get(modeId)
	local list = sorted(tickets)
	if #list == 0 then
		return {}, {}
	end
	if mode.ranked then
		return assembleRanked(mode, list, now)
	end
	if modeId == "quick_ffa" or modeId == "quick_2v2" then
		return assembleQuick(mode, list, now, timing or Matchmaking.quickTiming(0.5, 0.5))
	end
	return {}, list -- custom games and training are not matched
end

return Matchmaking
