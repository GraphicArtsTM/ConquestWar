--!strict
-- Balance report: plays full bot matches and prints what happened, so the numbers in
-- RulesConfig can be tuned from data. Run from the repository root:
--   luau tests/balance.luau          (12 matches)
--   luau tests/balance.luau -a 40    (any number of matches)
-- Every match has the three bot styles; seats rotate the styles from match to match.

local Types = require("../src/shared/Types")
local RulesConfig = require("../src/shared/RulesConfig")
local MatchSim = require("../src/shared/Sim/MatchSim")
local BotBrain = require("../src/shared/Sim/BotBrain")

type Sim = MatchSim.Sim

local args = { ... }
local matches = tonumber(args[1]) or 12

type StyleStats = {
	seats: number,
	wins: number,
	placeSum: number,
	eliminated: number,
	score: number,
	gathered: number,
	trained: { [string]: number },
	lost: number,
	kills: number,
	razed: number,
	captures: number,
	upgrades: number,
	firstAttack: number?, -- first tick it hit an enemy building
	firstAttackSum: number,
	firstAttackCount: number,
}

local function newStats(): StyleStats
	return {
		seats = 0,
		wins = 0,
		placeSum = 0,
		eliminated = 0,
		score = 0,
		gathered = 0,
		trained = {},
		lost = 0,
		kills = 0,
		razed = 0,
		captures = 0,
		upgrades = 0,
		firstAttack = nil,
		firstAttackSum = 0,
		firstAttackCount = 0,
	}
end

local byStyle: { [string]: StyleStats } = {}
for _, style in RulesConfig.botStyles do
	byStyle[style] = newStats()
end
local totalTicks = 0
local endedEarly = 0
local seconds = os.clock()

for m = 1, matches do
	local seed = m * 7919
	local list: { Types.SeatInit } = {}
	for i = 1, 4 do
		table.insert(list, { mode = "Bot", userId = nil, name = "Seat " .. i, side = i })
	end
	local sim: Sim = MatchSim.new({ matchId = "balance-" .. m, seed = seed, seats = list })
	local brains = {}
	local styleOf: { [number]: string } = {}
	for i = 1, 4 do
		local style = RulesConfig.botStyles[(i + m) % #RulesConfig.botStyles + 1]
		styleOf[i] = style
		brains[i] = BotBrain.new(i, style, seed, 0)
	end
	local firstAttack: { [number]: number } = {}
	while sim.phase == "Running" do
		for i = 1, 4 do
			BotBrain.think(brains[i], sim)
		end
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "spawn" and event.a and event.seat then
				local u = sim.unitById[event.a]
				if u then
					local t = byStyle[styleOf[event.seat]].trained
					t[u.unitType] = (t[u.unitType] or 0) + 1
				end
			elseif event.kind == "death" and event.seat then
				byStyle[styleOf[event.seat]].lost += 1
			elseif event.kind == "upgraded" and event.seat then
				byStyle[styleOf[event.seat]].upgrades += 1
			elseif event.kind == "hitBuilding" and event.a and event.b then
				local attacker = sim.owner[event.a]
				local target = sim.owner[event.b]
				if attacker and target and attacker ~= target and not firstAttack[attacker] then
					firstAttack[attacker] = sim.tick
				end
			end
		end
	end
	totalTicks += sim.tick
	if sim.tick < RulesConfig.matchTicks then
		endedEarly += 1
	end
	local result = sim.result :: Types.MatchResult
	for _, place in result.places do
		local st = byStyle[styleOf[place.seatId]]
		local seat = sim.seats[place.seatId]
		st.seats += 1
		st.placeSum += place.place
		if place.place == 1 then
			st.wins += 1
		end
		if not place.alive then
			st.eliminated += 1
		end
		st.score += place.score
		st.gathered += seat.stats.gathered
		st.kills += seat.stats.kills
		st.razed += seat.stats.razed
		st.captures += seat.stats.captures
		local fa = firstAttack[place.seatId]
		if fa then
			st.firstAttackSum += fa
			st.firstAttackCount += 1
		end
	end
	print(string.format("match %d/%d done (%d ticks)", m, matches, sim.tick))
end

local function per(st: StyleStats, value: number): string
	return string.format("%.1f", value / math.max(1, st.seats))
end

local function clock(ticks: number): string
	local s = math.floor(ticks / RulesConfig.ticksPerSecond)
	return string.format("%d:%02d", s // 60, s % 60)
end

print(
	string.format(
		"\n%d matches, average length %s, ended before 12:00: %d",
		matches,
		clock(totalTicks / matches),
		endedEarly
	)
)
print(
	string.format(
		"simulated in %.1f s (%.2f ms per tick)",
		os.clock() - seconds,
		(os.clock() - seconds) * 1000 / math.max(1, totalTicks)
	)
)
print("\nstyle     seats  wins  place  elim  score  gathered  kills  lost  razed  capt  upgr  1st attack")
for _, style in RulesConfig.botStyles do
	local st = byStyle[style]
	print(
		string.format(
			"%-8s  %5d  %4d  %5s  %4d  %5s  %8s  %5s  %4s  %5s  %4s  %4s  %s",
			style,
			st.seats,
			st.wins,
			per(st, st.placeSum),
			st.eliminated,
			per(st, st.score),
			per(st, st.gathered),
			per(st, st.kills),
			per(st, st.lost),
			per(st, st.razed),
			per(st, st.captures),
			per(st, st.upgrades),
			if st.firstAttackCount > 0 then clock(st.firstAttackSum / st.firstAttackCount) else "-"
		)
	)
end
print("\ntrained per seat (average):")
for _, style in RulesConfig.botStyles do
	local st = byStyle[style]
	local parts = {}
	for _, unitType in RulesConfig.unitOrder do
		table.insert(parts, unitType .. " " .. per(st, st.trained[unitType] or 0))
	end
	print(string.format("  %-8s %s", style, table.concat(parts, ", ")))
end
print("\nWhat to look for: no style should win far more than a third of its seats; most matches")
print("should last to 12:00 with a few eliminations; every unit type should be trained.")
