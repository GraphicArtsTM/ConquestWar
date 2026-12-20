--!strict
-- Custom game rooms of one lobby server (stage 9n), with no Roblox services: the server keeps
-- its rooms here and the headless tests run the same rules. A member is any value the caller
-- uses for a person (a Player on the server, a table in the tests).
--
--   * Every room has its own host, settings, members and teams; a server holds many rooms, so
--     a group of friends always gets a room of its own (before 9n one room per server: friends
--     who found a stranger's room open could not play together).
--   * A room belongs to its host's lobby party: the party joins it, a new party mate is pulled
--     in (MatchService does that, Rooms only keeps the rooms).
--   * 2 v 2: each member is on team 1 or 2, at most two per team; a newcomer goes to the
--     emptier team and the host moves people between the teams. The seats follow the teams
--     (team 1 = seats 1 and 2), empty seats get bots.

local ModeConfig = require("./ModeConfig")

local Rooms = {}

export type Room = {
	id: string,
	host: any,
	members: { any },
	teams: { [any]: number }, -- member -> team (1 or 2), kept in every format
	settings: ModeConfig.CustomSettings,
}

export type State = {
	rooms: { [string]: Room },
	byMember: { [any]: Room },
	count: number,
}

function Rooms.new(): State
	return { rooms = {}, byMember = {}, count = 0 }
end

function Rooms.roomOf(state: State, member: any): Room?
	return state.byMember[member]
end

local function modeOf(room: Room): ModeConfig.Mode
	return ModeConfig.resolve("custom", room.settings)
end

-- How many seats each team of the room's format has ({} without teams).
local function teamSeats(room: Room): { [number]: number }
	local out = {}
	local teams = modeOf(room).teams
	if teams then
		for _, team in teams do
			out[team] = (out[team] or 0) + 1
		end
	end
	return out
end

local function teamCount(room: Room, team: number): number
	local n = 0
	for _, member in room.members do
		if room.teams[member] == team then
			n += 1
		end
	end
	return n
end

-- The emptier team (team 1 on a tie).
local function emptierTeam(room: Room, except: any?): number
	local a, b = 0, 0
	for _, member in room.members do
		if member ~= except then
			if room.teams[member] == 1 then
				a += 1
			elseif room.teams[member] == 2 then
				b += 1
			end
		end
	end
	return if b < a then 2 else 1
end

-- In 2 v 2 no team holds more people than seats: the overflow moves to the other team.
local function balance(room: Room)
	local seats = teamSeats(room)
	for team = 1, 2 do
		local cap = seats[team]
		if cap then
			local other = 3 - team
			for i = #room.members, 1, -1 do
				local member = room.members[i]
				if teamCount(room, team) <= cap then
					break
				end
				if room.teams[member] == team and teamCount(room, other) < (seats[other] or 0) then
					room.teams[member] = other
				end
			end
		end
	end
end

function Rooms.create(state: State, host: any, settings: ModeConfig.CustomSettings?): Room
	Rooms.leave(state, host)
	state.count += 1
	local room: Room = {
		id = "room" .. state.count,
		host = host,
		members = { host },
		teams = { [host] = 1 },
		settings = ModeConfig.sanitizeCustom(settings),
	}
	state.rooms[room.id] = room
	state.byMember[host] = room
	return room
end

-- `member` joins `room` (leaving any other room). Returns (true) or (nil, "roomFull").
function Rooms.join(state: State, room: Room, member: any): (boolean?, string?)
	if state.byMember[member] == room then
		return true, nil
	end
	if #room.members >= modeOf(room).seats then
		return nil, "roomFull"
	end
	Rooms.leave(state, member)
	table.insert(room.members, member)
	room.teams[member] = emptierTeam(room, member)
	state.byMember[member] = room
	balance(room)
	return true, nil
end

-- `member` leaves their room: the host's seat passes to the next member, an empty room ends.
-- Returns the room left (nil when the member was in none).
function Rooms.leave(state: State, member: any): Room?
	local room = state.byMember[member]
	if not room then
		return nil
	end
	state.byMember[member] = nil
	room.teams[member] = nil
	local index = table.find(room.members, member)
	if index then
		table.remove(room.members, index)
	end
	if #room.members == 0 then
		state.rooms[room.id] = nil
	elseif room.host == member then
		room.host = room.members[1]
	end
	return room
end

-- The host changes the settings. Returns (true) or (nil, "roomFull") when the room holds more
-- people than the new format seats.
function Rooms.setSettings(room: Room, raw: any): (boolean?, string?)
	local settings = ModeConfig.sanitizeCustom(raw)
	if #room.members > ModeConfig.resolve("custom", settings).seats then
		return nil, "roomFull"
	end
	room.settings = settings
	balance(room)
	return true, nil
end

-- The host moves `member` to the other team (2 v 2). Returns (true) or (nil, reason):
-- "noTeams" (not a team format), "notMember", "teamFull".
function Rooms.moveTeam(room: Room, member: any): (boolean?, string?)
	local seats = teamSeats(room)
	if not seats[1] then
		return nil, "noTeams"
	elseif not table.find(room.members, member) then
		return nil, "notMember"
	end
	local other = 3 - (room.teams[member] or 1)
	if teamCount(room, other) >= (seats[other] or 0) then
		return nil, "teamFull"
	end
	room.teams[member] = other
	return true, nil
end

-- The seats of the match: `plan[i]` is the member on seat i, false for a bot. Without teams the
-- members sit in the order they came; in 2 v 2 each team takes its own seats.
function Rooms.seatPlan(room: Room): { any }
	local mode = modeOf(room)
	local plan = table.create(mode.seats, false)
	local teams = mode.teams
	if not teams then
		for i, member in room.members do
			if i <= mode.seats then
				plan[i] = member
			end
		end
		return plan
	end
	local spill = {}
	for _, member in room.members do
		local placed = false
		for seat, team in teams do
			if team == room.teams[member] and plan[seat] == false then
				plan[seat] = member
				placed = true
				break
			end
		end
		if not placed then
			table.insert(spill, member)
		end
	end
	for _, member in spill do
		for seat = 1, mode.seats do
			if plan[seat] == false then
				plan[seat] = member
				break
			end
		end
	end
	return plan
end

-- What a member's screen shows: the host, the settings and the seats in order (people with
-- their team, bots as empty seats). `info(member)` gives { userId, name }.
function Rooms.view(room: Room, viewer: any, info: (any) -> { userId: number, name: string }): { [string]: any }
	local mode = modeOf(room)
	local seats: { { [string]: any } } = {}
	for i, member in Rooms.seatPlan(room) do
		if member then
			local who = info(member)
			table.insert(seats, {
				seat = i,
				userId = who.userId,
				name = who.name,
				host = member == room.host,
				team = if mode.teams then mode.teams[i] else nil,
			})
		else
			table.insert(seats, { seat = i, bot = true, team = if mode.teams then mode.teams[i] else nil })
		end
	end
	local names = {}
	for _, member in room.members do
		table.insert(names, info(member).name)
	end
	return {
		id = room.id,
		host = info(room.host).name,
		isHost = room.host == viewer,
		member = table.find(room.members, viewer) ~= nil,
		members = names,
		seats = seats,
		settings = room.settings,
	}
end

return Rooms
