--!nonstrict
-- Short training run. It runs the same MatchSim locally on the client, so the rules,
-- HUD, markers and taps are exactly those of a real match, but nothing is sent to the
-- server and nothing is rewarded. Opponents are idle training seats; construction and
-- training run faster (RulesConfig.tutorialSpeed).
--   s0 intro -> s1 train a worker -> s2 build a house -> s3 build barracks
--   -> s4 train soldiers -> s5 capture a beacon -> s6 a weak enemy squad attacks the
--   Town Hall -> s7 "To battle" / "Menu".
-- "Skip" is always available. Once the training was finished or skipped, `onSeen` tells the
-- server, which keeps it in the profile (the lobby is a new client session after every match).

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

TutorialRunner.seen = false -- this session (the profile remembers it across places)
TutorialRunner.onSeen = nil :: (() -> ())? -- set by the bootstrap: report it to the server

local function markSeen()
	if not TutorialRunner.seen then
		TutorialRunner.seen = true
		if TutorialRunner.onSeen then
			TutorialRunner.onSeen()
		end
	end
end
TutorialRunner.finished = nil :: ((string) -> ())? -- set by the bootstrap: ("battle" | "menu")

local MY_SEAT = 1
local STEPS = 7 -- numbered steps s0..s6; s7 is the final panel
local FINAL = 7
local ENEMY_TIMEOUT = 60 -- seconds for step 6
local START_GOLD = 400
local START_WOOD = 500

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
	-- stage 8w: the training card and the last window on the kit's wood, drawn at the HUD's
	-- scale (the 1280 x 720 canvas fitted to the screen), so a big monitor shows them as big
	-- as the rest of the match screen
	local cream = Color3.fromRGB(250, 238, 214)
	local card = Ui.panel("kit_wood", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 118),
		Size = UDim2.fromOffset(620, 158),
		Parent = gui,
	}, 18)
	refs.card = card
	local cardScale = Ui.make("UIScale", { Parent = card }) :: UIScale
	refs.step = Ui.label({
		Name = "Step",
		Position = UDim2.fromOffset(18, 12),
		Size = UDim2.new(1, -150, 0, 20),
		TextSize = 15,
		TextColor3 = Ui.colors.accent,
		FontFace = Ui.fontTitle,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	Ui.outline(refs.step, nil, 1.2)
	refs.text = Ui.label({
		Name = "Text",
		Position = UDim2.fromOffset(18, 36),
		Size = UDim2.new(1, -164, 1, -50),
		TextSize = 17,
		FontFace = Ui.fontBold,
		TextColor3 = cream,
		TextWrapped = true,
		TextScaled = true, -- the long steps shrink a little instead of running out of the card
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = card,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 17, MinTextSize = 11, Parent = refs.text })
	Ui.outline(refs.text, nil, 1)
	refs.next = Ui.kitButton("gold", {
		Name = "Next",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -14, 1, -12),
		Size = UDim2.fromOffset(120, 50),
		TextSize = 18,
		Parent = card,
	}, 12)
	refs.skip = Ui.kitButton("wood", {
		Name = "Skip",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 12),
		Size = UDim2.fromOffset(120, 36),
		TextSize = 14,
		Parent = card,
	}, 10)

	local final = Ui.panel("kit_wood", {
		Name = "Final",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(480, 270),
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	}, 22)
	refs.final = final
	local finalScale = Ui.make("UIScale", { Parent = final }) :: UIScale
	refs.finalTitle = Ui.label({
		Position = UDim2.fromOffset(20, 18),
		Size = UDim2.new(1, -40, 0, 36),
		FontFace = Ui.fontTitle,
		TextSize = 28,
		TextColor3 = cream,
		ZIndex = 21,
		Parent = final,
	})
	Ui.outline(refs.finalTitle, nil, 2)
	refs.finalText = Ui.label({
		Position = UDim2.fromOffset(24, 60),
		Size = UDim2.new(1, -48, 1, -150),
		TextSize = 17,
		FontFace = Ui.fontBold,
		TextColor3 = cream,
		TextWrapped = true,
		TextScaled = true,
		ZIndex = 21,
		Parent = final,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 17, MinTextSize = 11, Parent = refs.finalText })
	Ui.outline(refs.finalText, nil, 1)
	refs.battle = Ui.kitButton("gold", {
		Position = UDim2.new(0, 20, 1, -82),
		Size = UDim2.new(0.6, -26, 0, 62),
		TextSize = 22,
		ZIndex = 21,
		Parent = final,
	}, 14)
	refs.menu = Ui.kitButton("wood", {
		Position = UDim2.new(0.6, 6, 1, -82),
		Size = UDim2.new(0.4, -26, 0, 62),
		TextSize = 18,
		ZIndex = 21,
		Parent = final,
	}, 14)

	-- the HUD's zoom: min(w / 1280, h / 540) from 0.5 to 3
	local function fit()
		local size = gui.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		local zoom = math.clamp(math.min(size.X / 1280, size.Y / 540), 0.5, 3)
		cardScale.Scale = zoom
		finalScale.Scale = zoom
		card.Position = UDim2.new(0.5, 0, 0, math.floor(118 * zoom))
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()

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
	local C2S = ClientNet.C2S
	if name == C2S.IssueOrder then
		local ok, err = MatchSim.issueOrder(sim, MY_SEAT, payload.squadIds or {}, payload.kind, {
			id = payload.targetId,
			x = payload.x,
			z = payload.z,
			building = payload.buildingId,
			camp = payload.campId,
			queued = payload.queued == true,
		})
		return { ok = ok, err = err }
	elseif name == C2S.Build then
		local ok, err, id = MatchSim.build(sim, MY_SEAT, payload.btype, payload.cx, payload.cz, payload.requestId)
		return { ok = ok, err = err, buildingId = id }
	elseif name == C2S.Train then
		local ok, err = MatchSim.train(sim, MY_SEAT, payload.buildingId, payload.kind, payload.requestId)
		return { ok = ok, err = err }
	elseif name == C2S.CancelTrain then
		local ok, err = MatchSim.cancelTrain(sim, MY_SEAT, payload.buildingId)
		return { ok = ok, err = err }
	elseif name == C2S.SetRally then
		local ok, err = MatchSim.setRally(sim, MY_SEAT, payload.buildingId, payload.x, payload.z)
		return { ok = ok, err = err }
	elseif name == C2S.Research then
		local ok, err = MatchSim.research(sim, MY_SEAT, payload.buildingId, payload.research, payload.requestId)
		return { ok = ok, err = err }
	elseif name == C2S.Repair then
		local ok, err = MatchSim.setRepair(sim, MY_SEAT, payload.buildingId, payload.on)
		return { ok = ok, err = err }
	elseif name == C2S.Upgrade then
		local ok, err = MatchSim.upgrade(sim, MY_SEAT, payload.buildingId or payload.beaconId, payload.requestId)
		return { ok = ok, err = err }
	elseif name == C2S.SetGoldWorkers then
		local ok, err = MatchSim.setGoldWorkers(sim, MY_SEAT, payload.count)
		return { ok = ok, err = err }
	elseif name == C2S.HeroAuto then
		local ok, err = MatchSim.setHeroAuto(sim, MY_SEAT, payload.on)
		return { ok = ok, err = err }
	end
	return { ok = false, err = "badRequest" }
