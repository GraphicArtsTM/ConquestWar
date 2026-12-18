--!strict
-- Skirmish lab (stage 9b): equal-cost groups of two unit types meet on open ground with
-- nobody else around; prints who wins and with how much health left, for every pair.
--   lune run tests/skirmish.luau [squads] [rounds]
local Types = require("../src/shared/Types")
local MapConfig = require("../src/shared/MapConfig")
local MatchSim = require("../src/shared/Sim/MatchSim")
local Grid = require("../src/shared/Sim/Grid")

local args: { string } = { ... }
local okProcess, process = pcall(require, "@lune/process")
if okProcess and type(process) == "table" and type((process :: any).args) == "table" then
	args = (process :: any).args
end
local squads = tonumber(args[1]) or 3
local rounds = tonumber(args[2]) or 6

local function seats(): { Types.SeatInit }
	local list = {}
	for i = 1, 4 do
		table.insert(list, { mode = "Bot", userId = nil, name = "S" .. i, side = i })
	end
	return list
end

local function spot(sim, x, z)
	local cx, cz = MapConfig.cellOf(x, z)
	local wx, wz = Grid.nearestWalkable(sim.world, cx, cz, 12)
	return MapConfig.cellCenter(wx :: number, wz :: number)
end

local function fight(a: string, b: string, seed: number): (string, number, number)
	local sim = MatchSim.new({ matchId = "sk", seed = seed, seats = seats() })
	for _, u in sim.units do
		u.hp = 0
	end
	for _, w in sim.workers do
		w.hp = 0
	end
	MatchSim.step(sim)
	for _, camp in sim.camps do
		camp.alive = false
	end
	local x, z = spot(sim, 0, 40)
	local mine, theirs = {}, {}
	for i = 1, squads do
		local ax, az = spot(sim, x - 24, z + (i - (squads + 1) / 2) * 7)
		local u = MatchSim.spawnUnit(sim, sim.seats[1], a :: any, ax, az)
		table.insert(mine, u)
		local bx, bz = spot(sim, x + 24, z + (i - (squads + 1) / 2) * 7)
		local v = MatchSim.spawnUnit(sim, sim.seats[2], b :: any, bx, bz)
		table.insert(theirs, v)
	end
	-- both sides march at each other (as players send them)
	local ids1, ids2 = {}, {}
	for _, u in mine do
		table.insert(ids1, u.id)
	end
	for _, u in theirs do
		table.insert(ids2, u.id)
	end
	MatchSim.issueOrder(sim, 1, ids1, "MoveTo", { x = x + 24, z = z })
	MatchSim.issueOrder(sim, 2, ids2, "MoveTo", { x = x - 24, z = z })
	local function left(list)
		local hp, max = 0, 0
		for _, u in list do
			max += u.maxHp
			if u.alive then
				hp += u.hp
			end
		end
		return hp / max
	end
	for _ = 1, 1500 do
		MatchSim.step(sim)
		MatchSim.drainEvents(sim)
		if left(mine) <= 0 or left(theirs) <= 0 then
			break
		end
	end
	local l1, l2 = left(mine), left(theirs)
	return (if l1 > l2 then a elseif l2 > l1 then b else "draw"), l1, l2
end

local types = { "Guard", "Ranger", "Rider" }
for i, a in types do
	for j, b in types do
		if j > i then
			local winsA, winsB, restA, restB = 0, 0, 0, 0
			for r = 1, rounds do
				local w, l1, l2 = fight(a, b, 1000 + r)
				if w == a then
					winsA += 1
				elseif w == b then
					winsB += 1
				end
				restA += l1
				restB += l2
			end
			print(
				string.format(
					"%-6s vs %-6s  wins %d : %d   health left %3.0f%% : %3.0f%%",
					a,
					b,
					winsA,
					winsB,
					restA * 100 / rounds,
					restB * 100 / rounds
				)
			)
		end
	end
end
