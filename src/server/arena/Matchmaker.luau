--!nonstrict
-- The lobby's search (GDD "Подбор по режимам"). Every lobby server keeps tickets of its own
-- players in the mode queues (OnlineStore), polls for their assignment and teleports them.
-- One lobby server at a time holds the coordinator lease: it reads the queues, asks
-- Shared/Matchmaking for lineups, reserves an arena server for each, writes the match
-- registry and the assignments. A lone quick-match searcher first gets a bot's seat in a
-- running young match (join in progress), as in the single place.
-- Bot names of a forming group come from a seed of its oldest ticket, so the names the lobby
-- shows arriving are the names the bots wear in the match.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ModeConfig = require(Shared.ModeConfig)
local Matchmaking = require(Shared.Matchmaking)
local PlaceConfig = require(Shared.PlaceConfig)
local BotNames = require(Shared.BotNames)
local Rng = require(Shared.Sim.Rng)

local OnlineStore = require(script.Parent.OnlineStore)

local Matchmaker = {}

local TICKET_TTL = 40 -- seconds; refreshed every TICKET_REFRESH while the player searches
local TICKET_REFRESH = 10
local ASSIGN_TTL = 120
local MATCH_TTL = 2 * 3600
local LEASE_TTL = 8
local QUEUE_READ = 200

type Local = {
	mode: ModeConfig.ModeId,
	joinedAt: number,
	refreshedAt: number,
	teleporting: boolean,
	party: string?, -- the lobby party searching together (stage 7o)
	partySize: number?,
	partyLead: boolean?, -- stage 7p: the party re-forms after the match with the same leader
	written: boolean?, -- stage 8p: the ticket is in the queue (nil while the first write runs)
}

local queued: { [Player]: Local } = {}
local rejoinOf: { [Player]: any } = {} -- mm_active entry of a player who dropped out of a match
local cache: { [string]: { Matchmaking.Ticket } } = {} -- last read of each mode's queue
local changed: () -> () = function() end

local function queueName(modeId: string): string
	return "mm_q_" .. modeId
end

local function jipName(modeId: string): string
	return "mm_jip_" .. modeId
end

local function newMatchId(): string
	return string.lower(string.sub(HttpService:GenerateGUID(false), 1, 8))
end

local function groupSeed(oldest: Matchmaking.Ticket): number
	return (oldest.userId * 7919 + math.floor(oldest.joinedAt)) % 2147483647
end

local function timingFor(oldest: Matchmaking.Ticket): Matchmaking.QuickTiming
	local rng = Rng.new(groupSeed(oldest) + 17)
	return Matchmaking.quickTiming(rng:nextFloat(), rng:nextFloat())
end

-- Bot names of a group: the same on every server for the same oldest ticket.
local function botNames(oldest: Matchmaking.Ticket, humans: { any }, count: number): { string }
	local taken: { [string]: boolean } = {}
	for _, t in humans do
		taken[string.lower(t.name or "")] = true
	end
	return BotNames.generate(Rng.new(groupSeed(oldest)), count, taken)
end

local function readQueue(modeId: string): { Matchmaking.Ticket }
	local list = {}
	for _, item in OnlineStore.range(queueName(modeId), QUEUE_READ) do
		local v = item.value
		if type(v) == "table" and type(v.userId) == "number" and type(v.joinedAt) == "number" then
			table.insert(list, v)
		end
	end
	cache[modeId] = list
	return list
end

-- The rating a search is matched by (ranked: the banner rating, quick: the hidden skill) and
-- the player's level; set by MatchService from the profile (nil while it is not loaded).
Matchmaker.ratingFor = function(_player: Player, _modeId: string): (number?, number?)
	return nil, nil
end

local function ticketOf(player: Player, entry: Local)
	local rating, level = Matchmaker.ratingFor(player, entry.mode)
	return {
		userId = player.UserId,
		name = player.DisplayName,
		joinedAt = entry.joinedAt,
		jobId = game.JobId,
		rating = rating,
		level = level,
		party = entry.party,
		partySize = entry.partySize,
		partyLead = entry.partyLead,
	}
end

local function writeTicket(player: Player, entry: Local)
	entry.refreshedAt = OnlineStore.now()
	entry.written = OnlineStore.put(
		queueName(entry.mode),
		tostring(player.UserId),
		ticketOf(player, entry),
		entry.joinedAt,
		TICKET_TTL
	)
end