end

-- The local avatar freezes while the hero is down and rises again at home.
local function heroEvent(event)
	if event.seat ~= MY_SEAT then
		return
	end
	local character = player().Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if event.kind == "heroDeath" and humanoid then
		humanoid.WalkSpeed = 0
	elseif event.kind == "heroRespawn" and character then
		local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
		local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
		local pos = Vector3.new(base.x + fx * 18, 4, base.z + fz * 18)
		character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
		MatchSim.setCommander(sim, MY_SEAT, pos.X, pos.Z)
		if humanoid then
			humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
		end
	end
end

local function publish()
	MatchStore.applyState(MatchSim.toNetState(sim))
	local events = MatchSim.drainEvents(sim)
	for _, event in events do
		if event.kind == "heroDeath" or event.kind == "heroRespawn" then
			heroEvent(event)
		end
	end
	if #events > 0 then
		MatchStore.applyEvents(events)
	end
end

-- Steps -----------------------------------------------------------------------------------------

local function nearestEnemySeat(): number
	local beacon = MapConfig.node(targetBeacon)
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

-- A weakened training squad appears near the captured beacon and attacks my Town Hall.
local function sendEnemy()
	local seatId = nearestEnemySeat()
	local enemy = nil
	for _, unit in sim.units do
		if unit.seat == seatId and unit.alive then
			enemy = unit
			break
		end
	end
	local hall = nil
	for _, b in sim.buildings do
		if b.seat == MY_SEAT and b.btype == "TownHall" and b.alive then
			hall = b
		end
	end
	if not enemy or not hall then
		return
	end
	local node = MapConfig.node(targetBeacon)
	-- Halfway between the beacon and the camp: close enough to arrive quickly.
	enemy.x = (node.x + hall.x) / 2
	enemy.z = (node.z + hall.z) / 2
	enemy.path = {}
	enemy.hp = math.min(enemy.hp, 70)
	enemySquadId = enemy.id
	MatchSim.issueOrder(sim, seatId, { enemy.id }, "Attack", { building = hall.id })
