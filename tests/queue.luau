--!strict
-- Queue lab (stage 8e): plays one mode's matchmaking queue for hours of simulated time with
-- the real Shared/Matchmaking rules and prints one JSON line per scenario.
-- `scripts/queuelab.py` runs the grid (modes x arrival rates x rule variants) in parallel and
-- prints the report; run that one instead:
--   python3 scripts/queuelab.py
--   python3 scripts/queuelab.py --mode ranked_duel --rates 0.5,1,2,4
-- This script alone:
--   lune run tests/queue.luau <mode> <arrivals per minute> [hours] [seed] [key=value ...]
-- key=value pairs override Matchmaking.rules for the run (ratingWindowStart=150 ...).
--
-- The model: searches arrive at random (Poisson) at the given rate; ratings follow the spread
-- of a season in progress (normal around 1000, sd 180, a few outliers); each person gives up
-- after their own patience (2 to 10 minutes, most around 4); the coordinator runs every 2 s
-- like the lobby's.

local Matchmaking = require("../src/shared/Matchmaking")
local ModeConfig = require("../src/shared/ModeConfig")

local args: { string } = { ... }
local okProcess, process = pcall(require, "@lune/process")
if okProcess and type(process) == "table" and type((process :: any).args) == "table" then
	args = (process :: any).args
end

local Queue = {}

export type Result = {
	mode: string,
	rate: number,
	hours: number,
	arrived: number,
	matched: number,
	quit: number,
	quitShare: number,
	waitMedian: number,
	waitP90: number,
	waitMax: number,
	lineups: number,
	spreadMean: number,
	spreadP90: number,
	botsPerMatch: number,
	botMatchShare: number,
	upsetMean: number, -- duel: the weaker side's expected score (0.5 = even), mean over matches
	overrides: { [string]: number },
}

-- A small deterministic generator (xorshift32), the same numbers on every machine.
local function rng(seed: number)
	local s = bit32.bxor(math.floor(seed) % 4294967296, 0x9E3779B9)
	if s == 0 then
		s = 1
	end
	return function(): number
		s = bit32.bxor(s, bit32.lshift(s, 13))
		s = bit32.bxor(s, bit32.rshift(s, 17))
		s = bit32.bxor(s, bit32.lshift(s, 5))
		return (s % 16777216) / 16777216
	end
end

local function normal(r: () -> number): number
	local u1 = math.max(r(), 1e-9)
	return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * r())
end

local function rating(r: () -> number): number
	if r() < 0.04 then
		return math.clamp(1000 + normal(r) * 450, 300, 2400) -- smurfs, returning veterans, new accounts
	end
	return math.clamp(1000 + normal(r) * 180, 300, 2400)
end

local function patience(r: () -> number): number
	-- 2..10 minutes, most around 4: the sum of two uniforms leans to the middle
	return 120 + (r() + r()) * 0.5 * 480 * (0.4 + 0.6 * r())
end