-- Keeps a ticket alive, but never brings back one the coordinator has just taken:
-- "kept", "missing" (taken, or expired) or "failed" (MemoryStore did not answer).
local function refreshTicket(player: Player, entry: Local): string
	entry.refreshedAt = OnlineStore.now()
	local existed = false
	local ok = OnlineStore.updateSorted(
		queueName(entry.mode),
		tostring(player.UserId),
		TICKET_TTL,
		function(old, sortKey)
			if old == nil then
				return nil
			end
			existed = true
			return ticketOf(player, entry), sortKey
		end
	)
	return if not ok then "failed" elseif existed then "kept" else "missing"
end

-- Public: search ------------------------------------------------------------------------------------

-- Starts (or keeps) the player's search. Refused while the player is already on the way to a
-- match (an assignment was taken, or a custom game launched): a second ticket would put them
-- into another lineup they never reach.
function Matchmaker.enqueue(
	player: Player,
	modeId: ModeConfig.ModeId,
	joinedAt: number?,
	party: string?,
	partySize: number?,
	partyLead: boolean?
): boolean
	local old = queued[player]
	if old and (old.teleporting or old.mode == "custom") and joinedAt == nil then
		return false
	end
	if old and old.mode ~= modeId then
		OnlineStore.drop(queueName(old.mode), tostring(player.UserId))
	end
	local entry: Local = {
		mode = modeId,
		joinedAt = joinedAt or (if old and old.mode == modeId then old.joinedAt else OnlineStore.now()),
		refreshedAt = 0,
		teleporting = false,
		party = party,
		partySize = partySize,
		partyLead = partyLead,
	}
	queued[player] = entry
	task.spawn(writeTicket, player, entry)
	changed()
	return true
end

function Matchmaker.cancel(player: Player)
	local entry = queued[player]
	if not entry or entry.teleporting then
		return
	end
	queued[player] = nil
	task.spawn(OnlineStore.drop, queueName(entry.mode), tostring(player.UserId))
	changed()
end

function Matchmaker.isQueued(player: Player): boolean
	return queued[player] ~= nil
end

function Matchmaker.modeOf(player: Player): ModeConfig.ModeId?
	local entry = queued[player]
	return entry and entry.mode
end

function Matchmaker.isTeleporting(player: Player): boolean
	local entry = queued[player]
	return entry ~= nil and (entry.teleporting or entry.mode == "custom")
end

-- Names of the group the player is in: people in order of search, then the bots that have
-- "arrived" so far (quick modes).
-- The lobby's preview of a search (stage 8e): ranked shows the people who fit right now, quick
-- its group of the queue with the bots that "arrived".
local function previewOf(player: Player): Matchmaking.Preview?
	local entry = queued[player]
	if not entry then
		return nil
	end
	return Matchmaking.preview(entry.mode, cache[entry.mode] or {}, player.UserId, OnlineStore.now())
end

function Matchmaker.namesFor(player: Player): { string }
	local entry = queued[player]
	if not entry then
		return {}
	end
	local mode = ModeConfig.get(entry.mode)
	local preview = previewOf(player)
	if not preview then
		return { player.DisplayName }
	end
	local group = preview.group
	local names = {}
	for _, t in group do
		table.insert(names, (t :: any).name or "?")
	end
	if not mode.ranked and #group < mode.seats then
		local need = mode.seats - #group
		local shown = Matchmaking.botsShown(group[1].joinedAt, OnlineStore.now(), need, timingFor(group[1]))
		for _, name in botNames(group[1], group, shown) do
			table.insert(names, name)
		end
	end
	return names
end

-- How the search goes, for the lobby screen: searches in the mode, seconds waited, the rating
-- window (ranked; -1 = any) and seconds until bots join (ranked FFA). Nil when not searching.
function Matchmaker.searchInfo(player: Player): { [string]: number }?
	local entry = queued[player]
	if not entry then
		return nil
	end
	local preview = previewOf(player)
	local waited = math.max(0, OnlineStore.now() - entry.joinedAt)
	if not preview then
		return { searching = 1, waited = math.floor(waited), window = 0 }
	end
	-- whole seconds: the lobby state is sent only when it changes
	return {
		searching = preview.searching,
		waited = math.floor(preview.waited),
		window = preview.window,
		botsIn = if preview.botsIn then math.ceil(preview.botsIn) else nil,
	}
end

-- Rejoin ------------------------------------------------------------------------------------------

