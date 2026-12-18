--!strict
-- Mechanics probe (stage 9b): plays full bot matches and looks for squads and workers that
-- stand still when they should move or fight: stuck on the way, fighting without a blow,
-- carrying nothing for long. Prints each case with where it happened and a summary.
--   lune run tests/probe.luau [map] [matches] [mode]
-- map: valley (default), isthmus, frost; mode: quick_ffa (default), ranked_duel, quick_2v2.

local Types = require("../src/shared/Types")
local RulesConfig = require("../src/shared/RulesConfig")
local MatchSim = require("../src/shared/Sim/MatchSim")
local BotBrain = require("../src/shared/Sim/BotBrain")

local args: { string } = { ... }
local okProcess, process = pcall(require, "@lune/process")
if okProcess and type(process) == "table" and type((process :: any).args) == "table" then
	args = (process :: any).args
end
local mapArg = args[1]
local matches = tonumber(args[2]) or 2
local mode = args[3] or (if mapArg == "isthmus" then "ranked_duel" else "quick_ffa")
local seatCount = if mode == "ranked_duel" then 2 else 4
-- "orders": seat 1 also gets a player's orders every 20 s: all its squads to a random point
-- (through woods, over the river), as a hand on the mouse would; its bot plays on as well
local orders = args[4] == "orders"
local MapConfig = require("../src/shared/MapConfig")

local WINDOW = 50 -- ticks (5 s) without progress counts as stuck
local cases: { [string]: number } = {}
local shown: { [string]: number } = {}

local function report(kind: string, text: string)
	cases[kind] = (cases[kind] or 0) + 1
	shown[kind] = (shown[kind] or 0) + 1
	if shown[kind] <= 6 then
		print(kind, text)
	end
end

