--!nonstrict
-- Client side of the protocol: request ids, replies matched by requestId, timeouts.
-- The UI may highlight an order instantly but treats it as accepted only after the reply.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))

local ClientNet = {}

local folder = ReplicatedStorage:WaitForChild(Protocol.folderName)
local pending: { [string]: { callback: (any) -> (), sentAt: number } } = {}
local counter = 0

local function remote(name: string): RemoteEvent
	return folder:WaitForChild(name) :: RemoteEvent
end

function ClientNet.newRequestId(): string
	counter += 1
	return string.sub(HttpService:GenerateGUID(false), 1, 8) .. "-" .. counter
end

function ClientNet.send(name: string, payload: { [string]: any })
	remote(name):FireServer(payload)
end

-- Sends a command and calls `callback(reply)` once, with the server's reply or a timeout.
function ClientNet.request(name: string, payload: { [string]: any }, callback: ((any) -> ())?)
	local requestId = ClientNet.newRequestId()
	payload.requestId = requestId
	if callback then
		pending[requestId] = { callback = callback, sentAt = os.clock() }
		task.delay(5, function()
			local entry = pending[requestId]
			if entry then
				pending[requestId] = nil
				entry.callback({ requestId = requestId, ok = false, err = "timeout" })
			end
		end)
	end
	remote(name):FireServer(payload)
	return requestId
end

-- Called with (remote name, error) when a handler fails (the error report, stage 8d).
ClientNet.onHandlerError = nil :: ((string, any) -> ())?

function ClientNet.on(name: string, handler: (any) -> ())
	remote(name).OnClientEvent:Connect(function(payload)
		local ok, err = pcall(handler, payload)
		if not ok then
			warn("[GeneralsConquest] " .. name .. " handler failed: " .. tostring(err))
			local report = ClientNet.onHandlerError
			if report then
				pcall(report, name, err)
			end
		end
	end)
end

ClientNet.on(Protocol.S2C.CommandResult, function(reply)
	if typeof(reply) ~= "table" or typeof(reply.requestId) ~= "string" then
		return
	end
	local entry = pending[reply.requestId]
	if entry then
		pending[reply.requestId] = nil
		entry.callback(reply)
	end
end)

ClientNet.C2S = Protocol.C2S
ClientNet.S2C = Protocol.S2C

return ClientNet