function Matchmaker.canRejoin(player: Player): boolean
	local entry = rejoinOf[player]
	return entry ~= nil and (entry.untilAt or 0) > OnlineStore.now()
end

function Matchmaker.rejoin(player: Player): boolean
	local entry = rejoinOf[player]
	if not Matchmaker.canRejoin(player) then
		return false
	end
	rejoinOf[player] = nil
	Matchmaker.cancel(player)
	task.spawn(function()
		local function back(p: Player)
			rejoinOf[p] = entry
			changed()
		end
		if
			not OnlineStore.teleport(
				PlaceConfig.arenaPlaceId,
				{ player },
				entry.code,
				{ matchId = entry.matchId },
				back
			)
		then
			back(player)
		end
	end)
	return true
end

-- Launch ------------------------------------------------------------------------------------------

-- Reserves an arena, writes the registry and the assignments. `seats[i]` is a ticket-like table
-- { userId, name, joinedAt? } for a person or { bot = true, name } for a bot. Returns the match id.
-- Every assignment names the mode and the search (joinedAt) it answers, so a lobby never acts
-- on an answer to a search the player has cancelled or replaced.
local function launch(modeId: ModeConfig.ModeId, seats: { any }, custom: any?): string?
	local code, privateId = OnlineStore.reserve(PlaceConfig.arenaPlaceId)
	if not code then
		return nil
	end
	local matchId = newMatchId()
	local record = {
		matchId = matchId,
		mode = modeId,
		code = code,
		privateId = privateId,
		createdAt = OnlineStore.now(),
		seats = seats,
		custom = custom,
	}
	if not OnlineStore.set("mm_match", matchId, record, MATCH_TTL) then
		return nil
	end
	-- Stage 8p: every person's answer is written before anyone leaves the queue. When one write
	-- fails, the answers written are taken back and the tickets stay: the next round forms
	-- the lineup again. (A lobby that already took its answer sends that player to this
	-- arena; the match record stays for them, and the missing seats play as takeover bots.)
	local written = {}
	for _, seat in seats do
		if not seat.bot then
			local ok = OnlineStore.set("mm_assign", tostring(seat.userId), {
				matchId = matchId,
				code = code,
				mode = modeId,
				joinedAt = seat.joinedAt,
			}, ASSIGN_TTL)
			if not ok then
				for _, userId in written do
					OnlineStore.remove("mm_assign", tostring(userId))
				end
				warn(string.format("[GeneralsConquest] lineup %s (%s) not sent: an answer failed", matchId, modeId))
				return nil
			end
			table.insert(written, seat.userId)
		end
	end
	if modeId ~= "custom" then
		for _, userId in written do
			OnlineStore.drop(queueName(modeId), tostring(userId))
		end
	end
	print(string.format("[GeneralsConquest] lineup %s (%s): %d seat(s)", matchId, modeId, #seats))
	return matchId
end

-- The host of a custom room starts it: everyone in the room goes to one reserved arena.
-- `plan[i]` is the member on seat i or false for a bot (Shared/Rooms.seatPlan: a 2 v 2 room keeps
-- its teams). `partyOf` marks the members of the host's lobby party, who come back to the lobby
-- together after the match (stage 9n).
function Matchmaker.launchCustom(
	plan: { any },
	settings: any,
	partyOf: { [Player]: { id: string, lead: boolean } }?
): boolean
	local mode = ModeConfig.resolve("custom", settings)
	local seats = {}
	local members: { Player } = {}
	local taken = {}
	for i = 1, mode.seats do
		local member = plan[i]
		if member then
			local party = partyOf and partyOf[member]
			seats[i] = {
				userId = member.UserId,
				name = member.DisplayName,
				party = if party then party.id else nil,
				partyLead = if party then party.lead else nil,
			}
			table.insert(members, member)
			taken[string.lower(member.DisplayName)] = true
		end
	end
	local names = BotNames.generate(Rng.new(math.random(1, 2 ^ 30)), mode.seats - #members, taken)
	local nextName = 1
	for i = 1, mode.seats do
		if not seats[i] then
			seats[i] = { bot = true, name = names[nextName] or ("player" .. i) }
			nextName += 1
		end
	end
	local matchId = launch("custom", seats, settings)
	if not matchId then
		return false
	end
	-- the members wait for their assignment like searchers (no ticket in a queue)
	for _, member in members do
		queued[member] = { mode = "custom", joinedAt = OnlineStore.now(), refreshedAt = math.huge, teleporting = false }
	end
	changed()
	return true
end

-- Coordinator ---------------------------------------------------------------------------------------

local function holdLease(): boolean
	local t = OnlineStore.now()
	local ok, value = OnlineStore.update("mm_lease", "coordinator", LEASE_TTL, function(old)
		if old == nil or old.jobId == game.JobId or (old.untilAt or 0) < t then
			return { jobId = game.JobId, untilAt = t + LEASE_TTL }
		end
		return nil
	end)
	return ok and type(value) == "table" and value.jobId == game.JobId
end

-- A lone quick-match searcher takes a bot's seat in a young running match when there is one.
local function routeLone(modeId: ModeConfig.ModeId, ticket: Matchmaking.Ticket): boolean
	local t = OnlineStore.now()
	-- seats still open: the free ones minus those held for players on the way
	local function open(v: any): number
		local held = 0
		if type(v.pending) == "table" then
			for _, at in v.pending do
				if type(at) == "number" and t - at < PlaceConfig.jipHoldSeconds then
					held += 1
				end
			end
		end
		return (v.free or 0) - held
	end
	for _, item in OnlineStore.range(jipName(modeId), 10) do
		local v = item.value
		if type(v) == "table" and open(v) > 0 and (v.routeUntil or 0) > t then
			local claimed = false
			OnlineStore.updateSorted(jipName(modeId), item.key, 20, function(old, sortKey)
				if type(old) == "table" and open(old) > 0 then
					old.pending = if type(old.pending) == "table" then old.pending else {}
					old.pending[tostring(ticket.userId)] = t
					claimed = true
					return old, sortKey
				end
				return nil
			end)
			if claimed then
				-- stage 8p: the ticket leaves the queue only with the answer written
				if
					not OnlineStore.set(
						"mm_assign",
						tostring(ticket.userId),
						{ matchId = v.matchId, code = v.code, jip = true, mode = modeId, joinedAt = ticket.joinedAt },
						ASSIGN_TTL
					)
				then
					return false
				end
				OnlineStore.drop(queueName(modeId), tostring(ticket.userId))
				return true
			end
		end
	end
	return false
end

local function coordinate()
	local t = OnlineStore.now()
	for modeId, mode in ModeConfig.modes do
		if mode.queueable then
			local tickets = readQueue(modeId)
			if #tickets > 0 then
				if mode.joinInProgress and #tickets == 1 and routeLone(modeId, tickets[1]) then
					continue
				end
				local lineups = Matchmaking.assemble(modeId, tickets, t, timingFor)
				local byUser = {}
				for _, ticket in tickets do
					byUser[ticket.userId] = ticket
				end
				for _, lineup in lineups do
					local humans, first = {}, nil
					for _, userId in lineup.seats do
						local ticket = byUser[userId]
						if ticket then
							table.insert(humans, ticket)
							if not first or ticket.joinedAt < first.joinedAt then
								first = ticket
							end
						end
					end
					local names = if first then botNames(first, humans, lineup.bots) else {}
					local seats, nextName = {}, 1
					for i, userId in lineup.seats do
						local ticket = byUser[userId]
						if ticket then
							seats[i] = {
								userId = ticket.userId,
								name = ticket.name,
								joinedAt = ticket.joinedAt,
								rating = ticket.rating,
								level = ticket.level,
								party = ticket.party, -- stage 7p: the arena knows who came together
								partyLead = ticket.partyLead,
							}
						else
							seats[i] = { bot = true, name = names[nextName] or ("player" .. i) }
							nextName += 1
						end
					end
					launch(modeId, seats, nil)
				end
			end
		end
	end
end

-- Local loop -----------------------------------------------------------------------------------------

-- Does an assignment answer this search (and not an older, cancelled one)?
local function answers(assign: any, entry: Local): boolean
	if assign.mode ~= entry.mode then
		return false
	end
	if entry.mode == "custom" then
		return true
	end
	return type(assign.joinedAt) == "number" and math.abs(assign.joinedAt - entry.joinedAt) < 0.01
end

-- Stage 8p: a searcher whose ticket is not in the queue (the first write failed, or it expired
-- while MemoryStore was down) gets it written again, unless the coordinator has already
-- answered: the coordinator writes the assignment before it takes the ticket, so no answer
-- after a missing ticket means the ticket was lost, not taken.
local function restoreTicket(player: Player, entry: Local)
	local ok, assign = OnlineStore.read("mm_assign", tostring(player.UserId))
	if not ok or queued[player] ~= entry then
		entry.refreshedAt = OnlineStore.now() -- try again at the next refresh
		return
	end
	if type(assign) == "table" and assign.matchId and answers(assign, entry) then
		return -- the next poll takes it
	end
	writeTicket(player, entry)
end

local function pollAssignments()
	-- a copy: the loop yields (MemoryStore calls) while handlers add and remove searches
	local list = {}
	for player, entry in queued do
		table.insert(list, { player = player, entry = entry })
	end
	for _, item in list do
		local player, entry = item.player, item.entry
		if queued[player] ~= entry then
			continue -- cancelled or replaced meanwhile
		end
		if player.Parent ~= Players then
			queued[player] = nil
			task.spawn(OnlineStore.drop, queueName(entry.mode), tostring(player.UserId))
		elseif not entry.teleporting then
			local assign = OnlineStore.get("mm_assign", tostring(player.UserId))
			if type(assign) == "table" and assign.matchId and not answers(assign, entry) then
				-- an answer to an older search: the arena plays that seat with a bot
				OnlineStore.remove("mm_assign", tostring(player.UserId))
			elseif queued[player] == entry and type(assign) == "table" and assign.matchId then
				entry.teleporting = true
				OnlineStore.remove("mm_assign", tostring(player.UserId))
				-- a ticket written again just before the answer came must not join another lineup
				OnlineStore.drop(queueName(entry.mode), tostring(player.UserId))
				changed()
				task.spawn(function()
					-- a failed teleport puts the player back in the search with the time already waited
					local function back(p: Player)
						if p.Parent == Players and entry.mode ~= "custom" then
							Matchmaker.enqueue(
								p,
								entry.mode,
								entry.joinedAt,
								entry.party,
								entry.partySize,
								entry.partyLead
							)
						elseif p.Parent == Players then
							queued[p] = nil
							changed()
						end
					end
					local ok = OnlineStore.teleport(
						PlaceConfig.arenaPlaceId,
						{ player },
						assign.code,
						{ matchId = assign.matchId, jip = assign.jip == true, mode = entry.mode },
						back
					)
					if not ok then
						back(player)
					end
				end)
			elseif entry.written == false then
				restoreTicket(player, entry)
			elseif entry.written and OnlineStore.now() - entry.refreshedAt >= TICKET_REFRESH then
				if refreshTicket(player, entry) == "missing" and queued[player] == entry then
					restoreTicket(player, entry)
				end
			end
		end
	end
end

local function pollRejoins()
	for _, player in Players:GetPlayers() do
		if not queued[player] then
			local entry = OnlineStore.get("mm_active", tostring(player.UserId))
			local had = rejoinOf[player] ~= nil
			rejoinOf[player] = if type(entry) == "table" then entry else nil
			if had ~= (rejoinOf[player] ~= nil) then
				changed()
			end
		end
	end
end

function Matchmaker.start(onChanged: () -> ())
	changed = onChanged
	Players.PlayerRemoving:Connect(function(player)
		local entry = queued[player]
		queued[player] = nil
		rejoinOf[player] = nil
		if entry and not entry.teleporting then
			task.spawn(OnlineStore.drop, queueName(entry.mode), tostring(player.UserId))
		end
	end)
	task.spawn(function()
		local lastRejoin = 0
		while true do
			pcall(pollAssignments)
			-- keep the group previews fresh for the modes our players search
			local modes = {}
			for _, entry in queued do
				modes[entry.mode] = true
			end
			for modeId in modes do
				if ModeConfig.get(modeId).queueable then
					readQueue(modeId)
				end
			end
			if next(queued) then
				changed()
			end
			if os.clock() - lastRejoin > 4 then
				lastRejoin = os.clock()
				pcall(pollRejoins)
			end
			task.wait(1.5)
		end
	end)
	task.spawn(function()
		while true do
			if holdLease() then
				local ok, err = pcall(coordinate)
				if not ok then
					warn("[GeneralsConquest] coordinator: " .. tostring(err))
				end
			end
			task.wait(2)
		end
	end)
end

-- For the tests (stage 8p): the local loop and the launch without the timers.
Matchmaker._test = {
	launch = function(modeId, seats, custom)
		return launch(modeId, seats, custom)
	end,
	poll = function()
		pollAssignments()
	end,
	entry = function(player: Player)
		return queued[player]
	end,
}

return Matchmaker
