--!strict
-- Error reports and player feedback for the closed test (stage 8d). Pure logic: the server
-- (Server/ErrorReports) collects script errors of the server and of the players' clients
-- and the "report a problem" messages, merges them into one record a day and writes it to
-- the game's DataStore; `scripts/reports.py` reads the records back for the developer.
--
-- Errors carry no player names (they are cut out of paths like Players.<name>.PlayerGui) and
-- no user ids, only how often and since when. Feedback keeps the sender's user id, so the
-- developer can answer; it is never shown to other players.

local Reports = {}

Reports.storeName = "reports_v1"
Reports.maxEntries = 150 -- different errors kept a day (the rarest go first)
Reports.maxFeedback = 200 -- messages kept a day (the oldest go first)
Reports.maxMessage = 300
Reports.maxStack = 500
Reports.maxFeedbackText = 400
Reports.minFeedbackText = 3
-- What one player may send in one server session.
Reports.errorsPerPlayer = 30
Reports.feedbackPerPlayer = 3
Reports.feedbackGapSeconds = 20

export type Entry = {
	m: string, -- message (names cut out)
	s: string, -- the first stack seen
	n: number, -- how many times
	side: string, -- "server" | "client"
	place: string, -- "lobby" | "arena"
	first: number, -- unix seconds
	last: number,
	ver: number, -- place version of the last one
}

export type ErrorDay = { v: number, entries: { [string]: Entry } }

export type Feedback = {
	u: number, -- user id
	t: string, -- text
	kind: string, -- "bug" | "idea"
	at: number,
	place: string,
	ver: number,
	mode: string?, -- the match mode when it was sent from a match
}

export type FeedbackDay = { v: number, items: { Feedback } }

-- Cuts a string to at most `max` bytes without splitting a UTF-8 character.
function Reports.cut(text: string, max: number): string
	if #text <= max then
		return text
	end
	local stop = max
	-- step back over continuation bytes (10xxxxxx) to the start of a character
	while stop > 0 do
		local byte = string.byte(text, stop + 1)
		if not byte or byte < 0x80 or byte >= 0xC0 then
			break
		end
		stop -= 1
	end
	return string.sub(text, 1, stop)
end

-- Removes player names from an instance path or message: Players.Name. -> Players.<player>.
-- `names` are extra names to cut (the sender's own name and display name).
function Reports.scrub(text: string, names: { string }?): string
	local out = string.gsub(text, "Players%.[^%.%s:]+", "Players.<player>")
	out = string.gsub(out, "Workspace%.[^%.%s:]+%.Humanoid", "Workspace.<player>.Humanoid")
	local list: { string } = names or {}
	for _, name in list do
		if #name >= 3 then
			-- plain find: a name may contain magic characters
			local start = string.find(out, name, 1, true)
			local guard = 0
			while start and guard < 20 do
				out = string.sub(out, 1, start - 1) .. "<player>" .. string.sub(out, start + #name)
				start = string.find(out, name, start + 8, true)
				guard += 1
			end
		end
	end
	return out
end

-- The key that groups one error: numbers (lines, ids, amounts) do not split it.
function Reports.key(side: string, place: string, message: string): string
	local body = string.gsub(message, "%d+", "#")
	return side .. "|" .. place .. "|" .. Reports.cut(body, 160)
end

-- "2026-12-11" for unix seconds (UTC).
function Reports.day(now: number): string
	-- Roblox's os.date knows only "*t" and "!*t"
	local t = os.date("!*t", math.floor(now)) :: any
	return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

function Reports.errorKey(now: number): string
	return "errors:" .. Reports.day(now)
end

function Reports.feedbackKey(now: number): string
	return "feedback:" .. Reports.day(now)
end

-- One error seen on this server, ready for the batch (nil when there is nothing to report).
export type Seen = { key: string, entry: Entry }

function Reports.seen(
	side: string,
	place: string,
	message: any,
	stack: any,
	now: number,
	version: number,
	names: { string }?
): Seen?
	if type(message) ~= "string" or message == "" then
		return nil
	end
	local m = Reports.cut(Reports.scrub(message, names), Reports.maxMessage)
	local s = if type(stack) == "string" then Reports.cut(Reports.scrub(stack, names), Reports.maxStack) else ""
	return {
		key = Reports.key(side, place, m),
		entry = { m = m, s = s, n = 1, side = side, place = place, first = now, last = now, ver = version },
	}
end

-- Adds a batch (key -> entry, counts already summed) to the stored record of the day.
function Reports.mergeErrors(stored: any, batch: { [string]: Entry }): ErrorDay
	local day: ErrorDay = if type(stored) == "table" and type(stored.entries) == "table"
		then stored
		else { v = 1, entries = {} }
	for key, add in batch do
		local old = day.entries[key]
		if old then
			old.n += add.n
			old.first = math.min(old.first, add.first)
			if add.last >= old.last then
				old.last = add.last
				old.ver = add.ver
			end
		else
			day.entries[key] = table.clone(add)
		end
	end
	-- over the cap: the rarest (then the oldest) errors go
	local count = 0
	for _ in day.entries do
		count += 1
	end
	if count > Reports.maxEntries then
		local list = {}
		for key, e in day.entries do
			table.insert(list, { key = key, n = e.n, last = e.last })
		end
		table.sort(list, function(a, b)
			if a.n ~= b.n then
				return a.n < b.n
			end
			if a.last ~= b.last then
				return a.last < b.last
			end
			return a.key < b.key
		end)
		for i = 1, count - Reports.maxEntries do
			day.entries[list[i].key] = nil
		end
	end
	return day
end

-- Adds one error to a batch kept in memory between writes.
function Reports.addToBatch(batch: { [string]: Entry }, seen: Seen)
	local old = batch[seen.key]
	if old then
		old.n += 1
		old.last = math.max(old.last, seen.entry.last)
		old.ver = seen.entry.ver
	else
		batch[seen.key] = seen.entry
	end
end

-- A player's message, tidied: nil when it is too short to mean anything.
function Reports.cleanFeedback(text: any): string?
	if type(text) ~= "string" then
		return nil
	end
	-- no control characters but line breaks; at most a few lines
	local out = string.gsub(text, "[%z\1-\9\11-\31\127]", " ")
	out = string.gsub(out, "\n\n+", "\n")
	out = string.gsub(out, "^%s+", "")
	out = string.gsub(out, "%s+$", "")
	out = string.gsub(out, "  +", " ")
	if utf8.len(out) == nil then
		return nil -- broken UTF-8
	end
	out = Reports.cut(out, Reports.maxFeedbackText)
	if (utf8.len(out) or 0) < Reports.minFeedbackText then
		return nil
	end
	return out
end

-- Adds messages to the stored record of the day (the oldest go over the cap).
function Reports.mergeFeedback(stored: any, items: { Feedback }): FeedbackDay
	local day: FeedbackDay = if type(stored) == "table" and type(stored.items) == "table"
		then stored
		else { v = 1, items = {} }
	for _, item in items do
		table.insert(day.items, item)
	end
	while #day.items > Reports.maxFeedback do
		table.remove(day.items, 1)
	end
	return day
end

return Reports
