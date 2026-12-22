--!strict
-- Remote names and payload limits. The server creates the remotes in
-- ReplicatedStorage/Remotes at start-up; clients wait for them.

local Protocol = {}

Protocol.version = 33
Protocol.folderName = "Remotes"

-- Client -> server
Protocol.C2S = {
	ClientReady = "ClientReady", -- { protocol }
	RequestSnapshot = "RequestSnapshot", -- { matchId }
	RequestQueue = "RequestQueue", -- { requestId, mode? } (ModeConfig id, default quick_ffa)
	CancelQueue = "CancelQueue", -- { requestId }
	RequestRejoin = "RequestRejoin", -- { requestId }
	ReturnToMenu = "ReturnToMenu", -- { }
	IssueOrder = "IssueOrder", -- { matchId, requestId, kind, squadIds, targetId?, x?, z?, buildingId?, campId?, queued? }
	Build = "Build", -- { matchId, requestId, btype, cx, cz }
	Train = "Train", -- { matchId, requestId, buildingId, kind }
	CancelTrain = "CancelTrain", -- { matchId, requestId, buildingId }
	SetRally = "SetRally", -- { matchId, requestId, buildingId, x, z }
	Research = "Research", -- { matchId, requestId, buildingId, research }
	Upgrade = "Upgrade", -- { matchId, requestId, buildingId? | beaconId? }
	Repair = "Repair", -- { matchId, requestId, buildingId, on }
	SetGoldWorkers = "SetGoldWorkers", -- { matchId, requestId, count }
	HeroAuto = "HeroAuto", -- { matchId, requestId, on }: the hero acts on its own / the player drives it
	Gift = "Gift", -- { matchId, requestId, toSeat, resource = "gold" | "wood" } (2 v 2)
	Say = "Say", -- { matchId, requestId, phrase } (RulesConfig.talk.phrases)
	Signal = "Signal", -- { matchId, requestId, kind = "attack" | "defend" | "help", x, z } (team modes)
	LeaveMatch = "LeaveMatch", -- { matchId, confirmed = true }
	CustomOpen = "CustomOpen", -- { requestId }: open a custom game room (9n: the party's, if it has one)
	CustomSet = "CustomSet", -- { requestId, settings = ModeConfig.CustomSettings } (host)
	CustomLeave = "CustomLeave", -- { requestId }
	CustomStart = "CustomStart", -- { requestId } (host): empty seats get bots
	CustomTeam = "CustomTeam", -- { requestId, userId } (host, 2 v 2): that player to the other team (9n)
	RequestProfile = "RequestProfile", -- { }: the server answers with S2C.Profile
	TutorialDone = "TutorialDone", -- { }: the training was finished or skipped (kept in the profile)
	TutorialReward = "TutorialReward", -- { requestId }: the training was finished: its reward once (9h)
	GroupReward = "GroupReward", -- { requestId }: the community reward, after the server's own check (9q)
	GroupAsked = "GroupAsked", -- { }: the "join the community" window was shown (9q)
	ClaimDaily = "ClaimDaily", -- { requestId }: today's login reward (reply: day, reward)
	ReplaceQuest = "ReplaceQuest", -- { requestId, index }: the free daily replacement of a quest
	RequestLeaderboard = "RequestLeaderboard", -- { requestId }: the season's top 100 (reply: season, rows)
	ShopBuy = "ShopBuy", -- { requestId, itemId, token? }: buy for Embers or for an item token (reply: result)
	Equip = "Equip", -- { requestId, slot = "emblem" | "frame" | "title", id? }: wear an owned item
	BuyProduct = "BuyProduct", -- { requestId, key }: open Roblox's purchase prompt of a product
	OpenBox = "OpenBox", -- { requestId, box = "field" | "royal" }: open a box with a key (reply: result)
	Forge = "Forge", -- { requestId, itemId }: forge a chosen item for shards (reply: result)
	BuyPass = "BuyPass", -- { requestId }: the season's premium pass for Embers (reply: result)
	RedeemCode = "RedeemCode", -- { requestId, code }: a promo code (reply: result { code, embers?, fieldKeys? })
	BuyBundle = "BuyBundle", -- { requestId, setId }: the bundle of the week for Embers (reply: result)
	SetSetting = "SetSetting", -- { requestId, key, value }: a profile setting (Profile.setSetting)
	RequestCard = "RequestCard", -- { requestId, userId }: a player's public card (reply: card)
	PartyInvite = "PartyInvite", -- { requestId, userId }: invite a player of this lobby server to a party
	PartyAnswer = "PartyAnswer", -- { requestId, accept }: answer the invite waiting for this player
	PartyLeave = "PartyLeave", -- { requestId }: leave the party (9n: the others stay; the search stops)
	PartyKick = "PartyKick", -- { requestId, userId } (leader, 9n): send that player out of the party
	-- { requestId, userId }: invite a Roblox friend playing on another lobby server (stage 7q)
	PartyInviteRemote = "PartyInviteRemote",
	WatchAd = "WatchAd", -- { requestId }: show a rewarded video ad (stage 7x)
	BuyPresent = "BuyPresent", -- { requestId, key, to }: buy a present for a friend here (7x)
	ReportError = "ReportError", -- { message, stack }: a script error of this client (8d)
	Feedback = "Feedback", -- { requestId, text, kind = "bug" | "idea" }: "report a problem" (8d)
}

-- Server -> client
Protocol.S2C = {
	LobbyState = "LobbyState", -- NetLobbyState
	Snapshot = "Snapshot", -- NetSnapshot
	State = "State", -- NetCodec-packed NetState, ~10 Hz
	Events = "Events", -- { matchId, events = { SimEvent } }
	CommandResult = "CommandResult", -- { requestId, ok, err?, ... }
	Results = "Results", -- NetResults (+ rewardPending when this player's reward is being saved)
	Profile = "Profile", -- Profile.view of the player's own profile ({ loaded = false } until read)
	Reward = "Reward", -- Profile.Applied of a finished match (or { matchId, failed = true })
	Granted = "Granted", -- Profile.Grant of a Robux purchase (after Roblox's receipt)
	SeatLevels = "SeatLevels", -- { matchId, levels = { [seat] = 1..10 }, looks = { [seat] = { emblem, frame, title? } } }
}

Protocol.maxRequestIdLength = 40
Protocol.maxTargetIdLength = 16
Protocol.maxOrderUnits = 40

return Protocol
