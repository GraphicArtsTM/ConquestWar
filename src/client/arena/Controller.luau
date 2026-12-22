--!nonstrict
-- Player intent: army selection and every command (orders, construction, training,
-- research, worker jobs). Used by the HUD, hotkeys, world taps, the map and the tutorial,
-- so every input path sends exactly the same requests.
-- Selection: nothing, "All" (the default at match start), unit types, or explicit squad
-- ids (taps on squads); see the Selection section.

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
local Sfx = require(Common:WaitForChild("Sfx"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local BuildingView = require(script.Parent.BuildingView)
local BeaconView = require(script.Parent.BeaconView)
local RouteView = require(script.Parent.RouteView)
local AttackMarks = require(script.Parent.AttackMarks)

local Controller = {}

-- { mode = "none" } | { mode = "all" } | { mode = "types", types = { [string]: true } }
-- | { mode = "ids", ids = { [number]: true } }
Controller.selection = { mode = "all" }
Controller.selectedBuildingId = nil :: number?
Controller.selectedBeaconId = nil :: string? -- an own beacon whose panel is open
Controller.selectionChanged = Signal.new()
Controller.buildingSelected = Signal.new() -- (id?)
Controller.toast = Signal.new() -- (text, kind)
Controller.orderAccepted = Signal.new() -- (kind, target) used by the tutorial
Controller.buildAccepted = Signal.new() -- (btype, id)
Controller.trainAccepted = Signal.new() -- (kind)
Controller.researchAccepted = Signal.new() -- (rid)
Controller.upgradeAccepted = Signal.new() -- (target)
Controller.beaconSelected = Signal.new() -- (id?)
Controller.needSelection = Signal.new() -- an order came with nothing selected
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
	return Lang.err(err or "badRequest")
end

local function fail(err: string?)
	Sfx.play("error")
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
--   none  - nothing selected: taps on the ground do not move the army;
--   all   - every squad, including ones trained later;
--   types - one or more unit types ({ [unitType] = true }), new squads of them join;
--   ids   - hand-picked squads (taps on squads), dead ones drop out.
-- Cards and number keys toggle: a selected type is deselected by tapping it again, another
-- type is added to it. ✕ / Esc clear the selection.

function Controller.selectedSquads(): { any }
	local selection = Controller.selection
	local list = {}
	if selection.mode == "none" then
		return list
	end
	for _, squad in MatchStore.mySquads() do
		if
			selection.mode == "all"
			or (selection.mode == "types" and selection.types[squad.unitType])
			or (selection.mode == "ids" and selection.ids[squad.id])
		then
			table.insert(list, squad)
		end
	end
	return list
end

function Controller.hasSelection(): boolean
	return Controller.selection.mode ~= "none"
end

-- quiet: a change the player did not make (squads fell, a new match); the HUD shows no
-- "Selected: ..." for it
local function setSelection(selection, quiet: boolean?)
	Controller.selection = selection
	local ids = {}
	for _, squad in Controller.selectedSquads() do
		ids[squad.id] = true
	end
	SquadView.setSelection(ids)
	if not quiet and next(ids) ~= nil then
		Sfx.play("select") -- stage 8z: a rattle of kit as the troops look up
	end
	Controller.selectionChanged:fire(selection, quiet == true)
end

-- Keep the highlight in sync when squads spawn or fall; hand-picked squads that all fell
-- leave nothing selected.
local function syncSelection()
	local selection = Controller.selection
	if selection.mode == "ids" then
		local alive, lost = {}, false
		for id in selection.ids do
			if MatchStore.squad(id) then
				alive[id] = true
			else
				lost = true
			end
		end
		if next(alive) == nil then
			setSelection({ mode = "none" }, true)
		elseif lost then
			setSelection({ mode = "ids", ids = alive }, true)
		end
	end
	local ids = {}
	for _, squad in Controller.selectedSquads() do
		ids[squad.id] = true
	end
	SquadView.setSelection(ids)
	if Controller.selectedBuildingId and not MatchStore.building(Controller.selectedBuildingId) then
		Controller.selectBuilding(nil)
	end
end

function Controller.clearSelection()
	setSelection({ mode = "none" })
end

function Controller.selectAll()
	setSelection({ mode = "all" })
end

-- Select exactly one unit type.
function Controller.selectType(unitType: string)
	setSelection({ mode = "types", types = { [unitType] = true } })
end

-- A card or a number key: toggle. "All" switches between everything and nothing; a type is
-- added to a type selection or removed from it; from "all" or hand-picked squads it becomes
-- that type alone.
function Controller.toggleCard(kind: string)
	local selection = Controller.selection
	if kind == "All" then
		if selection.mode == "all" then
			Controller.clearSelection()
		else
			Controller.selectAll()
		end
		return
	end
	if selection.mode == "types" then
		local types = table.clone(selection.types)
		types[kind] = if types[kind] then nil else true
		if next(types) == nil then
			Controller.clearSelection()
		else
			setSelection({ mode = "types", types = types })
		end
	else
		Controller.selectType(kind)
	end
end

-- A troop card on the HUD (stage 8u): each tap adds one more squad of the type to what is
-- selected (1 guard, 2 guards, then an archer joins them); once every squad of the type is in,
-- the next tap lets them all go. "All" switches between everything and nothing. Number keys
-- keep toggling whole types (toggleCard).
function Controller.addCard(kind: string)
	if kind == "All" then
		Controller.toggleCard("All")
		return
	end
	local selection = Controller.selection
	local ids = {}
	if selection.mode ~= "all" then -- from "everything" a type card starts a new selection
		for _, squad in Controller.selectedSquads() do
			ids[squad.id] = true
		end
	end
	local ofType = {}
	for _, squad in MatchStore.mySquads() do
		if squad.unitType == kind then
			table.insert(ofType, squad)
		end
	end
	if #ofType == 0 then
		Controller.toast:fire(Lang.t("select.noneOfType", Lang.t("unit." .. kind)), "info")
		return
	end
	table.sort(ofType, function(a, b)
		return a.id < b.id
	end)
	local added = false
	for _, squad in ofType do
		if not ids[squad.id] then
			ids[squad.id] = true
			added = true
			break
		end
	end
	if not added then
		for _, squad in ofType do
			ids[squad.id] = nil
		end
	end
	if next(ids) == nil then
		Controller.clearSelection()
	else
		setSelection({ mode = "ids", ids = ids })
	end
end

-- A tap on one of my squads: select it alone; a second tap on the same squad selects
-- every squad of its type. `additive` (Shift on PC) adds the squad to the selection or
-- takes it out.
function Controller.selectSquad(id: number, additive: boolean?)
	local selection = Controller.selection
	local squad = MatchStore.squad(id)
	if not squad then
		return
	end
	if additive then
		local ids = {}
		for _, s in Controller.selectedSquads() do
			ids[s.id] = true
		end
		ids[id] = if ids[id] then nil else true
		if next(ids) == nil then
			Controller.clearSelection()
		else
			setSelection({ mode = "ids", ids = ids })
		end
		return
	end
	if selection.mode == "ids" and selection.ids[id] and next(selection.ids, (next(selection.ids))) == nil then
		Controller.selectType(squad.unitType)
		return
	end
	setSelection({ mode = "ids", ids = { [id] = true } })
end

-- A box drawn with the mouse: exactly these squads (or added to the selection with Shift).
-- An empty box clears the selection (Shift keeps it).
function Controller.selectIds(list: { number }, additive: boolean?)
	local ids = {}
	if additive then
		for _, squad in Controller.selectedSquads() do
			ids[squad.id] = true
		end
	end
	for _, id in list do
		ids[id] = true
	end
	if next(ids) == nil then
		if not additive then
			Controller.clearSelection()
		end
		return
	end
	setSelection({ mode = "ids", ids = ids })
end

-- How a unit type (nil = the "All" card) is selected: "full", "partial" (some squads of it
-- are hand-picked) or nil.
function Controller.cardState(unitType: string?): string?
	local selection = Controller.selection
	if unitType == nil then
		return if selection.mode == "all" then "full" else nil
	end
	if selection.mode == "all" or (selection.mode == "types" and selection.types[unitType]) then
		return "full"
	end
	if selection.mode == "ids" then
		for _, squad in Controller.selectedSquads() do
			if squad.unitType == unitType then
				return "partial"
			end
		end
	end
	return nil
end

function Controller.isTypeSelected(unitType: string?): boolean
	return Controller.cardState(unitType) == "full"
end

function Controller.selectBuilding(id: number?)
	if Controller.rallyPick and Controller.rallyPick ~= id then
		Controller.rallyPick = nil
	end
	Controller.selectedBuildingId = id
	if Controller.selectedBeaconId then
		Controller.selectedBeaconId = nil
		Controller.beaconSelected:fire(nil)
	end
	BuildingView.setSelected(id)
	Controller.buildingSelected:fire(id)
end

-- Opens the panel of an own beacon (fortify it); nil closes it.
function Controller.selectBeacon(id: string?)
	Controller.selectBuilding(nil)
	Controller.selectedBeaconId = id
	Controller.beaconSelected:fire(id)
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
	elseif kind == "Hold" then
		return Lang.t("order.Hold")
	elseif kind == "ReturnBase" then
		return Lang.t("order.ReturnBase")
	elseif kind == "Attack" and target.campId then
		return Lang.t("order.attack", Lang.t("camp.title"))
	elseif kind == "Attack" and target.unitId then
		return Lang.t("order.attack", Lang.t("order.enemy"))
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

-- Nothing selected and an order was asked for: say how to select (not too often) and let
-- the HUD flash the army cards.
local lastSelectHint = -math.huge
local function needSelection()
	Controller.needSelection:fire()
	if os.clock() - lastSelectHint > 3 then
		lastSelectHint = os.clock()
		Controller.toast:fire(Lang.t("select.first"), "info")
	end
end

-- kind: "MoveTo" | "Follow" | "ReturnBase" | "Attack" | "Hold";
-- target: { targetId = beacon / "CARGO"?, x?, z?, buildingId? }
function Controller.order(kind: string, target: { [string]: any }?)
	if not Controller.canCommand() then
		return
	end
	target = target or {}
	if not Controller.hasSelection() then
		needSelection()
		return
	end
	local squads = Controller.selectedSquads()
	if #squads == 0 then
		fail("noSquads")
		return
	end
	local huntId: number? = target.unitId -- stage 9t
	local huntX: number?, huntZ: number? = target.x, target.z
	-- stage 9u: the target lock shows at once, on the click (not after the server's reply)
	if kind == "Attack" then
		local aim: { [string]: any } = target or {}
		local key = if huntId
			then "U" .. huntId
			elseif aim.buildingId then "B" .. aim.buildingId
			elseif aim.campId then "N" .. aim.campId
			else nil
		if key then
			AttackMarks.flash(key)
		end
	end
	send(ClientNet.C2S.IssueOrder, {
		matchId = MatchStore.matchId(),
		kind = kind,
		squadIds = squadIdList(squads),
		targetId = target.targetId,
		x = target.x,
		z = target.z,
		buildingId = target.buildingId,
		campId = target.campId,
		unitId = target.unitId,
		queued = if target.queued then true else nil,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.firstOrderDone = true
		-- stage 8z: a war drum and horn for an attack, a drum tap for a march
		Sfx.play(if kind == "Attack" or target.campId then "attack" else "move")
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
		elseif kind == "Attack" and huntId then
			tx, tz = huntX, huntZ
		elseif kind == "Attack" and target.campId then
			for _, camp in (MatchStore.state and MatchStore.state.camps) or {} do
				if camp.id == target.campId then
					tx, tz = camp.x, camp.z
				end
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
		-- Shift-queued waypoints are remembered here to draw numbered flags (QueueView); the
		-- server keeps the real queue. A squad that stood idle goes at once (no flag).
		for _, squad in squads do
			if not target.queued then
				Controller.queuedPoints[squad.id] = nil
			elseif tx and tz then
				local list = Controller.queuedPoints[squad.id]
				if (list and #list > 0) or squad.moving then
					list = list or {}
					if #list < 8 then
						table.insert(list, { x = tx, z = tz })
					end
					Controller.queuedPoints[squad.id] = list
				end
			end
		end
		if tx and tz and not target.queued then
			showRoutes(squads, tx, tz)
		end
		if target.queued then
			Controller.toast:fire(Lang.t("order.queued"), "info")
		else
			Controller.toast:fire(Lang.t("order.sent", targetName(kind, target)), "info")
		end
	end)
end

-- Beacon marker / map: send the selection to a beacon (or the cargo).
-- queued (Shift): squads busy with an order go there afterwards.
function Controller.orderTo(targetId: string, queued: boolean?)
	Controller.order("MoveTo", { targetId = targetId, queued = queued })
end

function Controller.orderToPoint(x: number, z: number, queued: boolean?)
	local limit = MapConfig.halfSize - 2
	Controller.order("MoveTo", { x = math.clamp(x, -limit, limit), z = math.clamp(z, -limit, limit), queued = queued })
end

function Controller.orderAttack(buildingId: number)
	Controller.order("Attack", { buildingId = buildingId })
end

-- A neutral camp: the selected army clears it.
-- Stage 9t: the chosen squads hunt this enemy squad, worker or general (x, z: where it stood
-- when clicked, for the route preview).
function Controller.orderAttackUnit(unitId: number, x: number?, z: number?)
	Controller.order("Attack", { unitId = unitId, x = x, z = z })
end

function Controller.orderAttackCamp(campId: number)
	Controller.order("Attack", { campId = campId })
end

-- Control groups (PC): Ctrl+1..5 remembers the selected squads, the key alone selects them.
Controller.groups = {} :: { [number]: { number } }
-- Queued waypoints of my squads (for the flags) and the phone's "queue" toggle (= Shift).
Controller.queuedPoints = {} :: { [number]: { { x: number, z: number } } }
Controller.queueMode = false

-- The group (1..5) whose squads are exactly the current selection, if any.
function Controller.selectionGroup(): number?
	local selected = {}
	local count = 0
	for _, squad in Controller.selectedSquads() do
		selected[squad.id] = true
		count += 1
	end
	if count == 0 then
		return nil
	end
	for n = 1, 5 do
		local ids = Controller.groups[n]
		if ids then
			local alive = 0
			local all = true
			for _, id in ids do
				if MatchStore.squad(id) then
					alive += 1
					if not selected[id] then
						all = false
					end
				end
			end
			if all and alive == count then
				return n
			end
		end
	end
	return nil
end

function Controller.saveGroup(n: number)
	local ids = {}
	for _, squad in Controller.selectedSquads() do
		table.insert(ids, squad.id)
	end
	if #ids == 0 then
		Controller.groups[n] = nil
		Controller.toast:fire(Lang.t("group.cleared", n), "info")
		return
	end
	Controller.groups[n] = ids
	Controller.toast:fire(Lang.t("group.saved", n, #ids), "info")
end

-- Selects group n (its squads still alive). false when the group is empty.
function Controller.recallGroup(n: number): boolean
	local ids = Controller.groups[n]
	if not ids then
		return false
	end
	local alive = {}
	for _, id in ids do
		if MatchStore.squad(id) then
			table.insert(alive, id)
		end
	end
	Controller.groups[n] = if #alive > 0 then alive else nil
	if #alive == 0 then
		return false
	end
	Controller.selectIds(alive, false)
	return true
end

-- 2 v 2: send the ally 100 gold or wood.
function Controller.gift(resource: string)
	local ally = MatchStore.allySeat()
	if not ally or not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Gift, {
		matchId = MatchStore.matchId(),
		toSeat = ally,
		resource = resource,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
	end)
end

-- A quick phrase (RulesConfig.talk.phrases) for everyone in the match.
function Controller.say(phrase: string)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Say, { matchId = MatchStore.matchId(), phrase = phrase }, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
	end)
end

-- Team modes: pick a signal kind, then the next tap on the world (or the map) places it.
Controller.signalPick = nil :: string?

function Controller.pickSignal(kind: string?)
	Controller.signalPick = if Controller.signalPick == kind then nil else kind
	if Controller.signalPick then
		Controller.rallyPick = nil
		Controller.toast:fire(Lang.t("signal.pick"), "info")
	end
end

function Controller.signal(kind: string, x: number, z: number)
	Controller.signalPick = nil
	if not Controller.canCommand() then
		return
	end
	local limit = MapConfig.halfSize - 2
	send(ClientNet.C2S.Signal, {
		matchId = MatchStore.matchId(),
		kind = kind,
		x = math.clamp(x, -limit, limit),
		z = math.clamp(z, -limit, limit),
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
	end)
end

-- The hero acts on its own (true) or the player drives it (false).
function Controller.setHeroAuto(on: boolean, callback: ((boolean) -> ())?)
	if not Controller.canCommand() then
		if callback then
			callback(false)
		end
		return
	end
	send(ClientNet.C2S.HeroAuto, {
		matchId = MatchStore.matchId(),
		on = on,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
		if callback then
			callback(reply.ok == true)
		end
	end)
end

-- Repair on / off: the nearest workers come and mend the building for wood.
function Controller.setRepair(buildingId: number, on: boolean)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Repair, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
		on = on,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
		end
	end)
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

-- `job`: for a worker, "Gold" or "Wood" (stage 9k: the Town Hall trains either).
function Controller.train(buildingId: number, kind: string, job: string?)
	if not Controller.canCommand() then
		return
	end
	send(ClientNet.C2S.Train, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
		kind = kind,
		job = job,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.trainAccepted:fire(kind, job)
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

-- Rally point: the panel button arms the pick, the next world tap sets the point.
Controller.rallyPick = nil :: number?

function Controller.beginRally(buildingId: number)
	if not Controller.canCommand() then
		return
	end
	Controller.rallyPick = if Controller.rallyPick == buildingId then nil else buildingId
	if Controller.rallyPick then
		Controller.toast:fire(Lang.t("rally.pick"), "info")
	end
end

function Controller.cancelRally()
	Controller.rallyPick = nil
end

function Controller.setRally(buildingId: number, x: number, z: number)
	Controller.rallyPick = nil
	if not Controller.canCommand() then
		return
	end
	local limit = MapConfig.halfSize - 2
	x, z = math.clamp(x, -limit, limit), math.clamp(z, -limit, limit)
	send(ClientNet.C2S.SetRally, {
		matchId = MatchStore.matchId(),
		buildingId = buildingId,
		x = x,
		z = z,
	}, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		local b = MatchStore.building(buildingId)
		if b then
			local bx, bz = MatchStore.buildingCenter(b)
			RouteView.showPath(bx, bz, x, z, myColor())
		end
		Controller.toast:fire(Lang.t("rally.set"), "info")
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

-- Raises a building (number id) or an own beacon (string id) to its next level.
function Controller.upgrade(target: number | string)
	if not Controller.canCommand() then
		return
	end
	local payload: { [string]: any } = { matchId = MatchStore.matchId() }
	if type(target) == "number" then
		payload.buildingId = target
	else
		payload.beaconId = target
	end
	send(ClientNet.C2S.Upgrade, payload, function(reply)
		if not reply.ok then
			fail(reply.err)
			return
		end
		Controller.upgradeAccepted:fire(target)
	end)
end

-- The next level's cost of a building or beacon and why it cannot be started now (nil = can).
-- Mirrors MatchSim.upgradeInfo. Returns (cost?, reason?).
function Controller.upgradeBlock(target: number | string): ({ gold: number, wood: number, ticks: number }?, string?)
	local seat = MatchStore.mySeatInfo()
	if not seat then
		return nil, "phase"
	end
	local cost
	if type(target) == "number" then
		local b = MatchStore.building(target)
		local costs = b and RulesConfig.levels[b.btype]
		if not b or not costs then
			return nil, "badTarget"
		end
		local level = b.level or 1
		if level >= RulesConfig.maxLevel then
			return nil, "maxLevel"
		end
		cost = costs[level]
		if not b.built then
			return cost, "notBuilt"
		elseif (b.upgradeProgress or 0) > 0 then
			return cost, "busy"
		end
		if b.btype ~= "TownHall" then
			local hall = MatchStore.myTownHall()
			if not hall or (hall.level or 1) <= level then
				return cost, "hallLevel"
			end
		end
	else
		local beacon = MatchStore.beacon(target)
		if not beacon or beacon.owner ~= seat.seatId then
			return nil, "notOwner"
		end
		local level = beacon.level or 1
		if level >= RulesConfig.maxLevel then
			return nil, "maxLevel"
		end
		cost = RulesConfig.beaconLevels[level]
		if (beacon.upgradeProgress or 0) > 0 then
			return cost, "busy"
		end
	end
	if seat.gold < cost.gold or seat.wood < cost.wood then
		return cost, "resources"
	end
	return cost, nil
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
	Controller.rallyPick = nil
	Controller.groups = {}
	Controller.queuedPoints = {}
	Controller.queueMode = false
	Controller.selection = { mode = "all" }
	Controller.selectBeacon(nil)
	syncSelection()
	Controller.selectionChanged:fire(Controller.selection, true)
end

-- Keep the highlight in sync when squads spawn or fall.
MatchStore.stateChanged:connect(syncSelection)

return Controller