local function percentile(list: { number }, p: number): number
	if #list == 0 then
		return 0
	end
	local sortedList = table.clone(list)
	table.sort(sortedList)
	local i = math.clamp(math.ceil(p * #sortedList), 1, #sortedList)
	return sortedList[i]
end

local function mean(list: { number }): number
	if #list == 0 then
		return 0
	end
	local s = 0
	for _, v in list do
		s += v
	end
	return s / #list
end

-- Plays the queue. `overrides` change Matchmaking.rules for this run only.
function Queue.run(modeId: string, rate: number, hours: number, seed: number, overrides: { [string]: number }?): Result
	local saved = table.clone(Matchmaking.rules)
	for k, v in overrides or {} do
		(Matchmaking.rules :: any)[k] = v
	end
	local mode = ModeConfig.get(modeId :: any)
	local r = rng(seed)
	local step = 2
	local duration = hours * 3600
	local perStep = rate / 60 * step

	local queue: { Matchmaking.Ticket } = {}
	local info: { [number]: { rating: number, leaves: number } } = {}
	local nextId = 1
	local arrived, quit = 0, 0
	local waits: { number } = {}
	local spreads: { number } = {}
	local upsets: { number } = {}
	local bots, botMatches, lineupCount = 0, 0, 0
	local timings: { [number]: Matchmaking.QuickTiming } = {}
	local function timingFor(t: Matchmaking.Ticket): Matchmaking.QuickTiming
		local timing = timings[t.userId]
		if not timing then
			timing = Matchmaking.quickTiming(r(), r())
			timings[t.userId] = timing
		end
		return timing
	end

	local now = 0
	local carry = 0
	while now < duration do
		now += step
		-- arrivals: Poisson by the number of exponential gaps that fit in this step
		carry += perStep
		local due = 0
		local acc = -math.log(math.max(r(), 1e-9))
		while acc < carry do
			due += 1
			acc += -math.log(math.max(r(), 1e-9))
		end
		carry = 0
		for _ = 1, due do
			local id = nextId
			nextId += 1
			arrived += 1
			local value = rating(r)
			info[id] = { rating = value, leaves = now + patience(r) }
			table.insert(queue, {
				userId = id,
				joinedAt = now - r() * step,
				rating = if mode.ranked then value else nil,
			})
		end
		-- people who ran out of patience leave
		for i = #queue, 1, -1 do
			local t = queue[i]
			if now >= info[t.userId].leaves then
				table.remove(queue, i)
				quit += 1
			end
		end
		if #queue > 0 then
			local lineups, rest = Matchmaking.assemble(modeId :: any, queue, now, timingFor)
			for _, lineup in lineups do
				lineupCount += 1
				bots += lineup.bots
				if lineup.bots > 0 then
					botMatches += 1
				end
				local lo, hi = math.huge, -math.huge
				local byJoin: { [number]: number } = {}
				for _, t in queue do
					byJoin[t.userId] = t.joinedAt
				end
				for _, userId in lineup.seats do
					if userId ~= 0 then
						local v = info[userId].rating
						lo, hi = math.min(lo, v), math.max(hi, v)
						table.insert(waits, now - byJoin[userId])
					end
				end
				if hi >= lo then
					table.insert(spreads, hi - lo)
					if modeId == "ranked_duel" then
						table.insert(upsets, 1 / (1 + 10 ^ ((hi - lo) / 400)))
					end
				end
			end
			queue = rest
		end
	end

	for k, v in saved do
		(Matchmaking.rules :: any)[k] = v -- in place: other code holds the same table
	end
	local matched = #waits
	return {
		mode = modeId,
		rate = rate,
		hours = hours,
		arrived = arrived,
		matched = matched,
		quit = quit,
		quitShare = if arrived > 0 then quit / arrived else 0,
		waitMedian = percentile(waits, 0.5),
		waitP90 = percentile(waits, 0.9),
		waitMax = percentile(waits, 1),
		lineups = lineupCount,
		spreadMean = mean(spreads),
		spreadP90 = percentile(spreads, 0.9),
		botsPerMatch = if lineupCount > 0 then bots / lineupCount else 0,
		botMatchShare = if lineupCount > 0 then botMatches / lineupCount else 0,
		upsetMean = mean(upsets),
		overrides = overrides or {},
	}
end

-- Command line: one scenario, one JSON line.
if args[1] and args[1] ~= "" then
	local okSerde, serde = pcall(require, "@lune/serde")
	local overrides: { [string]: number } = {}
	for i = 5, #args do
		local k, v = string.match(args[i], "^(%w+)=([%d%.]+)$")
		if k and v then
			overrides[k] = tonumber(v) :: number
		end
	end
	local result = Queue.run(args[1], tonumber(args[2]) or 2, tonumber(args[3]) or 4, tonumber(args[4]) or 1, overrides)
	if okSerde then
		print((serde :: any).encode("json", result))
	end
end

return Queue