local totalIdle, totalWorkerTicks = 0, 0
for m = 1, matches do
	local seed = m * 104729 + 17
	local list: { Types.SeatInit } = {}
	for i = 1, seatCount do
		table.insert(list, { mode = "Bot", userId = nil, name = "Seat " .. i, side = i })
	end
	local sim = MatchSim.new({ matchId = "probe-" .. m, seed = seed, seats = list, mode = mode, map = mapArg })
	local brains = {}
	for i = 1, seatCount do
		brains[i] = BotBrain.new(i, RulesConfig.botStyles[(i + m) % 3 + 1] :: any, seed, 0, "Soldier" :: any)
	end
	-- per id: the place and tick progress was last seen
	local squadMark: { [number]: { x: number, z: number, tick: number, flagged: boolean } } = {}
	local workerMark: { [number]: { x: number, z: number, tick: number, flagged: boolean } } = {}
	local lastBlow: { [number]: number } = {}
	local goalMark: { [number]: { d: number, tick: number, gx: number, gz: number, flagged: boolean } } = {}
	local idleSince: { [number]: number } = {}
	while sim.phase == "Running" do
		for i = 1, seatCount do
			BotBrain.think(brains[i], sim)
		end
		if orders and sim.tick % 200 == 100 then
			local ids = {}
			for _, u in sim.units do
				if u.alive and u.seat == 1 then
					table.insert(ids, u.id)
				end
			end
			if #ids > 0 then
				local h = MapConfig.halfSize * 0.85
				local x = (((sim.tick * 7919) % 1000) / 1000 * 2 - 1) * h
				local z = (((sim.tick * 104723) % 1000) / 1000 * 2 - 1) * h
				local ok, why = MatchSim.issueOrder(sim, 1, ids, "MoveTo", { x = x, z = z })
				if not ok then
					report("order-refused", tostring(why))
				else
					cases.ordersGiven = (cases.ordersGiven or 0) + 1
				end
			end
		end
		MatchSim.step(sim)
		for _, event in MatchSim.drainEvents(sim) do
			if (event.kind == "attack" or event.kind == "hitBuilding") and event.a then
				lastBlow[event.a] = sim.tick
			end
		end
		local t = sim.tick
		for _, u in sim.units do
			if u.alive then
				local mark = squadMark[u.id]
				local moved = mark and ((u.x - mark.x) ^ 2 + (u.z - mark.z) ^ 2) > 1
				local blow = lastBlow[u.id] and t - lastBlow[u.id] < WINDOW
				local wants = (u.mode ~= "Hold" and not u.arrived) or u.engage ~= nil
				-- walking but not getting closer to the goal (circling, pushed back and forth)
				local d = math.sqrt((u.x - u.goalX) ^ 2 + (u.z - u.goalZ) ^ 2)
				local g = goalMark[u.id]
				local walking = u.mode ~= "Hold" and not u.arrived and u.engage == nil and d > 8
				if not walking or not g or g.gx ~= u.goalX or g.gz ~= u.goalZ or d < g.d - 4 then
					goalMark[u.id] = { d = d, tick = t, gx = u.goalX, gz = u.goalZ, flagged = false }
				elseif t - g.tick >= 2 * WINDOW and not g.flagged then
					g.flagged = true
					report(
						"squad-no-progress",
						string.format(
							"m%d t%d #%d %s seat%d mode=%s tag=%s at (%.0f,%.0f) goal (%.0f,%.0f) d=%.0f path=%d",
							m,
							t,
							u.id,
							u.unitType,
							u.seat,
							u.mode,
							u.targetTag,
							u.x,
							u.z,
							u.goalX,
							u.goalZ,
							d,
							#u.path
						)
					)
				end
				if not mark or moved or blow or not wants then
					squadMark[u.id] = { x = u.x, z = u.z, tick = t, flagged = false }
				elseif t - mark.tick >= WINDOW and not mark.flagged then
					mark.flagged = true
					local kind = if u.engage then "fight-no-blow" else "squad-stuck"
					report(
						kind,
						string.format(
							"m%d t%d #%d %s seat%d mode=%s tag=%s at (%.0f,%.0f) goal (%.0f,%.0f) path=%d engage=%s",
							m,
							t,
							u.id,
							u.unitType,
							u.seat,
							u.mode,
							u.targetTag,
							u.x,
							u.z,
							u.goalX,
							u.goalZ,
							#u.path,
							tostring(u.engage)
						)
					)
				end
			end
		end
		for _, w in sim.workers do
			if w.alive then
				totalWorkerTicks += 1
				if w.state == "Idle" then
					totalIdle += 1
					idleSince[w.id] = idleSince[w.id] or t
					if t - idleSince[w.id] == 300 then
						report(
							"worker-idle-30s",
							string.format("m%d t%d #%d seat%d at (%.0f,%.0f)", m, t, w.id, w.seat, w.x, w.z)
						)
					end
				else
					idleSince[w.id] = nil
				end
				local mark = workerMark[w.id]
				local moved = mark and ((w.x - mark.x) ^ 2 + (w.z - mark.z) ^ 2) > 1
				local walking = w.state == "ToRes" or w.state == "ToDrop"
				if not mark or moved or not walking or w.fleeUntil > t then
					workerMark[w.id] = { x = w.x, z = w.z, tick = t, flagged = false }
				elseif t - mark.tick >= WINDOW and not mark.flagged then
					mark.flagged = true
					report(
						"worker-stuck",
						string.format(
							"m%d t%d #%d seat%d %s job=%s at (%.0f,%.0f) path=%d",
							m,
							t,
							w.id,
							w.seat,
							w.state,
							tostring(w.job),
							w.x,
							w.z,
							#w.path
						)
					)
				end
			end
		end
	end
	print(string.format("match %d: %d ticks", m, sim.tick))
end
print("--- summary")
for kind, n in cases do
	print(kind, n)
end
print(string.format("worker idle share %.3f%%", totalIdle * 100 / math.max(1, totalWorkerTicks)))