end

local function anyBuilt(btype: string): boolean
	for _, b in sim.buildings do
		if b.seat == MY_SEAT and b.btype == btype and b.alive then
			return true
		end
	end
	return false
end

function TutorialRunner.goTo(newStep: number)
	step = newStep
	stepStartedAt = os.clock()
	BeaconView.highlight(nil)
	local seat = sim.seats[MY_SEAT]
	-- Never get stuck for lack of resources in the lesson.
	seat.gold = math.max(seat.gold, 200)
	seat.wood = math.max(seat.wood, 250)
	if step == 2 and anyBuilt("House") then
		TutorialRunner.goTo(3)
	elseif step == 3 and anyBuilt("Barracks") then
		TutorialRunner.goTo(4)
	elseif step == 5 then
		BeaconView.highlight(targetBeacon)
	elseif step == 6 then
		sendEnemy()
		if not enemySquadId then
			TutorialRunner.goTo(FINAL)
		end
	elseif step == FINAL then
		markSeen()
	end
end

local function onEvents(events)
	if not sim then
		return
	end
	for _, event in events do
		if step == 5 and event.kind == "capture" and event.seat == MY_SEAT then
			targetBeacon = event.node or targetBeacon
			TutorialRunner.goTo(6)
		elseif step == 6 and event.kind == "death" and event.a == enemySquadId then
			TutorialRunner.goTo(FINAL)
		end
	end
end

local function onStep()
	local character = rootPart()
	if character then
		local look = character.CFrame.LookVector
		MatchSim.setCommander(sim, MY_SEAT, character.Position.X, character.Position.Z, look.X, look.Z)
	end
	MatchSim.step(sim)
	publish()
	if step == 6 and os.clock() - stepStartedAt > ENEMY_TIMEOUT then
		TutorialRunner.goTo(FINAL)
	end
	if sim.phase ~= "Running" and step < FINAL then
		TutorialRunner.goTo(FINAL)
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
		-- dummies: no heroes, so the lesson stays calm
		table.insert(
			seats,
			{ mode = "Bot", userId = nil, name = Lang.t("tutorial.dummy"), side = seatId, hero = false }
		)
	end
	sim = MatchSim.new({ matchId = "tutorial-" .. ClientNet.newRequestId(), seed = 1, seats = seats })
	sim.speed = RulesConfig.tutorialSpeed
	sim.cargoCount = #RulesConfig.cargoSpawnTicks -- no cargo in the first lesson
	sim.seats[MY_SEAT].gold = START_GOLD
	sim.seats[MY_SEAT].wood = START_WOOD
	targetBeacon = "O_NE"
	enemySquadId = nil

	Controller.localBackend = backend
	MatchStore.applySnapshot({
		matchId = sim.matchId,
		protocol = 2,
		rulesVersion = RulesConfig.rulesVersion,
		seed = sim.seed,
		yourSeat = MY_SEAT,
		countdownEndsAt = Workspace:GetServerTimeNow() - 1,
		timeScale = 1,
		humansAtStart = 1,
		tutorial = true,
		goneTrees = {},
		state = MatchSim.toNetState(sim),
	})
	CameraController.setSeat(MY_SEAT)

	-- Put the commander into the northern camp.
	local character = you.Character
	if character then
		local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
		local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
		local pos = Vector3.new(base.x + fx * 18, 4, base.z + fz * 18)
		character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
	end
	CameraController.recenter()

	table.insert(connections, MatchStore.eventsReceived:connect(onEvents))
	table.insert(
		connections,
		Controller.trainAccepted:connect(function(kind)
			if step == 1 and kind == "Worker" then
				TutorialRunner.goTo(2)
			elseif step == 4 and kind ~= "Worker" then
				TutorialRunner.goTo(5)
			end
		end)
	)
	table.insert(
		connections,
		Controller.buildAccepted:connect(function(btype)
			if step == 2 and btype == "House" then
				TutorialRunner.goTo(3)
			elseif step == 3 and btype == "Barracks" then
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
	markSeen()
	sim = nil
	step = -1
	local character = player().Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
	end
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
	local final = step >= FINAL
	refs.card.Visible = not final
	refs.final.Visible = final
	refs.skip.Text = Lang.t("tutorial.skip")
	if final then
		refs.finalTitle.Text = Lang.t("tutorial.title")
		refs.finalText.Text = Lang.t("tutorial.s" .. FINAL)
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
