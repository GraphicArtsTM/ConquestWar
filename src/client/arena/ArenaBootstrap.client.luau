--!nonstrict
-- Client entry point for the arena slice. Wires the network, the match store and all
-- views, then renders every frame. The server is the only authority: nothing here
-- changes the match except by sending requests.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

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
local Controller = require(Arena:WaitForChild("Controller"))
local InputController = require(Arena:WaitForChild("InputController"))
local Hud = require(Arena:WaitForChild("Hud"))
local MenuScreen = require(Arena:WaitForChild("MenuScreen"))
local ResultsScreen = require(Arena:WaitForChild("ResultsScreen"))

local S2C, C2S = ClientNet.S2C, ClientNet.C2S
local player = Players.LocalPlayer

-- Views ------------------------------------------------------------------------------------
CameraController.start()
SquadView.start()
BeaconView.start(Controller.orderTo)
RouteView.start()
Hud.start()
MenuScreen.start()
ResultsScreen.start()
InputController.start()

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
ClientNet.on(S2C.Snapshot, function(snapshot)
	local isNew = MatchStore.matchId() ~= snapshot.matchId
	MatchStore.applySnapshot(snapshot)
	if isNew then
		SquadView.clear()
		RouteView.clear()
		Hud.reset()
		Controller.resetForMatch()
	end
	CameraController.setSeat(snapshot.yourSeat)
end)

ClientNet.on(S2C.State, function(state)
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
	if typeof(payload) ~= "table" or payload.matchId ~= MatchStore.matchId() then
		return
	end
	SquadView.onEvents(payload.events)
	Hud.onEvents(payload.events)
	MatchStore.eventsReceived:fire(payload.events)
end)

ClientNet.on(S2C.Results, function(results)
	MatchStore.applyResults(results)
end)

ClientNet.on(S2C.LobbyState, function(lobby)
	MatchStore.applyLobby(lobby)
	if not lobby.inMatch and MatchStore.results == nil then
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
	Hud.update(dt)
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
