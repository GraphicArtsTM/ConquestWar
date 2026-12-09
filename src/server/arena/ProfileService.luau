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
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Profile = require(Shared.Profile)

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
local changed: (Player) -> () = function(_player: Player) end

local function now(): number
	return DateTime.now().UnixTimestampMillis / 1000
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
local function update(userId: number, transform: (Profile.Data) -> any): (boolean, any, any)
	local result = nil
	local function apply(old)
		local data = Profile.migrate(old, now())
		local r = transform(data)
		if r == false then
			result = false
			return nil -- nothing to write
		end
		result = r
		return data
	end
	if memory then
		local data = apply(memory[key(userId)])
		if data then
			memory[key(userId)] = data
		end
		return true, data or Profile.migrate(memory[key(userId)], now()), result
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
			return data ~= nil, data, result
		end
		if RunService:IsStudio() then
			useMemory(data)
			return update(userId, transform)
		end
		warn("[FourBanners] profile update failed (" .. attempt .. "): " .. tostring(data))
		task.wait(attempt * 1.5 + math.random())
	end
	return false, nil, nil
end

-- Every write bumps the counter as it starts and as it ends, so a refresh read that overlaps
-- one in any way is dropped.
local rawUpdate = update
update = function(userId: number, transform: (Profile.Data) -> any): (boolean, any, any)
	writes[userId] = (writes[userId] or 0) + 1
	local ok, data, result = rawUpdate(userId, transform)
	writes[userId] = (writes[userId] or 0) + 1
	return ok, data, result
end

function ProfileService.view(player: Player): { [string]: any }
	local data = cache[player.UserId]
	if not data then
		return { loaded = false, failed = not loading[player.UserId] }
	end
	local v = Profile.view(data, player.UserId, now())
	v.loaded = true
	return v
end

local function load(player: Player)
	loading[player.UserId] = true
	-- a read-modify-write that only migrates: creates the record for a new player
	local ok, data = update(player.UserId, function(_d)
		return true
	end)
	loading[player.UserId] = nil
	if ok and data and player.Parent == Players then
		cache[player.UserId] = data
	end
	changed(player)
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
			cache[userId] = Profile.migrate(stored, now())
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
	local ok, data, applied = update(userId, function(d)
		local a = Profile.applyMatch(d, entry, userId)
		duplicate = a == nil
		return a or false
	end)
	if ok and data then
		local player = Players:GetPlayerByUserId(userId)
		cache[userId] = if player then data else nil
		if player then
			changed(player)
		end
	end
	if ok and applied then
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
	local ok, data, claim = update(player.UserId, function(d)
		return Profile.claimLogin(d, t) or false
	end)
	if not ok then
		return nil, "profile"
	end
	if data and player.Parent == Players then
		cache[player.UserId] = data
		changed(player)
	end
	if not claim then
		return nil, "claimed"
	end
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
		cache[player.UserId] = data
		changed(player)
	end
	return (if id then id else nil), (if id then nil else reason)
end

-- The training was finished or skipped: written once.
function ProfileService.markTutorialDone(player: Player)
	local data = cache[player.UserId]
	if not data or data.tutorialDone then
		return -- unknown profile (still loading or failed) or already marked
	end
	data.tutorialDone = true -- at once, so repeated messages do not write again
	task.spawn(function()
		local ok, stored = update(player.UserId, function(d)
			if d.tutorialDone then
				return false
			end
			d.tutorialDone = true
			return true
		end)
		if ok and stored and player.Parent == Players then
			cache[player.UserId] = stored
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
	end)
end

return ProfileService
