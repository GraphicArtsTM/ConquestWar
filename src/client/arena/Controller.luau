--!nonstrict
-- Player intent: army selection and every command (orders, construction, training,
-- research, worker jobs). Used by the HUD, hotkeys, world taps, the map and the tutorial,
-- so every input path sends exactly the same requests.
-- Selection: "All" (default), one unit type, or explicit squad ids (a tap on a squad).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local Protocol = require(Shared:WaitForChild("Protocol"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Signal = require(Common:WaitForChild("Signal"))
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local BuildingView = require(script.Parent.BuildingView)
local BeaconView = require(script.Parent.BeaconView)
local RouteView = require(script.Parent.RouteView)

local Controller = {}

-- { mode = "all" } | { mode = "type", unitType = string } | { mode = "ids", ids = { [number]: true } }
Controller.selection = { mode = "all" }
Controller.selectedBuildingId = nil :: number?
Controller.selectionChanged = Signal.new()
Controller.buildingSelected = Signal.new() -- (id?)
Controller.toast = Signal.new() -- (text, kind)
Controller.orderAccepted = Signal.new() -- (kind, target) used by the tutorial
Controller.buildAccepted = Signal.new() -- (btype, id)
Controller.trainAccepted = Signal.new() -- (kind)
Controller.researchAccepted = Signal.new() -- (rid)
Controller.firstOrderDone = false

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
	local seat = MatchStore.mySeatInfo()
	return Ui.sideColor(seat and seat.side)
end

function Controller.errorText(err: string?): string
	return Lang.t("err." .. tostring(err or "badRequest"))
end

local function fail(err: string?)
	Controller.toast:fire(Controller.errorText(err), "error")
end

function Controller.canCommand(): boolean
	local seat = MatchStore.mySeatInfo()
	return seat ~= nil
		and seat.alive
		and MatchStore.state ~= nil
		and MatchStore.state.phase == "Running"
		and MatchStore.isStarted()
end

-- Selection ---------------------------------------------------------------------------------

function Controller.selectedSquads(): { any }
	local selection = Controller.selection
	local list = {}
	for _, squad in MatchStore.mySquads() do
		if
			selection.mode == "all"
			or (selection.mode == "type" and squad.unitType == selection.unitType)
			or (selection.mode == "ids" and selection.ids[squad.id])
		then
			table.insert(list, squad)
		end
	end
	return list
end

local function syncSelection()
	local ids = {}
	for _, squad in Controller.selectedSquads() do
		ids[squad.id] = true
	end
	SquadView.setSelection(ids)
	if Controller.selectedBuildingId and not MatchStore.building(Controller.selectedBuildingId) then
		Controller.selectBuilding(nil)
	end
end

local function setSelection(selection)
	Controller.selection = selection
	syncSelection()
	Controller.selectionChanged:fire(selection)
end

function Controller.selectAll()
	setSelection({ mode = "all" })
end

function Controller.selectType(unitType: string)
	setSelection({ mode = "type", unitType = unitType })
end

-- A tap on one of my squads: select it alone; a second tap on the same squad selects
-- every squad of its type.
function Controller.selectSquad(id: number)
	local selection = Controller.selection
	local squad = MatchStore.squad(id)
	if not squad then
		return
	end
	if selection.mode == "ids" and selection.ids[id] and next(selection.ids, next(selection.ids)) == nil then
		Controller.selectType(squad.unitType)
		return
	end
	setSelection({ mode = "ids", ids = { [id] = true } })
end

function Controller.isTypeSelected(unitType: string?): boolean
	local selection = Controller.selection
	if unitType == nil then
		return selection.mode == "all"
	end
	return selection.mode == "type" and selection.unitType == unitType
end

function Controller.selectBuilding(id: number?)
	Controller.selectedBuildingId = id
	BuildingView.setSelected(id)
	Controller.buildingSelected:fire(id)
end

-- Orders --------------------------------------------------------------------------------------

local function squadIdList(squads): { number }
	local ids = {}
	for i, squad in squads do
		if i > Protocol.maxOrderUnits then
			break
		end
		table.insert(ids, squad.id)
	end
	return ids
end

local function showRoutes(squads, tx: number, tz: number)
	local color = myColor()
	for i, squad in squads do
		if i > 6 then
			break -- a few previews are enough to read the direction
		end
		local x, z = MatchStore.squadPose(squad.id)
		RouteView.showPath(x or squad.x, z or squad.z, tx, tz, color)
	end
end

local function targetName(kind: string, target): string
	if kind == "Follow" then
		return Lang.t("order.Follow")
	elseif kind == "ReturnBase" then
		return Lang.t("order.ReturnBase")
	elseif kind == "Attack" then
		local b = MatchStore.building(target.buildingId)
		return Lang.t("order.attack", if b then Lang.t("building." .. b.btype) else "?")
	elseif target.targetId == RulesConfig.cargoTargetId then
		return Lang.t("cargo.label")
	elseif target.targetId and MapConfig.nodeById[target.targetId] then
		return Lang.t(MapConfig.nodeById[target.targetId].nameKey)
	end
	return Lang.t("order.point")
end

-- kind: "MoveTo" | "Follow" | "ReturnBase" | "Attack";
-- target: { targetId = beacon / "CARGO"?, x?, z?, buildingId? }
function Controller.order(kind: string, target: { [string]: any }?)
	if not Controller.canCommand() then
		return
	end
	target = target or {}
	local squads = Controller.selectedSquads()
	if #squads == 0 then
		fail("noSquads")
		return
	end
	send(ClientNet.C2S.IssueOrder, {
		matchId = MatchStore.matchId(),
		kind = kind,
		squadIds = squadIdList(squads),
		targetId = target.targetId,
		x = target.x,
		z = target.z,
		buildingId = target.buildingId,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.firstOrderDone = true
		Controller.orderAccepted:fire(kind, target)
		local tx, tz = target.x, target.z
		if kind == "Follow" then
			local character = Players.LocalPlayer.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root then
				tx, tz = root.Position.X, root.Position.Z
			end
		elseif kind == "ReturnBase" then
			local th = MatchStore.myTownHall()
			if th then
				tx, tz = MatchStore.buildingCenter(th)
			end
		elseif kind == "Attack" then
			local b = MatchStore.building(target.buildingId)
			if b then
				tx, tz = MatchStore.buildingCenter(b)
			end
		elseif target.targetId == RulesConfig.cargoTargetId then
			local cargo = MatchStore.state and MatchStore.state.cargo
			if cargo then
				tx, tz = cargo.x, cargo.z
			end
		elseif target.targetId and MapConfig.nodeById[target.targetId] then
			local node = MapConfig.nodeById[target.targetId]
			tx, tz = node.x, node.z
			BeaconView.pulse(target.targetId, myColor())
		end
		if tx and tz then
			showRoutes(squads, tx, tz)
		end
		Controller.toast:fire(Lang.t("order.sent", targetName(kind, target)), "info")
	end)
end

-- Beacon marker / map: send the selection to a beacon (or the cargo).
function Controller.orderTo(targetId: string)
	Controller.order("MoveTo", { targetId = targetId })
end

function Controller.orderToPoint(x: number, z: number)
	local limit = MapConfig.halfSize - 2
	Controller.order("MoveTo", { x = math.clamp(x, -limit, limit), z = math.clamp(z, -limit, limit) })
end

function Controller.orderAttack(buildingId: number)
	Controller.order("Attack", { buildingId = buildingId })
end

-- Economy and construction ----------------------------------------------------------------------

function Controller.build(btype: string, cx: number, cz: number, callback: ((boolean) -> ())?)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Build, {
		matchId = MatchStore.matchId(),
		btype = btype,
		cx = cx,
		cz = cz,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		else
			Controller.buildAccepted:fire(btype, reply.buildingId)
			Controller.toast:fire(Lang.t("build.started", Lang.t("building." .. btype)), "info")
		end
		if callback then
			callback(reply.ok == true)
		end
	end)
end

function Controller.train(buildingId: number, kind: string)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Train, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
		kind = kind,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.trainAccepted:fire(kind)
	end)
end

function Controller.cancelTrain(buildingId: number)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.CancelTrain, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
	end)
end

function Controller.research(buildingId: number, rid: string)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Research, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
		research = rid,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.researchAccepted:fire(rid)
	end)
