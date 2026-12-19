--!nonstrict
-- Client copy of the match: the latest server state, a short buffer for interpolation,
-- the generated world of this match (same seed as the server) and helpers for
-- "which seat am I", time left, positions at render time and building lookups.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))
local ModeConfig = require(Shared:WaitForChild("ModeConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Signal = require(Common:WaitForChild("Signal"))

local MatchStore = {}

MatchStore.snapshot = nil -- NetSnapshot of the current match
MatchStore.state = nil -- latest NetState (decoded)
MatchStore.stateAt = 0 -- os.clock() when it arrived
MatchStore.results = nil -- NetResults once finished
MatchStore.lobby = nil -- NetLobbyState
MatchStore.profile = nil -- Profile.view of my profile ({ loaded = false } until the server read it)
MatchStore.reward = nil -- Profile.Applied of my last finished match (or { matchId, failed = true })
MatchStore.world = nil -- World of this match (terrain, trees, occupancy) for placement and views
MatchStore.tutorialFight = false -- the training's raid is on: the battle music (stage 9h)

MatchStore.matchStarted = Signal.new() -- (snapshot) new match id
MatchStore.stateChanged = Signal.new() -- (state)
MatchStore.eventsReceived = Signal.new() -- (events)
MatchStore.resultsReceived = Signal.new() -- (results)
MatchStore.lobbyChanged = Signal.new() -- (lobby)
MatchStore.profileChanged = Signal.new() -- (profile)
MatchStore.rewardReceived = Signal.new() -- (reward)
MatchStore.worldChanged = Signal.new() -- (world) a new world was generated
MatchStore.treesCut = Signal.new() -- (cells)

-- Where my camp was last attacked (a building or a worker): the HUD's "To the attack" button
-- and the map's warning ping. Set by the HUD from the events.
MatchStore.alertAt = nil :: Vector3?
MatchStore.alertTime = -math.huge
-- Ally signals on the field ({ seat, kind, x, z, untilAt }): SocialView adds them, the map shows them.
MatchStore.signals = {} :: { { seat: number, kind: string, x: number, z: number, untilAt: number } }

local BUFFER = 24
local RENDER_DELAY_TICKS = 1.5
local buffer: { { tick: number, squads: { [number]: any }, workers: { [number]: any } } } = {}
local buildingById: { [number]: any } = {}
local occBuildings: { [number]: { number } } = {} -- building id -> occupied cells in world.occ

local function indexById(list)
	local map = {}
	for _, item in list do
		map[item.id] = item
	end
	return map
end

function MatchStore.matchId(): string?
	return if MatchStore.snapshot then MatchStore.snapshot.matchId else nil
end

function MatchStore.mySeat(): number?
	return if MatchStore.snapshot then MatchStore.snapshot.yourSeat else nil
end

function MatchStore.timeScale(): number
	return if MatchStore.snapshot then MatchStore.snapshot.timeScale or 1 else 1
end

-- Keeps world.occ in step with the buildings of the latest state (for the placement ghost).
local function syncOccupancy(state)
	local world = MatchStore.world
	if not world then
		return
	end
	local seen = {}
	for _, b in state.buildings do
		seen[b.id] = true
		if not occBuildings[b.id] then
			local size = RulesConfig.buildings[b.btype].size
			local cells = {}
			for z = b.cz, b.cz + size - 1 do
				for x = b.cx, b.cx + size - 1 do
					local i = MapConfig.index(x, z)
					world.occ[i] = b.id
					table.insert(cells, i)
				end
			end
			occBuildings[b.id] = cells
		end
	end
	for id, cells in occBuildings do
		if not seen[id] then
			for _, i in cells do
				if world.occ[i] == id then
					world.occ[i] = 0
				end
			end
			occBuildings[id] = nil
		end
	end
end

local function buildWorld(snapshot)
	local world = WorldGen.generate(snapshot.seed)
	if snapshot.goneTrees then
		WorldGen.removeTrees(world, snapshot.goneTrees)
	end
	MatchStore.world = world
	occBuildings = {}
	MatchStore.worldChanged:fire(world)
end

function MatchStore.applySnapshot(snapshot)
	MapConfig.use(snapshot.map) -- no map: the valley (the training too)
	local isNew = MatchStore.snapshot == nil or MatchStore.snapshot.matchId ~= snapshot.matchId
	MatchStore.snapshot = snapshot
	if isNew then
		buffer = {}
		MatchStore.seatLevels = {}
		MatchStore.seatLooks = {}
		MatchStore.seatMastery = {}
		MatchStore.results = nil
		MatchStore.state = nil
		buildWorld(snapshot)
	elseif snapshot.goneTrees and MatchStore.world then
		-- Rejoin / resync: trees cut while we were away.
		WorldGen.removeTrees(MatchStore.world, snapshot.goneTrees)
		MatchStore.treesCut:fire(snapshot.goneTrees)
	end
	MatchStore.applyState(snapshot.state)
	if isNew then
		MatchStore.matchStarted:fire(snapshot)
	end
end

function MatchStore.applyState(state)
	if not MatchStore.snapshot or state.matchId ~= MatchStore.snapshot.matchId then
		return
	end
	if MatchStore.state and state.tick < MatchStore.state.tick then
		return -- reordered packet
	end
	MatchStore.state = state
	MatchStore.stateAt = os.clock()
	buildingById = indexById(state.buildings)
	syncOccupancy(state)
	table.insert(buffer, { tick = state.tick, squads = indexById(state.squads), workers = indexById(state.workers) })
	if #buffer > BUFFER then
		table.remove(buffer, 1)
	end
	MatchStore.stateChanged:fire(state)
end

-- Events that change the world are applied here before the views see them.
function MatchStore.applyEvents(events)
	for _, event in events do
		if event.kind == "trees" and event.cells and MatchStore.world then
			WorldGen.removeTrees(MatchStore.world, event.cells)
			MatchStore.treesCut:fire(event.cells)
		end
	end
	MatchStore.eventsReceived:fire(events)
end

-- Ticks estimated from the last state (the server sends ~10 states per second).
function MatchStore.estimateTick(): number
	local state = MatchStore.state
	if not state then
		return 0
	end
	if state.phase ~= "Running" or state.tick == 0 and not MatchStore.isStarted() then
		return state.tick
	end
	local elapsed = (os.clock() - MatchStore.stateAt) * RulesConfig.ticksPerSecond * MatchStore.timeScale()
	return state.tick + math.min(elapsed, 3)
end

function MatchStore.isStarted(): boolean
	local snapshot = MatchStore.snapshot
	return snapshot ~= nil and Workspace:GetServerTimeNow() >= snapshot.countdownEndsAt
end

function MatchStore.countdownLeft(): number
	local snapshot = MatchStore.snapshot
	if not snapshot then
		return 0
	end
	return snapshot.countdownEndsAt - Workspace:GetServerTimeNow()
end

-- Mode of the current match (ModeConfig): its length and teams.
function MatchStore.mode(): ModeConfig.Mode
	local snapshot = MatchStore.snapshot
	return ModeConfig.resolve(if snapshot then snapshot.mode else nil, if snapshot then snapshot.custom else nil)
end

-- (the training has no clock: TutorialRunner)
function MatchStore.matchTicks(): number
	if MatchStore.isTutorial() then
		return math.huge
	end
	return MatchStore.mode().matchTicks
end

function MatchStore.lastMinuteTick(): number
	if MatchStore.isTutorial() then
		return math.huge
	end
	return ModeConfig.lastMinuteTick(MatchStore.mode())
end

-- Allies (2 v 2): different seats of one team.
function MatchStore.isAlly(a: number, b: number): boolean
	local mode = MatchStore.mode()
	return a ~= b and mode.teams ~= nil and ModeConfig.teamOf(mode, a) == ModeConfig.teamOf(mode, b)
end

-- My ally's seat id (2 v 2), if any.
function MatchStore.allySeat(): number?
	local me = MatchStore.mySeat()
	if not me then
		return nil
	end
	for seatId = 1, MatchStore.mode().seats do
		if MatchStore.isAlly(me, seatId) then
			return seatId
		end
	end
	return nil
end

-- The mode chosen in the menu for "Find match" (and "Play again").
MatchStore.selectedMode = ModeConfig.defaultMode

function MatchStore.secondsLeft(): number
	return math.max(0, (MatchStore.matchTicks() - MatchStore.estimateTick()) * RulesConfig.tickSeconds)
end

function MatchStore.seat(seatId: number?)
	local state = MatchStore.state
	if not state or not seatId then
		return nil
	end
	return state.seats[seatId]
end

function MatchStore.mySeatInfo()
	return MatchStore.seat(MatchStore.mySeat())
end

function MatchStore.mySquads(): { any }
	local list = {}
	local state = MatchStore.state
	local mine = MatchStore.mySeat()
	if state and mine then
		for _, squad in state.squads do
			if squad.seat == mine then
				table.insert(list, squad)
			end
		end
	end
	return list
end

function MatchStore.squad(id: number)
	local state = MatchStore.state
	if not state then
		return nil
	end
	for _, squad in state.squads do
		if squad.id == id then
			return squad
		end
	end
	return nil
end

function MatchStore.building(id: number?)
	if not id then
		return nil
	end
	return buildingById[id]
end

function MatchStore.myBuildings(btype: string?): { any }
	local list = {}
	local state = MatchStore.state
	local mine = MatchStore.mySeat()
	if state and mine then
		for _, b in state.buildings do
			if b.seat == mine and (btype == nil or b.btype == btype) then
				table.insert(list, b)
			end
		end
	end
	return list
end

function MatchStore.myTownHall()
	return MatchStore.myBuildings("TownHall")[1]
end

function MatchStore.beacon(id: string)
	local state = MatchStore.state
	if not state then
		return nil
	end
	for _, beacon in state.beacons do
		if beacon.id == id then
			return beacon
		end
	end
	return nil
end

function MatchStore.mineGold(id: number): number?
	local state = MatchStore.state
	if state and state.mines then
		for _, mine in state.mines do
			if mine.id == id then
				return mine.gold
			end
		end
	end
	return nil
end

-- World center of a NetBuilding.
function MatchStore.buildingCenter(b): (number, number)
	return MapConfig.rectCenter(b.cx, b.cz, RulesConfig.buildings[b.btype].size)
end

local function pose(kind: string, id: number): (number?, number?, number?, number?)
	local renderTick = MatchStore.estimateTick() - RENDER_DELAY_TICKS
	local older, newer = nil, nil
	for i = #buffer, 1, -1 do
		local entry = buffer[i]
		if entry[kind][id] then
			if entry.tick <= renderTick then
				older = entry
				break
			end
			newer = entry
		end
	end
	if older and newer and newer.tick > older.tick then
		local a, b = older[kind][id], newer[kind][id]
		local t = math.clamp((renderTick - older.tick) / (newer.tick - older.tick), 0, 1)
		return a.x + (b.x - a.x) * t, a.z + (b.z - a.z) * t, b.fx, b.fz
	end
	local entry = older or newer
	if entry then
		local s = entry[kind][id]
		return s.x, s.z, s.fx, s.fz
	end
	return nil, nil, nil, nil
end

-- Interpolated position and facing, ~150 ms behind the newest state.
function MatchStore.squadPose(id: number): (number?, number?, number?, number?)
	return pose("squads", id)
end

function MatchStore.workerPose(id: number): (number?, number?, number?, number?)
	return pose("workers", id)
end

function MatchStore.applyResults(results)
	if MatchStore.snapshot and results.matchId ~= MatchStore.snapshot.matchId then
		return
	end
	MatchStore.results = results
	MatchStore.resultsAt = os.clock()
	MatchStore.resultsReceived:fire(results)
end

-- stage 9b: the match ends with a short finale on the battlefield (fireworks over the winner,
-- the camera on them) before the results window opens.
MatchStore.FINALE = 2.6
function MatchStore.resultsOpen(): boolean
	local results = MatchStore.results
	if results == nil then
		return false
	end
	local at = MatchStore.resultsAt
	return at == nil or os.clock() - at >= MatchStore.FINALE
end

function MatchStore.applyLobby(lobby)
	MatchStore.lobby = lobby
	MatchStore.lobbyChanged:fire(lobby)
end

-- Tutorial mode: the client runs its own local simulation and ignores the server's match
-- messages until it leaves (lobby updates still arrive).
MatchStore.localMode = false

function MatchStore.enterLocal()
	MatchStore.localMode = true
	MatchStore.clear()
end

function MatchStore.leaveLocal()
	MatchStore.localMode = false
	MatchStore.clear()
end

function MatchStore.isTutorial(): boolean
	return MatchStore.snapshot ~= nil and MatchStore.snapshot.tutorial == true
end

-- Rating level badges of the seats of the current match ({ [tostring(seatId)] = level }).
MatchStore.seatLevels = {} :: { [string]: number }

-- What every seat wears ({ [tostring(seatId)] = { emblem, frame, title? } }); a seat without
-- an entry wears the defaults.
MatchStore.seatLooks = {} :: { [string]: { [string]: string? } }
MatchStore.seatMastery = {} :: { [string]: { [string]: number } }

function MatchStore.applySeatLevels(payload)
	local snapshot = MatchStore.snapshot
	if snapshot and payload.matchId == snapshot.matchId and type(payload.levels) == "table" then
		MatchStore.seatLevels = payload.levels
		MatchStore.seatLooks = if type(payload.looks) == "table" then payload.looks else {}
		MatchStore.seatMastery = if type(payload.mastery) == "table" then payload.mastery else {}
	end
end

-- The mastery level of a seat's troop type or hero (stage 7i; 0: none or unknown).
function MatchStore.masteryLevel(seatId: number?, kind: string): number
	local levels = if seatId then MatchStore.seatMastery[tostring(seatId)] else nil
	local level = if type(levels) == "table" then levels[kind] else nil
	return if type(level) == "number" then level else 0
end

function MatchStore.seatLook(seatId: number?): { [string]: string? }
	local look = (if seatId then MatchStore.seatLooks[tostring(seatId)] else nil) or {}
	-- the "classic looks for all" setting (stage 7l): others wear the defaults, titles stay
	local settings = MatchStore.profile and MatchStore.profile.settings
	if settings and settings.classicLooks and seatId ~= MatchStore.mySeat() then
		return { title = look.title }
	end
	return look
end

function MatchStore.seatLevel(seatId: number?): number?
	return if seatId then MatchStore.seatLevels[tostring(seatId)] else nil
end

function MatchStore.applyProfile(profile)
	MatchStore.profile = profile
	MatchStore.profileAt = os.clock() -- the profile's timers count down from here
	MatchStore.profileChanged:fire(profile)
end

function MatchStore.applyReward(reward)
	MatchStore.reward = reward
	MatchStore.rewardReceived:fire(reward)
end

-- The reward of a match, once the server saved it (nil while it is still being saved).
function MatchStore.rewardFor(matchId: string?)
	local reward = MatchStore.reward
	if reward and matchId and reward.matchId == matchId then
		return reward
	end
	return nil
end

function MatchStore.clear()
	MatchStore.snapshot = nil
	MatchStore.state = nil
	MatchStore.results = nil
	buffer = {}
	buildingById = {}
	occBuildings = {}
	table.clear(MatchStore.signals)
end

return MatchStore
