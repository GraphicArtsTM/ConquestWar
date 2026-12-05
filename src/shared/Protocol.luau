--!strict
-- Remote names and payload limits. The server creates the remotes in
-- ReplicatedStorage/Remotes at start-up; clients wait for them.

local Protocol = {}

Protocol.version = 1
Protocol.folderName = "Remotes"

-- Client -> server
Protocol.C2S = {
	ClientReady = "ClientReady", -- { protocol }
	RequestSnapshot = "RequestSnapshot", -- { matchId }
	RequestQueue = "RequestQueue", -- { requestId }
	CancelQueue = "CancelQueue", -- { requestId }
	RequestRejoin = "RequestRejoin", -- { requestId }
	ReturnToMenu = "ReturnToMenu", -- { }
	IssueOrder = "IssueOrder", -- { matchId, requestId, kind, squadIds, targetId? }
	Recruit = "Recruit", -- { matchId, requestId, unitType }
	LeaveMatch = "LeaveMatch", -- { matchId, confirmed = true }
}

-- Server -> client
Protocol.S2C = {
	LobbyState = "LobbyState", -- NetLobbyState
	Snapshot = "Snapshot", -- NetSnapshot
	State = "State", -- NetState, ~10 Hz
	Events = "Events", -- { matchId, events = { SimEvent } }
	CommandResult = "CommandResult", -- { requestId, ok, err?, ... }
	Results = "Results", -- NetResults
}

Protocol.maxRequestIdLength = 40
Protocol.maxTargetIdLength = 16

return Protocol
