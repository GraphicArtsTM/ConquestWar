--!strict
-- Balance lab (stage 8c): plays full bot matches and prints one JSON line per seat per match.
-- `scripts/balance.py` runs several copies in parallel and turns the lines into a report;
-- run that one instead:
--   python3 scripts/balance.py styles -n 24
--   python3 scripts/balance.py levels -n 40
--   python3 scripts/balance.py seats -n 24 --map frost
-- This script alone:
--   lune run tests/balance.luau <test> <matches> [part] [parts] [map]
-- Tests:
--   styles - four Soldier bots, the three styles rotate over the seats (quick FFA);
--   levels - one bot of each level (and the softened "Soldier*" of the quick free-for-all)
--            in turn against three Soldiers, seat and style rotate:
--            a Soldier should come out near place 2.5, lower levels behind, higher ahead;
--   seats  - the same rotation as styles, read by seat: no camp should be better placed;
--   duel   - two Soldier bots on the isthmus (ranked duel), styles rotate;
--   teams  - 2 v 2 with Soldier bots, styles rotate.

local Types = require("../src/shared/Types")
local RulesConfig = require("../src/shared/RulesConfig")
local MatchSim = require("../src/shared/Sim/MatchSim")
local BotBrain = require("../src/shared/Sim/BotBrain")

type Sim = MatchSim.Sim

local args: { string } = { ... }
local okProcess, process = pcall(require, "@lune/process")
if okProcess and type(process) == "table" and type((process :: any).args) == "table" then
	args = (process :: any).args
end

local test = args[1] or "styles"
local matches = tonumber(args[2]) or 12
local part = tonumber(args[3]) or 1
local parts = tonumber(args[4]) or 1
local mapArg = args[5]

local MODE_OF =
	{ styles = "quick_ffa", levels = "quick_ffa", seats = "quick_ffa", duel = "ranked_duel", teams = "quick_2v2" }
local mode = MODE_OF[test]
if not mode then
	error("unknown test " .. test .. " (styles, levels, seats, duel, teams)")
end
local seatCount = if test == "duel" then 2 else 4
local styles = RulesConfig.botStyles
-- "Soldier*" is a Soldier softened as in the quick free-for-all (RulesConfig.botEase, 8s)
local levels = table.clone(RulesConfig.botLevelOrder)
table.insert(levels, 2, "Soldier*")

local function json(record: { [string]: any }): string
	local keys = {}
	for k in record do
		table.insert(keys, k)
	end
	table.sort(keys)
	local out = {}
	for _, k in keys do
		local v = record[k]
		local text = if type(v) == "string" then string.format("%q", v) else tostring(v)
		table.insert(out, string.format("%q:%s", k, text))
	end
	return "{" .. table.concat(out, ",") .. "}"
end

for m = part, matches, parts do
	local seed = m * 7919
	local list: { Types.SeatInit } = {}
	for i = 1, seatCount do
		table.insert(list, { mode = "Bot", userId = nil, name = "Seat " .. i, side = i })
	end
	local sim: Sim = MatchSim.new({ matchId = "balance-" .. m, seed = seed, seats = list, mode = mode, map = mapArg })
	local brains = {}
	local styleOf: { [number]: string } = {}
	local levelOf: { [number]: string } = {}
	-- levels: the tested level sits on a seat that walks round the table, its style walks too
	local testSeat = (m - 1) % seatCount + 1
	local testLevel = levels[((m - 1) // seatCount) % #levels + 1]
	for i = 1, seatCount do
		local style = styles[(i + m) % #styles + 1]
		local level = if test == "levels" and i == testSeat then testLevel else RulesConfig.defaultBotLevel
		styleOf[i] = style
		levelOf[i] = level
		local eased = level == "Soldier*"
		brains[i] = BotBrain.new(i, style :: any, seed, 0, (if eased then "Soldier" else level) :: any, eased)
	end
	local firstAttack: { [number]: number } = {}
	local lost: { [number]: number } = {}
	local upgrades: { [number]: number } = {}
	local started = os.clock()
	while sim.phase == "Running" do
		for i = 1, seatCount do
			BotBrain.think(brains[i], sim)
		end
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if event.kind == "death" and event.seat then
				lost[event.seat] = (lost[event.seat] or 0) + 1
			elseif event.kind == "upgraded" and event.seat then
				upgrades[event.seat] = (upgrades[event.seat] or 0) + 1
			elseif event.kind == "hitBuilding" and event.a and event.b then
				local attacker = sim.owner[event.a]
				local target = sim.owner[event.b]
				if attacker and target and attacker ~= target and not firstAttack[attacker] then
					firstAttack[attacker] = sim.tick
				end
			end
		end
	end
	local msPerTick = (os.clock() - started) * 1000 / math.max(1, sim.tick)
	local result = sim.result :: Types.MatchResult
	for _, place in result.places do
		local seat = sim.seats[place.seatId]
		print(json({
			test = test,
			match = m,
			map = sim.map,
			ticks = sim.tick,
			full = if sim.tick >= sim.matchTicks then 1 else 0,
			ms = msPerTick,
			seat = place.seatId,
			style = styleOf[place.seatId],
			level = levelOf[place.seatId],
			tested = if test == "levels" and place.seatId == testSeat then 1 else 0,
			place = place.place,
			alive = if place.alive then 1 else 0,
			score = place.score,
			gathered = seat.stats.gathered,
			kills = seat.stats.kills,
			lost = lost[place.seatId] or 0,
			razed = seat.stats.razed,
			captures = seat.stats.captures,
			upgrades = upgrades[place.seatId] or 0,
			firstAttack = firstAttack[place.seatId] or -1,
		}))
	end
end
