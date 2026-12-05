--!nonstrict
-- Short training run (stage 2). It runs the same MatchSim locally on the client, so the
-- rules, HUD, markers and taps are exactly those of a real match, but nothing is sent to
-- the server and nothing is rewarded. Opponents are idle training seats.
--   s0 intro -> s1 order to a beacon -> s2 capture it -> s3 recruit rangers
--   -> s4 a weak enemy squad marches on your beacon -> s5 "To battle" / "Menu".
-- "Skip" is always available. The "seen" flag lives for the session only; it moves to the
-- player profile together with progression (stage 4).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local MatchSim = require(Shared:WaitForChild("Sim"):WaitForChild("MatchSim"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local BeaconView = require(script.Parent.BeaconView)

local TutorialRunner = {}

TutorialRunner.seen = false -- this session
TutorialRunner.finished = nil :: ((string) -> ())? -- set by the bootstrap: ("battle" | "menu")

local MY_SEAT = 1
local STEPS = 5 -- numbered steps s0..s4; s5 is the final panel
local ENEMY_TIMEOUT = 45 -- seconds for step 4
local SUPPLIES = 40

local gui: ScreenGui
local refs = {}
local sim = nil
local step = -1
local stepStartedAt = 0
local accumulator = 0
local heartbeat: RBXScriptConnection? = nil
local connections = {}
local targetBeacon = "O_NE"
local enemySquadId: number? = nil

local function player(): Player
	return Players.LocalPlayer
end

local function rootPart(): BasePart?
	local character = player().Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- UI ------------------------------------------------------------------------------------------

local function build()
	gui = Ui.screen("FB_Tutorial", 7, player():WaitForChild("PlayerGui"))
	gui.Enabled = false
	local card = Ui.make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 64),
		Size = UDim2.fromOffset(460, 96),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.08,
		Parent = gui,
	}, { Ui.corner(14), Ui.padding(10) })
	Ui.make("UISizeConstraint", { MaxSize = Vector2.new(460, 140), Parent = card })
	local accent = Ui.stroke(Ui.colors.accent, 2, 0.1)
	accent.Parent = card
	refs.card = card
	refs.step = Ui.label({
		Size = UDim2.new(1, -110, 0, 18),
		TextSize = 13,
		TextColor3 = Ui.colors.accent,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	refs.text = Ui.label({
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, -110, 1, -20),
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = card,
	})
	refs.next = Ui.button({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, 0),
		Size = UDim2.fromOffset(100, 48),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 16,
		Parent = card,
	})
	refs.skip = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(100, 36),
		TextSize = 14,
		Parent = card,
	})

	local final = Ui.make("Frame", {
		Name = "Final",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(440, 250),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.03,
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(18) })
	refs.final = final
	refs.finalTitle = Ui.label({
		Size = UDim2.new(1, 0, 0, 34),
		FontFace = Ui.fontBold,
		TextSize = 26,
		ZIndex = 21,
		Parent = final,
	})
	refs.finalText = Ui.label({
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 1, -110),
		TextSize = 16,
		ZIndex = 21,
		Parent = final,
	})
	refs.battle = Ui.button({
		Position = UDim2.new(0, 0, 1, -60),
		Size = UDim2.new(0.6, -6, 0, 60),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 22,
		ZIndex = 21,
		Parent = final,
	})
	refs.menu = Ui.button({
		Position = UDim2.new(0.6, 6, 1, -60),
		Size = UDim2.new(0.4, -6, 0, 60),
		TextSize = 18,
		ZIndex = 21,
		Parent = final,
	})

	refs.next.Activated:Connect(function()
		if step == 0 then
			TutorialRunner.goTo(1)
		end
	end)
	refs.skip.Activated:Connect(function()
		TutorialRunner.stop("menu")
	end)
	refs.battle.Activated:Connect(function()
		TutorialRunner.stop("battle")
	end)
	refs.menu.Activated:Connect(function()
		TutorialRunner.stop("menu")
	end)
