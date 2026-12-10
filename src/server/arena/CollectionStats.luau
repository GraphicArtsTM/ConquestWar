--!strict
-- How many players completed each collection set (GDD section 8, stage 7l): shown in the
-- collection book as the rarity of a set. Every server adds the sets its players complete to a
-- pending batch and writes it with one UpdateAsync a minute (and at shutdown); the totals are
-- read again every few minutes. Counts are approximate by design (a crash loses a minute).

local DataStoreService = game:GetService("DataStoreService")

local CollectionStats = {}

local STORE_NAME = "stats_v1"
local KEY = "collections"
local FLUSH_SECONDS = 60
local READ_SECONDS = 300

local store: DataStore? = nil
local pending: { [string]: number } = {}
local totals: { [string]: number } = {}
local readAt = -math.huge
local known = false -- the totals were read (or written) once: a missing id means 0

local function merge(into: { [string]: number }, add: { [string]: number })
	for id, n in add do
		into[id] = (into[id] or 0) + n
	end
end

-- Counts sets completed just now (the `sets` list of a profile operation).
function CollectionStats.add(sets: any)
	if type(sets) ~= "table" then
		return
	end
	for _, id in sets do
		if type(id) == "string" then
			pending[id] = (pending[id] or 0) + 1
			totals[id] = (totals[id] or 0) + 1 -- shown at once on this server
		end
	end
end

-- Adds n to a counter by id (stage 7t: the event's community goal, "community:<event>").
function CollectionStats.count(id: string, n: number)
	if n <= 0 then
		return
	end
	pending[id] = (pending[id] or 0) + n
	totals[id] = (totals[id] or 0) + n
end

local function flush()
	if not store or next(pending) == nil then
		return
	end
	local batch = pending
	pending = {}
	local ok, result = pcall(function()
		return (store :: DataStore):UpdateAsync(KEY, function(old)
			local counts = if type(old) == "table" then old else {}
			merge(counts, batch)
			return counts
		end)
	end)
	if ok and type(result) == "table" then
		totals = result
		readAt = os.clock()
		known = true
	elseif not ok then
		merge(pending, batch) -- try again with the next flush
	end
end

-- The latest known totals: set id -> players.
function CollectionStats.totals(): { [string]: number }
	if store and os.clock() - readAt > READ_SECONDS then
		readAt = os.clock()
		task.spawn(function()
			local ok, result = pcall(function()
				return (store :: DataStore):GetAsync(KEY)
			end)
			if ok and type(result) == "table" then
				local fresh = table.clone(result)
				merge(fresh, pending) -- not written yet
				totals = fresh
				known = true
			elseif ok and result == nil then
				known = true -- nothing counted anywhere yet
			end
		end)
	end
	return totals
end

-- Whether the totals were read: before that a missing id is "not known yet", not 0 (stage 7t).
function CollectionStats.known(): boolean
	return known
end

function CollectionStats.start()
	local ok = pcall(function()
		store = DataStoreService:GetDataStore(STORE_NAME)
	end)
	if not ok then
		store = nil
		return
	end
	task.spawn(function()
		while true do
			task.wait(FLUSH_SECONDS)
			flush()
		end
	end)
	game:BindToClose(flush)
	CollectionStats.totals() -- the first read now: shared goals are claimed at the first visit
end

return CollectionStats
