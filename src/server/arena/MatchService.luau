--!nonstrict
-- Match lifecycle. The server's role (Shared/PlaceConfig) decides where the search runs:
--   * solo (Studio, unknown place): local queue (per mode) -> roster closes -> 3 s countdown
--     -> simulation -> results, all on this server;
--   * lobby: the search goes to Matchmaker (MemoryStore queues, teleports to a reserved arena);
--     custom rooms gather here and start on an arena too;
--   * arena: one match per reserved server, from the registry record of its lineup; people who
--     have not arrived after PlaceConfig.arrivalSeconds play as takeover bots until they come;
--     menus and "Play again" teleport back to the lobby.
-- Quick match (GDD section 6): when nobody else comes, bots arrive in the queue one by one
-- under believable nicknames, like players; a player who searches while a quick match with
-- bots is younger than 0:45 takes a bot's seat at once. A disconnected player's seat is
-- driven by a takeover bot; the same user can return within 75 s while the match is running.
-- All game rules live in Shared/Sim/MatchSim; this module only feeds it validated input.

local HttpService = game:GetService("HttpService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared.Protocol)
local RulesConfig = require(Shared.RulesConfig)
local MapConfig = require(Shared.MapConfig)
local MatchSim = require(Shared.Sim.MatchSim)
local ModeConfig = require(Shared.ModeConfig)
local BotNames = require(Shared.BotNames)
local NetCodec = require(Shared.NetCodec)
local BotBrain = require(Shared.Sim.BotBrain)
local Rng = require(Shared.Sim.Rng)

local Net = require(script.Parent.Net)
local ArenaBuilder = require(script.Parent.ArenaBuilder)
local PlaceConfig = require(Shared.PlaceConfig)
local OnlineStore = require(script.Parent.OnlineStore)
local Matchmaker = require(script.Parent.Matchmaker)
local Party = require(script.Parent.Party)
local Rooms = require(Shared.Rooms)
local ProfileService = require(script.Parent.ProfileService)
local Analytics = require(script.Parent.Analytics)
local Elo = require(Shared.Elo)
local Catalog = require(Shared.Catalog)
local Progress = require(Shared.Progress)

local ROLE: PlaceConfig.Role = PlaceConfig.role(game.PlaceId, RunService:IsStudio())

local C2S, S2C = Protocol.C2S, Protocol.S2C

local MatchService = {}

local MAX_STEPS_PER_FRAME = 60
local BROADCAST_INTERVAL = 0.1

type Match = {
	id: string,
	mode: ModeConfig.Mode,
	custom: ModeConfig.CustomSettings?,
	seed: number,
	sim: MatchSim.Sim,
	humansAtStart: number,
	countdownEndsAt: number,
	started: boolean,
	finished: boolean,
	acc: number,
	lastBroadcast: number,
	seatByUser: { [number]: number },
	playerBySeat: { [number]: Player? },
	brains: { [number]: BotBrain.Brain },
	lastCommander: { [number]: Vector3 },
	rejoinDeadline: { [number]: number },
	leftForGood: { [number]: boolean },
	pendingEvents: { any },
	results: any?,
	stream: NetCodec.EncodeStream, -- delta packets of the state
	forceKeyframe: boolean, -- someone just took a snapshot: next packet is a keyframe
	online: any?, -- arena: the registry record of the lineup
	joinTick: { [number]: number }, -- seat -> tick a player took it over from a bot
	rewardPending: { [number]: boolean }, -- userId -> the profile write of this match is under way
	arrived: { [number]: boolean }, -- seat -> its person played on it at some point
	goneTick: { [number]: number }, -- seat -> tick its person last left it (cleared on return)
	botLevel: any, -- Types.BotLevel of the bots of this match
	lineupRating: { [number]: { rating: number?, level: number? } }, -- seat -> from the search ticket
	partyOf: { [number]: { id: string, lead: boolean } }, -- seat -> its lobby party (stage 7p)
}

local KEYFRAME_EVERY = 20 -- packets (2 s): late joiners pick up the stream at the next one

local queue: { Player } = {}
local queueSince: number? = nil
local queueModeOf: { [Player]: ModeConfig.ModeId } = {}
local queueJoinedAt: { [Player]: number } = {}
-- Bots "arriving" in the forming quick match: names and arrival times, shown like players.
type Fill = { mode: ModeConfig.ModeId, bots: { { name: string, at: number } }, nextAt: number }
local fill: Fill? = nil
local nameRng = Random.new()
local active: Match? = nil
local inResults: { [Player]: boolean } = {}
local leaving: { [Player]: boolean } = {} -- arena: on the way back to the lobby
local builtMap = MapConfig.key -- the map the server's arena parts (beacons, anchors) show

-- Custom games being gathered on this server (Shared/Rooms): the host sets one up, the host's
-- lobby party is in it, the host starts it (empty seats get bots). Stage 9n: many rooms per
-- server, one for each group of friends (before, one room per server).
local rooms = Rooms.new()

local function leaveCustom(player: Player)
	Rooms.leave(rooms, player)
end

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function timeScale(): number
	if RunService:IsStudio() then
		local value = Workspace:GetAttribute("FB_TimeScale")
		if typeof(value) == "number" and value > 0 then
			return math.clamp(value, 0.1, 30)
		end
	end
	return 1
end

local function newId(): string
	return string.sub(HttpService:GenerateGUID(false), 1, 8)
end

local function queueIndex(player: Player): number?
	return table.find(queue, player)
end

local function removeFromQueue(player: Player)
	local index = queueIndex(player)
	if index then
		table.remove(queue, index)
	end
	queueModeOf[player] = nil
	queueJoinedAt[player] = nil
	if #queue == 0 then
		queueSince = nil
		fill = nil
	end
end

-- Bot nicknames ------------------------------------------------------------------------
-- A pool of generated names already checked against Roblox: a name that belongs to a real
-- account is thrown away, so a bot never wears someone's username. Checks run in the
-- background and only while a known account ("Roblox") resolves, i.e. the service answers.
-- Without the service (a Studio place that is not published, an outage) bots use
-- generated names unchecked and a warning is printed once.

local namePool: { string } = {}
local NAME_POOL_SIZE = 16
local warnedUnchecked = false

local function serviceAnswers(): boolean
	local ok, id = pcall(function()
		return Players:GetUserIdFromNameAsync("Roblox")
	end)
	return ok and id == 1
end

local function refillNames()
	while true do
		if #namePool < NAME_POOL_SIZE and serviceAnswers() then
			local rng = Rng.new(nameRng:NextInteger(1, 2 ^ 31 - 2))
			for _ = 1, NAME_POOL_SIZE - #namePool do
				local name = BotNames.one(rng)
				local taken = pcall(function()
					return Players:GetUserIdFromNameAsync(name)
				end)
				if not taken and not table.find(namePool, name) then
					table.insert(namePool, name)
				end
				task.wait(0.5) -- gentle on the web API
			end
		end
		task.wait(5)
	end
end

-- One bot nickname not used by anyone in `taken` (lower-case names).
local function takeBotName(taken: { [string]: boolean }): string
	for i = #namePool, 1, -1 do
		local name = namePool[i]
		if not taken[string.lower(name)] then
			table.remove(namePool, i)
			taken[string.lower(name)] = true
			return name
		end
	end
	if not warnedUnchecked then
		warnedUnchecked = true
		warn("[GeneralsConquest] bot names are not checked against Roblox accounts (name service unavailable)")
	end
	local name = BotNames.one(Rng.new(nameRng:NextInteger(1, 2 ^ 31 - 2)), taken)
	taken[string.lower(name)] = true
	return name
end

-- Studio: the FB_BotLevel attribute of Workspace forces a bot level (nil: by the players).
local function forcedBotLevel(): any
	local value = Workspace:GetAttribute("FB_BotLevel")
	if RunService:IsStudio() and typeof(value) == "string" and RulesConfig.botLevels[value] then
		return value
	end
	return nil
end

local function seatOf(player: Player): number?
	if not active then
		return nil
	end
	return active.seatByUser[player.UserId]
end

-- The human currently controlling a seat of the running match, if any.
local function controlledSeat(player: Player): number?
	local match = active
	if not match or match.finished then
		return nil
	end
	local seatId = match.seatByUser[player.UserId]
	if not seatId then
		return nil
	end
	local seat = match.sim.seats[seatId]
	if seat.mode == "Human" and match.playerBySeat[seatId] == player then
		return seatId
	end
	return nil
end

local function canRejoin(player: Player): boolean
	local match = active
	if not match or match.finished then
		return false
	end
	local seatId = match.seatByUser[player.UserId]
	if not seatId or match.leftForGood[seatId] then
		return false
	end
	local deadline = match.rejoinDeadline[seatId]
	return match.sim.seats[seatId].mode == "TakeoverBot" and deadline ~= nil and now() <= deadline
end

local function lobbyStateFor(player: Player)
	local phase = "Idle"
	local match = active
	local playing = controlledSeat(player) ~= nil
	if match and not match.finished then
		phase = if match.started then "Running" else "Countdown"
	elseif inResults[player] then
		phase = "Results"
	end
	if #queue > 0 and not playing and phase ~= "Results" then
		phase = if phase == "Idle" then "Queue" else phase
	end
	-- People searching for my mode and the bots that "arrived", in order of arrival.
	local myMode = queueModeOf[player]
	local arrivals = {}
	for _, queued in queue do
		if myMode == nil or queueModeOf[queued] == myMode then
			table.insert(arrivals, { name = queued.DisplayName, at = queueJoinedAt[queued] or 0 })
		end
	end
	local current = fill
	if current and myMode == current.mode then
		local free = math.max(0, ModeConfig.get(myMode).seats - #arrivals)
		for i = 1, math.min(free, #current.bots) do
			table.insert(arrivals, current.bots[i])
		end
	end
	table.sort(arrivals, function(a, b)
		return a.at < b.at
	end)
	local names = {}
	for _, row in arrivals do
		table.insert(names, row.name)
	end
	local room = Rooms.roomOf(rooms, player)
	local custom = if room
		then Rooms.view(room, player, function(member: Player)
			return { userId = member.UserId, name = member.DisplayName }
		end)
		else nil
	-- stage 9n: out of the room while the party still sits in one ("Custom game (2)" rejoins it)
	local partyRoomSize: number? = nil
	local group = if room then nil else Party.of(player)
	for _, mate in (if group then group.members else {}) do
		local theirs = Rooms.roomOf(rooms, mate)
		if theirs and theirs.host == mate then
			partyRoomSize = #theirs.members
		end
	end
	local state = {
		phase = phase,
		custom = custom,
		partyRoom = partyRoomSize,
		queuedNames = names,
		inQueue = queueIndex(player) ~= nil,
		queueDeadline = nil,
		inMatch = playing,
		matchId = if match then match.id else nil,
		canRejoin = canRejoin(player),
		queueMode = myMode,
		matchMode = if match then match.mode.id else nil,
		teleporting = false,
		search = nil :: { [string]: number }?,
	}
	if ROLE == "lobby" then
		state.inQueue = Matchmaker.isQueued(player)
		state.phase = if state.inQueue then "Queue" else "Idle"
		state.queuedNames = Matchmaker.namesFor(player)
		state.queueMode = Matchmaker.modeOf(player)
		state.search = Matchmaker.searchInfo(player) -- stage 8e
		state.teleporting = Matchmaker.isTeleporting(player)
		state.canRejoin = Matchmaker.canRejoin(player)
		state.party = Party.stateFor(player) -- stage 7o
	elseif ROLE == "arena" and (not match or leaving[player]) then
		state.teleporting = true -- the lineup is gathering here, or the player is leaving for the lobby
	end
	return state
end

-- Stage 7r: a busy lobby (30+ players) changes often; a player gets their state only when it
-- differs from the last one sent, and the broadcasts of one frame go out once.
local lastLobbyJson: { [Player]: string } = setmetatable({}, { __mode = "k" }) :: any
local lobbyFlushQueued = false

local function sendLobbyState(player: Player)
	local state = lobbyStateFor(player)
	local ok, json = pcall(function()
		return HttpService:JSONEncode(state)
	end)
	if ok and lastLobbyJson[player] == json then
		return
	end
	lastLobbyJson[player] = if ok then json else nil
	Net.send(S2C.LobbyState, player, state)
end

local function broadcastLobbyState()
	if lobbyFlushQueued then
		return
	end
	lobbyFlushQueued = true
	task.defer(function()
		lobbyFlushQueued = false
		for _, player in Players:GetPlayers() do
			sendLobbyState(player)
		end
	end)
end

-- The seats of the player's lobby party mates in this match (stage 7q: 🤝 on the scoreboard).
local function partySeatsFor(match: Match, player: Player): { number }?
	local seatId = match.seatByUser[player.UserId]
	local mine = seatId and match.partyOf[seatId]
	if not mine then
		return nil
	end
	local seats = {}
	for other, party in match.partyOf do
		if other ~= seatId and party.id == mine.id then
			table.insert(seats, other)
		end
	end
	return seats
end

local function snapshotFor(match: Match, player: Player)
	match.forceKeyframe = true
	return {
		partySeats = partySeatsFor(match, player),
		matchId = match.id,
		protocol = Protocol.version,
		rulesVersion = RulesConfig.rulesVersion,
		seed = match.seed,
		yourSeat = controlledSeat(player),
		countdownEndsAt = match.countdownEndsAt,
		timeScale = timeScale(),
		humansAtStart = match.humansAtStart,
		mode = match.mode.id,
		map = match.sim.map,
		custom = match.custom,
		goneTrees = NetCodec.encodeCells(match.sim.goneTrees),
		state = NetCodec.encode(MatchSim.toNetState(match.sim)),
	}
end

-- The rating level badge and the looks (emblem, frame, title) of every seat (GDD sections 6 and
-- 9: bots look like players). A person shows their banner rating level and what they wear once
-- this server knows their profile; a bot shows the level of its difficulty's nominal rating,
-- spread by +-150 by its name, and an emblem and frame picked by its name, so bots differ.
local function nameHash(name: string): number
	local hash = 0
	for i = 1, #name do
		hash = (hash * 31 + string.byte(name, i)) % 100003
	end
	return hash
end

-- Bots wear what anyone can buy: never a legendary item, nor an exclusive one (the starter
-- pack's, an event's, a trail's, a gift's, a set's frame: stage 7v fix).
local botEmblems: { string } = {}
local botFrames: { string } = {}
local botCaptures: { string } = {}
local botArmies: { string } = {} -- faction sets (stage 8i)
for _, item in Catalog.items do
	if item.rarity ~= "legendary" and not item.exclusive then
		if item.slot == "emblem" then
			table.insert(botEmblems, item.id)
		elseif item.slot == "frame" then
			table.insert(botFrames, item.id)
		elseif item.slot == "capture" then
			table.insert(botCaptures, item.id)
		elseif item.slot == "army" and item.rarity ~= "free" then
			table.insert(botArmies, item.id)
		end
	end
end

local function seatInfo(
	match: Match
): ({ [string]: number }, { [string]: { [string]: string? } }, { [string]: { [string]: number } })
	local levels, looks, mastery = {}, {}, {}
	for _, seat in match.sim.seats do
		local userId = seat.userId
		local key = tostring(seat.seatId)
		if userId and ProfileService.isKnown(userId) then
			local rating = ProfileService.ratingOf(userId)
			levels[key] = (Elo.levelOf(rating))
			looks[key] = ProfileService.looksOf(userId)
			mastery[key] = ProfileService.masteryOf(userId)
		elseif not userId then
			local level = RulesConfig.botLevels[match.botLevel]
			local base = if level then level.rating else Elo.start
			local hash = nameHash(seat.name)
			levels[key] = (Elo.levelOf(base + hash % 301 - 150))
			looks[key] = {
				emblem = botEmblems[hash % #botEmblems + 1],
				-- most bots, like most players, keep the plain frame
				frame = if hash % 3 == 0 then botFrames[(hash // 3) % #botFrames + 1] else Catalog.defaults.frame,
				-- a capture effect now and then (stage 7v)
				capture = if hash % 4 == 1
					then botCaptures[(hash // 4) % #botCaptures + 1]
					else Catalog.defaults.capture,
				-- some bots march under a faction set (stage 8i), most in the classic look
				army = if hash % 5 < 2 then botArmies[(hash // 5) % #botArmies + 1] else Catalog.defaults.army,
			}
		end
	end
	return levels, looks, mastery
end

local function sendSeatLevels(match: Match, player: Player?)
	local levels, looks, mastery = seatInfo(match)
	local payload = { matchId = match.id, levels = levels, looks = looks, mastery = mastery }
	if player then
		Net.send(S2C.SeatLevels, player, payload)
	else
		Net.broadcast(S2C.SeatLevels, payload)
	end
end

local function sendSnapshot(player: Player)
	local match = active
	if match then
		Net.send(S2C.Snapshot, player, snapshotFor(match, player))
		sendSeatLevels(match, player)
	end
end

-- Commander avatars ------------------------------------------------------------------

local function rootOf(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- The avatar goes where its hero is: a living hero where it stands (after a rejoin or a
-- character reset the hero is not pulled home), a fallen one in front of the Town Hall.
local function pivotToBase(player: Player, seatId: number)
	local character = player.Character
	if not character then
		return
	end
	local fx, fz = MapConfig.forwardOfSeat(seatId)
	local base = MapConfig.node(MapConfig.baseIdBySeat[seatId])
	local x, z = base.x + fx * 20, base.z + fz * 20
	local seat = active and active.sim.seats[seatId]
	if seat and seat.hero.alive then
		x, z = seat.commanderX, seat.commanderZ
	elseif active then
		x, z = MatchSim.homeSpot(active.sim, seatId)
	end
	local pos = Vector3.new(x, 6, z)
	character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
	if active then
		active.lastCommander[seatId] = pos
	end
end

local function pivotToLobby(player: Player)
	local character = player.Character
	if not character then
		return
	end
	local offset = Vector3.new(math.random(-12, 12), 0, math.random(-8, 8))
	local pos = Vector3.new(MapConfig.lobby.x, 4, MapConfig.lobby.z) + offset
	character:PivotTo(CFrame.lookAt(pos, pos - Vector3.new(0, 0, 1)))
end

local function setWalkSpeed(player: Player, speed: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = speed
	end
end

-- The hero fell: the avatar freezes until it rises again at home.
local function onHeroEvent(match: Match, event)
	local player = match.playerBySeat[event.seat]
	if not player then
		return
	end
	if event.kind == "heroDeath" then
		setWalkSpeed(player, 0)
	elseif event.kind == "heroRespawn" then
		pivotToBase(player, event.seat)
		setWalkSpeed(player, RulesConfig.commanderWalkSpeed)
	end
end

-- A simple sword in the avatar's right hand (R15 and R6).
local function giveSword(character: Model)
	local hand = (character:WaitForChild("RightHand", 5) or character:FindFirstChild("Right Arm")) :: BasePart?
	if not hand or character:FindFirstChild("HeroSword") then
		return
	end
	local sword = Instance.new("Model")
	sword.Name = "HeroSword"
	local function piece(name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Color = color
		p.Material = material
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Massless = true
		p.CastShadow = false
		p.CFrame = hand.CFrame * offset
		p.Parent = sword
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = hand
		weld.Part1 = p
		weld.Parent = p
	end
	local down = -hand.Size.Y / 2
	piece("Grip", Vector3.new(0.3, 0.9, 0.3), CFrame.new(0, down, 0), Color3.fromRGB(92, 60, 38), Enum.Material.Wood)
	piece(
		"Guard",
		Vector3.new(1.2, 0.2, 0.3),
		CFrame.new(0, down, -0.3),
		Color3.fromRGB(200, 170, 80),
		Enum.Material.Metal
	)
	piece(
		"Blade",
		Vector3.new(0.25, 0.12, 3.2),
		CFrame.new(0, down, -1.95),
		Color3.fromRGB(215, 220, 230),
		Enum.Material.Metal
	)
	sword.Parent = character
end

-- Validated commander position: inside the arena, at a plausible speed. The army
-- never jumps after a teleported avatar: it only re-plans towards the accepted point.
local function updateCommanders(match: Match, dt: number)
	local maxStep = RulesConfig.commanderMaxSpeed * dt * 1.5 + 0.5
	for seatId, player in match.playerBySeat do
		local seat = match.sim.seats[seatId]
		if player and seat.mode == "Human" and MatchSim.heroDriven(seat) then
			-- the hero acts on its own: the sim walks it, the avatar walks after it
			match.lastCommander[seatId] = Vector3.new(seat.commanderX, 0, seat.commanderZ)
		elseif player and seat.mode == "Human" then
			local root = rootOf(player)
			if root then
				local pos = root.Position
				local last = match.lastCommander[seatId] or pos
				local delta = Vector3.new(pos.X - last.X, 0, pos.Z - last.Z)
				if delta.Magnitude > maxStep then
					delta = delta.Unit * maxStep
				end
				local accepted = Vector3.new(last.X + delta.X, 0, last.Z + delta.Z)
				match.lastCommander[seatId] = accepted
				local look = root.CFrame.LookVector
				MatchSim.setCommander(match.sim, seatId, accepted.X, accepted.Z, look.X, look.Z)
				-- wading through the ford slows the avatar like everyone else
				if seat.hero.alive then
					local want = RulesConfig.commanderWalkSpeed * MatchSim.slowAt(match.sim, accepted.X, accepted.Z)
					local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
					if humanoid and humanoid.WalkSpeed > 0 and math.abs(humanoid.WalkSpeed - want) > 0.01 then
						humanoid.WalkSpeed = want
					end
				end
			end
		end
	end
end

-- Lifecycle -------------------------------------------------------------------------

local function makeBrain(match: Match, seatId: number, styleIndex: number)
	local style = RulesConfig.botStyles[(styleIndex - 1) % #RulesConfig.botStyles + 1]
	local ease = match.mode.botEase == true and not match.custom
	match.brains[seatId] = BotBrain.new(seatId, style, match.seed, match.sim.tick, match.botLevel, ease)
end

-- Rating of the person on a seat: (rating or hidden skill by the mode, level or nil when
-- unknown). The profile this server saw wins; else what the search ticket carried; else the
-- start of the scale.
local function personRating(match: Match, seatId: number): (number, number?)
	local seat = match.sim.seats[seatId]
	local userId = seat and seat.userId
	if userId and ProfileService.isKnown(userId) then
		local rating, skill, level = ProfileService.ratingOf(userId)
		return if match.mode.ranked then rating else skill, level
	end
	local t = match.lineupRating[seatId]
	return (t and t.rating) or Elo.start, t and t.level
end

-- Bot difficulty by the people of the match (GDD section 6): new players (all under level 5)
-- meet Recruits; otherwise the level whose nominal rating is nearest the people's average
-- (ranked: the banner rating, quick: the hidden skill). Custom games use the host's choice.
local function chooseBotLevel(match: Match): any
	local forced = forcedBotLevel()
	if forced then
		return forced
	elseif match.custom then
		return match.custom.botLevel
	end
	local sum, count, levels, veteran = 0, 0, 0, false
	for _, seat in match.sim.seats do
		if seat.userId then
			local rating, level = personRating(match, seat.seatId)
			sum += rating
			count += 1
			if level then
				levels += 1
				veteran = veteran or level >= 5
			end
		end
	end
	if count == 0 then
		return RulesConfig.defaultBotLevel
	elseif levels == count and not veteran then
		return "Recruit" -- everyone is known and new (an unknown profile is not taken for new)
	end
	local average = sum / count
	local best, bestGap = RulesConfig.defaultBotLevel, math.huge
	for _, id in RulesConfig.botLevelOrder do
		local gap = math.abs(RulesConfig.botLevels[id].rating - average)
		if gap < bestGap then
			best, bestGap = id, gap
		end
	end
	return best
end

-- The map of a new match (stage 7u, weighted since 9m): one of the mode's maps by
-- ModeConfig.mapWeights; a mode with one map (custom: its settings) keeps it.
local function chooseMap(mode: ModeConfig.Mode): string
	return ModeConfig.pickMap(mode, Random.new():NextNumber()) -- weighted (stage 9m)
end

local function startMatch(
	players: { Player },
	modeId: ModeConfig.ModeId,
	botNames: { string },
	customSettings: ModeConfig.CustomSettings?,
	record: any?
)
	local custom = if modeId == "custom" then ModeConfig.sanitizeCustom(customSettings) else nil
	local mode = ModeConfig.resolve(modeId, custom)
	local seatCount = mode.seats
	local seed = Random.new():NextInteger(1, 2 ^ 31 - 2)
	local rng = Rng.new(seed)
	local seatIds = {}
	for i = 1, seatCount do
		table.insert(seatIds, i)
	end
	local seatOrder = Rng.shuffled(rng, seatIds)
	local sideOrder = Rng.shuffled(rng, seatIds)
	local taken: { [string]: boolean } = {}
	for _, player in players do
		taken[string.lower(player.DisplayName)] = true
		taken[string.lower(player.Name)] = true
	end
	for _, name in botNames do
		taken[string.lower(name)] = true
	end

	local inits = {}
	local seatByUser = {}
	local playerBySeat = {}
	local absent: { number } = {}
	local lineupRating = {}
	local partyOf = {}
	if record then
		-- An online lineup: seats as the coordinator laid them out (a 2 v 2 party stays
		-- together). Someone who has not arrived plays as a takeover bot until they come.
		local byUser: { [number]: Player } = {}
		for _, player in players do
			byUser[player.UserId] = player
		end
		for i = 1, seatCount do
			local entry = record.seats[i] or { bot = true }
			if entry.bot or type(entry.userId) ~= "number" then
				local name = if type(entry.name) == "string" then entry.name else takeBotName(taken)
				inits[i] = { mode = "Bot", userId = nil, name = name, side = sideOrder[i] }
			else
				local player = byUser[entry.userId]
				inits[i] = {
					mode = if player then "Human" else "TakeoverBot",
					userId = entry.userId,
					name = if player then player.DisplayName else tostring(entry.name),
					side = sideOrder[i],
				}
				seatByUser[entry.userId] = i
				if type(entry.party) == "string" and #entry.party <= 64 then
					partyOf[i] = { id = entry.party, lead = entry.partyLead == true }
				end
				lineupRating[i] = {
					rating = if type(entry.rating) == "number" then entry.rating else nil,
					level = if type(entry.level) == "number" then entry.level else nil,
				}
				if player then
					playerBySeat[i] = player
				else
					table.insert(absent, i)
				end
			end
		end
	else
		local humanSeat: { [number]: boolean } = {}
		for i = 1, #players do
			humanSeat[seatOrder[i]] = true
		end
		-- The bots that "arrived" in the queue take the free seats under those names.
		local nextBot = 1
		for i = 1, seatCount do
			local name = nil
			if not humanSeat[i] then
				name = botNames[nextBot]
				nextBot += 1
			end
			if not name then
				name = if humanSeat[i] then "" else takeBotName(taken) -- a human seat is named below
			end
			inits[i] = { mode = "Bot", userId = nil, name = name, side = sideOrder[i] }
		end
		for i, player in players do
			local seatId = seatOrder[i]
			inits[seatId] =
				{ mode = "Human", userId = player.UserId, name = player.DisplayName, side = sideOrder[seatId] }
			seatByUser[player.UserId] = seatId
			playerBySeat[seatId] = player
		end
	end

	local match: Match = {
		id = if record then record.matchId else newId(),
		mode = mode,
		custom = custom,
		seed = seed,
		sim = MatchSim.new({
			matchId = "",
			seed = seed,
			seats = inits,
			mode = mode.id,
			custom = custom,
			map = chooseMap(mode),
		}),
		humansAtStart = #players,
		countdownEndsAt = now() + RulesConfig.countdownSeconds,
		started = false,
		finished = false,
		acc = 0,
		lastBroadcast = 0,
		seatByUser = seatByUser,
		playerBySeat = playerBySeat,
		brains = {},
		lastCommander = {},
		rejoinDeadline = {},
		leftForGood = {},
		pendingEvents = {},
		stream = NetCodec.newEncodeStream(),
		forceKeyframe = true,
		results = nil,
		online = record,
		joinTick = {},
		rewardPending = {},
		arrived = {},
		goneTick = {},
		botLevel = RulesConfig.defaultBotLevel,
		lineupRating = lineupRating,
		partyOf = partyOf,
	}
	for seatId in playerBySeat do
		match.arrived[seatId] = true
	end
	match.botLevel = chooseBotLevel(match)
	for _, seatId in absent do
		match.rejoinDeadline[seatId] = now() + RulesConfig.countdownSeconds + RulesConfig.rejoinWindowSeconds
	end
	match.sim.matchId = match.id
	-- The server's beacon parts follow the map (MatchSim.new made it the active one).
	if builtMap ~= match.sim.map then
		ArenaBuilder.build()
		builtMap = match.sim.map
	end
	local personalityIndex = rng:int(1, 3)
	for seatId = 1, seatCount do
		if inits[seatId].mode ~= "Human" then
			makeBrain(match, seatId, personalityIndex)
			personalityIndex += 1
		end
	end
	active = match
	inResults = {}
	for _, player in players do
		removeFromQueue(player)
		leaveCustom(player)
		pivotToBase(player, seatByUser[player.UserId])
	end
	fill = nil
	print(
		string.format(
			"[GeneralsConquest] match %s (%s on %s): %d human(s), seed %d",
			match.id,
			mode.id,
			match.sim.map,
			#players,
			seed
		)
	)
	for _, player in Players:GetPlayers() do
		sendSnapshot(player)
	end
	broadcastLobbyState()
end

-- Ratings at the end of a match ---------------------------------------------------------------

-- Did the person of a seat take part enough for a reward (Progress.qualified)?
local function qualifiedOf(match: Match, seatId: number, result): boolean
	local seat = match.sim.seats[seatId]
	local minutes = 0
	for _ in seat.stats.usefulMinutes do
		minutes += 1
	end
	local seatTicks = (seat.eliminatedTick or result.endTick) - (match.joinTick[seatId] or 0)
	return Progress.qualified(seat.stats.controlTicks, seatTicks, minutes, true)
end

local function botRating(match: Match): number
	local level = RulesConfig.botLevels[match.botLevel]
	if not level then
		return Elo.start
	end
	return RulesConfig.easedLevel(level, match.mode.botEase == true and not match.custom).rating
end

local function rowsBySeat(result): { [number]: any }
	local rows = {}
	for _, row in result.places do
		rows[row.seatId] = row
	end
	return rows
end

-- A ranked match: who of the people left (gone at the end, or stayed but idle: GDD section 6),
-- their rating places (the people who stayed keep their order, the leavers share the last
-- place) and each person's opponents with ratings. A seat whose person never arrived plays as
-- a bot for everyone else and is not rated. Returns userId -> Profile.Rated.
local function rankedPlan(match: Match, result): { [number]: any }
	local rows = rowsBySeat(result)
	local people: { [number]: { userId: number, rating: number, leaver: boolean } } = {}
	for _, seat in match.sim.seats do
		local seatId = seat.seatId
		if seat.userId and match.arrived[seatId] then
			local player = match.playerBySeat[seatId]
			local present = player ~= nil and player.Parent == Players and not match.leftForGood[seatId]
			-- knocked out first and gone after: no leave (their place is already final)
			local gone = match.goneTick[seatId]
			if not present and seat.eliminatedTick and (gone == nil or seat.eliminatedTick <= gone) then
				present = true
			end
			people[seatId] = {
				userId = seat.userId,
				rating = (personRating(match, seatId)),
				leaver = not present or not qualifiedOf(match, seatId, result),
			}
		end
	end
	local stayed = {}
	for _, seat in match.sim.seats do
		local p = people[seat.seatId]
		if not (p and p.leaver) then
			table.insert(stayed, seat.seatId)
		end
	end
	local place: { [number]: number } = {}
	for _, seatId in stayed do
		local better = 0
		for _, other in stayed do
			if rows[other].place < rows[seatId].place then
				better += 1
			end
		end
		place[seatId] = better + 1
	end
	for seatId, p in people do
		if p.leaver then
			place[seatId] = #stayed + 1
		end
	end
	local kind = if #match.sim.seats == 2 then "duel" else "ffa"
	local plan = {}
	for seatId, p in people do
		local opponents = {}
		for _, other in match.sim.seats do
			if other.seatId ~= seatId then
				local o = people[other.seatId]
				table.insert(opponents, {
					rating = if o then o.rating else botRating(match),
					place = place[other.seatId],
					bot = o == nil,
				})
			end
		end
		plan[p.userId] = {
			seatId = seatId,
			leaver = p.leaver,
			rated = { kind = kind, place = place[seatId], opponents = opponents, left = p.leaver },
		}
	end
	return plan
end

-- The hidden skill input of one person of a quick match (Profile.Skill).
local function skillFor(match: Match, result, seatId: number): any
	local rows = rowsBySeat(result)
	local me = rows[seatId]
	if not me then
		return nil
	end
	local function skillOf(other: number): number
		local seat = match.sim.seats[other]
		if seat.userId and match.arrived[other] then
			return (personRating(match, other))
		end
		return botRating(match)
	end
	if match.mode.teams then
		local mate, theirs, count = nil, 0, 0
		for _, seat in match.sim.seats do
			local row = rows[seat.seatId]
			if seat.seatId ~= seatId and row then
				if row.team == me.team then
					mate = skillOf(seat.seatId)
				else
					theirs += skillOf(seat.seatId)
					count += 1
				end
			end
		end
		return {
			kind = "team",
			place = me.place,
			mate = mate,
			theirTeam = if count > 0 then theirs / count else Elo.start,
			won = me.place == 1,
		}
	end
	local opponents = {}
	for _, seat in match.sim.seats do
		local row = rows[seat.seatId]
		if seat.seatId ~= seatId and row then
			table.insert(opponents, {
				rating = skillOf(seat.seatId),
				place = row.place,
				bot = not (seat.userId and match.arrived[seat.seatId]),
			})
		end
	end
	return { kind = "ffa", place = me.place, opponents = opponents }
end

-- Stage 7p: the party mate of `seatId` who played this match on their own seat (at some
-- point), or nil.
local function partyMateOf(match: Match, seatId: number): { userId: number, name: string }?
	local mine = match.partyOf[seatId]
	if not mine then
		return nil
	end
	for userId, other in match.seatByUser do
		local party = match.partyOf[other]
		if other ~= seatId and party and party.id == mine.id and match.arrived[other] then
			local seat = match.sim.seats[other]
			return { userId = userId, name = if seat then tostring(seat.name) else "?" }
		end
	end
	return nil
end

-- Stage 7p: the other people of the match (for the recent list): allies on the same team or the
-- party mate, the others rivals. Only people who actually played (arrived) are listed.
local function metIn(match: Match, seatId: number): { { userId: number, name: string, ally: boolean } }
	local met = {}
	local teams = match.mode.teams
	local mine = match.partyOf[seatId]
	for userId, other in match.seatByUser do
		if other ~= seatId and match.arrived[other] then
			local seat = match.sim.seats[other]
			local ally = (teams ~= nil and teams[other] == teams[seatId])
				or (mine ~= nil and match.partyOf[other] ~= nil and match.partyOf[other].id == mine.id)
			table.insert(met, { userId = userId, name = if seat then tostring(seat.name) else "?", ally = ally })
		end
	end
	return met
end

local function finishMatch(match: Match)
	match.finished = true
	local result = match.sim.result
	match.results = result
	if ROLE == "arena" then
		-- nobody can come back to a finished match: the lobby stops offering it
		for userId, seatId in match.seatByUser do
			if match.rejoinDeadline[seatId] then
				task.spawn(OnlineStore.remove, "mm_active", tostring(userId))
			end
		end
	end
	local plan = if result and match.mode.ranked then rankedPlan(match, result) else {}
	local paid: { [number]: boolean } = {}
	for _, player in Players:GetPlayers() do
		local seatId = match.seatByUser[player.UserId]
		local wasPlaying = seatId ~= nil and not match.leftForGood[seatId] and match.playerBySeat[seatId] == player
		if wasPlaying then
			inResults[player] = true
		end
		local paying = wasPlaying and result ~= nil and match.mode.id ~= "custom"
		Net.send(S2C.Results, player, {
			matchId = match.id,
			yourSeat = if wasPlaying then seatId else nil,
			humansAtStart = match.humansAtStart,
			mode = match.mode.id,
			custom = match.custom,
			map = match.sim.map, -- the map (stage 7u)
			result = result,
			rewardPending = paying,
		})
		if paying and result then
			-- The profile write: once per matchId, wherever it runs (GDD section 11).
			local seat = match.sim.seats[seatId]
			local row = nil
			for _, r in result.places do
				if r.seatId == seatId then
					row = r
				end
			end
			local own = MatchSim.ownStats(seat)
			local qualified = qualifiedOf(match, seatId, result)
			local rated = plan[player.UserId]
			-- places are counted among sides: two teams in 2 v 2, every seat otherwise
			local sides = if match.mode.teams then 2 else match.mode.seats
			local mate = partyMateOf(match, seatId)
			-- 8d: a person's place among bots of the match's level (GDD section 13: a bot of the
			-- player's level should take place 2.5 on average); FFA only, public matches only
			if row and not match.mode.teams and not match.custom then
				local bots = 0
				for _, other in match.sim.seats do
					if other.userId == nil then
						bots += 1
					end
				end
				if bots > 0 then
					Analytics.botMatch(player, row.place, tostring(match.botLevel), match.mode.id, bots)
				end
			end
			local entry = {
				matchId = match.id,
				mode = match.mode.id,
				place = if row then row.place else sides,
				seats = sides,
				qualified = qualified,
				at = DateTime.now().UnixTimestamp,
				-- only what the player did themself: a takeover bot's deeds while they were
				-- away (or before they arrived) count for no quest and no career stat
				captures = own.captures,
				kills = own.kills,
				razed = own.razed,
				deliveries = own.deliveries,
				gathered = own.gathered,
				built = own.built,
				goldGathered = own.goldGathered,
				heroKills = own.heroKills,
				camps = own.camps,
				townHalls = own.townHalls,
				upgrades3 = own.upgrades3,
				score = own.score,
				heroManualSeconds = math.floor(seat.stats.heroManualTicks * RulesConfig.tickSeconds),
				mastery = {
					Guard = own.masteryGuard,
					Ranger = own.masteryRanger,
					Rider = own.masteryRider,
					Ram = own.masteryRam,
					Hero = own.masteryHero,
				},
				rated = if rated then rated.rated else nil,
				skill = if not match.mode.ranked and qualified then skillFor(match, result, seatId) else nil,
				left = if rated and rated.leaver then true else nil,
				premium = if player.MembershipType == Enum.MembershipType.Premium then true else nil,
				withFriend = if mate then true else nil,
				mate = mate,
				met = metIn(match, seatId),
				map = match.sim.map, -- per-map stats (stage 7v)
			}
			local userId = player.UserId
			paid[userId] = true
			match.rewardPending[userId] = true
			task.spawn(function()
				local applied = ProfileService.applyMatch(userId, entry)
				match.rewardPending[userId] = nil
				local target = Players:GetPlayerByUserId(userId)
				if target then
					Net.send(S2C.Reward, target, applied or { matchId = match.id, failed = true })
				end
			end)
		end
	end
	-- Ranked: those who left (gone, or watching from the lobby platform) lose rating as the last place, with the
	-- leave penalty; their profile is written without them.
	if result then
		for userId, p in plan do
			if p.leaver and not paid[userId] then
				local entry = {
					matchId = match.id,
					mode = match.mode.id,
					place = p.rated.place,
					seats = match.mode.seats,
					qualified = false,
					at = DateTime.now().UnixTimestamp,
					captures = 0,
					kills = 0,
					razed = 0,
					deliveries = 0,
					gathered = 0,
					rated = p.rated,
					left = true,
				}
				task.spawn(ProfileService.applyMatch, userId, entry)
			end
		end
	end
	if result then
		local line = {}
		for _, row in result.places do
			table.insert(line, string.format("#%d %s %d", row.place, row.name, row.score))
		end
		print("[GeneralsConquest] match " .. match.id .. " finished: " .. table.concat(line, ", "))
	end
	broadcastLobbyState()
end

local function flushState(match: Match)
	local keyframe = match.forceKeyframe or match.stream.seq % KEYFRAME_EVERY == 0
	match.forceKeyframe = false
	Net.broadcast(S2C.State, NetCodec.encodeDelta(match.stream, MatchSim.toNetState(match.sim), keyframe))
	if #match.pendingEvents > 0 then
		-- Signals go to the signalling seat's team only; everything else to everyone.
		local public, signals = {}, {}
		for _, event in match.pendingEvents do
			table.insert(if event.kind == "signal" then signals else public, event)
		end
		match.pendingEvents = {}
		if #public > 0 then
			Net.broadcast(S2C.Events, { matchId = match.id, events = public })
		end
		for _, event in signals do
			for seatId, player in match.playerBySeat do
				if player and (seatId == event.seat or MatchSim.isAlly(match.sim, seatId, event.seat)) then
					Net.send(S2C.Events, player, { matchId = match.id, events = { event } })
				end
			end
		end
	end
end

local function stepMatch(match: Match, dt: number)
	if not match.started then
		if now() < match.countdownEndsAt then
			return
		end
		match.started = true
		broadcastLobbyState()
	end
	updateCommanders(match, dt)
	match.acc += dt * timeScale()
	local steps = 0
	while match.acc >= RulesConfig.tickSeconds and steps < MAX_STEPS_PER_FRAME do
		match.acc -= RulesConfig.tickSeconds
		steps += 1
		for _, brain in match.brains do
			BotBrain.think(brain, match.sim)
		end
		MatchSim.step(match.sim)
		for _, event in MatchSim.drainEvents(match.sim) do
			table.insert(match.pendingEvents, event)
			if event.kind == "heroDeath" or event.kind == "heroRespawn" then
				onHeroEvent(match, event)
			end
		end
		if match.sim.phase == "Finished" then
			break
		end
	end
	if steps == MAX_STEPS_PER_FRAME then
		match.acc = math.min(match.acc, RulesConfig.tickSeconds) -- do not spiral after a hitch
	end
	local t = os.clock()
	if match.sim.phase == "Finished" or t - match.lastBroadcast >= BROADCAST_INTERVAL then
		match.lastBroadcast = t
		flushState(match)
	end
	if match.sim.phase == "Finished" then
		finishMatch(match)
	end
end

-- Join in progress -----------------------------------------------------------------------

-- A seat a newcomer may take: a bot from the start, or a takeover bot whose player left for good.
local function claimableSeats(match: Match): { number }
	local out = {}
	for _, seat in match.sim.seats do
		if seat.alive and (seat.mode == "Bot" or (seat.mode == "TakeoverBot" and match.leftForGood[seat.seatId])) then
			table.insert(out, seat.seatId)
		end
	end
	return out
end

local function canJoinRunning(match: Match?, modeId: ModeConfig.ModeId): boolean
	return match ~= nil
		and not match.finished
		and match.started
		and match.mode.id == modeId
		and match.mode.joinInProgress
		and match.sim.tick < ModeConfig.joinRouteTicks
		and #claimableSeats(match) > 0
end

-- The best bot seat for a newcomer: in 2 v 2 on the team with fewer people, then the one whose
-- Town Hall is in the best shape (not the camp under attack), then the lowest seat id.
local function pickBotSeat(match: Match): number?
	local humansOnTeam: { [number]: number } = {}
	for _, seat in match.sim.seats do
		if seat.mode == "Human" then
			humansOnTeam[seat.team] = (humansOnTeam[seat.team] or 0) + 1
		end
	end
	local best, bestKey = nil, nil
	for _, seatId in claimableSeats(match) do
		local seat = match.sim.seats[seatId]
		local hall = MatchSim.townHallOf(match.sim, seatId)
		local health = if hall then hall.hp / hall.maxHp else 0
		local key = (humansOnTeam[seat.team] or 0) * 10 - health
		if bestKey == nil or key < bestKey then
			best, bestKey = seatId, key
		end
	end
	return best
end

local function joinRunning(match: Match, player: Player): boolean
	if match.sim.tick >= ModeConfig.joinCloseTicks then
		return false
	end
	local seatId = pickBotSeat(match)
	if not seatId then
		return false
	end
	-- Between two steps: the bot stops and the player starts on the same tick.
	if not MatchSim.claimSeat(match.sim, seatId, player.UserId, player.DisplayName) then
		return false
	end
	for userId, s in match.seatByUser do
		if s == seatId then
			match.seatByUser[userId] = nil -- the player who left cannot come back to it
		end
	end
	match.brains[seatId] = nil
	match.leftForGood[seatId] = nil
	match.rejoinDeadline[seatId] = nil
	match.seatByUser[player.UserId] = seatId
	match.playerBySeat[seatId] = player
	match.joinTick[seatId] = match.sim.tick
	match.arrived[seatId] = true
	removeFromQueue(player)
	inResults[player] = nil
	pivotToBase(player, seatId)
	sendSnapshot(player)
	sendSeatLevels(match) -- everyone sees the newcomer's level, not the bot's
	for _, event in MatchSim.drainEvents(match.sim) do
		table.insert(match.pendingEvents, event)
	end
	print(
		string.format(
			"[GeneralsConquest] %s took seat %d of match %s at tick %d",
			player.Name,
			seatId,
			match.id,
			match.sim.tick
		)
	)
	return true
end

-- Online arena ------------------------------------------------------------------------------------

-- Stage 7p: the lobby server the party mate went back to (written by that lobby on arrival).
-- Waits a little when the mate has already left this arena and is still on the way.
local PARTY_HOME_TTL = 15 * 60
local PARTY_TOPIC = "fb_party_v1" -- MessagingService: invites between lobby servers (stage 7q)
local function partyHome(match: Match?, player: Player): ({ id: string, lead: boolean }?, string?)
	if not match then
		return nil, nil
	end
	local seatId = match.seatByUser[player.UserId]
	local party = seatId and match.partyOf[seatId]
	if not party then
		return nil, nil
	end
	local mateGone = false
	for userId, other in match.seatByUser do
		local mate = match.partyOf[other]
		if other ~= seatId and mate and mate.id == party.id then
			local p = Players:GetPlayerByUserId(userId)
			mateGone = mateGone or p == nil or leaving[p] == true
		end
	end
	for attempt = 1, (if mateGone then 6 else 1) do
		local home = OnlineStore.get("party_home", party.id)
		if type(home) == "table" and type(home.jobId) == "string" and home.userId ~= player.UserId then
			return party, home.jobId
		end
		if attempt < 6 and mateGone then
			task.wait(1)
		end
	end
	return party, nil
end

-- Back to the lobby place (with a mode in `data.queue` the lobby searches again at once). A party
-- (stage 7p) goes back to the lobby server of the mate who went first, and re-forms there.
local function toLobby(player: Player, data: { [string]: any }?)
	leaving[player] = true
	sendLobbyState(player)
	local sendData = table.clone(data or {})
	local instance: string? = nil
	local function failed(p: Player)
		if instance then
			instance = nil -- that lobby server is full or gone: any lobby server then
			if OnlineStore.teleport(PlaceConfig.lobbyPlaceId, { p }, nil, sendData, failed) then
				return
			end
		end
		leaving[p] = nil
		if active then
			sendLobbyState(p) -- the menu stays usable; "Find match" tries again
		else
			-- nothing to do on an arena without its match: a fresh join lands in the lobby
			p:Kick(
				"Could not return to the lobby. Please join again. / Не удалось вернуться в лобби, зайдите снова."
			)
		end
	end
	task.spawn(function()
		local party, home = partyHome(active, player)
		if party then
			-- the record the lobby trusts (teleport data passes the client); the data only hints
			local size = 0
			if active then
				for _, other in active.partyOf do
					if other.id == party.id then
						size += 1
					end
				end
			end
			OnlineStore.set(
				"party_back",
				tostring(player.UserId),
				{ id = party.id, lead = party.lead, size = math.max(size, 2) },
				300
			)
			sendData.party = true
		end
		instance = home
		if not OnlineStore.teleport(PlaceConfig.lobbyPlaceId, { player }, nil, sendData, failed, home) then
			failed(player)
		end
	end)
end

-- The lineup gathering on this arena before its match starts.
type Gather = {
	matchId: string?,
	record: any?,
	loading: boolean,
	failed: boolean,
	firstAt: number?,
	players: { Player },
}
local function newGather(): Gather
	return { matchId = nil, record = nil, loading = false, failed = false, firstAt = nil, players = {} }
end
local gather: Gather = newGather()

local function inRecord(record: any, userId: number): boolean
	for _, entry in record.seats do
		if not entry.bot and entry.userId == userId then
			return true
		end
	end
	return false
end

local function loadRecord(matchId: string)
	gather.loading = true
	task.spawn(function()
		for _ = 1, 6 do
			local record = OnlineStore.get("mm_match", matchId)
			if
				type(record) == "table"
				and type(record.seats) == "table"
				and (record.privateId == nil or record.privateId == game.PrivateServerId)
			then
				gather.record = record
				break
			end
			task.wait(1)
		end
		gather.loading = false
		gather.failed = gather.record == nil
	end)
end

local doRejoin -- set below (the same hand-over as the menu's "Return to the battle")

local function onArenaArrival(player: Player)
	local data = OnlineStore.joinData(player)
	local matchId = data and data.matchId
	if type(matchId) ~= "string" then
		toLobby(player)
		return
	end
	local match = active
	if match then
		if match.id == matchId and not match.finished then
			if canRejoin(player) then
				doRejoin(match, player)
				task.spawn(OnlineStore.remove, "mm_active", tostring(player.UserId))
				return
			end
			if data.jip == true and canJoinRunning(match, match.mode.id) and joinRunning(match, player) then
				return
			end
		end
		toLobby(player, if data.jip == true then { queue = data.mode } else nil)
		return
	end
	if gather.matchId and gather.matchId ~= matchId then
		toLobby(player)
		return
	end
	gather.matchId = matchId
	gather.firstAt = gather.firstAt or os.clock()
	table.insert(gather.players, player)
	if not gather.record and not gather.loading then
		loadRecord(matchId)
	end
	sendLobbyState(player)
end

-- Starts the gathered lineup when everyone came or the wait is over.
local function stepGather()
	if active or not gather.firstAt then
		return
	end
	if gather.failed then
		for _, player in gather.players do
			if player.Parent == Players then
				toLobby(player)
			end
		end
		gather = newGather()
		return
	end
	local record = gather.record
	if not record then
		return
	end
	local present = {}
	for _, player in gather.players do
		if player.Parent == Players then
			if inRecord(record, player.UserId) then
				table.insert(present, player)
			else
				toLobby(player)
			end
		end
	end
	gather.players = present
	local humans = 0
	for _, entry in record.seats do
		if not entry.bot then
			humans += 1
		end
	end
	if #present == 0 then
		return
	end
	if #present >= humans or os.clock() - (gather.firstAt :: number) >= PlaceConfig.arrivalSeconds then
		local modeId = if ModeConfig.isMode(record.mode) then record.mode else ModeConfig.defaultMode
		gather = newGather()
		startMatch(present, modeId, {}, record.custom, record)
	end
end

-- Quick matches with bots advertise their seats for join in progress until 0:45.
local jipPublished: string? = nil
local lastJip = 0
local function stepJip()
	local match = active
	if os.clock() - lastJip < 4 then
		return
	end
	lastJip = os.clock()
	local open = match ~= nil and match.online ~= nil and canJoinRunning(match, match.mode.id)
	if open and match then
		local key = "mm_jip_" .. match.mode.id
		local free = #claimableSeats(match)
		local routeUntil = OnlineStore.now()
			+ (ModeConfig.joinRouteTicks - match.sim.tick) * RulesConfig.tickSeconds / timeScale()
		local code = match.online.code
		local t = OnlineStore.now()
		task.spawn(OnlineStore.updateSorted, key, match.id, 15, function(old, sortKey)
			-- the lobby holds a seat for each player it routed here (old.pending); a hold ends
			-- when the player took a seat or after PlaceConfig.jipHoldSeconds, so a player who
			-- never came gives the seat back
			local pending = {}
			if type(old) == "table" and type(old.pending) == "table" then
				for userId, at in old.pending do
					local id = tonumber(userId)
					if
						type(at) == "number"
						and t - at < PlaceConfig.jipHoldSeconds
						and not (id and match.seatByUser[id])
					then
						pending[userId] = at
					end
				end
			end
			local value = {
				matchId = match.id,
				code = code,
				free = free,
				pending = pending,
				routeUntil = routeUntil,
			}
			return value, sortKey or OnlineStore.now()
		end)
		jipPublished = key
	elseif jipPublished and match then
		task.spawn(OnlineStore.drop, jipPublished, match.id)
		jipPublished = nil
	end
end

-- A player dropped out of an online match: the lobby offers the way back for 75 s.
local function publishRejoin(match: Match, player: Player)
	local record = match.online
	if record then
		local window = RulesConfig.rejoinWindowSeconds
		task.spawn(OnlineStore.set, "mm_active", tostring(player.UserId), {
			matchId = match.id,
			code = record.code,
			untilAt = OnlineStore.now() + window,
		}, window)
	end
end

-- Queue ---------------------------------------------------------------------------------------

local function stepQueue()
	for i = #queue, 1, -1 do
		if queue[i].Parent ~= Players then
			removeFromQueue(queue[i])
		end
	end
	if #queue == 0 then
		queueSince = nil
		fill = nil
		return
	end
	local match = active
	if match and not match.finished then
		-- One match per server in the slice. A quick-match player can still take a bot's
		-- seat while the match is young; the rest waits for the next match.
		for i = #queue, 1, -1 do
			local player = queue[i]
			if canJoinRunning(match, queueModeOf[player]) then
				joinRunning(match, player)
			end
		end
		return
	end
	-- The mode of the oldest search leads; people searching for it fill the roster first.
	local leadMode = queueModeOf[queue[1]] or ModeConfig.defaultMode
	local mode = ModeConfig.get(leadMode)
	local seatCount = mode.seats
	local humans = {}
	for _, player in queue do
		if queueModeOf[player] == leadMode and #humans < seatCount then
			table.insert(humans, player)
		end
	end
	local t = now()
	local studio = RunService:IsStudio()
	local cfg = RulesConfig.botFill
	local current = fill
	if not current or current.mode ~= leadMode then
		local first = if studio then cfg.studioFirst else cfg.firstMin + math.random() * (cfg.firstMax - cfg.firstMin)
		current = { mode = leadMode, bots = {}, nextAt = (queueJoinedAt[queue[1]] or t) + first }
		fill = current
	end
	local need = seatCount - #humans
	-- How many bots this mode takes: the ranked duel none (it waits for a real opponent), except
	-- after its optional wait (`botAfter`) and in Studio, where one person tries every mode.
	local botCap = mode.maxBots or need
	if botCap < need then
		local waited = t - (queueJoinedAt[queue[1]] or t)
		if studio or (mode.botAfter ~= nil and waited >= mode.botAfter) then
			botCap = need
		end
	end
	-- Bots arrive one by one, like players finding the match.
	if math.min(need, botCap) > #current.bots and t >= current.nextAt then
		local taken: { [string]: boolean } = {}
		for _, player in Players:GetPlayers() do
			taken[string.lower(player.DisplayName)] = true
			taken[string.lower(player.Name)] = true
		end
		for _, bot in current.bots do
			taken[string.lower(bot.name)] = true
		end
		table.insert(current.bots, { name = takeBotName(taken), at = t })
		local gap = if studio then cfg.studioGap else cfg.gapMin + math.random() * (cfg.gapMax - cfg.gapMin)
		current.nextAt = t + gap
		broadcastLobbyState()
	end
	if #humans + #current.bots >= seatCount then
		local botNames = {}
		for i = 1, need do
			table.insert(botNames, current.bots[i].name)
		end
		startMatch(humans, leadMode, botNames)
	end
end

local function toTakeoverBot(match: Match, seatId: number)
	match.goneTick[seatId] = match.goneTick[seatId] or match.sim.tick
	MatchSim.setSeatMode(match.sim, seatId, "TakeoverBot")
	match.playerBySeat[seatId] = nil
	makeBrain(match, seatId, seatId)
end

-- Handlers ----------------------------------------------------------------------------

local function reply(player: Player, requestId: any, ok: boolean, err: string?, extra: { [string]: any }?)
	local payload = { requestId = requestId, ok = ok, err = err }
	if extra then
		for key, value in extra do
			payload[key] = value
		end
	end
	Net.send(S2C.CommandResult, player, payload)
end

local function onClientReady(player: Player, payload)
	if payload.protocol ~= Protocol.version then
		warn("[GeneralsConquest] protocol mismatch from " .. player.Name)
	end
	lastLobbyJson[player] = nil -- a fresh client: send the state even if it did not change
	if ROLE == "lobby" then
		broadcastLobbyState() -- the others' party window lists the newcomer (stage 7o)
	else
		sendLobbyState(player)
	end
	local match = active
	if match then
		if not match.finished then
			sendSnapshot(player)
		elseif inResults[player] and match.results then
			Net.send(S2C.Results, player, {
				matchId = match.id,
				yourSeat = match.seatByUser[player.UserId],
				humansAtStart = match.humansAtStart,
				mode = match.mode.id,
				custom = match.custom,
				map = match.sim.map,
				result = match.results,
				rewardPending = match.rewardPending[player.UserId] == true,
			})
		end
	end
	Net.send(S2C.Profile, player, ProfileService.view(player))
end

-- Can `player` sit in a custom room now (not in a match, not on the way to one)?
local function freeForRoom(player: Player): boolean
	return player.Parent == Players
		and not controlledSeat(player)
		and not (ROLE == "lobby" and Matchmaker.isTeleporting(player))
end

local function enterRoom(player: Player)
	removeFromQueue(player)
	if ROLE == "lobby" then
		Matchmaker.cancel(player) -- a room member is not searching at the same time
	end
	inResults[player] = nil
end

-- The room of the lobby party of `player` (the one a party mate hosts), if any.
local function partyRoom(player: Player): Rooms.Room?
	local group = Party.of(player)
	if not group then
		return nil
	end
	for _, member in group.members do
		local room = Rooms.roomOf(rooms, member)
		if room and room.host == member then
			return room
		end
	end
	return nil
end

-- Stage 9n: the party's free members who are in no room join the party's room (a new mate, a
-- mate back from the menu). Called whenever a party gains someone.
local function syncPartyRoom(group: Party.Group?)
	if not group then
		return
	end
	local room = partyRoom(group.members[1])
	if not room then
		return
	end
	for _, member in group.members do
		if not Rooms.roomOf(rooms, member) and freeForRoom(member) and Rooms.join(rooms, room, member) then
			enterRoom(member)
		end
	end
end

-- Opens a room for `player` with `settings`, or joins the room of their party. Returns (true) or
-- (nil, reason).
local function openRoom(player: Player, settings: ModeConfig.CustomSettings?): (boolean?, string?)
	if ROLE == "arena" then
		return nil, "phase" -- custom rooms gather in the lobby
	end
	if not freeForRoom(player) then
		return nil, "phase"
	end
	local room = Rooms.roomOf(rooms, player)
	if not room then
		local theirs = partyRoom(player)
		if theirs then
			local ok, err = Rooms.join(rooms, theirs, player)
			if not ok then
				return nil, err
			end
		else
			-- a room of one's own; the party (stage 9n) comes along
			Rooms.create(rooms, player, settings or ModeConfig.defaultCustom())
			syncPartyRoom(Party.of(player))
		end
	end
	enterRoom(player)
	return true, nil
end

local function onCustomOpen(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	local ok, err = openRoom(player, nil)
	reply(player, requestId, ok == true, err)
	broadcastLobbyState()
end

local function onCustomSet(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	local room = Rooms.roomOf(rooms, player)
	if not room or room.host ~= player then
		reply(player, requestId, false, "notHost")
		return
	end
	local ok, err = Rooms.setSettings(room, payload.settings)
	reply(player, requestId, ok == true, err)
	broadcastLobbyState()
end

-- Stage 9n: the host moves a player to the other team (2 v 2).
local function onCustomTeam(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	local room = Rooms.roomOf(rooms, player)
	if not room or room.host ~= player then
		reply(player, requestId, false, "notHost")
		return
	end
	local userId = Net.int(payload.userId, 1, 2 ^ 53)
	local target = if userId then Players:GetPlayerByUserId(userId) else nil
	local ok, err = Rooms.moveTeam(room, target)
	reply(player, requestId, ok == true, err)
	broadcastLobbyState()
end

local function onCustomLeave(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	leaveCustom(player)
	if requestId then
		reply(player, requestId, true, nil)
	end
	broadcastLobbyState()
end

local function onCustomStart(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	local room = Rooms.roomOf(rooms, player)
	if not room or room.host ~= player then
		reply(player, requestId, false, "notHost")
		return
	end
	if active and not active.finished then
		reply(player, requestId, false, "phase") -- one match per server: wait for this one to end
		return
	end
	for i = #room.members, 1, -1 do
		local member = room.members[i]
		if member.Parent ~= Players then
			Rooms.leave(rooms, member)
		end
	end
	if #room.members == 0 then
		return
	end
	local plan = Rooms.seatPlan(room)
	local members = table.clone(room.members)
	if ROLE == "lobby" then
		for _, member in members do
			Matchmaker.cancel(member)
		end
		-- the host's party comes back to the lobby together (stage 9n)
		local group = Party.of(player)
		local partyInfo = {}
		if group then
			for _, member in group.members do
				partyInfo[member] = { id = group.id, lead = member == group.leader }
			end
		end
		if not Matchmaker.launchCustom(plan, room.settings, partyInfo) then
			reply(player, requestId, false, "phase")
			return
		end
		for _, member in members do
			Rooms.leave(rooms, member)
		end
		reply(player, requestId, true, nil)
		broadcastLobbyState()
		return
	end
	local settings = room.settings
	for _, member in members do
		Rooms.leave(rooms, member)
	end
	local ordered = {}
	for _, member in plan do
		if member then
			table.insert(ordered, member)
		end
	end
	reply(player, requestId, true, nil)
	startMatch(ordered, "custom", {}, settings)
end

-- The lobby party searches together (stages 7o, 7p): both tickets share the start time and the
-- party id; both or neither are queued. Returns (ok, error code).
local function queueParty(group: Party.Group, modeId: ModeConfig.ModeId): (boolean, string?)
	-- stage 9n: a party fits one match in FFA and one team in 2 v 2 (four friends against each
	-- other in 2 v 2: the custom game)
	local mode = ModeConfig.get(modeId)
	local room = if mode.teams then math.floor(mode.seats / 2) else mode.seats
	if #group.members > room then
		return false, "partyTooBig"
	end
	for _, member in group.members do
		-- the leader too: a shared joinedAt passes Matchmaker's own on-the-way check
		if Matchmaker.isTeleporting(member) or controlledSeat(member) then
			return false, "partyBusy"
		end
	end
	local joinedAt = DateTime.now().UnixTimestamp
	local ok = true
	for _, member in group.members do
		leaveCustom(member)
		inResults[member] = nil
		ok = Matchmaker.enqueue(member, modeId, joinedAt, group.id, #group.members, member == group.leader) and ok
	end
	if not ok then
		for _, member in group.members do
			Matchmaker.cancel(member) -- never half a party in the queue
		end
		return false, "phase"
	end
	return true, nil
end

local function onRequestQueue(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	if controlledSeat(player) then
		reply(player, requestId, false, "phase")
		return
	end
	if payload.mode == "custom" then
		-- "Play again" after a custom game (stage 9n): back to a room with the same settings,
		-- the party gathering in it again
		if ROLE == "arena" then
			reply(player, requestId, true, nil)
			local match = active
			toLobby(player, { room = if match and match.custom then match.custom else true })
		else
			local ok, err = openRoom(player, nil)
			reply(player, requestId, ok == true, err)
			broadcastLobbyState()
		end
		return
	end
	local modeId: ModeConfig.ModeId = ModeConfig.defaultMode
	if payload.mode ~= nil then
		if not ModeConfig.isMode(payload.mode) or not ModeConfig.get(payload.mode).queueable then
			reply(player, requestId, false, "badRequest")
			return
		end
		modeId = payload.mode
	end
	if ModeConfig.get(modeId).ranked and ProfileService.rankedPause(player) > 0 then
		-- 3 leaves of ranked matches in 7 days: the ranked search rests for 30 minutes
		reply(player, requestId, false, "leavePause")
		return
	end
	inResults[player] = nil
	leaveCustom(player)
	if ROLE == "lobby" then
		-- a party (stage 7o): the leader searches for both, quick modes only
		local group = Party.of(player)
		if group then
			if group.leader ~= player then
				reply(player, requestId, false, "partyLeader")
				return
			elseif ModeConfig.get(modeId).ranked then
				reply(player, requestId, false, "partyRanked")
				return
			end
			local ok, err = queueParty(group, modeId)
			reply(player, requestId, ok, err)
			broadcastLobbyState()
			return
		end
		local ok = Matchmaker.enqueue(player, modeId)
		reply(player, requestId, ok, if ok then nil else "phase")
		broadcastLobbyState()
		return
	elseif ROLE == "arena" then
		-- "Play again" on an arena: back to the lobby, which searches at once
		reply(player, requestId, true, nil)
		toLobby(player, { queue = modeId })
		return
	end
	if not queueIndex(player) then
		table.insert(queue, player)
		queueSince = queueSince or now()
		queueJoinedAt[player] = now()
	end
	queueModeOf[player] = modeId
	-- Back to the lobby platform while waiting.
	pivotToLobby(player)
	reply(player, requestId, true, nil)
	broadcastLobbyState()
end

-- Custom game -----------------------------------------------------------------------------------

local function onCancelQueue(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	removeFromQueue(player)
	if ROLE == "lobby" then
		Matchmaker.cancel(player)
		local group = Party.of(player)
		for _, member in (if group then group.members else {}) do
			Matchmaker.cancel(member) -- a party searches together and stops together
		end
	end
	if requestId then
		reply(player, requestId, true, nil)
	end
	broadcastLobbyState()
end

local function onRequestRejoin(player: Player, payload)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if ROLE == "lobby" then
		if requestId then
			local ok = Matchmaker.rejoin(player)
			reply(player, requestId, ok, if ok then nil else "phase")
		end
		broadcastLobbyState()
		return
	end
	local match = active
	if not requestId or not match or not canRejoin(player) then
		if requestId then
			reply(player, requestId, false, "phase")
		end
		return
	end
	doRejoin(match, player)
	reply(player, requestId, true, nil)
end

doRejoin = function(match: Match, player: Player)
	local seatId = match.seatByUser[player.UserId]
	-- Control returns between two steps, so the bot and the human never act in the same tick.
	match.brains[seatId] = nil
	match.rejoinDeadline[seatId] = nil
	match.playerBySeat[seatId] = player
	match.arrived[seatId] = true
	match.goneTick[seatId] = nil
	MatchSim.setSeatMode(match.sim, seatId, "Human")
	removeFromQueue(player)
	inResults[player] = nil
	pivotToBase(player, seatId)
	sendSnapshot(player)
	broadcastLobbyState()
end

local function onReturnToMenu(player: Player, _payload)
	if controlledSeat(player) then
		return
	end
	inResults[player] = nil
	if ROLE == "arena" then
		toLobby(player)
		return
	end
	pivotToLobby(player)
	sendLobbyState(player)
end

-- Common checks of every match command: request id, match id, rate limit, seat control.
local function commandContext(player: Player, payload, kind: string): (string?, Match?, number?)
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return nil, nil, nil
	end
	local match = active
	if not match or payload.matchId ~= match.id then
		reply(player, requestId, false, "phase", { kind = kind })
		return nil, nil, nil
	end
	if not Net.allow(player) then
		reply(player, requestId, false, "rate", { kind = kind })
		return nil, nil, nil
	end
	local seatId = controlledSeat(player)
	if not seatId or not match.started then
		reply(player, requestId, false, if seatId then "phase" else "control", { kind = kind })
		return nil, nil, nil
	end
	return requestId, match, seatId
end

local function onIssueOrder(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "order")
	if not requestId or not match or not seatId then
		return
	end
	local kind = Net.str(payload.kind, 12)
	local squadIds = Net.idList(payload.squadIds, Protocol.maxOrderUnits)
	local targetId = if payload.targetId ~= nil then Net.str(payload.targetId, Protocol.maxTargetIdLength) else nil
	local x = Net.num(payload.x, -MapConfig.halfSize, MapConfig.halfSize)
	local z = Net.num(payload.z, -MapConfig.halfSize, MapConfig.halfSize)
	local buildingId = Net.num(payload.buildingId, 0, 1e9)
	local campId = Net.num(payload.campId, 0, 1e9)
	local unitId = Net.num(payload.unitId, 0, 1e9)
	if
		not kind
		or not squadIds
		or (payload.targetId ~= nil and not targetId)
		or ((payload.x ~= nil or payload.z ~= nil) and (not x or not z))
		or (payload.buildingId ~= nil and not buildingId)
		or (payload.campId ~= nil and not campId)
		or (payload.unitId ~= nil and not unitId)
	then
		reply(player, requestId, false, "badRequest", { kind = "order" })
		return
	end
	local ok, err = MatchSim.issueOrder(match.sim, seatId, squadIds, kind :: any, {
		id = targetId,
		x = x,
		z = z,
		building = buildingId,
		camp = campId,
		unit = unitId,
		queued = payload.queued == true,
	})
	reply(player, requestId, ok, err, { kind = "order", orderKind = kind, squadIds = squadIds, targetId = targetId })
end

local function onBuild(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "build")
	if not requestId or not match or not seatId then
		return
	end
	local btype = Net.str(payload.btype, 16)
	local cx = Net.int(payload.cx, 0, MapConfig.gridSize - 1)
	local cz = Net.int(payload.cz, 0, MapConfig.gridSize - 1)
	if not btype or not cx or not cz then
		reply(player, requestId, false, "badRequest", { kind = "build" })
		return
	end
	local ok, err, id = MatchSim.build(match.sim, seatId, btype, cx, cz, requestId)
	reply(player, requestId, ok, err, { kind = "build", btype = btype, buildingId = id })
end

local function onTrain(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "train")
	if not requestId or not match or not seatId then
		return
	end
	local buildingId = Net.int(payload.buildingId, 0, 1e9)
	local kind = Net.str(payload.kind, 12)
	if not buildingId or not kind then
		reply(player, requestId, false, "badRequest", { kind = "train" })
		return
	end
	-- stage 9k: a worker's job ("Gold" / "Wood"); MatchSim.train checks it
	local job = if payload.job == nil then nil else Net.str(payload.job, 4)
	if payload.job ~= nil and not job then
		reply(player, requestId, false, "badRequest", { kind = "train" })
		return
	end
	local ok, err = MatchSim.train(match.sim, seatId, buildingId, kind, requestId, job)
	reply(player, requestId, ok, err, { kind = "train", unitType = kind })
end

local function onCancelTrain(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "cancel")
	if not requestId or not match or not seatId then
		return
	end
	local buildingId = Net.int(payload.buildingId, 0, 1e9)
	if not buildingId then
		reply(player, requestId, false, "badRequest", { kind = "cancel" })
		return
	end
	local ok, err = MatchSim.cancelTrain(match.sim, seatId, buildingId)
	reply(player, requestId, ok, err, { kind = "cancel" })
end

local function onSetRally(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "rally")
	if not requestId or not match or not seatId then
		return
	end
	local buildingId = Net.int(payload.buildingId, 0, 1e9)
	local x = Net.num(payload.x, -MapConfig.halfSize, MapConfig.halfSize)
	local z = Net.num(payload.z, -MapConfig.halfSize, MapConfig.halfSize)
	if not buildingId or not x or not z then
		reply(player, requestId, false, "badRequest", { kind = "rally" })
		return
	end
	local ok, err = MatchSim.setRally(match.sim, seatId, buildingId, x, z)
	reply(player, requestId, ok, err, { kind = "rally" })
end

local function onResearch(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "research")
	if not requestId or not match or not seatId then
		return
	end
	local buildingId = Net.int(payload.buildingId, 0, 1e9)
	local rid = Net.str(payload.research, 16)
	if not buildingId or not rid then
		reply(player, requestId, false, "badRequest", { kind = "research" })
		return
	end
	local ok, err = MatchSim.research(match.sim, seatId, buildingId, rid, requestId)
	reply(player, requestId, ok, err, { kind = "research", research = rid })
end

local function onUpgrade(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "upgrade")
	if not requestId or not match or not seatId then
		return
	end
	local target: any = nil
	if payload.buildingId ~= nil then
		target = Net.int(payload.buildingId, 0, 1e9)
	elseif payload.beaconId ~= nil then
		local id = Net.str(payload.beaconId, 8)
		if id and table.find(MapConfig.beaconIds, id) then
			target = id
		end
	end
	if target == nil then
		reply(player, requestId, false, "badRequest", { kind = "upgrade" })
		return
	end
	local ok, err = MatchSim.upgrade(match.sim, seatId, target, requestId)
	reply(player, requestId, ok, err, { kind = "upgrade" })
end

local function onRepair(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "repair")
	if not requestId or not match or not seatId then
		return
	end
	local buildingId = Net.int(payload.buildingId, 0, 1e9)
	if not buildingId or type(payload.on) ~= "boolean" then
		reply(player, requestId, false, "badRequest", { kind = "repair" })
		return
	end
	local ok, err = MatchSim.setRepair(match.sim, seatId, buildingId, payload.on)
	reply(player, requestId, ok, err, { kind = "repair" })
end

-- The player lets the hero act on its own (on = true) or takes it over (false).
local function onHeroAuto(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "hero")
	if not requestId or not match or not seatId then
		return
	end
	if type(payload.on) ~= "boolean" then
		reply(player, requestId, false, "badRequest", { kind = "hero" })
		return
	end
	local ok, err = MatchSim.setHeroAuto(match.sim, seatId, payload.on)
	if ok and not payload.on then
		-- the player takes over where the hero stands (the avatar walked after it)
		local seat = match.sim.seats[seatId]
		match.lastCommander[seatId] = Vector3.new(seat.commanderX, 0, seat.commanderZ)
	end
	reply(player, requestId, ok, err, { kind = "hero" })
end

-- 2 v 2: help the ally with 100 gold or wood.
local function onGift(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "gift")
	if not requestId or not match or not seatId then
		return
	end
	local toSeat = Net.int(payload.toSeat, 1, 4)
	if not toSeat or (payload.resource ~= "gold" and payload.resource ~= "wood") then
		reply(player, requestId, false, "badRequest", { kind = "gift" })
		return
	end
	local ok, err = MatchSim.gift(match.sim, seatId, toSeat, payload.resource, requestId)
	reply(player, requestId, ok, err, { kind = "gift" })
end

-- A quick phrase from the fixed list (no free text).
local function onSay(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "say")
	if not requestId or not match or not seatId then
		return
	end
	if type(payload.phrase) ~= "string" or not table.find(RulesConfig.talk.phrases, payload.phrase) then
		reply(player, requestId, false, "badRequest", { kind = "say" })
		return
	end
	local ok, err = MatchSim.say(match.sim, seatId, payload.phrase, requestId)
	reply(player, requestId, ok, err, { kind = "say" })
end

-- Team modes: a mark for the allies.
local function onSignal(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "signal")
	if not requestId or not match or not seatId then
		return
	end
	local half = MapConfig.halfSize
	local x, z = Net.num(payload.x, -half, half), Net.num(payload.z, -half, half)
	if not x or not z or type(payload.kind) ~= "string" or not table.find(RulesConfig.talk.signals, payload.kind) then
		reply(player, requestId, false, "badRequest", { kind = "signal" })
		return
	end
	local ok, err = MatchSim.signal(match.sim, seatId, payload.kind, x, z, requestId)
	reply(player, requestId, ok, err, { kind = "signal" })
end

local function onSetGoldWorkers(player: Player, payload)
	local requestId, match, seatId = commandContext(player, payload, "jobs")
	if not requestId or not match or not seatId then
		return
	end
	local count = Net.int(payload.count, 0, RulesConfig.maxPop)
	if not count then
		reply(player, requestId, false, "badRequest", { kind = "jobs" })
		return
	end
	local ok, err = MatchSim.setGoldWorkers(match.sim, seatId, count)
	reply(player, requestId, ok, err, { kind = "jobs" })
end

local function onLeaveMatch(player: Player, payload)
	local match = active
	if not match or payload.matchId ~= match.id or payload.confirmed ~= true then
		return
	end
	local seatId = controlledSeat(player)
	if not seatId then
		return
	end
	match.leftForGood[seatId] = true
	toTakeoverBot(match, seatId)
	if ROLE == "arena" then
		toLobby(player)
		return
	end
	pivotToLobby(player)
	broadcastLobbyState()
end

local snapshotTimes: { [Player]: number } = {}
local function onRequestSnapshot(player: Player, _payload)
	local t = os.clock()
	if snapshotTimes[player] and t - snapshotTimes[player] < 1 then
		return
	end
	snapshotTimes[player] = t
	sendSnapshot(player)
end

local function onPlayerRemoving(player: Player)
	removeFromQueue(player)
	leaveCustom(player)
	inResults[player] = nil
	leaving[player] = nil
	snapshotTimes[player] = nil
	local match = active
	if match and not match.finished then
		local seatId = match.seatByUser[player.UserId]
		if seatId and match.playerBySeat[seatId] == player then
			-- Same tick: the takeover bot keeps the seat's squads, supplies and flags.
			toTakeoverBot(match, seatId)
			match.rejoinDeadline[seatId] = now() + RulesConfig.rejoinWindowSeconds
			if ROLE == "arena" and not match.leftForGood[seatId] then
				publishRejoin(match, player)
			end
		end
	end
	broadcastLobbyState()
end

local function onCharacterAdded(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if humanoid then
		humanoid.UseJumpPower = true
		humanoid.JumpPower = 0 -- the commander does not need to jump; frees Space and the mobile jump button
		humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
	end
	task.spawn(giveSword, character)
	task.defer(function()
		local seatId = controlledSeat(player)
		if seatId then
			pivotToBase(player, seatId)
			if active and not active.sim.seats[seatId].hero.alive then
				setWalkSpeed(player, 0)
			end
		end
	end)
end

-- A player arrives on the lobby (stage 7p): "Play again" searches the same mode at once, and a
-- party back from its match re-forms here when the mate arrives too. Teleport data passes the
-- client, so the party comes from the arena's own record (`party_back`), never from the data.
-- Stage 9n: "Play again" of a party back from its match, by the party id of that match.
local PARTY_AGAIN_WAIT = 25
local partyAgain: { [string]: { mode: ModeConfig.ModeId, at: number } } = {}

-- Starts the remembered search of party `id` for `player`'s party (or `player` alone when nobody
-- else came back): once, and only while nobody of them searches, sits in a room or travels.
local function startPartyAgain(id: string, player: Player)
	local again = partyAgain[id]
	if not again or player.Parent ~= Players or os.clock() - again.at > 5 * 60 then
		return
	end
	local group = Party.of(player)
	local members = if group then group.members else { player }
	for _, member in members do
		if Matchmaker.isQueued(member) or Rooms.roomOf(rooms, member) or controlledSeat(member) then
			return
		end
	end
	partyAgain[id] = nil
	if group then
		queueParty(group, again.mode)
	else
		Matchmaker.enqueue(player, again.mode)
	end
	broadcastLobbyState()
end

local function lobbyArrival(player: Player, modeId: any, partyHint: boolean, roomHint: any?)
	-- invited here by a friend from another lobby server (stage 7q): join that party
	local joined = Party.claimRemote(player)
	if joined then
		for _, member in joined.members do
			Matchmaker.cancel(member) -- a new party starts its search together
		end
		syncPartyRoom(joined) -- the party's custom room takes the newcomer in (stage 9n)
		broadcastLobbyState()
		return
	end
	local back = if partyHint then OnlineStore.get("party_back", tostring(player.UserId)) else nil
	if back ~= nil then
		OnlineStore.remove("party_back", tostring(player.UserId))
	end
	if player.Parent ~= Players then
		return
	end
	local restored: Party.Group? = nil
	if type(back) == "table" and type(back.id) == "string" and #back.id <= 64 then
		restored = Party.restore(player, back.id, back.lead == true)
		if restored then
			syncPartyRoom(restored) -- back after a custom game: into the party's room (9n)
			-- a late one joins a party that already searches: the search goes on with everyone
			for _, member in restored.members do
				local mode = Matchmaker.modeOf(member)
				if mode and mode ~= "custom" and not Matchmaker.isTeleporting(member) then
					queueParty(restored, mode)
					break
				end
			end
			broadcastLobbyState()
		else
			OnlineStore.set( -- the mate comes to this lobby server
				"party_home",
				back.id,
				{ jobId = game.JobId, userId = player.UserId },
				PARTY_HOME_TTL
			)
		end
	end
	-- "Play again" after a custom game (stage 9n): a room with the same settings (the party's
	-- room if a mate opened it already). Settings are sanitized: the data only hints.
	if roomHint ~= nil and not Rooms.roomOf(rooms, player) and player.Parent == Players then
		openRoom(player, if type(roomHint) == "table" then ModeConfig.sanitizeCustom(roomHint) else nil)
		broadcastLobbyState()
		return
	end
	if restored and Rooms.roomOf(rooms, player) then
		return -- in the party's room already
	end
	if type(back) == "table" and type(back.id) == "string" and #back.id <= 64 then
		-- Stage 9n: a party of up to four comes back one by one. "Play again" is remembered
		-- for the party; the search starts when the whole party of the match is here, or after
		-- PARTY_AGAIN_WAIT with whoever came (one alone searches alone then).
		local id = back.id
		if ModeConfig.isMode(modeId) and ModeConfig.get(modeId).queueable and not ModeConfig.get(modeId).ranked then
			partyAgain[id] = { mode = modeId, at = os.clock() }
		end
		local expected = if type(back.size) == "number" then math.clamp(math.floor(back.size), 2, Party.size) else 2
		if restored and #restored.members >= expected then
			startPartyAgain(id, player)
		else
			task.delay(PARTY_AGAIN_WAIT, startPartyAgain, id, player)
		end
		return -- never alone at once: the party searches together
	end
	if not (ModeConfig.isMode(modeId) and ModeConfig.get(modeId).queueable) then
		return
	end
	-- ranked: the leave pause lives in the profile, so wait for it first
	if ModeConfig.get(modeId).ranked then
		ProfileService.waitLoaded(player, 10)
		if ProfileService.rankedPause(player) > 0 or player.Parent ~= Players then
			return
		end
	end
	Matchmaker.enqueue(player, modeId)
	broadcastLobbyState()
end

function MatchService.start()
	Net.on(C2S.ClientReady, onClientReady)
	Net.on(C2S.RequestQueue, onRequestQueue)
	-- Parties (stage 7o), lobby only
	local function partyReply(player: Player, payload, run: () -> (boolean?, string?))
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if ROLE ~= "lobby" and not RunService:IsStudio() then
			reply(player, requestId, false, "phase")
			return
		end
		if not Net.allow(player) then
			reply(player, requestId, false, "rate")
			return
		end
		local ok, err = run()
		reply(player, requestId, ok == true, err, { kind = "party" })
		broadcastLobbyState()
	end
	local function stopSearch(members: { Player })
		for _, member in members do
			if member.Parent == Players then
				Matchmaker.cancel(member)
			end
		end
	end
	Net.on(C2S.PartyInvite, function(player, payload)
		partyReply(player, payload, function()
			local userId = Net.int(payload.userId, 1, 2 ^ 53)
			return Party.invite(player, if userId then Players:GetPlayerByUserId(userId) else nil)
		end)
	end)
	Net.on(C2S.PartyAnswer, function(player, payload)
		partyReply(player, payload, function()
			local accept = payload.accept == true
			local group, err = Party.answer(player, accept)
			if group then
				stopSearch(group.members) -- a new party starts its search together
				syncPartyRoom(group) -- and a custom room the party has takes the newcomer in (9n)
			end
			if err == "noInvite" then
				-- an invite from a friend on another lobby server (stage 7q): go there
				local remote = Party.takeRemote(player)
				if remote then
					if not accept then
						return true, nil
					elseif Party.of(player) then
						return false, "inParty"
					elseif Matchmaker.isTeleporting(player) then
						return false, "phase"
					end
					Matchmaker.cancel(player)
					local function failed(p: Player)
						Party.remoteFailed(p)
						broadcastLobbyState()
					end
					task.spawn(function()
						local data = { partyJoin = remote.fromUserId } -- a hint only: that server decides
						if
							not OnlineStore.teleport(
								PlaceConfig.lobbyPlaceId,
								{ player },
								nil,
								data,
								failed,
								remote.jobId
							)
						then
							failed(player)
						end
					end)
					return true, nil
				end
			end
			return err == nil, err
		end)
	end)
	Net.on(C2S.PartyInviteRemote, function(player, payload)
		partyReply(player, payload, function()
			local userId = Net.int(payload.userId, 1, 2 ^ 53)
			if not userId then
				return false, "badRequest"
			end
			local here = Players:GetPlayerByUserId(userId)
			if here then
				return Party.invite(player, here) -- on this server after all
			end
			local okFriend, isFriend = pcall(function()
				return player:IsFriendsWith(userId)
			end)
			if not okFriend or isFriend ~= true then
				return false, "notFriend" -- other servers: Roblox friends only
			end
			local ok, err = Party.sendRemote(player, userId)
			if not ok then
				return ok, err
			end
			local published = pcall(function()
				MessagingService:PublishAsync(PARTY_TOPIC, {
					to = userId,
					from = player.UserId,
					name = string.sub(player.DisplayName, 1, 40),
					jobId = game.JobId,
				})
			end)
			if not published then
				Party.cancelRemote(player, userId)
				return false, "remoteFailed"
			end
			return true, nil
		end)
	end)
	if ROLE == "lobby" then
		-- invites from the other lobby servers (stage 7q); only servers publish on this topic
		task.spawn(function()
			local ok, err = pcall(function()
				MessagingService:SubscribeAsync(PARTY_TOPIC, function(message)
					local m = message.Data
					if
						type(m) ~= "table"
						or type(m.to) ~= "number"
						or type(m.from) ~= "number"
						or type(m.jobId) ~= "string"
						or m.jobId == game.JobId
					then
						return
					end
					local target = Players:GetPlayerByUserId(m.to)
					if target then
						Party.remoteInvite(target, m.from, string.sub(tostring(m.name), 1, 40), m.jobId)
						broadcastLobbyState()
					end
				end)
			end)
			if not ok then
				warn("[GeneralsConquest] party invites from other servers are off: " .. tostring(err))
			end
		end)
	end
	-- Stage 9n: one who leaves the party leaves its custom room too (the room stays the others').
	local function leftParty(player: Player, before: { Player })
		local room = Rooms.roomOf(rooms, player)
		if not room then
			return
		end
		for _, member in before do
			if member ~= player and Rooms.roomOf(rooms, member) == room then
				Rooms.leave(rooms, player)
				return
			end
		end
	end
	Net.on(C2S.PartyLeave, function(player, payload)
		partyReply(player, payload, function()
			local before = Party.leave(player)
			leftParty(player, before)
			stopSearch(before)
			return true, nil
		end)
	end)
	Net.on(C2S.PartyKick, function(player, payload)
		partyReply(player, payload, function()
			local userId = Net.int(payload.userId, 1, 2 ^ 53)
			if not userId then
				return false, "badRequest"
			end
			local before, err = Party.kick(player, userId)
			if not before then
				return false, err
			end
			local gone = Players:GetPlayerByUserId(userId)
			if gone then
				leftParty(gone, before)
			end
			stopSearch(before)
			return true, nil
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		local members = Party.removed(player)
		for _, member in members do
			if member ~= player and member.Parent == Players then
				Matchmaker.cancel(member) -- no-op while that one is already on the way to a match
			end
		end
		broadcastLobbyState() -- the party window drops the one who left
	end)
	Net.on(C2S.CancelQueue, onCancelQueue)
	Net.on(C2S.RequestRejoin, onRequestRejoin)
	Net.on(C2S.ReturnToMenu, onReturnToMenu)
	Net.on(C2S.IssueOrder, onIssueOrder)
	Net.on(C2S.Build, onBuild)
	Net.on(C2S.Train, onTrain)
	Net.on(C2S.CancelTrain, onCancelTrain)
	Net.on(C2S.SetRally, onSetRally)
	Net.on(C2S.Research, onResearch)
	Net.on(C2S.Upgrade, onUpgrade)
	Net.on(C2S.Repair, onRepair)
	Net.on(C2S.SetGoldWorkers, onSetGoldWorkers)
	Net.on(C2S.HeroAuto, onHeroAuto)
	Net.on(C2S.Gift, onGift)
	Net.on(C2S.Say, onSay)
	Net.on(C2S.Signal, onSignal)
	Net.on(C2S.LeaveMatch, onLeaveMatch)
	Net.on(C2S.RequestSnapshot, onRequestSnapshot)
	Net.on(C2S.CustomOpen, onCustomOpen)
	Net.on(C2S.CustomSet, onCustomSet)
	Net.on(C2S.CustomLeave, onCustomLeave)
	Net.on(C2S.CustomStart, onCustomStart)
	Net.on(C2S.CustomTeam, onCustomTeam)
	Net.on(C2S.RequestProfile, function(player)
		if not Net.allow(player) then
			return
		end
		Net.send(S2C.Profile, player, ProfileService.view(player))
		ProfileService.refresh(player) -- a newer stored copy (or a retried load) follows by itself
	end)
	-- The training was finished or skipped: remembered in the profile, so a return from an
	-- arena (a new client session in the lobby) does not start it again.
	Net.on(C2S.TutorialDone, function(player)
		ProfileService.markTutorialDone(player)
	end)
	-- The lobby's daily reward and the free quest replacement (one DataStore write each).
	local profileBusy: { [Player]: boolean } = {}
	local function profileRequest(player: Player, payload, run: () -> (any, string?), kind: string)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if profileBusy[player] or not Net.allow(player) then
			reply(player, requestId, false, "rate", { kind = kind })
			return
		end
		profileBusy[player] = true
		-- stage 9a: a request that throws must not leave the player "busy" for the rest of the
		-- session (every later purchase, box and setting was refused as "rate")
		local ok, result, err = pcall(run)
		profileBusy[player] = nil
		if not ok then
			warn("[GeneralsConquest] " .. kind .. " request failed: " .. tostring(result))
			result, err = nil, "failed"
		end
		reply(player, requestId, result ~= nil, err, { kind = kind, result = result })
	end
	Net.on(C2S.TutorialReward, function(player, payload)
		profileRequest(player, payload, function()
			return ProfileService.claimTutorial(player)
		end, "tutorial")
	end)
	-- stage 9q: the community reward (the server asks Roblox about the membership itself)
	Net.on(C2S.GroupReward, function(player, payload)
		profileRequest(player, payload, function()
			return ProfileService.claimGroup(player)
		end, "group")
	end)
	Net.on(C2S.GroupAsked, function(player)
		if Net.allow(player) then
			ProfileService.markGroupAsked(player)
		end
	end)
	Net.on(C2S.ClaimDaily, function(player, payload)
		profileRequest(player, payload, function()
			return ProfileService.claimLogin(player)
		end, "daily")
	end)
	Net.on(C2S.ReplaceQuest, function(player, payload)
		local index = Net.int(payload.index, 1, 3)
		profileRequest(player, payload, function()
			if not index then
				return nil, "badRequest"
			end
			return ProfileService.replaceQuest(player, index)
		end, "quest")
	end)
	-- The shop (GDD section 9): the request id is the purchase's operation id, so a retry
	-- never pays twice.
	local function equipped(player: Player)
		local match = active
		if match and controlledSeat(player) then
			sendSeatLevels(match) -- the new looks show in the match at once
		end
	end
	Net.on(C2S.ShopBuy, function(player, payload)
		local itemId = Net.str(payload.itemId, 40)
		local token = payload.token == true
		profileRequest(player, payload, function()
			local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
			if not itemId or not requestId then
				return nil, "badRequest"
			end
			return ProfileService.buy(player, itemId, requestId, token)
		end, "shop")
	end)
	-- Boxes (one key each) and the Forge (shards): the request id is the operation id.
	Net.on(C2S.OpenBox, function(player, payload)
		local kind = Net.str(payload.box, 10)
		profileRequest(player, payload, function()
			local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
			if not kind or not requestId then
				return nil, "badRequest"
			end
			return ProfileService.openBox(player, kind, requestId)
		end, "box")
	end)
	Net.on(C2S.Forge, function(player, payload)
		local itemId = Net.str(payload.itemId, 40)
		profileRequest(player, payload, function()
			local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
			if not itemId or not requestId then
				return nil, "badRequest"
			end
			return ProfileService.forge(player, itemId, requestId)
		end, "forge")
	end)
	Net.on(C2S.SetSetting, function(player, payload)
		local settingKey = Net.str(payload.key, 20)
		local value = payload.value
		profileRequest(player, payload, function()
			if not settingKey or (type(value) ~= "boolean" and type(value) ~= "number") then
				return nil, "badRequest"
			end
			return ProfileService.setSetting(player, settingKey, value)
		end, "setting")
	end)
	Net.on(C2S.BuyBundle, function(player, payload)
		local setId = Net.str(payload.setId, 20)
		profileRequest(player, payload, function()
			local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
			if not setId or not requestId then
				return nil, "badRequest"
			end
			return ProfileService.buyBundle(player, setId, requestId)
		end, "bundle")
	end)
	Net.on(C2S.BuyPass, function(player, payload)
		profileRequest(player, payload, function()
			local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
			if not requestId then
				return nil, "badRequest"
			end
			return ProfileService.buyPass(player, requestId)
		end, "pass")
	end)
	-- Promo codes: a wrong code counts toward a short lock (no guessing codes by trying many).
	local codeMisses: { [Player]: { at: number, count: number } } = {}
	Net.on(C2S.RedeemCode, function(player, payload)
		local typed = Net.str(payload.code, 40)
		profileRequest(player, payload, function()
			if not typed then
				return nil, "badRequest"
			end
			local misses = codeMisses[player]
			if misses and os.clock() - misses.at > 60 then
				misses = nil
				codeMisses[player] = nil
			end
			if misses and misses.count >= 5 then
				return nil, "codeLock"
			end
			local result, err = ProfileService.redeemCode(player, typed)
			if err == "code" then
				misses = misses or { at = os.clock(), count = 0 }
				misses.count += 1
				codeMisses[player] = misses
			end
			return result, err
		end, "code")
	end)
	Players.PlayerRemoving:Connect(function(player)
		codeMisses[player] = nil
	end)
	Net.on(C2S.Equip, function(player, payload)
		local slot = Net.str(payload.slot, 10)
		local id = if payload.id == nil then nil else Net.str(payload.id, 60)
		profileRequest(player, payload, function()
			if not slot or (payload.id ~= nil and not id) then
				return nil, "badRequest"
			end
			local result, err = ProfileService.equip(player, slot, id)
			if result then
				equipped(player)
			end
			return result, err
		end, "equip")
	end)
	Players.PlayerRemoving:Connect(function(player)
		profileBusy[player] = nil
	end)
	-- The season's leaderboard (cached on the server for a minute).
	local boardBusy: { [Player]: boolean } = {}
	Net.on(C2S.RequestLeaderboard, function(player, payload)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if boardBusy[player] or not Net.allow(player) then
			reply(player, requestId, false, "rate", { kind = "leaderboard" })
			return
		end
		boardBusy[player] = true
		local season = Elo.seasonOf(DateTime.now().UnixTimestamp)
		local ok, rows = pcall(ProfileService.leaderboard, season)
		boardBusy[player] = nil
		if player.Parent ~= Players then
			return
		end
		reply(player, requestId, ok, if ok then nil else "profile", {
			kind = "leaderboard",
			season = season,
			rows = if ok then rows else nil,
		})
	end)
	-- Player cards (stage 7n): anyone's public card, read at most once a minute per player.
	Net.on(C2S.RequestCard, function(player, payload)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		local userId = Net.int(payload.userId, 1, 2 ^ 53)
		if not requestId then
			return
		end
		if not userId then
			reply(player, requestId, false, "badRequest", { kind = "card" })
			return
		end
		if boardBusy[player] or not Net.allow(player) then
			reply(player, requestId, false, "rate", { kind = "card" })
			return
		end
		boardBusy[player] = true
		local ok, card = pcall(ProfileService.card, userId)
		boardBusy[player] = nil
		if player.Parent ~= Players then
			return
		end
		local found = ok and card ~= nil
		reply(player, requestId, found, if found then nil elseif ok then "noCard" else "profile", {
			kind = "card",
			card = if found then card else nil,
		})
	end)
	Players.PlayerRemoving:Connect(function(player)
		boardBusy[player] = nil
	end)
	-- Search tickets carry the rating they are matched by.
	Matchmaker.ratingFor = function(player: Player, modeId: string)
		if not ProfileService.isKnown(player.UserId) then
			return nil, nil
		end
		local rating, skill, level = ProfileService.ratingOf(player.UserId)
		local ranked = ModeConfig.isMode(modeId) and ModeConfig.get(modeId).ranked
		return if ranked then rating else skill, level
	end
	ProfileService.start(function(player)
		Net.send(S2C.Profile, player, ProfileService.view(player))
		-- a profile of someone in the match arrived: everyone's badges may change
		local match = active
		if match and not match.finished and match.seatByUser[player.UserId] then
			sendSeatLevels(match)
		end
	end)

	local function hook(player: Player)
		player.CharacterAdded:Connect(function(character)
			onCharacterAdded(player, character)
		end)
		if player.Character then
			onCharacterAdded(player, player.Character)
		end
		if ROLE == "arena" then
			onArenaArrival(player)
		elseif ROLE == "lobby" then
			-- "Play again" from an arena: search the same mode at once
			local data = OnlineStore.joinData(player)
			task.spawn(lobbyArrival, player, data and data.queue, data ~= nil and data.party ~= nil, data and data.room)
		end
	end
	print("[GeneralsConquest] server role: " .. ROLE)
	if ROLE == "lobby" then
		Matchmaker.start(broadcastLobbyState)
	end
	Players.PlayerAdded:Connect(hook)
	for _, player in Players:GetPlayers() do
		hook(player)
	end
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	if ROLE == "solo" then
		task.spawn(refillNames) -- online lineups name their bots in the lobby
	end

	local lastLobbyBroadcast = 0
	RunService.Heartbeat:Connect(function(dt)
		if ROLE == "solo" then
			stepQueue()
		elseif ROLE == "arena" then
			stepGather()
			stepJip()
		end
		local match = active
		if match and not match.finished then
			stepMatch(match, dt)
		end
		-- Keep queue timers and rejoin offers fresh for menus.
		local t = os.clock()
		if t - lastLobbyBroadcast >= 1 then
			lastLobbyBroadcast = t
			if #queue > 0 or (match and not match.finished) then
				broadcastLobbyState()
			end
		end
	end)
end

-- Exposed for debugging from the Studio command bar.
function MatchService.getActive()
	return active
end

MatchService.seatOf = seatOf

-- Whether a player sits in a match that is still running (no ads then: stage 7x).
function MatchService.inPlay(player: Player): boolean
	local match = active
	return match ~= nil and not match.finished and match.seatByUser[player.UserId] ~= nil
end

return MatchService
