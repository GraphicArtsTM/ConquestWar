--!nonstrict
-- Player profiles in DataStore (GDD section 11), shared by the lobby and the arenas. Every
-- change is one UpdateAsync with a pure transform from Shared/Profile, so two servers never
-- overwrite each other and a match result applies once per matchId (no session lock needed:
-- nothing is ever written blindly from a cached copy). The cached copy only feeds the menu.
--
-- Studio without "Studio Access to API Services" (or any DataStore failure there) falls back
-- to an in-memory store, so the flow can be tried alone; live servers never fall back: a
-- failed load leaves the profile unknown and the menu says so, nothing is overwritten.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local UserService = game:GetService("UserService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Elo = require(Shared.Elo)
local Events = require(Shared.Events)
local Profile = require(Shared.Profile)
local PromoCodes = require(script.Parent.PromoCodes)
local CollectionStats = require(script.Parent.CollectionStats)
local Analytics = require(script.Parent.Analytics)

local ProfileService = {}

local STORE_NAME = "profiles_v1"
local RETRIES = 4

local store = nil
local memory: { [string]: any }? = nil -- Studio fallback
local cache: { [number]: any } = {} -- userId -> Profile.Data (last confirmed write or read)
local loading: { [number]: boolean } = {}
local writes: { [number]: number } = {} -- userId -> count of finished writes (a read older than a write is dropped)
local readAt: { [number]: number } = {} -- userId -> os.clock() of the last refresh read
local REFRESH_SECONDS = 15
-- userId -> { rating, skill, level } from the last copy seen; kept after the player leaves, so
-- a finished match still knows the rating of someone who left it.
local known: { [number]: { rating: number, skill: number, level: number } } = {}
local LEADERBOARD_SIZE = 100
local LEADERBOARD_SECONDS = 60
local boards: { [number]: { at: number, rows: { any } } } = {}
local names: { [number]: string } = {}
local changed: (Player) -> () = function(_player: Player) end

local function now(): number
	return DateTime.now().UnixTimestampMillis / 1000
end

-- Keeps the cached copy and what other servers' matches need to know of it.
local function remember(userId: number, data: any)
	cache[userId] = data
	if data then
		local rating, skill = Profile.currentRating(data, now())
		known[userId] = {
			rating = rating,
			skill = skill,
			level = Profile.level(data),
			looks = Profile.looks(data),
			mastery = Profile.masteryLevels(data),
		}
	end
end

local function key(userId: number): string
	return "u_" .. userId
end

local function useMemory(reason: any)
	if not memory then
		memory = {}
		warn("[FourBanners] profiles kept in memory for this Studio session: " .. tostring(reason))
	end
end

-- One atomic update. `transform(data)` changes the migrated profile in place and returns a
-- value for the caller (or false to write nothing). Returns (ok, data, result).
local function update(userId: number, transform: (Profile.Data) -> any): (boolean, any, any, number)
	local result = nil
	local delta = 0 -- the change of the Embers balance by the write (analytics, stage 7m)
	local function apply(old)
		local data = Profile.migrate(old, now())
		local before = data.embers
		local r = transform(data)
		if r == false then
			result = false
			delta = 0
			return nil -- nothing to write
		end
		result = r
		delta = data.embers - before
		return data
	end
	if memory then
		local data = apply(memory[key(userId)])
		if data then
			memory[key(userId)] = data
		end
		return true, data or Profile.migrate(memory[key(userId)], now()), result, delta
	end
	for attempt = 1, RETRIES do
		local ok, data = pcall(function()
			return store:UpdateAsync(key(userId), apply)
		end)
		if ok then
			if data == nil then
				-- nothing written: read the current value for the cache
				local okRead, current = pcall(function()
					return store:GetAsync(key(userId))
				end)
				data = if okRead then Profile.migrate(current, now()) else nil
			end
			return data ~= nil, data, result, if data ~= nil then delta else 0
		end
		if RunService:IsStudio() then
			useMemory(data)
			return update(userId, transform)
		end
		warn("[FourBanners] profile update failed (" .. attempt .. "): " .. tostring(data))
		task.wait(attempt * 1.5 + math.random())
	end
	return false, nil, nil, 0
end

-- Every write bumps the counter as it starts and as it ends, so a refresh read that overlaps
-- one in any way is dropped.
local rawUpdate = update
update = function(userId: number, transform: (Profile.Data) -> any): (boolean, any, any, number)
	writes[userId] = (writes[userId] or 0) + 1
	local ok, data, result, delta = rawUpdate(userId, transform)
	writes[userId] = (writes[userId] or 0) + 1
	return ok, data, result, delta
end

local COMMUNITY_SECONDS = 120

-- The event's shared count of matches (stage 7t, "All together"); nil when no event runs or the
-- count is not read yet.
local function communityTotal(): number?
	local event = Events.eventAt(now())
	if not event or not CollectionStats.known() then
		return nil
	end
	return CollectionStats.totals()[Events.communityKey(event.id)] or 0
end

-- Reports an Embers change of a write to analytics (stage 7m).
local function logEmbers(userId: number, data: any, delta: number?, txType: string, sku: string?)
	if delta and delta ~= 0 and type(data) == "table" then
		Analytics.embers(Players:GetPlayerByUserId(userId), delta, data.embers, txType, sku)
	end
end

function ProfileService.view(player: Player): { [string]: any }
	local data = cache[player.UserId]
	if not data then
		return { loaded = false, failed = not loading[player.UserId] }
	end
	local v = Profile.view(data, player.UserId, now())
	v.loaded = true
	v.boxesAllowed = ProfileService.boxesAllowed(player)
	v.collectors = CollectionStats.totals() -- players who completed each set (stage 7l)
	if v.event then
		v.event.communityTotal = communityTotal() -- the event's shared goal (stage 7t)
	end
	return v
end

-- The friend whose game invite brought the player here (the invite's launch data), when they
-- are Roblox friends; nil otherwise. Yields.
local function inviterOf(player: Player): number?
	local okJoin, join = pcall(function()
		return player:GetJoinData()
	end)
	local inviterId = if okJoin and type(join) == "table" then Events.inviterOf(join.LaunchData) else nil
	if not inviterId or inviterId == player.UserId then
		return nil
	end
	local okFriend, friends = pcall(function()
		return player:IsFriendsWith(inviterId)
	end)
	return if okFriend and friends then inviterId else nil
end

-- Invite a friend (stage 7f): once an invited player reaches the level, a Royal key to the
-- inviter (first: that write is idempotent per friend) and then to the invited player.
local function checkInvite(userId: number, data: any)
	local inviterId = data and Profile.inviteDue(data)
	if not inviterId then
		return
	end
	local okInviter, inviterData = update(inviterId, function(d)
		-- false (nothing to write): rewarded before, or over the limit; the invited player's
		-- own key is given either way
		return Profile.rewardInviter(d, userId) or false
	end)
	if not okInviter then
		return -- tried again after the next match or visit
	end
	local inviter = Players:GetPlayerByUserId(inviterId)
	if inviter and inviterData then
		remember(inviterId, inviterData)
		changed(inviter)
	end
	local ok, fresh = update(userId, function(d)
		return Profile.rewardInvited(d) or false
	end)
	local player = Players:GetPlayerByUserId(userId)
	if ok and fresh and player then
		remember(userId, fresh)
		changed(player)
	end
end

local function load(player: Player)
	loading[player.UserId] = true
	local inviterId = inviterOf(player)
	-- a read-modify-write that migrates (creates the record for a new player) and brings the
	-- rating to the current season (the season reward is given here, at the first visit)
	local userId = player.UserId
	local before = writes[userId] or 0
	local loadSets = {}
	local ok, data, _, delta = update(userId, function(d)
		Profile.syncSeason(d, now())
		Profile.passProgress(d, now()) -- a new season's pass, pass xp not counted yet
		Profile.touch(d, now(), communityTotal()) -- the visit: a return after a long time away
		Profile.earnAchievements(d, now()) -- earned before achievements existed (stage 7g)
		loadSets = Profile.earnCollections(d) -- sets completed before the collection book (stage 7j)
		if inviterId then
			Profile.setInviter(d, inviterId, userId, now())
		end
		return true
	end)
	-- Another write of this server overlapped the load (a Robux receipt, a match result): its
	-- copy may be newer than the load's, so read the stored one again rather than guess.
	if ok and data and not memory and (writes[userId] or 0) ~= before + 2 then
		local okRead, stored = pcall(function()
			return store:GetAsync(key(userId))
		end)
		if okRead and stored ~= nil then
			data = Profile.migrate(stored, now())
		end
	end
	loading[userId] = nil
	if ok then
		CollectionStats.add(loadSets)
		logEmbers(userId, data, delta, "Gameplay", "visit")
		Analytics.step(player, "joined")
		if data and data.tutorialDone then
			Analytics.step(player, "tutorial")
		end
	end
	if ok and data and player.Parent == Players then
		remember(userId, data)
	end
	changed(player)
	if ok and data then
		checkInvite(userId, data)
	end
end

-- Reads the stored profile again (no write): the menu asks when the Career panel opens, so a
-- reward an arena wrote after the player came back to the lobby shows up, and a failed load is
-- tried again. At most once per REFRESH_SECONDS per player.
function ProfileService.refresh(player: Player)
	local userId = player.UserId
	if loading[userId] or (readAt[userId] and os.clock() - readAt[userId] < REFRESH_SECONDS) then
		return
	end
	readAt[userId] = os.clock()
	if not cache[userId] then
		task.spawn(load, player) -- the first load failed: try again (it creates a new record)
		return
	end
	if memory then
		return -- the cache is the store itself
	end
	local before = writes[userId] or 0
	task.spawn(function()
		local ok, stored = pcall(function()
			return store:GetAsync(key(userId))
		end)
		-- dropped when a write of this server finished meanwhile (its copy is newer)
		if ok and stored ~= nil and (writes[userId] or 0) == before and player.Parent == Players then
			remember(userId, Profile.migrate(stored, now()))
			changed(player)
		end
	end)
end

-- Applies a finished match to one player's profile (once per matchId). Works without a
-- loaded copy: the update reads the stored record itself. Returns the applied reward, or
-- { matchId, duplicate = true } when an earlier attempt (a write that answered too late)
-- already applied it.
function ProfileService.applyMatch(userId: number, entry: Profile.MatchEntry): any
	local duplicate = false
	entry.community = communityTotal()
	local ok, data, applied, delta = update(userId, function(d)
		local a = Profile.applyMatch(d, entry, userId)
		duplicate = a == nil
		return a or false
	end)
	if ok and applied then
		logEmbers(userId, data, delta, "Gameplay", "match_" .. tostring(entry.mode))
		local event = Events.eventAt(entry.at)
		if event and applied.trail then -- a qualified public match during the event (stage 7t)
			CollectionStats.count(Events.communityKey(event.id), 1)
		end
		local player = Players:GetPlayerByUserId(userId)
		local public = entry.mode ~= "custom" and entry.mode ~= "training"
		if player and public and not entry.left and data then
			Analytics.match(player, entry.mode, entry.place, entry.seats)
			Analytics.step(player, "firstMatch")
			if entry.place == 1 then
				Analytics.step(player, "firstWin")
			end
			if Profile.level(data) >= 5 then
				Analytics.step(player, "level5")
			end
		end
	end
	if ok and data then
		local player = Players:GetPlayerByUserId(userId)
		remember(userId, data)
		if player then
			changed(player)
		else
			cache[userId] = nil -- a leaver's rating write: only `known` keeps it
		end
	end
	if ok and applied and applied.levelTo >= Events.inviteLevel then
		task.spawn(checkInvite, userId, data)
	end
	if ok and applied then
		local change = applied.rating
		if change and data and data.rating.played >= Elo.calibrationMatches then
			task.spawn(ProfileService.submitRating, userId, change.season, change.to)
		end
		return applied
	elseif ok and duplicate then
		return { matchId = entry.matchId, duplicate = true }
	end
	return nil
end

-- The lobby's "Daily reward" button: (claim) or (nil, reason).
function ProfileService.claimLogin(player: Player): (any, string?)
	if not cache[player.UserId] then
		return nil, "profile"
	end
	local t = now()
	local ok, data, claim, delta = update(player.UserId, function(d)
		return Profile.claimLogin(d, t) or false
	end)
	if ok and claim then
		logEmbers(player.UserId, data, delta, "TimedReward", "daily")
	end
	if not ok then
		return nil, "profile"
	end
	if data and player.Parent == Players then
		remember(player.UserId, data)
		changed(player)
	end
	if not claim then
		return nil, "claimed"
	end
	task.spawn(checkInvite, player.UserId, data) -- the login xp can reach the level
	return claim, nil
end

-- The free daily replacement of a daily quest: (new id) or (nil, reason).
function ProfileService.replaceQuest(player: Player, index: number): (string?, string?)
	if not cache[player.UserId] then
		return nil, "profile"
	end
	local t = now()
	local reason = nil
	local ok, data, id = update(player.UserId, function(d)
		local fresh, why = Profile.replaceQuest(d, player.UserId, index, t)
		reason = why
		return fresh or false
	end)
	if not ok then
		return nil, "profile"
	end
	if data and player.Parent == Players then
		remember(player.UserId, data)
		changed(player)
	end
	return (if id then id else nil), (if id then nil else reason)
end

-- Shop (GDD section 9) -----------------------------------------------------------------------------

-- Runs one profile transform for a lobby button: (result) or (nil, reason). The transform returns
-- (result) or (nil, reason); a refused one writes nothing new.
local function act(
	player: Player,
	transform: (Profile.Data) -> (any, string?),
	txType: string?,
	sku: string?
): (any, string?)
	if not cache[player.UserId] then
		return nil, "profile"
	end
	local reason = nil
	local ok, data, result, delta = update(player.UserId, function(d)
		local r, why = transform(d)
		reason = why
		return if r == nil then false else r
	end)
	if not ok then
		return nil, "profile"
	end
	if data and player.Parent == Players then
		remember(player.UserId, data)
		changed(player)
	end
	if result == nil or result == false then
		return nil, reason or "badRequest"
	end
	if type(result) == "table" then
		CollectionStats.add(result.sets)
	end
	logEmbers(player.UserId, data, delta, txType or "Shop", sku)
	return result, nil
end

-- A player setting kept with the profile (stage 7l: "classicLooks").
function ProfileService.setSetting(player: Player, settingKey: string, value: any): (any, string?)
	return act(player, function(d)
		local ok, why = Profile.setSetting(d, settingKey, value)
		if not ok then
			return nil, why
		end
		return { key = settingKey, value = value }
	end)
end

-- Buys a catalog item for Embers (at today's showcase price) or for an earned item token. The
-- request id is the operation id: a retried request never pays twice.
function ProfileService.buy(player: Player, itemId: string, opId: string, token: boolean): (any, string?)
	local t = now()
	return act(player, function(d)
		return Profile.buy(d, itemId, opId, t, token)
	end, "Shop", itemId)
end

-- Puts on an owned emblem or frame or a held title (id nil: the default / no title).
function ProfileService.equip(player: Player, slot: string, id: string?): (any, string?)
	return act(player, function(d)
		local ok, why = Profile.equip(d, slot, id)
		if not ok then
			return nil, why
		end
		return { slot = slot, id = id or false }
	end)
end

-- A commend from another player of a finished public match (stage 7w): written to the player's
-- profile, online or not. Returns whether it counted (one person counts once a day).
function ProfileService.commend(userId: number, fromUserId: number, kind: string): boolean
	local ok, data, counted = update(userId, function(d)
		local yes = Profile.addCommend(d, fromUserId, kind, now(), userId)
		return if yes then true else false -- false: nothing to write
	end)
	local player = Players:GetPlayerByUserId(userId)
	if ok and counted and data and player then
		remember(userId, data)
		changed(player)
	end
	return ok and counted == true
end

-- Boxes and the Forge (stage 7c) -------------------------------------------------------------------

-- Roblox's rules on random items (GDD section 9): keys are never sold, so boxes are no paid random
-- items, but where the player's policy restricts paid random items the boxes are hidden anyway
-- (the Forge stays). Read once per player; a failed read hides them and is tried again later.
local policies: { [number]: { allowed: boolean, at: number } } = {}

function ProfileService.boxesAllowed(player: Player): boolean
	local known = policies[player.UserId]
	if known and (known.allowed or os.clock() - known.at < 60) then
		return known.allowed
	end
	policies[player.UserId] = { allowed = false, at = os.clock() }
	if RunService:IsStudio() then
		policies[player.UserId].allowed = true
		return true
	end
	task.spawn(function()
		local ok, info = pcall(function()
			return PolicyService:GetPolicyInfoForPlayerAsync(player)
		end)
		if ok and info then
			policies[player.UserId] = { allowed = info.ArePaidRandomItemsRestricted ~= true, at = os.clock() }
			if player.Parent == Players then
				changed(player) -- the shop shows or hides the boxes
			end
		end
	end)
	return false
end

local boxRandom = Random.new()

-- Opens a box with a key: (opened) or (nil, reason). The request id is the operation id.
function ProfileService.openBox(player: Player, kind: string, opId: string): (any, string?)
	if not ProfileService.boxesAllowed(player) then
		return nil, "policy"
	end
	local t = now()
	return act(player, function(d)
		return Profile.openBox(d, kind, opId, function(n)
			return boxRandom:NextInteger(1, n)
		end, t)
	end)
end

-- Forges a chosen item for shards: (result) or (nil, reason).
function ProfileService.forge(player: Player, itemId: string, opId: string): (any, string?)
	local t = now()
	return act(player, function(d)
		return Profile.forge(d, itemId, opId, t)
	end)
end

-- The bundle of the week (stage 7k): the missing parts of this week's set for Embers.
function ProfileService.buyBundle(player: Player, setId: string, opId: string): (any, string?)
	local t = now()
	return act(player, function(d)
		return Profile.buyBundle(d, setId, opId, t)
	end, "Shop", "bundle_" .. setId)
end

-- Battle pass (stage 7d): the premium track for Embers. The request id is the operation id.
function ProfileService.buyPass(player: Player, opId: string): (any, string?)
	local t = now()
	return act(player, function(d)
		return Profile.buyPass(d, t, opId)
	end, "Shop", "pass_embers")
end

-- Promo codes (stage 7e): `text` as typed; the server's list (PromoCodes) decides. Returns
-- ({ code, embers?, fieldKeys? }) or (nil, "code" | "used" | "profile").
function ProfileService.redeemCode(player: Player, text: string): (any, string?)
	local code = Events.normalizeCode(text)
	local entry = if code then PromoCodes[code] else nil
	local t = now()
	if not code or not entry or (entry.from and t < entry.from) or (entry.to and t >= entry.to) then
		return nil, "code"
	end
	local result, err = act(player, function(d)
		return Profile.redeemCode(d, code, { embers = entry.embers, fieldKeys = entry.fieldKeys })
	end, "Gameplay", "code")
	if result then
		result.code = code
	end
	return result, err
end

-- Seconds the starter pack is still offered to a loaded player (nil: not loaded).
function ProfileService.starterLeft(player: Player): number?
	local data = cache[player.UserId]
	if not data then
		return nil
	end
	return Profile.starterLeft(data, now())
end

-- Whether a loaded player has this season's premium pass (nil: the profile is not loaded).
function ProfileService.passPremium(player: Player): boolean?
	local data = cache[player.UserId]
	if not data then
		return nil
	end
	local season = (Elo.seasonOf(now()))
	return data.pass.season == season and data.pass.premium
end

-- Whether a loaded player owns an item (nil: the profile is not loaded).
function ProfileService.owns(player: Player, itemId: string): boolean?
	local data = cache[player.UserId]
	if not data then
		return nil
	end
	return Profile.owns(data, itemId)
end

-- Grants a Robux product of a ProcessReceipt: (grant), (nil, "done") when that PurchaseId was
-- granted before, (nil, "badRequest") for an unknown key, or (nil, "profile") when the write
-- failed (the receipt is then retried by Roblox). Works whether or not the buyer is here.
function ProfileService.grantProduct(userId: number, key: string, purchaseId: string): (any, string?)
	local reason = nil
	local ok, data, grant, delta = update(userId, function(d)
		local g, why = Profile.grantProduct(d, key, purchaseId, now())
		reason = why
		return g or false
	end)
	if ok and grant then
		logEmbers(userId, data, delta, "IAP", key)
	end
	if not ok then
		return nil, "profile"
	end
	local player = Players:GetPlayerByUserId(userId)
	if data and player then
		remember(userId, data)
		changed(player)
	end
	if not grant then
		return nil, reason or "badRequest"
	end
	CollectionStats.add(grant.sets)
	return grant, nil
end

-- Rewarded ads (stage 7x): ads a loaded player may still watch today (nil: not loaded).
function ProfileService.adsLeft(player: Player): number?
	local data = cache[player.UserId]
	return if data then Profile.adsLeft(data, now()) else nil
end

-- Grants the reward of a watched ad (its receipt): (grant), (nil, "done") or (nil, "profile").
function ProfileService.grantAd(userId: number, purchaseId: string): (any, string?)
	local reason = nil
	local ok, data, grant, delta = update(userId, function(d)
		local g, why = Profile.grantAd(d, purchaseId, now())
		reason = why
		return g or false
	end)
	if not ok then
		return nil, "profile"
	end
	if grant then
		logEmbers(userId, data, delta, "Gameplay", "ad")
	end
	local player = Players:GetPlayerByUserId(userId)
	if data and player then
		remember(userId, data)
		changed(player)
	end
	return grant, if grant then nil else reason
end

-- Presents (stage 7x): keeps the friend chosen for a present before the purchase prompt.
function ProfileService.choosePresent(player: Player, key: string, to: number, name: string): boolean
	local ok, data, chosen = update(player.UserId, function(d)
		return Profile.choosePresent(d, key, to, name, now())
	end)
	if ok and data and player.Parent == Players then
		remember(player.UserId, data)
	end
	return ok and chosen == true
end

-- A present receipt: the friend chosen gets it (keyed by the PurchaseId), then the buyer's side
-- is closed. No friend chosen for this product: the buyer gets it (never lost). Returns the
-- buyer's grant, (nil, "done") or (nil, "profile"); then the friend's grant and userId when the
-- friend got it just now (the caller tells the friend).
function ProfileService.grantPresent(buyerId: number, key: string, purchaseId: string): (any, string?, any, number?)
	local data = cache[buyerId]
	if not data then
		local okRead, read = update(buyerId, function()
			return false -- just the stored copy
		end)
		data = if okRead then read else nil
	end
	if not data then
		return nil, "profile"
	end
	if table.find(data.receipts, purchaseId) then
		return nil, "done"
	end
	local to, toName = Profile.presentTarget(data, key)
	if not to then
		return ProfileService.grantProduct(buyerId, key, purchaseId)
	end
	local buyer = Players:GetPlayerByUserId(buyerId)
	local from = if buyer then buyer.DisplayName else (names[buyerId] or "?")
	local reason = nil
	local okFriend, friendData, given, delta = update(to, function(d)
		local g, why = Profile.receivePresent(d, key, purchaseId, from, now())
		reason = why
		return g or false
	end)
	if not okFriend or (not given and reason ~= "done") then
		return nil, "profile" -- retried by Roblox
	end
	local friend = Players:GetPlayerByUserId(to)
	if given then
		logEmbers(to, friendData, delta, "IAP", key)
	end
	if friendData and friend then
		remember(to, friendData)
		changed(friend)
	end
	local okBuyer, buyerData, grant = update(buyerId, function(d)
		return Profile.presentSent(d, key, purchaseId, toName or "?") or false
	end)
	if not okBuyer then
		return nil, "profile"
	end
	if buyerData and buyer then
		remember(buyerId, buyerData)
		changed(buyer)
	end
	return grant, if grant then nil else "done", given, to
end

-- The emblem, frame and title a player wears, as last seen by this server (nil: never seen).
function ProfileService.looksOf(userId: number): { [string]: string? }?
	local k = known[userId]
	return k and k.looks
end

-- The mastery level of each troop type and the hero, as last seen (stage 7i; nil: never seen).
function ProfileService.masteryOf(userId: number): { [string]: number }?
	local k = known[userId]
	return k and k.mastery
end

-- Rating ----------------------------------------------------------------------------------------

-- (rating, hidden skill, level) of a player as last seen by this server (Elo.start and level 1
-- when never seen).
function ProfileService.ratingOf(userId: number): (number, number, number)
	local k = known[userId]
	if not k then
		return Elo.start, Elo.start, 1
	end
	return k.rating, k.skill, k.level
end

-- Waits (up to `timeout` seconds) until the player's profile is loaded or failed to load.
function ProfileService.waitLoaded(player: Player, timeout: number)
	local deadline = os.clock() + timeout
	while not cache[player.UserId] and player.Parent == Players and os.clock() < deadline do
		if not loading[player.UserId] and os.clock() > deadline - timeout + 1 then
			return -- not loading any more: the load failed
		end
		task.wait(0.25)
	end
end

function ProfileService.isKnown(userId: number): boolean
	return known[userId] ~= nil
end

-- Seconds of the ranked search pause of a player (0: none or unknown profile).
function ProfileService.rankedPause(player: Player): number
	local data = cache[player.UserId]
	return if data then Profile.rankedPause(data, now()) else 0
end

local function boardStore(season: number)
	return DataStoreService:GetOrderedDataStore("rank_s" .. season)
end

-- Puts a calibrated player's rating into the season's leaderboard.
function ProfileService.submitRating(userId: number, season: number, rating: number)
	if memory then
		memory["board_" .. season] = memory["board_" .. season] or {}
		memory["board_" .. season][userId] = rating
		boards[season] = nil
		return
	end
	for attempt = 1, RETRIES do
		local ok, err = pcall(function()
			boardStore(season):SetAsync(tostring(userId), math.floor(rating))
		end)
		if ok then
			boards[season] = nil
			return
		end
		warn("[FourBanners] leaderboard write failed (" .. attempt .. "): " .. tostring(err))
		task.wait(attempt * 2)
	end
end

local function fillNames(rows: { any })
	local missing = {}
	for _, row in rows do
		if not names[row.userId] then
			table.insert(missing, row.userId)
		end
	end
	if #missing > 0 then
		local ok, infos = pcall(function()
			return UserService:GetUserInfosByUserIdsAsync(missing)
		end)
		if ok and type(infos) == "table" then
			for _, info in infos do
				names[info.Id] = info.DisplayName
			end
		end
	end
	for _, row in rows do
		row.name = names[row.userId] or ("#" .. row.userId)
	end
end

-- Player cards (stage 7n) ------------------------------------------------------------------------

local CARD_SECONDS = 60
local cards: { [number]: { at: number, card: any } } = {}

-- The public card of any player (Profile.card + the display name), or nil when there is no
-- such profile or the read failed. A player of this server is read from the cache; others from
-- the store at most once a minute. Yields.
function ProfileService.card(userId: number): any
	local data = cache[userId]
	if not data then
		local cached = cards[userId]
		if cached and os.clock() - cached.at < CARD_SECONDS then
			return cached.card
		end
		local stored = nil
		if memory then
			stored = memory[key(userId)]
		else
			local ok, value = pcall(function()
				return store:GetAsync(key(userId))
			end)
			if not ok then
				return if cached then cached.card else nil
			end
			stored = value
		end
		data = if stored ~= nil then Profile.migrate(stored, now()) else nil
	end
	local card = nil
	if data then
		card = Profile.card(data, now())
		card.userId = userId
		local row: any = { userId = userId }
		fillNames({ row })
		card.name = row.name
	end
	cards[userId] = { at = os.clock(), card = card }
	return card
end

-- The season's top players: { place, userId, name, rating, level, legend } (cached 60 s).
function ProfileService.leaderboard(season: number): { any }
	local cached = boards[season]
	if cached and os.clock() - cached.at < LEADERBOARD_SECONDS then
		return cached.rows
	end
	local rows = {}
	if memory then
		for userId, rating in memory["board_" .. season] or {} do
			table.insert(rows, { userId = userId, rating = rating })
		end
		table.sort(rows, function(a, b)
			return a.rating > b.rating
		end)
	else
		local ok, page = pcall(function()
			return boardStore(season):GetSortedAsync(false, LEADERBOARD_SIZE):GetCurrentPage()
		end)
		if not ok then
			warn("[FourBanners] leaderboard read failed: " .. tostring(page))
			return if cached then cached.rows else {}
		end
		for _, item in page do
			local userId = tonumber(item.key)
			if userId then
				table.insert(rows, { userId = userId, rating = item.value })
			end
		end
	end
	for i, row in rows do
		row.place = i
		row.level = (Elo.levelOf(row.rating))
		row.legend = i <= Elo.legendTop and row.level == #Elo.levels
	end
	fillNames(rows)
	boards[season] = { at = os.clock(), rows = rows }
	-- "Legend" (stage 7j): players of this server seen in the top 100 of the current season
	if season == (Elo.seasonOf(now())) then
		for _, row in rows do
			local player = Players:GetPlayerByUserId(row.userId)
			local data = cache[row.userId]
			if player and data and not table.find(data.top100, season) then
				task.spawn(function()
					local ok, fresh = update(row.userId, function(d)
						if table.find(d.top100, season) then
							return false
						end
						Profile.markTop100(d, season, now())
						return true
					end)
					if ok and fresh and player.Parent == Players then
						remember(row.userId, fresh)
						changed(player)
					end
				end)
			end
		end
	end
	return rows
end

-- Reads the current season's leaderboard every few minutes while players are here, so the
-- "Legend" achievement comes without opening the leaderboard.
function ProfileService.watchTop100()
	task.spawn(function()
		while true do
			task.wait(300)
			if #Players:GetPlayers() > 0 then
				pcall(ProfileService.leaderboard, (Elo.seasonOf(now())))
			end
		end
	end)
end

-- The training was finished or skipped: written once.
function ProfileService.markTutorialDone(player: Player)
	local data = cache[player.UserId]
	if not data or data.tutorialDone then
		return -- unknown profile (still loading or failed) or already marked
	end
	data.tutorialDone = true -- at once, so repeated messages do not write again
	Analytics.step(player, "tutorial")
	task.spawn(function()
		local ok, stored = update(player.UserId, function(d)
			if d.tutorialDone then
				return false
			end
			d.tutorialDone = true
			return true
		end)
		if ok and stored and player.Parent == Players then
			remember(player.UserId, stored)
			changed(player)
		end
	end)
end

function ProfileService.start(onChanged: (Player) -> ())
	changed = onChanged
	local ok, err = pcall(function()
		store = DataStoreService:GetDataStore(STORE_NAME)
	end)
	if not ok then
		if RunService:IsStudio() then
			useMemory(err)
		else
			warn("[FourBanners] DataStore unavailable: " .. tostring(err))
		end
	end
	Players.PlayerAdded:Connect(function(player)
		task.spawn(load, player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end
	Players.PlayerRemoving:Connect(function(player)
		cache[player.UserId] = nil
		loading[player.UserId] = nil
		readAt[player.UserId] = nil
		writes[player.UserId] = nil
		policies[player.UserId] = nil
	end)
	ProfileService.watchTop100()
	if not memory then
		CollectionStats.start()
	end
	-- Shared goals reached while a player sits in the lobby or between matches (stage 7u):
	-- given without waiting for the next match or visit. Only players with a goal due are
	-- written, so most rounds of this loop write nothing.
	task.spawn(function()
		while true do
			task.wait(COMMUNITY_SECONDS)
			local total = communityTotal()
			if total then
				for _, player in Players:GetPlayers() do
					local data = cache[player.UserId]
					if data and Profile.communityDue(data, now(), total) then
						ProfileService.claimCommunity(player, total)
					end
				end
			end
		end
	end)
end

function ProfileService.claimCommunity(player: Player, total: number)
	local ok, data, given, delta = update(player.UserId, function(d)
		local gains = Profile.claimCommunity(d, now(), total)
		return if #gains > 0 then gains else false
	end)
	if ok and given then
		logEmbers(player.UserId, data, delta, "Gameplay", "community")
	end
	if ok and data and player.Parent then
		remember(player.UserId, data)
		changed(player)
	end
end

return ProfileService
