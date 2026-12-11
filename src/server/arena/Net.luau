--!nonstrict
-- Server side of the network protocol: creates the remotes, wraps handlers so that a
-- malformed payload or a handler error never breaks the match, and rate-limits commands.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared.Protocol)
local RulesConfig = require(Shared.RulesConfig)

local Net = {}

local remotes: { [string]: RemoteEvent } = {}
local buckets: { [Player]: { tokens: number, at: number } } = {}

function Net.init()
	local folder = ReplicatedStorage:FindFirstChild(Protocol.folderName)
	if folder then
		folder:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = Protocol.folderName
	for _, name in Protocol.C2S do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	for _, name in Protocol.S2C do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		remotes[name] = remote
	end
	folder.Parent = ReplicatedStorage
	Players.PlayerRemoving:Connect(function(player)
		buckets[player] = nil
	end)
end

-- Called with (remote name, error) when a handler fails (set by ErrorReports, stage 8d).
Net.onHandlerError = nil :: ((string, any) -> ())?

-- handler(player, payload: table). Non-table payloads are dropped silently.
function Net.on(name: string, handler: (Player, { [any]: any }) -> ())
	local remote = remotes[name]
	assert(remote, "unknown remote " .. name)
	remote.OnServerEvent:Connect(function(player: Player, payload: any)
		if typeof(payload) ~= "table" then
			return
		end
		local ok, err = pcall(handler, player, payload)
		if not ok then
			warn(string.format("[GeneralsConquest] %s from %s failed: %s", name, player.Name, tostring(err)))
			local report = Net.onHandlerError
			if report then
				pcall(report, name, err) -- the error report (stage 8d) has no player name in it
			end
		end
	end)
end

function Net.send(name: string, player: Player, payload: any)
	local remote = remotes[name]
	if remote and player.Parent == Players then
		remote:FireClient(player, payload)
	end
end

function Net.broadcast(name: string, payload: any)
	local remote = remotes[name]
	if remote then
		remote:FireAllClients(payload)
	end
end

-- Token bucket: on average orderRatePerSecond commands, with a short burst for quick taps.
function Net.allow(player: Player): boolean
	local now = os.clock()
	local bucket = buckets[player]
	if not bucket then
		bucket = { tokens = RulesConfig.orderBurst, at = now }
		buckets[player] = bucket
	end
	bucket.tokens = math.min(RulesConfig.orderBurst, bucket.tokens + (now - bucket.at) * RulesConfig.orderRatePerSecond)
	bucket.at = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

-- Payload field helpers ---------------------------------------------------------------

function Net.str(value: any, maxLength: number): string?
	if typeof(value) == "string" and #value > 0 and #value <= maxLength then
		return value
	end
	return nil
end

function Net.idList(value: any, maxCount: number): { number }?
	if typeof(value) ~= "table" then
		return nil
	end
	local list = {}
	local count = 0
	for key, id in value do
		count += 1
		if count > maxCount or typeof(key) ~= "number" or typeof(id) ~= "number" then
			return nil
		end
		if id ~= id or id % 1 ~= 0 or id < 0 or id > 1e9 then
			return nil
		end
		table.insert(list, id)
	end
	if count == 0 then
		return nil
	end
	return list
end

function Net.num(value: any, lo: number, hi: number): number?
	if typeof(value) == "number" and value == value and value >= lo and value <= hi then
		return value
	end
	return nil
end

function Net.int(value: any, lo: number, hi: number): number?
	local n = Net.num(value, lo, hi)
	if n and n % 1 == 0 then
		return n
	end
	return nil
end

return Net