end

-- Local backend ---------------------------------------------------------------------------------

local function backend(name: string, payload)
	if not sim then
		return { ok = false, err = "phase" }
	end
	if name == ClientNet.C2S.IssueOrder then
		local ok, err = MatchSim.issueOrder(sim, MY_SEAT, payload.squadIds or {}, payload.kind, payload.targetId)
		return { ok = ok, err = err }
	elseif name == ClientNet.C2S.Recruit then
		local ok, err = MatchSim.recruit(sim, MY_SEAT, payload.unitType, payload.requestId)
		return { ok = ok, err = err }
	end
	return { ok = false, err = "badRequest" }
end

local function publish()
	MatchStore.applyState(MatchSim.toNetState(sim))
	local events = MatchSim.drainEvents(sim)
	if #events > 0 then
		MatchStore.eventsReceived:fire(events)
	end
end

-- Steps -----------------------------------------------------------------------------------------

local function nearestEnemySeat(beaconId: string): number
	local beacon = MapConfig.node(beaconId)
	local best, bestD = 2, math.huge
	for seatId = 2, 4 do
		local base = MapConfig.node(MapConfig.baseIdBySeat[seatId])
		local d = (base.x - beacon.x) ^ 2 + (base.z - beacon.z) ^ 2
		if d < bestD then
			best, bestD = seatId, d
		end
	end
	return best
end

local function sendEnemy()
	local seatId = nearestEnemySeat(targetBeacon)
	local enemy = nil
	for _, squad in sim.squads do
		if squad.seat == seatId then
			enemy = squad
			break
		end
	end
	if not enemy then
		return
	end
	-- A weakened training squad: it loses to two squads, never a fair fight.
	enemy.hp = math.min(enemy.hp, 90)
	enemySquadId = enemy.id
	MatchSim.issueOrder(sim, seatId, { enemy.id }, "MoveTo", targetBeacon)
end

function TutorialRunner.goTo(newStep: number)
	step = newStep
	stepStartedAt = os.clock()
	BeaconView.highlight(nil)
	if step == 1 or step == 2 then
		BeaconView.highlight(targetBeacon)
	elseif step == 3 then
		local seat = sim.seats[MY_SEAT]
		seat.supplies = math.max(seat.supplies, RulesConfig.units.Ranger.cost + 4)
		if seat.recruit or MatchSim.forceCount(sim, MY_SEAT) >= 2 then
			-- Already recruited on their own: go straight to the fight.
			TutorialRunner.goTo(4)
		end
	elseif step == 4 then
		sendEnemy()
		BeaconView.highlight(targetBeacon)
	elseif step == 5 then
		TutorialRunner.seen = true
	end
end

local function onEvents(events)
	if not sim then
		return
	end
	for _, event in events do
		if step == 2 and event.kind == "capture" and event.seat == MY_SEAT then
			targetBeacon = event.node or targetBeacon
			TutorialRunner.goTo(3)
		elseif step == 4 and event.kind == "death" and event.a == enemySquadId then
			TutorialRunner.goTo(5)
		end
	end
end

local function onStep()
	local character = rootPart()
	if character then
		MatchSim.setCommander(sim, MY_SEAT, character.Position.X, character.Position.Z)
	end
	MatchSim.step(sim)
	publish()
	if step == 4 and os.clock() - stepStartedAt > ENEMY_TIMEOUT then
		TutorialRunner.goTo(5)
	end
	if sim.phase ~= "Running" and step < 5 then
		TutorialRunner.goTo(5)
	end
end

-- Lifecycle ---------------------------------------------------------------------------------------

function TutorialRunner.isRunning(): boolean
	return sim ~= nil
end

