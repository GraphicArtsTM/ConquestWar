--!strict
-- Parties of the lobby (stage 7o): two players of one lobby server search together — on one
-- team in a quick 2 v 2, in one match in a quick FFA (Shared/Matchmaking keeps a party whole).
-- The leader starts and stops the search for both; leaving, or leaving the server, ends the
-- party. An invite waits INVITE_SECONDS for an answer. A party lives on one lobby server: after
-- a match the players come back to the lobby as two again.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")

local Party = {}

Party.size = 2
local INVITE_SECONDS = 60

export type Group = { id: string, leader: Player, members: { Player } }

local partyOf: { [Player]: Group } = {}
local invites: { [Player]: { from: Player, at: number } } = {} -- invited player -> invite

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
	local from = invite.from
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
	return g, nil
end

-- Ends the player's party (a party of two has no one left to lead). Returns the players who
-- were in it (to stop their search), or an empty list.
function Party.leave(player: Player): { Player }
	local group = partyOf[player]
	if not group then
		return {}
	end
	for _, member in group.members do
		partyOf[member] = nil
	end
	return group.members
end

-- The player left the server: their party ends and their invites are dropped.
function Party.removed(player: Player): { Player }
	invites[player] = nil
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
	local sent = {}
	local others = {}
	for _, other in Players:GetPlayers() do
		if other ~= player then
			local theirs = inviteOf(other)
			if theirs and theirs.from == player then
				table.insert(sent, other.UserId)
			end
			table.insert(others, { userId = other.UserId, name = other.DisplayName, inParty = partyOf[other] ~= nil })
		end
	end
	return {
		members = members,
		leader = group ~= nil and group.leader == player,
		invite = if invite then { userId = invite.from.UserId, name = invite.from.DisplayName } else nil,
		sent = sent,
		others = others,
	}
end

return Party
