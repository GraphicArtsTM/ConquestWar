--!nonstrict
-- Client entry point for the arena slice. Wires the network, the match store and all
-- views, then renders every frame. The server is the only authority: nothing here
-- changes the match except by sending requests.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local StarterGui = game:GetService("StarterGui")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local NetCodec = require(Shared:WaitForChild("NetCodec"))
local Protocol = require(Shared:WaitForChild("Protocol"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Lang = require(Common:WaitForChild("Lang"))

local Arena = script.Parent
local ClientNet = require(Arena:WaitForChild("ClientNet"))

-- Script errors of this client go to the developer for the closed test (stage 8d): each
-- different error once, at most 30 a session. The server cuts player names out.
do
	local ScriptContext = game:GetService("ScriptContext")
	local sent, seen = 0, {}
	local reporting = false -- an error while reporting must not report itself again
	local function report(message: string, stack: string)
		local key = string.gsub(tostring(message), "%d+", "#")
		if reporting or sent >= 30 or seen[key] then
			return
		end
		seen[key] = true
		sent += 1
		reporting = true
		pcall(function()
			-- the remote may not exist on an older server: never wait for it here
			local remote = ReplicatedStorage:FindFirstChild(Protocol.folderName)
			if remote and remote:FindFirstChild(Protocol.C2S.ReportError) then
				ClientNet.send(Protocol.C2S.ReportError, {
					message = string.sub(tostring(message), 1, 600),
					stack = string.sub(stack or "", 1, 1000),
				})
			end
		end)
		reporting = false
	end
	ScriptContext.Error:Connect(report)
	ClientNet.onHandlerError = function(name: string, err: any)
		report("handler " .. name .. ": " .. tostring(err), "")
	end
end
local MatchStore = require(Arena:WaitForChild("MatchStore"))
local CameraController = require(Arena:WaitForChild("CameraController"))
local SquadView = require(Arena:WaitForChild("SquadView"))
local WorldView = require(Arena:WaitForChild("WorldView"))
local BuildingView = require(Arena:WaitForChild("BuildingView"))
local WorkerView = require(Arena:WaitForChild("WorkerView"))
local BuildMode = require(Arena:WaitForChild("BuildMode"))
local BeaconView = require(Arena:WaitForChild("BeaconView"))
local RouteView = require(Arena:WaitForChild("RouteView"))
local CargoView = require(Arena:WaitForChild("CargoView"))
local CampView = require(Arena:WaitForChild("CampView"))
local QueueView = require(Arena:WaitForChild("QueueView"))
local Fx = require(Arena:WaitForChild("Fx"))
local AttackMarks = require(Arena:WaitForChild("AttackMarks"))
local Weather = require(Arena:WaitForChild("Weather"))
local SettingsView = require(Arena:WaitForChild("SettingsView"))
local PartyView = require(Arena:WaitForChild("PartyView"))
local HeroView = require(Arena:WaitForChild("HeroView"))
local HeroControl = require(Arena:WaitForChild("HeroControl"))
local MapPanel = require(Arena:WaitForChild("MapPanel"))
local TutorialRunner = require(Arena:WaitForChild("TutorialRunner"))
local Controller = require(Arena:WaitForChild("Controller"))
local InputController = require(Arena:WaitForChild("InputController"))

-- The match has its own table of sides (top bar): the built-in player list would show only
-- the people on the server and so tell them from the bots (GDD section 6).
pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
end)
local Hud = require(Arena:WaitForChild("Hud"))
local SocialView = require(Arena:WaitForChild("SocialView"))
local MenuScreen = require(Arena:WaitForChild("MenuScreen"))
local CareerView = require(Arena:WaitForChild("CareerView"))
local ShopView = require(Arena:WaitForChild("ShopView"))
local ResultsScreen = require(Arena:WaitForChild("ResultsScreen"))
local Music = require(Arena:WaitForChild("Music"))
local Ambience = require(Arena:WaitForChild("Ambience"))

local S2C, C2S = ClientNet.S2C, ClientNet.C2S
local player = Players.LocalPlayer

-- A tap on the cargo marker: my own carrier is selected, otherwise send the army there.
local function onCargoTap()
	local carrier = CargoView.myCarrier()
	if carrier then
		Controller.selectSquad(carrier)
	else
		Controller.orderTo("CARGO")
	end
end

-- Clean the views between matches (server match <-> tutorial).
local function resetViews()
	SquadView.clear()
	BuildingView.clear()
	WorkerView.clear()
	Fx.clear()
	AttackMarks.clear()
	HeroView.clear()
	HeroControl.clear()
	RouteView.clear()
	MapPanel.clear()
	CampView.clear()
	QueueView.clear()
	Hud.reset()
	SocialView.reset()
	Controller.resetForMatch()
end

local function startTraining()
	if TutorialRunner.isRunning() then
		return
	end
	resetViews()
	TutorialRunner.begin()
end

-- Views ------------------------------------------------------------------------------------
CameraController.start()
WorldView.start()
BuildingView.start()
WorkerView.start()
BuildMode.start()
SquadView.start()
BeaconView.start(Controller.orderTo)
RouteView.start()
CargoView.start(onCargoTap)
CampView.start(Controller.orderAttackCamp)
QueueView.start()
Fx.start()
Weather.start()
HeroView.start()
HeroControl.start()
MapPanel.start()
MapPanel.onWorldTap = function(point: Vector3)
	MapPanel.setOpen(false)
	InputController.tapPoint(point)
end
Hud.start()
SocialView.start()
CareerView.start()
ShopView.start()
Music.start()
Ambience.start()
SettingsView.start()
PartyView.start()
local function needsTraining(): boolean
	local profile = MatchStore.profile
	if profile and profile.loaded and profile.tutorialDone then
		return false -- done in an earlier session (the lobby is a new session after every match)
	end
	return not TutorialRunner.seen
end
MenuScreen.start({
	training = startTraining,
	needsTraining = needsTraining,
	-- stage 9h: a new player chooses: the training (with its reward) or straight to battle
	offerTraining = function()
		if TutorialRunner.offerShown() or TutorialRunner.isRunning() then
			return
		end
		TutorialRunner.offer(startTraining, function()
			TutorialRunner.skipOffer()
		end)
	end,
	closeOffer = TutorialRunner.closeOffer,
	trainingReward = function(): boolean
		local profile = MatchStore.profile
		return profile ~= nil and profile.loaded == true and profile.tutorialReward ~= true
	end,
	trainingShown = function(): boolean
		return TutorialRunner.offerShown() or TutorialRunner.isRunning()
	end,
})
ResultsScreen.start()
InputController.start()
TutorialRunner.init()
TutorialRunner.onSeen = function()
	ClientNet.send(C2S.TutorialDone, {})
end
-- Seen before the profile was read (the server could not store it yet): tell it again.
MatchStore.profileChanged:connect(function(profile)
	if TutorialRunner.seen and profile and profile.loaded and not profile.tutorialDone then
		ClientNet.send(C2S.TutorialDone, {})
	end
end)

-- Every event source (server or the local training sim) goes through the store.
MatchStore.eventsReceived:connect(function(events)
	SquadView.onEvents(events)
	BuildingView.onEvents(events)
	BeaconView.onEvents(events)
	CampView.onEvents(events)
	Hud.onEvents(events)
	SocialView.onEvents(events)
	Fx.onEvents(events)
	HeroView.onEvents(events)
end)

TutorialRunner.finished = function(outcome: string)
	resetViews()
	CameraController.setSeat(nil)
	-- Back to the lobby platform; "To battle" queues (the server moves us there anyway).
	local character = player.Character
	if character then
		local pos = Vector3.new(MapConfig.lobby.x, 4, MapConfig.lobby.z)
		character:PivotTo(CFrame.lookAt(pos, pos - Vector3.new(0, 0, 1)))
	end
	CameraController.recenter()
	-- Resync with the server: lobby state and a running match (as a spectator).
	ClientNet.send(C2S.ClientReady, { protocol = Protocol.version })
	if outcome == "battle" then
		ClientNet.request(C2S.RequestQueue, { mode = MatchStore.selectedMode }, function(reply)
			if reply and reply.ok == false then
				MenuScreen.notice(Lang.err(reply.err or "failed"))
			end
		end)
	end
end

-- A coloured ring under the player's own commander, so the avatar is easy to find.
local commanderRing = Instance.new("Part")
commanderRing.Name = "FB_CommanderRing"
commanderRing.Anchored = true
commanderRing.CanCollide = false
commanderRing.CanQuery = false
commanderRing.CanTouch = false
commanderRing.CastShadow = false
commanderRing.Shape = Enum.PartType.Cylinder
commanderRing.Material = Enum.Material.Neon
commanderRing.Size = Vector3.new(0.1, 6, 6)
commanderRing.Transparency = 0.35
commanderRing.Parent = Workspace

-- Network ----------------------------------------------------------------------------------
-- While the training runs locally, server match messages are ignored (lobby still updates).
-- Packed fields (buffers) become plain tables before the store sees them.
local function decodeSnapshot(snapshot)
	-- the map first: beacon ids in the packed state are the map's
	MapConfig.use(snapshot.map)
	if typeof(snapshot.state) == "table" and snapshot.state.sq ~= nil then
		snapshot.state = NetCodec.decode(snapshot.state)
	end
	if typeof(snapshot.goneTrees) == "buffer" then
		snapshot.goneTrees = NetCodec.decodeCells(snapshot.goneTrees)
	end
	return snapshot
end

-- Delta packets of the state build on the previous one (see NetCodec.decodeDelta).
local stateStream = NetCodec.newDecodeStream()

ClientNet.on(S2C.Snapshot, function(snapshot)
	if MatchStore.localMode or typeof(snapshot) ~= "table" then
		return
	end
	snapshot = decodeSnapshot(snapshot)
	stateStream = NetCodec.newDecodeStream() -- the server sends a keyframe next
	local isNew = MatchStore.matchId() ~= snapshot.matchId
	MatchStore.applySnapshot(snapshot)
	if isNew then
		resetViews()
		CameraController.recenter() -- off the last match's finale (stage 9b)
	end
	CameraController.setSeat(snapshot.yourSeat)
end)

ClientNet.on(S2C.State, function(state)
	if MatchStore.localMode then
		return
	end
	if typeof(state) == "table" then
		if MatchStore.snapshot and state.matchId ~= MatchStore.snapshot.matchId then
			-- A state from a match we have no snapshot for: ask for one (rate-limited server side).
			ClientNet.send(C2S.RequestSnapshot, { matchId = state.matchId })
			return
		end
		if not MatchStore.snapshot then
			ClientNet.send(C2S.RequestSnapshot, { matchId = state.matchId })
			return
		end
		local decoded = NetCodec.decodeDelta(stateStream, state)
		if decoded then
			MatchStore.applyState(decoded)
		end -- else: waiting for the next keyframe (the snapshot is shown meanwhile)
	end
end)

ClientNet.on(S2C.Events, function(payload)
	if MatchStore.localMode or typeof(payload) ~= "table" or payload.matchId ~= MatchStore.matchId() then
		return
	end
	MatchStore.applyEvents(payload.events)
end)

ClientNet.on(S2C.Results, function(results)
	if MatchStore.localMode then
		return
	end
	MatchStore.applyResults(results)
end)

ClientNet.on(S2C.Profile, function(profile)
	MatchStore.applyProfile(profile)
end)

ClientNet.on(S2C.Reward, function(reward)
	MatchStore.applyReward(reward)
	if type(reward) == "table" and not reward.failed then
		Sfx.play("reward")
	end
end)

ClientNet.on(S2C.Granted, function(payload)
	Sfx.play("reward")
	ShopView.onGranted(payload)
	if type(payload) == "table" and payload.present then
		-- a present from a friend (stage 7x): said outside the shop too
		local text = Lang.t("shop.presentGot", tostring(payload.from or "?"))
		MenuScreen.notice(text)
		Hud.toast(text, "good")
	end
end)
ClientNet.on(S2C.SeatLevels, function(payload)
	MatchStore.applySeatLevels(payload)
end)

ClientNet.on(S2C.LobbyState, function(lobby)
	MatchStore.applyLobby(lobby)
	if not MatchStore.localMode and not lobby.inMatch and MatchStore.results == nil then
		CameraController.setSeat(nil)
	end
end)

Lang.changed:connect(function()
	-- Texts are refreshed every frame by the views; nothing else to rebuild.
end)

ClientNet.send(C2S.ClientReady, { protocol = Protocol.version })

-- Frame loop -------------------------------------------------------------------------------
-- Every view runs on its own: an error in one of them is reported (at most once every few
-- seconds per view) but never stops the others, so the battlefield cannot freeze because a
-- single view tripped over something.
local VIEWS = {
	{ "WorldView", WorldView.update },
	{ "BuildingView", BuildingView.update },
	{ "WorkerView", WorkerView.update },
	{ "SquadView", SquadView.update },
	{ "Fx", Fx.update },
	{ "AttackMarks", AttackMarks.update },
	{ "InputController", InputController.update },
	{ "HeroView", HeroView.update },
	{ "HeroControl", HeroControl.update },
	{ "BuildMode", BuildMode.update },
	{ "BeaconView", BeaconView.update },
	{ "RouteView", RouteView.update },
	{ "CargoView", CargoView.update },
	{ "CampView", CampView.update },
	{ "QueueView", QueueView.update },
	{ "MapPanel", MapPanel.update },
	{ "Hud", Hud.update },
	{ "SocialView", SocialView.update },
	{ "TutorialRunner", TutorialRunner.update },
	{ "MenuScreen", MenuScreen.update },
	{ "ResultsScreen", ResultsScreen.update },
	{ "Music", Music.update },
	{ "Ambience", Ambience.update },
}
local lastReport: { [string]: number } = {}

RunService.RenderStepped:Connect(function(dt)
	for _, view in VIEWS do
		local ok, err = pcall(view[2], dt)
		if not ok then
			local t = os.clock()
			if not lastReport[view[1]] or t - lastReport[view[1]] > 5 then
				lastReport[view[1]] = t
				warn("[GeneralsConquest] " .. view[1] .. ".update: " .. tostring(err))
			end
		end
	end

	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local seat = MatchStore.seat(MatchStore.mySeat())
	if root and seat and MatchStore.state and MatchStore.state.phase == "Running" then
		commanderRing.Color = Ui.sideColor(seat.side)
		commanderRing.CFrame = CFrame.new(root.Position.X, root.Position.Y - 2.9, root.Position.Z)
			* CFrame.Angles(0, 0, math.rad(90))
	else
		commanderRing.CFrame = CFrame.new(0, -500, 0)
	end
end)
