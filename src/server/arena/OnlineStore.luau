--!nonstrict
-- MemoryStore and teleport helpers for the online places (lobby and arena). Every call is
-- wrapped: a failure returns nil / false and is logged once in a while, never thrown, so a
-- MemoryStore outage only stalls the search instead of breaking the server.
--
-- Structures (names are shared by both places):
--   mm_q_<mode>   SortedMap  userId -> ticket { userId, name, joinedAt, jobId, party?, rating? }
--                            (sort key joinedAt; the lobby that owns the player refreshes it)
--   mm_assign     HashMap    userId -> { matchId, code, at }      (the coordinator's answer)
--   mm_match      HashMap    matchId -> lineup record              (the match registry)
--   mm_jip_<mode> SortedMap  matchId -> { matchId, code, free, routeUntil } (bot seats open)
--   mm_active     HashMap    userId -> { matchId, code, untilAt }    (rejoin after a drop)
--   mm_lease      HashMap    "coordinator" -> { jobId, until }     (one coordinator at a time)

local MemoryStoreService = game:GetService("MemoryStoreService")
local TeleportService = game:GetService("TeleportService")

local OnlineStore = {}

local lastWarn: { [string]: number } = {}

local function warnSometimes(what: string, err: any)
	local t = os.clock()
	if (lastWarn[what] or -math.huge) + 30 < t then
		lastWarn[what] = t
		warn("[FourBanners] " .. what .. ": " .. tostring(err))
	end
end

local function try<T>(what: string, fn: () -> T): (boolean, T?)
	for attempt = 1, 2 do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		if attempt == 2 then
			warnSometimes(what, result)
		else
			task.wait(0.2)
		end
	end
	return false, nil
end

-- Unix time in seconds, the same on every server.
function OnlineStore.now(): number
	return DateTime.now().UnixTimestampMillis / 1000
end

local maps: { [string]: any } = {}
local function hashMap(name: string)
	local map = maps[name]
	if not map then
		map = MemoryStoreService:GetHashMap(name)
		maps[name] = map
	end
	return map
end
local function sortedMap(name: string)
	local map = maps["s:" .. name]
	if not map then
		map = MemoryStoreService:GetSortedMap(name)
		maps["s:" .. name] = map
	end
	return map
end

-- Hash maps ----------------------------------------------------------------------------------------

function OnlineStore.get(mapName: string, key: string): any
	local _, value = try("get " .. mapName, function()
		return hashMap(mapName):GetAsync(key)
	end)
	return value
end

function OnlineStore.set(mapName: string, key: string, value: any, ttl: number): boolean
	local ok = try("set " .. mapName, function()
		return hashMap(mapName):SetAsync(key, value, math.max(1, math.floor(ttl)))
	end)
	return ok
end

function OnlineStore.remove(mapName: string, key: string)
	try("remove " .. mapName, function()
		hashMap(mapName):RemoveAsync(key)
	end)
end

-- Atomic update; `transform(old)` returns the new value or nil to leave it as is.
function OnlineStore.update(mapName: string, key: string, ttl: number, transform: (any) -> any): (boolean, any)
	return try("update " .. mapName, function()
		return hashMap(mapName):UpdateAsync(key, transform, math.max(1, math.floor(ttl)))
	end)
end

-- Sorted maps (queues) --------------------------------------------------------------------------------

function OnlineStore.put(mapName: string, key: string, value: any, sortKey: number, ttl: number): boolean
	local ok = try("put " .. mapName, function()
		return sortedMap(mapName):SetAsync(key, value, math.max(1, math.floor(ttl)), sortKey)
	end)
	return ok
end

function OnlineStore.drop(mapName: string, key: string)
	try("drop " .. mapName, function()
		sortedMap(mapName):RemoveAsync(key)
	end)
end

-- Up to `count` entries, lowest sort key first: { { key, value } }.
function OnlineStore.range(mapName: string, count: number): { { key: string, value: any } }
	local ok, items = try("range " .. mapName, function()
		return sortedMap(mapName):GetRangeAsync(Enum.SortDirection.Ascending, count)
	end)
	return if ok and items then items else {}
end

function OnlineStore.updateSorted(
	mapName: string,
	key: string,
	ttl: number,
	transform: (any, any) -> (any, any)
): boolean
	local ok = try("updateSorted " .. mapName, function()
		return sortedMap(mapName):UpdateAsync(key, transform, math.max(1, math.floor(ttl)))
	end)
	return ok
end

-- Teleports --------------------------------------------------------------------------------------------

-- A reserved arena server: (access code, private server id).
function OnlineStore.reserve(placeId: number): (string?, string?)
	local ok, code, privateId = pcall(function()
		return TeleportService:ReserveServer(placeId)
	end)
	if not ok then
		warnSometimes("reserve", code)
		return nil, nil
	end
	return code, privateId
end

-- Sends players to a place (a reserved server when `code` is given) with a small data table.
-- Retries a failed start twice; returns whether the teleport was started.
function OnlineStore.teleport(placeId: number, players: { Player }, code: string?, data: { [string]: any }): boolean
	local options = Instance.new("TeleportOptions")
	if code then
		options.ReservedServerAccessCode = code
	end
	options:SetTeleportData(data)
	for attempt = 1, 3 do
		local ok, err = pcall(function()
			return TeleportService:TeleportAsync(placeId, players, options)
		end)
		if ok then
			return true
		end
		warnSometimes("teleport", err)
		if attempt < 3 then
			task.wait(1.5)
		end
	end
	return false
end

-- The teleport data a player arrived with (nil when they joined directly).
function OnlineStore.joinData(player: Player): { [string]: any }?
	local ok, data = pcall(function()
		return player:GetJoinData()
	end)
	local tp = ok and data and data.TeleportData
	return if type(tp) == "table" then tp else nil
end

return OnlineStore