end

-- Desired number of workers on gold; the rest cut wood.
local pendingGold: number? = nil
function Controller.setGoldWorkers(count: number)
	if not Controller.canCommand() then
		return
	end
	local seat = MatchStore.mySeatInfo()
	count = math.clamp(count, 0, seat and seat.workers or RulesConfig.maxPop)
	pendingGold = count
	send(ClientNet.C2S.SetGoldWorkers, {
		matchId = MatchStore.matchId(),
		count = count,
	}, function(reply)
		pendingGold = nil
		if not reply.ok then
			fail(reply.err)
		end
	end)
end

-- Gold workers as the HUD should show them (the pending value until the reply arrives).
function Controller.goldWorkers(): number
	local seat = MatchStore.mySeatInfo()
	return pendingGold or (seat and seat.goldWorkers) or 0
end

-- Why something cannot be trained / researched / built right now (nil = can), for the HUD.
function Controller.trainBlock(kind: string): string?
	local seat = MatchStore.mySeatInfo()
	if not seat then
		return "phase"
	end
	local gold, wood, pop = RulesConfig.trainCost(kind)
	if seat.pop + pop > seat.popCap then
		return "pop"
	end
	if seat.gold < gold or seat.wood < wood then
		return "resources"
	end
	return nil
end

function Controller.hasUpgrade(rid: string): boolean
	local seat = MatchStore.mySeatInfo()
	return seat ~= nil and table.find(seat.upgrades, rid) ~= nil