function TutorialRunner.begin()
	if sim then
		return
	end
	MatchStore.enterLocal()
	local you = player()
	local seats = {
		{ mode = "Human", userId = you.UserId, name = you.DisplayName, side = 1 },
	}
	for seatId = 2, 4 do
		table.insert(seats, { mode = "Bot", userId = nil, name = Lang.t("tutorial.dummy"), side = seatId })
	end
	sim = MatchSim.new({ matchId = "tutorial-" .. ClientNet.newRequestId(), seed = 1, seats = seats })
	sim.recruitTicks = RulesConfig.tutorialRecruitTicks
	sim.cargoCount = #RulesConfig.cargoSpawnTicks -- no cargo in the first lesson
	for _, seat in sim.seats do
		seat.recoveryUsed = true -- no free reinforcements for anyone
	end
	sim.seats[MY_SEAT].supplies = SUPPLIES
	targetBeacon = "O_NE"
	enemySquadId = nil

	Controller.localBackend = backend
	MatchStore.applySnapshot({
		matchId = sim.matchId,
		protocol = 1,
		rulesVersion = RulesConfig.rulesVersion,
		yourSeat = MY_SEAT,
		countdownEndsAt = Workspace:GetServerTimeNow() - 1,
		timeScale = 1,
		humansAtStart = 1,
		tutorial = true,
		state = MatchSim.toNetState(sim),
	})
	CameraController.setSeat(MY_SEAT)

	-- Put the commander into the northern camp.
	local character = you.Character
	if character then
		local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
		local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
		local pos = Vector3.new(base.x + fx * 4, 4, base.z + fz * 4)
		character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
	end
	CameraController.recenter()

	table.insert(connections, MatchStore.eventsReceived:connect(onEvents))
	table.insert(
		connections,
		Controller.orderAccepted:connect(function(kind, targetId)
			-- The center is locked at the start, so only a side beacon completes the step.
			local sideBeacon = targetId ~= nil and MapConfig.isBeacon(targetId) and targetId ~= "C"
			if step <= 1 and step >= 0 and kind == "MoveTo" and sideBeacon then
				targetBeacon = targetId
				TutorialRunner.goTo(2)
			end
		end)
	)
	table.insert(
		connections,
		Controller.recruitAccepted:connect(function()
			if step == 3 then
				TutorialRunner.goTo(4)
			end
		end)
	)

	accumulator = 0
	heartbeat = RunService.Heartbeat:Connect(function(dt)
		if not sim then
			return
		end
		accumulator = math.min(accumulator + dt, RulesConfig.tickSeconds * 5)
		while accumulator >= RulesConfig.tickSeconds and sim do
			accumulator -= RulesConfig.tickSeconds
			onStep()
		end
	end)
	gui.Enabled = true
	TutorialRunner.goTo(0)
end

function TutorialRunner.stop(outcome: string)
	if not sim then
		return
	end
	TutorialRunner.seen = true
	sim = nil
	step = -1
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	for _, connection in connections do
		connection:disconnect()
	end
	connections = {}
	Controller.localBackend = nil
	BeaconView.highlight(nil)
	gui.Enabled = false
	MatchStore.leaveLocal()
	if TutorialRunner.finished then
		TutorialRunner.finished(outcome)
	end
end

function TutorialRunner.update()
	if not sim then
		return
	end
	local final = step >= 5
	refs.card.Visible = not final
	refs.final.Visible = final
	refs.skip.Text = Lang.t("tutorial.skip")
	if final then
		refs.finalTitle.Text = Lang.t("tutorial.title")
		refs.finalText.Text = Lang.t("tutorial.s5")
		refs.battle.Text = Lang.t("tutorial.fight")
		refs.menu.Text = Lang.t("tutorial.menu")
		return
	end
	refs.step.Text = Lang.t("tutorial.title") .. " · " .. Lang.t("tutorial.step", step + 1, STEPS)
	refs.text.Text = Lang.t("tutorial.s" .. step)
	refs.next.Visible = step == 0
	refs.next.Text = Lang.t("tutorial.next")
end

function TutorialRunner.init()
	build()
end

return TutorialRunner
