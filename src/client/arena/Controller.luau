--!nonstrict
-- Player intent: squad selection and commands. Used by the HUD buttons, hotkeys, world
-- taps and beacon markers, so every input path sends exactly the same requests.
-- Default selection is "All"; picking one card keeps that single squad selected.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Signal = require(Common:WaitForChild("Signal"))
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local BeaconView = require(script.Parent.BeaconView)
local RouteView = require(script.Parent.RouteView)

local Controller = {}

Controller.selectedSlot = nil -- nil = all squads
Controller.selectionChanged = Signal.new()
Controller.toast = Signal.new() -- (text, kind)
Controller.firstOrderDone = false
Controller.firstRecruitDone = false
Controller.recruitPanelToggle = Signal.new() -- (open?)
Controller.orderAccepted = Signal.new() -- (kind, targetId) used by the tutorial
Controller.recruitAccepted = Signal.new() -- (unitType)

-- The tutorial runs its own local simulation: it installs a handler here that answers
-- requests the same way the server does. nil = send to the server.
Controller.localBackend = nil :: ((string, { [string]: any }) -> { [string]: any })?

local function send(name: string, payload: { [string]: any }, callback: (any) -> ())
	local backend = Controller.localBackend
	if backend then
		payload.requestId = ClientNet.newRequestId()
		local reply = backend(name, payload)
		task.defer(callback, reply)
	else
		ClientNet.request(name, payload, callback)
	end
end

local function myColor(): Color3
	local seat = MatchStore.seat(MatchStore.mySeat())
	return Ui.sideColor(seat and seat.side)
end

function Controller.selectedSquads(): { any }
	local mine = MatchStore.mySquads()
	if Controller.selectedSlot == nil then
		return mine
	end
	for _, squad in mine do
		if squad.slot == Controller.selectedSlot then
			return { squad }
		end
	end
	return {}
end

local function syncSelection()
	local ids = {}
	for _, squad in Controller.selectedSquads() do
		ids[squad.id] = true
	end
	SquadView.setSelection(ids)
end

function Controller.select(slot: number?)
	Controller.selectedSlot = slot
	syncSelection()
	Controller.selectionChanged:fire(slot)
end

local function errorText(err: string?): string
	return Lang.t("err." .. tostring(err or "badRequest"))
end

local function canCommand(): boolean
	return MatchStore.mySeat() ~= nil
		and MatchStore.state ~= nil
		and MatchStore.state.phase == "Running"
		and MatchStore.isStarted()
end

-- kind: "MoveTo" | "Follow" | "ReturnBase"
function Controller.order(kind: string, targetId: string?)
	if not canCommand() then
		return
	end
	local squads = Controller.selectedSquads()
	if #squads == 0 then
		Controller.toast:fire(errorText("noSquads"), "error")
		return
	end
	local ids = {}
	for _, squad in squads do
		table.insert(ids, squad.id)
	end
	if kind == "MoveTo" and targetId == MapConfig.baseIdBySeat[MatchStore.mySeat()] then
		kind = "ReturnBase"
		targetId = nil
	end
	send(ClientNet.C2S.IssueOrder, {
		matchId = MatchStore.matchId(),
		kind = kind,
		squadIds = ids,
		targetId = targetId,
	}, function(reply)
		if not reply.ok then
			Controller.toast:fire(errorText(reply.err), "error")
			return
		end
		Controller.firstOrderDone = true
		Controller.orderAccepted:fire(kind, targetId)
		local color = myColor()
		local seatId = MatchStore.mySeat()
		local dest = if kind == "ReturnBase" then MapConfig.baseIdBySeat[seatId] else targetId
		local cargo = MatchStore.state and MatchStore.state.cargo
		local toCargo = targetId == RulesConfig.cargoTargetId
		for _, squad in squads do
			local x, z = MatchStore.squadPose(squad.id)
			x, z = x or squad.x, z or squad.z
			if kind == "Follow" then
				local character = Players.LocalPlayer.Character
				local root = character and character:FindFirstChild("HumanoidRootPart")
				if root then
					RouteView.showLine(x, z, root.Position.X, root.Position.Z, color)
				end
			elseif toCargo then
				if cargo then
					RouteView.showToPoint(seatId, x, z, cargo.x, cargo.z, color)
				end
			elseif dest then
				RouteView.showToNode(seatId, squad.slot, x, z, dest, color)
			end
		end
		if dest and kind ~= "Follow" and not toCargo then
			BeaconView.pulse(dest, color)
		end
		local label = if kind == "Follow"
			then Lang.t("order.Follow")
			elseif kind == "ReturnBase" then Lang.t("order.ReturnBase")
			elseif toCargo then Lang.t("cargo.label")
			else Lang.t(MapConfig.node(dest).nameKey)
		Controller.toast:fire(Lang.t("order.sent", label), "info")
	end)
end

function Controller.orderTo(targetId: string)
	Controller.order("MoveTo", targetId)
end

-- Select the card of one of my squads by id (e.g. a tap on my own carrier).
function Controller.selectSquadId(id: number)
	for _, squad in MatchStore.mySquads() do
		if squad.id == id then
			Controller.select(squad.slot)
			return
		end
	end
end

function Controller.recruit(unitType: string)
	if not canCommand() then
		return
	end
	send(ClientNet.C2S.Recruit, {
		matchId = MatchStore.matchId(),
		unitType = unitType,
	}, function(reply)
		if not reply.ok then
			Controller.toast:fire(errorText(reply.err), "error")
			return
		end
		Controller.firstRecruitDone = true
		Controller.recruitAccepted:fire(unitType)
		Controller.recruitPanelToggle:fire(false)
	end)
end

function Controller.leaveMatch()
	ClientNet.send(ClientNet.C2S.LeaveMatch, { matchId = MatchStore.matchId(), confirmed = true })
end

function Controller.resetForMatch()
	-- Intro hints (first order / first recruit) are per session: they close after the action.
	Controller.selectedSlot = nil
	syncSelection()
	Controller.selectionChanged:fire(nil)
end

-- Keep the highlight in sync when squads spawn or fall.
MatchStore.stateChanged:connect(syncSelection)

return Controller
