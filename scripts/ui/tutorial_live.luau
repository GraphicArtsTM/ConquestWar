--!nocheck
-- Plays the training through headless (stage 9h): lune run scripts/ui/tutorial_live.luau [lang] [slow]
-- A scripted player does what each lesson asks (looks around, trains, builds, selects, leads
-- the general to the flag, marches, beats the scout, captures and fortifies, clears the camp,
-- builds a tower, beats off the raid, repairs, razes the enemy tower) while the
-- TutorialRunner runs its own local match in the sandbox. Prints each lesson with the seconds
-- it took and exits with an error if a lesson stalls, the "Next" button had to be used, or a
-- view threw.

local process = require("@lune/process")

local Sandbox = require("./sandbox")
Sandbox.mountProject(process.cwd)
Sandbox.mountServer(process.cwd)
local env = Sandbox.env
local Vector3 = env.Vector3
local CFrame = env.CFrame

local lang = process.args[1] or "en"
-- "slow": the player dawdles on every lesson (the general, on his own meanwhile, must not take
-- the lesson's beacon: stage 9s)
local slow = process.args[2] == "slow"
local Lang = Sandbox.require("Common.Lang")
if Lang.set then
	Lang.set(lang)
end

local Placement = Sandbox.require("Shared.Sim.Placement")
local Tutorial = Sandbox.require("Shared.Tutorial")
local MatchStore = Sandbox.require("Arena.MatchStore")
local Controller = Sandbox.require("Arena.Controller")
local HeroControl = Sandbox.require("Arena.HeroControl")
local Runner = Sandbox.require("Arena.TutorialRunner")

local errors = {}
local function try(name: string, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		table.insert(errors, name .. ": " .. tostring(err))
		if #errors <= 5 then
			print("ERROR " .. name .. ": " .. tostring(err))
		end
	end
end

-- the views a real client runs during the lesson, where they load in the sandbox
local views = {}
for _, name in { "SquadView", "BuildingView", "Fx", "Hud" } do
	local ok, view = pcall(Sandbox.require, "Arena." .. name)
	if ok and type(view) == "table" then
		if view.start then
			try(name .. ".start", view.start)
		end
		views[name] = view
	end
end

-- an avatar for the general: the runner reads its root part
local player = Sandbox.services.Players.LocalPlayer
local character = env.Instance.new("Model")
character.Name = player.Name
local root = env.Instance.new("Part")
root.Name = "HumanoidRootPart"
root.Size = Vector3.new(2, 2, 1)
root.CFrame = CFrame.new(0, 4, 0)
root.Parent = character
local humanoid = env.Instance.new("Humanoid")
humanoid.Parent = character
character.PrimaryPart = root
character.Parent = env.workspace
player.Character = character

Runner.init()
Runner.finished = function(outcome)
	print("finished: " .. tostring(outcome))
end
try("TutorialRunner.begin", Runner.begin)

local gui = Sandbox.playerGui:FindFirstChild("FB_Tutorial")
local card = gui:FindFirstChild("Card", true)
local nextButton = card:FindFirstChild("Next", true)

local function stepIndex(): number
	-- the runner's lesson, read off the card's title
	if not card.Visible then
		return Tutorial.count + 1
	end
	local title = card:FindFirstChild("Title", true).Text
	for i, step in Tutorial.steps do
		if title == Lang.t("tutorial." .. step.id .. ".title") then
			return i
		end
	end
	return 0
end

local function hall()
	return MatchStore.myTownHall()
end

local function buildNear(btype: string)
	local h = hall()
	if not h then
		return
	end
	local hx, hz = MatchStore.buildingCenter(h)
	local cx, cz =
		Placement.findSpot(MatchStore.world, MatchStore.state.buildings, MatchStore.mySeat(), btype, hx, hz, 14)
	if cx then
		Controller.build(btype, cx, cz)
	end
end

local function nearestCamp(): number?
	local hx, hz = MatchStore.buildingCenter(hall())
	local best, bestD = nil, math.huge
	for _, camp in MatchStore.state.camps or {} do
		if camp.alive ~= false and (camp.hp or 1) > 0 then
			local d = (camp.x - hx) ^ 2 + (camp.z - hz) ^ 2
			if d < bestD then
				best, bestD = camp.id, d
			end
		end
	end
	return best
end

local function flag(): Vector3?
	local world = env.workspace:FindFirstChild("FB_Tutorial")
	local model = world and world:FindFirstChild("Flag")
	local pole = model and model:FindFirstChild("Pole")
	return pole and pole.Position
end

-- the beacon the lesson lights up (BeaconView keeps it)
local BeaconView = Sandbox.require("Arena.BeaconView")
local function highlighted(): string?
	if BeaconView.highlighted then
		return BeaconView.highlighted()
	end
	return nil
end

local DT = 0.1
local lessonCamp: number? = nil
local lastAct = -math.huge
local current, startedAt, usedNext = 0, 0, {}
local clock = 0
local stalled = nil
local finished = false

while clock < 1800 do
	Sandbox.advance(DT)
	clock += DT
	try("TutorialRunner.update", Runner.update)
	for name, view in views do
		if view.update then
			try(name .. ".update", view.update, DT)
		end
	end
	local i = stepIndex()
	if i ~= current then
		if current >= 1 and current <= Tutorial.count then
			print(
				string.format(
					"  %-9s %5.1f s  squads %d",
					Tutorial.steps[current].id,
					clock - startedAt,
					#MatchStore.mySquads()
				)
			)
		end
		current, startedAt, lastAct = i, clock, -math.huge
		if i > Tutorial.count then
			finished = true
			break
		end
	end
	local step = Tutorial.steps[i]
	if
		process.env.TUT_ARMY
		and step
		and (step.id == "camp" or step.id == "tower" or step.id == "repair")
		and math.floor(clock * 10) % 40 == 0
	then
		local line = {}
		for _, sq in MatchStore.mySquads() do
			local x, z = MatchStore.squadPose(sq.id)
			table.insert(
				line,
				string.format("%s(%.0f,%.0f) hp%.0f %s", sq.unitType or "?", x, z, sq.hp or -1, tostring(sq.mode))
			)
		end
		local camps = {}
		for _, camp in MatchStore.state.camps or {} do
			table.insert(
				camps,
				string.format("camp(%.0f,%.0f) hp%s alive=%s", camp.x, camp.z, tostring(camp.hp), tostring(camp.alive))
			)
		end
		print(
			string.format(
				"    [%s t=%.0f] %s || %s",
				step.id,
				clock - startedAt,
				table.concat(line, "; "),
				table.concat(camps, "; ")
			)
		)
	end
	-- a stalled lesson: the "Next" button shows (helpLevel 2); press it, but remember it
	if step and nextButton.Visible then
		table.insert(usedNext, step.id)
		nextButton.Activated:Fire()
	end
	if step and clock - startedAt > Tutorial.skipAfter + 30 then
		stalled = step.id
		break
	end
	-- the player acts on the lesson (every couple of seconds, like a person would)
	if step and clock - lastAct >= 2 and (not slow or clock - startedAt >= 25) then
		lastAct = clock
		local goal = step.goal
		if step.id == "look" then
			-- just watch: the lesson also counts seconds looked
		elseif goal == "train" then
			local h = hall()
			if h then
				local unit = step.unit or "Worker"
				if string.sub(unit, 1, 6) == "Worker" and #unit > 6 then
					Controller.train(h.id, "Worker", string.sub(unit, 7))
				else
					Controller.train(h.id, unit)
				end
			end
		elseif goal == "build" then
			if #MatchStore.myBuildings(step.btype) == 0 then
				buildNear(step.btype)
			end
		elseif goal == "army" then
			for _, b in MatchStore.myBuildings("Barracks") do
				Controller.train(b.id, "Guard")
			end
		elseif goal == "select" then
			Controller.selectAll()
		elseif goal == "manual" then
			if HeroControl.isAuto() then
				HeroControl.toggle()
			end
		elseif goal == "reach" then
			local at = flag()
			if at then
				-- walk a few studs a step towards the flag
				local p = root.Position
				local d = Vector3.new(at.X - p.X, 0, at.Z - p.Z)
				local stepBy = math.min(d.Magnitude, 16)
				if d.Magnitude > 0 then
					root.CFrame = CFrame.new(p + d.Unit * stepBy)
				end
			end
		elseif goal == "auto" then
			if not HeroControl.isAuto() then
				HeroControl.toggle()
			end
		elseif goal == "capture" then
			Controller.selectAll()
			local target = highlighted()
			-- the lesson's beacon is the one nearest the camp, never one far across the map
			if target then
				local MapConfig = Sandbox.require("Shared.MapConfig")
				local hx, hz = MatchStore.buildingCenter(hall())
				local node = MapConfig.node(target)
				local far = math.sqrt((node.x - hx) ^ 2 + (node.z - hz) ^ 2)
				for _, id in MapConfig.beaconIds do
					local other = MapConfig.node(id)
					local d = math.sqrt((other.x - hx) ^ 2 + (other.z - hz) ^ 2)
					if id ~= "C" and d < far - 1 then
						table.insert(errors, "the lesson's beacon " .. target .. " is not the nearest: " .. id)
						break
					end
				end
			end
			if target then
				Controller.orderTo(target)
			end
			if process.env.TUT_DEBUG then
				local MapConfig = Sandbox.require("Shared.MapConfig")
				local node = MapConfig.node(target or "O_NE")
				local b = MatchStore.beacon(target or "O_NE")
				local line = {}
				for _, sq in MatchStore.mySquads() do
					local x, z = MatchStore.squadPose(sq.id)
					table.insert(
						line,
						string.format("%s %.0f", sq.unitType or "?", math.sqrt((x - node.x) ^ 2 + (z - node.z) ^ 2))
					)
				end
				print(
					string.format(
						"  t=%.0f beacon %s %s p=%s sel=%d | %s",
						clock - startedAt,
						tostring(b and b.status),
						tostring(b and b.owner),
						tostring(b and b.progress),
						#Controller.selectedSquads(),
						table.concat(line, ", ")
					)
				)
			end
		elseif goal == "camp" then
			-- the camp the arrow showed first: not the next one once it falls
			Controller.selectAll()
			lessonCamp = lessonCamp or nearestCamp()
			if lessonCamp then
				Controller.orderAttackCamp(lessonCamp)
			end
		elseif goal == "defend" then
			Controller.selectAll()
		elseif goal == "gather" then
			-- stage 9s: march the army to the flag
			Controller.selectAll()
			local at = flag()
			if at then
				Controller.orderToPoint(at.X, at.Z)
			end
		elseif goal == "duel" then
			-- walk the general up to the scout (the lesson's marker stands over it)
			local anchor = env.workspace:FindFirstChild("FB_Tutorial")
			anchor = anchor and anchor:FindFirstChild("MarkerAnchor")
			if anchor then
				local p, at = root.Position, anchor.Position
				local d = Vector3.new(at.X - p.X, 0, at.Z - p.Z)
				if d.Magnitude > 3 then
					root.CFrame = CFrame.new(p + d.Unit * math.min(d.Magnitude - 3, 16))
				end
			end
		elseif goal == "fortify" then
			local target = highlighted()
			if target then
				Controller.upgrade(target)
			end
		elseif goal == "repair" then
			local h = hall()
			if h then
				Controller.setRepair(h.id, true)
			end
		elseif goal == "assault" then
			-- the enemy watchtower: the one enemy Tower on the map
			Controller.selectAll()
			for _, b in MatchStore.state.buildings do
				if b.btype == "Tower" and b.seat ~= MatchStore.mySeat() and b.alive ~= false then
					Controller.orderAttack(b.id)
					if process.env.TUT_DEBUG then
						local bx, bz = MatchStore.buildingCenter(b)
						local line = {}
						for _, sq in MatchStore.mySquads() do
							local x, z = MatchStore.squadPose(sq.id)
							table.insert(
								line,
								string.format(
									"%s %.0f hp%.0f %s",
									sq.unitType or "?",
									math.sqrt((x - bx) ^ 2 + (z - bz) ^ 2),
									sq.hp or -1,
									tostring(sq.mode)
								)
							)
						end
						print(
							string.format(
								"  t=%.0f tower hp %s at %.0f,%.0f | %s",
								clock - startedAt,
								tostring(b.hp),
								bx,
								bz,
								table.concat(line, ", ")
							)
						)
					end
					break
				end
			end
		end
	end
end

-- the reward window; the server is not here, so the request times out and says so
for _ = 1, 120 do
	Sandbox.advance(DT)
	try("TutorialRunner.update", Runner.update)
end
local final = gui:FindFirstChild("Final", true)
local status = final and final:FindFirstChild("Status", true)
print("final window: " .. tostring(final and final.Visible) .. " · " .. tostring(status and status.Text))
print(
	string.format(
		"lessons done: %s · next pressed: %s · errors: %d",
		tostring(finished),
		table.concat(usedNext, ", "),
		#errors
	)
)
if stalled then
	error("the lesson stalled: " .. stalled)
end
if not finished or #usedNext > 0 or #errors > 0 then
	error("the training did not play through cleanly")
end
