--!strict
-- Error reports and "report a problem" messages for the closed test (stage 8d, logic in
-- Shared/Reports). Collects:
--   * script errors of this server (ScriptContext.Error) and failed remote handlers (Net);
--   * script errors of the players' clients (C2S.ReportError, a few per player);
--   * messages players send from the settings window (C2S.Feedback, 3 per session).
-- Keeps them in memory and writes them with one UpdateAsync a minute and at shutdown to the
-- DataStore Reports.storeName, one record a day. A failed write keeps the batch for the next.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ScriptContext = game:GetService("ScriptContext")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Reports = require(Shared:WaitForChild("Reports"))
local PlaceConfig = require(Shared:WaitForChild("PlaceConfig"))
local Protocol = require(Shared:WaitForChild("Protocol"))

local Net = require(script.Parent.Net)

local ErrorReports = {}

local FLUSH_SECONDS = 60

-- The mode of the match a player plays now (set by the bootstrap), for the feedback record.
ErrorReports.modeOf = nil :: ((Player) -> string?)?

local store: DataStore? = nil
local place = "solo"
local errors: { [string]: Reports.Entry } = {}
local errorDay = ""
local feedback: { Reports.Feedback } = {}
local feedbackDay = ""
local perPlayer: { [Player]: { errors: number, keys: { [string]: boolean }, feedback: number, lastFeedback: number } } =
	{}

local function now(): number
	return os.time()
end

local function stateOf(player: Player)
	local s = perPlayer[player]
	if not s then
		s = { errors = 0, keys = {}, feedback = 0, lastFeedback = -math.huge }
		perPlayer[player] = s
	end
	return s
end

local function flushErrors()
	if not store or next(errors) == nil then
		return
	end
	local batch, key = errors, errorDay
	errors = {}
	local ok = pcall(function()
		(store :: DataStore):UpdateAsync(key, function(old)
			return Reports.mergeErrors(old, batch)
		end)
	end)
	if not ok and errorDay == key then
		-- try again with the next write (only while it is still the same day)
		for k, e in batch do
			local mine = errors[k]
			if mine then
				mine.n += e.n
				mine.first = math.min(mine.first, e.first)
			else
				errors[k] = e
			end
		end
	end
end

local function flushFeedback()
	if not store or #feedback == 0 then
		return
	end
	local batch, key = feedback, feedbackDay
	feedback = {}
	local ok = pcall(function()
		(store :: DataStore):UpdateAsync(key, function(old)
			return Reports.mergeFeedback(old, batch)
		end)
	end)
	if not ok then
		for i, item in batch do
			table.insert(feedback, i, item) -- keep the order, try again later
		end
	end
end

local function flush()
	flushErrors()
	flushFeedback()
end

local recording = false -- an error inside the recording itself must not loop back into it

-- Records one error seen on this server or sent by a client.
function ErrorReports.record(side: string, message: any, stack: any, names: { string }?): boolean
	if recording then
		return false
	end
	recording = true
	local ok, result = pcall(ErrorReports._record, side, message, stack, names)
	recording = false
	return ok and result == true
end

function ErrorReports._record(side: string, message: any, stack: any, names: { string }?): boolean
	local t = now()
	local key = Reports.errorKey(t)
	if key ~= errorDay then
		flushErrors() -- the old day's batch goes under its own key
		errorDay = key
	end
	local seen = Reports.seen(side, place, message, stack, t, game.PlaceVersion, names)
	if not seen then
		return false
	end
	Reports.addToBatch(errors, seen)
	return true
end

local function onClientError(player: Player, payload: { [any]: any })
	local s = stateOf(player)
	if s.errors >= Reports.errorsPerPlayer then
		return
	end
	local message = Net.str(payload.message, Reports.maxMessage * 2)
	if not message then
		return
	end
	local stack = Net.str(payload.stack, Reports.maxStack * 2)
	local names = { player.Name, player.DisplayName }
	local seen = Reports.seen("client", place, message, stack, now(), game.PlaceVersion, names)
	if not seen or s.keys[seen.key] then
		return -- the same error again from the same player counts once
	end
	s.keys[seen.key] = true
	s.errors += 1
	ErrorReports.record("client", message, stack, names)
end

local function reply(player: Player, requestId: string, ok: boolean, err: string?)
	Net.send(Protocol.S2C.CommandResult, player, { requestId = requestId, ok = ok, err = err, kind = "feedback" })
end

local function onFeedback(player: Player, payload: { [any]: any })
	local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
	if not requestId then
		return
	end
	local s = stateOf(player)
	if s.feedback >= Reports.feedbackPerPlayer then
		reply(player, requestId, false, "feedbackLimit")
		return
	end
	if os.clock() - s.lastFeedback < Reports.feedbackGapSeconds then
		reply(player, requestId, false, "feedbackWait")
		return
	end
	local text = Reports.cleanFeedback(payload.text)
	if not text then
		reply(player, requestId, false, "feedbackShort")
		return
	end
	s.feedback += 1
	s.lastFeedback = os.clock()
	local t = now()
	local key = Reports.feedbackKey(t)
	if key ~= feedbackDay then
		flushFeedback()
		feedbackDay = key
	end
	local mode = nil
	if ErrorReports.modeOf then
		local ok, m = pcall(ErrorReports.modeOf, player)
		mode = if ok then m else nil
	end
	table.insert(feedback, {
		u = player.UserId,
		t = text,
		kind = if payload.kind == "idea" then "idea" else "bug",
		at = t,
		place = place,
		ver = game.PlaceVersion,
		mode = mode,
	})
	reply(player, requestId, true)
	if store == nil then
		-- Studio without DataStore access: show it in the output instead
		print("[GeneralsConquest] feedback (not stored): " .. text)
	end
end

function ErrorReports.start()
	place = PlaceConfig.role(game.PlaceId, RunService:IsStudio())
	errorDay = Reports.errorKey(now())
	feedbackDay = Reports.feedbackKey(now())
	local ok = pcall(function()
		store = DataStoreService:GetDataStore(Reports.storeName)
	end)
	if not ok then
		store = nil
	end
	ScriptContext.Error:Connect(function(message: string, stack: string)
		ErrorReports.record("server", message, stack)
	end)
	Net.onHandlerError = function(name: string, err: any)
		ErrorReports.record("server", "remote " .. name .. ": " .. tostring(err), "")
	end
	Net.on(Protocol.C2S.ReportError, onClientError)
	Net.on(Protocol.C2S.Feedback, onFeedback)
	Players.PlayerRemoving:Connect(function(player)
		perPlayer[player] = nil
	end)
	if store then
		task.spawn(function()
			while true do
				task.wait(FLUSH_SECONDS)
				flush()
			end
		end)
		game:BindToClose(flush)
	end
end

return ErrorReports