end

function Controller.researchBlock(rid: string): string?
	local seat = MatchStore.mySeatInfo()
	local stats = RulesConfig.researches[rid]
	if not seat or not stats then
		return "phase"
	end
	if Controller.hasUpgrade(rid) then
		return "done"
	end
	if stats.requires and not Controller.hasUpgrade(stats.requires) then
		return "requires"
	end
	for _, b in MatchStore.myBuildings() do
		if b.research == rid then
			return "busy"
		end
	end
	if seat.gold < stats.gold or seat.wood < stats.wood then
		return "resources"
	end
	return nil
end

function Controller.buildBlock(btype: string): string?
	local seat = MatchStore.mySeatInfo()
	local stats = RulesConfig.buildings[btype]
	if not seat or not stats then
		return "phase"
	end
	if stats.requires then
		local ok = false
		for _, b in MatchStore.myBuildings(stats.requires) do
			if b.built then
				ok = true
			end
		end
		if not ok then
			return "requires"
		end
	end
	if stats.limit and #MatchStore.myBuildings(btype) >= stats.limit then
		return "limit"
	end
	if seat.gold < (stats.gold or 0) or seat.wood < (stats.wood or 0) then
		return "resources"
	end
	return nil
end

function Controller.leaveMatch()
	ClientNet.send(ClientNet.C2S.LeaveMatch, { matchId = MatchStore.matchId(), confirmed = true })
end

function Controller.resetForMatch()
	pendingGold = nil
	Controller.selection = { mode = "all" }
	Controller.selectBuilding(nil)
	syncSelection()
	Controller.selectionChanged:fire(Controller.selection)
end

-- Keep the highlight in sync when squads spawn or fall.
MatchStore.stateChanged:connect(syncSelection)

return Controller
