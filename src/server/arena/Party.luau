--!strict
-- Parties of the lobby (stage 7o): players of one lobby server search together — on one
-- team in a quick 2 v 2, in one match in a quick FFA (Shared/Matchmaking keeps a party whole).
-- The leader starts and stops the search for everyone. An invite waits INVITE_SECONDS for an
-- answer. A party lives on one lobby server: after a match the players come back to the lobby
-- and the party forms again.
-- Stage 9n: up to four (a whole FFA match or a custom 2 v 2 of friends). One who leaves goes
-- alone, the rest stay together (the leader's crown passes on); the leader can also send one
-- out; a party of one is no party.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local Party = {}

Party.size = 4
local INVITE_SECONDS = 60

export type Group = { id: string, leader: Player, members: { Player } }

local partyOf: { [Player]: Group } = {}
local invites: { [Player]: { from: Player, at: number } } = {} -- invited player -> invite
local gone: { [Player]: boolean } = setmetatable({}, { __mode = "k" }) :: any -- leaving now
local REMOTE_SECONDS = 90 -- an invite to another server waits this long (stage 7q)
local remoteSent: { [number]: { from: Player, at: number } } = {} -- friend's userId -> inviter here
local remoteInvites: { [Player]: { fromUserId: number, name: string, jobId: string, at: number } } = {}
local failedAt: { [Player]: number } = {}
local REMOTE_GAP = 5 -- seconds between one player's invites to other servers
local lastRemote: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any

function Party.of(player: Player): Group?
	return partyOf[player]
end

local function inviteOf(player: Player): { from: Player, at: number }?
	local invite = invites[player]
	if invite and (os.clock() - invite.at > INVITE_SECONDS or invite.from.Parent ~= Players) then
		invites[player] = nil
		return nil
	end
	return invite
end

-- `from` invites `to` (a player of this server). Returns (true) or (nil, reason): "self",
-- "notHere", "inParty" (the invited one is in a party), "partyFull", "pending" (already invited).
function Party.invite(from: Player, to: Player?): (boolean?, string?)
	if not to or to.Parent ~= Players then
		return nil, "notHere"
	elseif to == from then
		return nil, "self"
	elseif partyOf[to] then
		return nil, "inParty"
	end
	local mine = partyOf[from]
	if mine and (#mine.members >= Party.size or mine.leader ~= from) then
		return nil, "partyFull"
	end
	local pending = inviteOf(to)
	if pending and pending.from == from then
		return nil, "pending"
	end
	invites[to] = { from = from, at = os.clock() }
	return true, nil
end

-- `player` joins the party of `from` (made now when `from` has none).
local function join(from: Player, player: Player): (Group?, string?)
	if partyOf[player] then
		return nil, "inParty"
	end
	local group = partyOf[from]
	if group and (#group.members >= Party.size or group.leader ~= from) then
		return nil, "partyFull"
	end
	if not group then
		group = { id = HttpService:GenerateGUID(false), leader = from, members = { from } }
		partyOf[from] = group
	end
	local g = group :: Group
	table.insert(g.members, player)
	partyOf[player] = g
	invites[player] = nil
	remoteInvites[player] = nil
	return g, nil
end

-- Invites to a Roblox friend on another lobby server (stage 7q) -----------------------------------
-- The inviter's server keeps what it sent (`remoteSent`); the friend's server shows the invite;
-- accepting teleports the friend here, and this server (never the teleport data) decides that
-- the newcomer joins: Party.claimRemote on arrival.

-- `from` invites the friend `toUserId` who plays on another lobby server. Returns (true) or
-- (nil, reason): "partyFull", "pending".
function Party.sendRemote(from: Player, toUserId: number): (boolean?, string?)
	local mine = partyOf[from]
	if mine and (#mine.members >= Party.size or mine.leader ~= from) then
		return nil, "partyFull"
	end
	local sent = remoteSent[toUserId]
	if sent and sent.from == from and os.clock() - sent.at < REMOTE_SECONDS then
		return nil, "pending"
	end
	if os.clock() - (lastRemote[from] or -math.huge) < REMOTE_GAP then
		return nil, "slowDown" -- invites to other servers cost the game's message budget
	end
	lastRemote[from] = os.clock()
	remoteSent[toUserId] = { from = from, at = os.clock() }
	return true, nil
end

-- The invite could not be sent: forget it.
function Party.cancelRemote(from: Player, toUserId: number)
	local sent = remoteSent[toUserId]
	if sent and sent.from == from then
		remoteSent[toUserId] = nil
	end
end

-- An invite from another server arrived for `player`.
function Party.remoteInvite(player: Player, fromUserId: number, name: string, jobId: string)
	if partyOf[player] then
		return -- already plays with someone: the invite is dropped
	end
	remoteInvites[player] = { fromUserId = fromUserId, name = name, jobId = jobId, at = os.clock() }
end

-- The other server's invite `player` answers (taken: one answer). Nil when there is none.
function Party.takeRemote(player: Player): { fromUserId: number, name: string, jobId: string, at: number }?
	local invite = remoteInvites[player]
	remoteInvites[player] = nil
	if invite and os.clock() - invite.at <= REMOTE_SECONDS then
		return invite
	end
	return nil
end

-- A player arrived: if someone here invited them from this server, they join that party now.
function Party.claimRemote(player: Player): Group?
	local sent = remoteSent[player.UserId]
	remoteSent[player.UserId] = nil
	if not sent or os.clock() - sent.at > REMOTE_SECONDS + 60 or sent.from.Parent ~= Players or gone[sent.from] then
		return nil
	end
	return (join(sent.from, player))
end

-- The teleport to the friend's server failed: the menu says so for a while.
function Party.remoteFailed(player: Player)
	failedAt[player] = os.clock()
end

-- The invited player's answer. Returns (the party) or (nil, reason): "noInvite", "inParty", "partyFull".
function Party.answer(player: Player, accept: boolean): (Group?, string?)
	local invite = inviteOf(player)
	invites[player] = nil
	if not invite then
		return nil, "noInvite"
	end
	if not accept then
		return nil, nil
	end
	return join(invite.from, player)
end

-- Stage 7p: a party back from its match. The first one back waits here (RESTORE_SECONDS); the
-- next one with the same party id forms the party with them, everyone after joins it (9n: up to
-- four), the old leader leading again. Returns the party (a fresh id) or nil while the first
-- one waits alone.
local RESTORE_SECONDS = 10 * 60
type WaitSlot = { player: Player, lead: boolean, at: number, group: Group? }
local waiting: { [string]: WaitSlot } = {}

function Party.restore(player: Player, id: string, lead: boolean): Group?
	local slot: WaitSlot? = waiting[id]
	if slot and os.clock() - slot.at > RESTORE_SECONDS then
		slot = nil
	end
	local formed = slot and slot.group
	if formed and partyOf[formed.leader] == formed and #formed.members < Party.size then
		if partyOf[player] then
			return nil -- already plays with someone else
		end
		invites[player] = nil
		table.insert(formed.members, player)
		partyOf[player] = formed
		if lead then
			formed.leader = player
		end
		return formed
	end
	if not slot or formed or slot.player == player or slot.player.Parent ~= Players or gone[slot.player] then
		waiting[id] = { player = player, lead = lead, at = os.clock(), group = nil }
		return nil
	end
	local first = slot :: WaitSlot
	if partyOf[player] or partyOf[first.player] then
		waiting[id] = nil
		return nil -- one of them already plays with someone else
	end
	local leader = if lead and not first.lead then player else first.player
	local other = if leader == player then first.player else player
	invites[player], invites[first.player] = nil, nil
	local group: Group = { id = HttpService:GenerateGUID(false), leader = leader, members = { leader, other } }
	partyOf[leader], partyOf[other] = group, group
	first.group = group -- the others of the match join this party when they come
	return group
end

-- The player leaves their party (stage 9n: the others stay together, the next one leads; a
-- party of one ends). Returns everyone who was in it (their search stops: the lineup changed),
-- or an empty list.
function Party.leave(player: Player): { Player }
	local group = partyOf[player]
	if not group then
		return {}
	end
	local before = table.clone(group.members)
	partyOf[player] = nil
	local index = table.find(group.members, player)
	if index then
		table.remove(group.members, index)
	end
	if #group.members <= 1 then
		for _, member in group.members do
			partyOf[member] = nil
		end
		table.clear(group.members)
	elseif group.leader == player then
		group.leader = group.members[1]
	end
	return before
end

-- The leader sends `userId` out of the party (stage 9n). Returns (everyone who was in it) or
-- (nil, reason): "partyLeader" (only the leader), "notMember".
function Party.kick(leader: Player, userId: number): ({ Player }?, string?)
	local group = partyOf[leader]
	if not group or group.leader ~= leader then
		return nil, "partyLeader"
	end
	for _, member in group.members do
		if member.UserId == userId and member ~= leader then
			return Party.leave(member), nil
		end
	end
	return nil, "notMember"
end

-- The player left the server: their party ends and their invites are dropped.
function Party.removed(player: Player): { Player }
	gone[player] = true -- still in Players while PlayerRemoving runs
	invites[player] = nil
	remoteInvites[player] = nil
	failedAt[player] = nil
	for userId, sent in remoteSent do
		if sent.from == player then
			remoteSent[userId] = nil
		end
	end
	for id, entry in waiting do
		if entry.player == player and not entry.group then
			waiting[id] = nil -- a formed party stays open for the rest of the match's party
		end
	end
	for invited, invite in invites do
		if invite.from == player then
			invites[invited] = nil
		end
	end
	return Party.leave(player)
end

-- What the lobby screen of `player` shows: the party, an invite waiting for an answer, the
-- invites sent, and the other players of this server (to invite).
function Party.stateFor(player: Player): { [string]: any }
	local group = partyOf[player]
	local members = {}
	if group then
		for _, member in group.members do
			table.insert(
				members,
				{ userId = member.UserId, name = member.DisplayName, leader = member == group.leader }
			)
		end
	end
	local invite = inviteOf(player)
	local stored = remoteInvites[player]
	local remote = if stored and os.clock() - stored.at <= REMOTE_SECONDS then stored else nil
	if stored and not remote then
		remoteInvites[player] = nil
	end
	local sentRemote = {}
	for userId, s in remoteSent do
		if s.from == player and os.clock() - s.at <= REMOTE_SECONDS then
			table.insert(sentRemote, userId)
		end
	end
	local failedTime = failedAt[player]
	local failed = failedTime ~= nil and os.clock() - failedTime <= 10
	if failedTime and not failed then
		failedAt[player] = nil
	end
	local sent = {}
	local others = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and not gone[other] then
			local theirs = inviteOf(other)
			if theirs and theirs.from == player then
				table.insert(sent, other.UserId)
			end
			table.insert(others, { userId = other.UserId, name = other.DisplayName, inParty = partyOf[other] ~= nil })
		end
	end
	return {
		members = members,
		size = Party.size, -- stage 9n: the window shows this many seats
		leader = group ~= nil and group.leader == player,
		invite = if invite
			then { userId = invite.from.UserId, name = invite.from.DisplayName }
			elseif remote then { userId = remote.fromUserId, name = remote.name, remote = true }
			else nil,
		sent = sent,
		sentRemote = sentRemote, -- friends on other servers invited here (stage 7q)
		remoteFailed = if failed then true else nil,
		others = others,
	}
end

return Party
