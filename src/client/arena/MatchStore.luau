--!nonstrict
-- Client copy of the match: the latest server state, a short buffer for interpolation
-- and helpers for "which seat am I", time left and squad positions at render time.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Signal = require(Common:WaitForChild("Signal"))

local MatchStore = {}

MatchStore.snapshot = nil -- NetSnapshot of the current match
MatchStore.state = nil -- latest NetState
MatchStore.stateAt = 0 -- os.clock() when it arrived
MatchStore.results = nil -- NetResults once finished
MatchStore.lobby = nil -- NetLobbyState

MatchStore.matchStarted = Signal.new() -- (snapshot) new match id
MatchStore.stateChanged = Signal.new() -- (state)
MatchStore.eventsReceived = Signal.new() -- (events)
MatchStore.resultsReceived = Signal.new() -- (results)
MatchStore.lobbyChanged = Signal.new() -- (lobby)

local BUFFER = 24
local RENDER_DELAY_TICKS = 1.5
local buffer: { { tick: number, squads: { [number]: any } } } = {}

local function indexSquads(state)
	local map = {}
	for _, squad in state.squads do
		map[squad.id] = squad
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

function MatchStore.applySnapshot(snapshot)
	local isNew = MatchStore.snapshot == nil or MatchStore.snapshot.matchId ~= snapshot.matchId
	MatchStore.snapshot = snapshot
	if isNew then
		buffer = {}
		MatchStore.results = nil
		MatchStore.state = nil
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
	table.insert(buffer, { tick = state.tick, squads = indexSquads(state) })
	if #buffer > BUFFER then
		table.remove(buffer, 1)
	end
	MatchStore.stateChanged:fire(state)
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

function MatchStore.secondsLeft(): number
	return math.max(0, (RulesConfig.matchTicks - MatchStore.estimateTick()) * RulesConfig.tickSeconds)
end

function MatchStore.seat(seatId: number?)
	local state = MatchStore.state
	if not state or not seatId then
		return nil
	end
	return state.seats[seatId]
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
		table.sort(list, function(a, b)
			return a.slot < b.slot
		end)
	end
	return list
end

function MatchStore.squadBySlot(slot: number)
	for _, squad in MatchStore.mySquads() do
		if squad.slot == slot then
			return squad
		end
	end
	return nil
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

-- Interpolated position and facing of a squad, ~150 ms behind the newest state.
function MatchStore.squadPose(id: number): (number?, number?, number?, number?)
	local renderTick = MatchStore.estimateTick() - RENDER_DELAY_TICKS
	local older, newer = nil, nil
	for i = #buffer, 1, -1 do
		local entry = buffer[i]
		if entry.squads[id] then
			if entry.tick <= renderTick then
				older = entry
				break
			end
			newer = entry
		end
	end
	if older and newer and newer.tick > older.tick then
		local a, b = older.squads[id], newer.squads[id]
		local t = math.clamp((renderTick - older.tick) / (newer.tick - older.tick), 0, 1)
		return a.x + (b.x - a.x) * t, a.z + (b.z - a.z) * t, b.fx, b.fz
	end
	local entry = older or newer
	if entry then
		local s = entry.squads[id]
		return s.x, s.z, s.fx, s.fz
	end
	return nil, nil, nil, nil
end

function MatchStore.applyResults(results)
	if MatchStore.snapshot and results.matchId ~= MatchStore.snapshot.matchId then
		return
	end
	MatchStore.results = results
	MatchStore.resultsReceived:fire(results)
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

function MatchStore.clear()
	MatchStore.snapshot = nil
	MatchStore.state = nil
	MatchStore.results = nil
	buffer = {}
end

return MatchStore
