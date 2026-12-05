--!nonstrict
-- Client entry point for the arena slice. Wires the network, the match store and all
-- views, then renders every frame. The server is the only authority: nothing here
-- changes the match except by sending requests.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local MapConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local Arena = script.Parent
local ClientNet = require(Arena:WaitForChild("ClientNet"))
local MatchStore = require(Arena:WaitForChild("MatchStore"))
local CameraController = require(Arena:WaitForChild("CameraController"))
local SquadView = require(Arena:WaitForChild("SquadView"))
local BeaconView = require(Arena:WaitForChild("BeaconView"))
local RouteView = require(Arena:WaitForChild("RouteView"))
local CargoView = require(Arena:WaitForChild("CargoView"))
local Fx = require(Arena:WaitForChild("Fx"))
local MapPanel = require(Arena:WaitForChild("MapPanel"))
local TutorialRunner = require(Arena:WaitForChild("TutorialRunner"))
local Controller = require(Arena:WaitForChild("Controller"))
local InputController = require(Arena:WaitForChild("InputController"))
local Hud = require(Arena:WaitForChild("Hud"))
local MenuScreen = require(Arena:WaitForChild("MenuScreen"))
local ResultsScreen = require(Arena:WaitForChild("ResultsScreen"))

local S2C, C2S = ClientNet.S2C, ClientNet.C2S
local player = Players.LocalPlayer

-- A tap on the cargo marker: my own carrier selects its card, otherwise send squads there.
local function onCargoTap()
	local carrier = CargoView.myCarrier()
	if carrier then
		Controller.selectSquadId(carrier)
	else
		Controller.orderTo("CARGO")
	end
end

-- Clean the views between matches (server match <-> tutorial).
local function resetViews()
	SquadView.clear()
	RouteView.clear()
	MapPanel.clear()
	Hud.reset()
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
SquadView.start()
BeaconView.start(Controller.orderTo)
RouteView.start()
CargoView.start(onCargoTap)
Fx.start()
MapPanel.start(onCargoTap)
Hud.start()
MenuScreen.start({
	training = startTraining,
	needsTraining = function(): boolean
		return not TutorialRunner.seen
	end,
})
ResultsScreen.start()
InputController.start()
TutorialRunner.init()

-- Every event source (server or the local training sim) goes through the store.
MatchStore.eventsReceived:connect(function(events)
	SquadView.onEvents(events)
	BeaconView.onEvents(events)
	Hud.onEvents(events)
	Fx.onEvents(events)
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
	ClientNet.send(C2S.ClientReady, { protocol = 1 })
	if outcome == "battle" then
		ClientNet.request(C2S.RequestQueue, {}, function() end)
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
ClientNet.on(S2C.Snapshot, function(snapshot)
	if MatchStore.localMode then
		return
	end
	local isNew = MatchStore.matchId() ~= snapshot.matchId
	MatchStore.applySnapshot(snapshot)
	if isNew then
		resetViews()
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
		MatchStore.applyState(state)
	end
end)

ClientNet.on(S2C.Events, function(payload)
	if MatchStore.localMode or typeof(payload) ~= "table" or payload.matchId ~= MatchStore.matchId() then
		return
	end
	MatchStore.eventsReceived:fire(payload.events)
end)

ClientNet.on(S2C.Results, function(results)
	if MatchStore.localMode then
		return
	end
	MatchStore.applyResults(results)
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

ClientNet.send(C2S.ClientReady, { protocol = 1 })

-- Frame loop -------------------------------------------------------------------------------
RunService.RenderStepped:Connect(function(dt)
	SquadView.update(dt)
	BeaconView.update(dt)
	RouteView.update()
	CargoView.update(dt)
	MapPanel.update()
	Hud.update(dt)
	TutorialRunner.update()
	MenuScreen.update()
	ResultsScreen.update()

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
