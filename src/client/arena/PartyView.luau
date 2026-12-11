--!strict
-- The party window of the lobby (stage 7o): the players of this lobby server (Roblox friends
-- first) with an invite button, the party, "Leave". An invite to this player shows a banner with
-- "Accept" / "Decline" wherever the menu is. The server decides everything (Party.luau); this
-- only shows `lobby.party` and asks.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))

local PlaceConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("PlaceConfig"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)

local PartyView = {}

local W, H = 400, 380

local gui: ScreenGui
local window: Frame
local refs: { [string]: any } = {}
local busy = false
local note: string? = nil
local friendOf: { [number]: boolean } = {} -- Roblox friends (asked once per player)
local asking: { [number]: boolean } = {}
local INVITE_SECONDS = 60 -- as on the server (Party.luau): then the banner hides by itself
local inviteSeen: { [number]: number } = {} -- inviter -> when the banner first showed
-- Roblox friends on other servers of the lobby (stage 7q), asked when the window opens
local FRIENDS_EVERY = 30
local friendsAway: { { userId: number, name: string } } = {}
local friendsAt = -math.huge
local friendsBusy = false

local function refreshFriends()
	if friendsBusy or os.clock() - friendsAt < FRIENDS_EVERY then
		return
	end
	friendsBusy = true
	task.spawn(function()
		local ok, list = pcall(function()
			return Players.LocalPlayer:GetFriendsOnline(200)
		end)
		friendsBusy = false
		friendsAt = os.clock()
		if not ok or type(list) ~= "table" then
			return
		end
		local away = {}
		for _, f in list do
			if
				type(f) == "table"
				and f.PlaceId == PlaceConfig.lobbyPlaceId
				and f.GameId ~= game.JobId
				and type(f.VisitorId) == "number"
				and not Players:GetPlayerByUserId(f.VisitorId)
			then
				table.insert(away, { userId = f.VisitorId, name = tostring(f.DisplayName or f.UserName) })
			end
		end
		table.sort(away, function(a, b)
			return a.name < b.name
		end)
		friendsAway = away
		PartyView.update()
	end)
end

local function partyState(): { [string]: any }?
	local lobby = MatchStore.lobby
	return if lobby then lobby.party else nil
end

local function request(name: string, payload: { [string]: any })
	if busy then
		return
	end
	busy = true
	note = nil
	ClientNet.request(name, payload, function(reply)
		busy = false
		if not reply.ok then
			note = Lang.t("err." .. tostring(reply.err or "badRequest"))
		end
		PartyView.update()
	end)
end

local function isFriend(userId: number): boolean
	if friendOf[userId] == nil and not asking[userId] then
		asking[userId] = true
		task.spawn(function()
			local ok, yes = pcall(function()
				return Players.LocalPlayer:IsFriendsWith(userId)
			end)
			friendOf[userId] = ok and yes == true
			PartyView.update()
		end)
	end
	return friendOf[userId] == true
end

local function clearList()
	for _, child in refs.list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
end

local function row(order: number, text: string, buttonText: string?, enabled: boolean, onClick: (() -> ())?)
	local frame = Ui.make("Frame", {
		Size = UDim2.new(1, -8, 0, 36),
		LayoutOrder = order,
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.4,
		Parent = refs.list,
	}, { Ui.corner(8) :: Instance })
	Ui.label({
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -140, 1, 0),
		Text = text,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = frame,
	})
	if buttonText then
		local button = Ui.button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -4, 0.5, 0),
			Size = UDim2.fromOffset(124, 28),
			Text = buttonText,
			TextSize = 13,
			AutoButtonColor = enabled and not busy,
			BackgroundColor3 = if enabled then Ui.colors.good else Ui.colors.disabled,
			Parent = frame,
		})
		button.Activated:Connect(function()
			if enabled and not busy and onClick then
				onClick()
			end
		end)
	end
end

function PartyView.update()
	if not gui then
		return
	end
	local state = partyState()
	local inLobby = state ~= nil and MatchStore.lobby ~= nil and not MatchStore.lobby.inMatch
	-- the invite banner
	local invite = if state and inLobby then state.invite else nil
	local failedHop = state ~= nil and inLobby and state.remoteFailed == true
	if invite then
		local seen = inviteSeen[invite.userId]
		if not seen then
			seen = os.clock()
			inviteSeen[invite.userId] = seen
			local userId = invite.userId
			task.delay(INVITE_SECONDS + 0.5, function()
				if inviteSeen[userId] == seen then
					PartyView.update()
				end
			end)
		end
		if os.clock() - seen > INVITE_SECONDS then
			invite = nil -- expired: the server drops it on the next answer
		end
	else
		table.clear(inviteSeen)
	end
	refs.banner.Visible = invite ~= nil or failedHop
	refs.accept.Visible = invite ~= nil
	refs.decline.Visible = invite ~= nil
	if invite then
		refs.bannerText.Text =
			Lang.t(if invite.remote then "party.remoteInvited" else "party.invited", tostring(invite.name))
		refs.accept.Text = Lang.t(if invite.remote then "party.go" else "party.accept")
		refs.decline.Text = Lang.t("party.decline")
	elseif failedHop then
		refs.bannerText.Text = Lang.t("party.remoteFailed")
	end
	if not window.Visible then
		return
	end
	if not state then
		window.Visible = false
		return
	end
	refs.title.Text = "🤝 " .. Lang.t("party.title")
	refs.close.Text = "✕"
	local members = state.members or {}
	if #members > 0 then
		local names = {}
		for _, m in members do
			table.insert(names, (if m.leader then "👑 " else "") .. tostring(m.name))
		end
		refs.status.Text = Lang.t("party.members", table.concat(names, " + "))
			.. "\n"
			.. Lang.t(if state.leader then "party.leaderHint" else "party.memberHint")
	else
		refs.status.Text = Lang.t("party.hint")
	end
	if note then
		refs.status.Text = note .. "\n" .. refs.status.Text
	end
	refs.leave.Visible = #members > 0
	refs.leave.Text = Lang.t("party.leave")
	clearList()
	-- people met in recent matches (stage 7p), newest first
	local profile = MatchStore.profile
	local recent: { any } = if profile and type(profile.recent) == "table" then profile.recent else {}
	local pals: { [string]: any } = if profile and type(profile.pals) == "table" then profile.pals else {}
	local function togetherText(userId: number): string
		local pal = pals[tostring(userId)]
		return if pal and (pal.matches or 0) > 0
			then "  ·  " .. Lang.t("party.together", pal.matches, pal.wins or 0)
			else ""
	end
	local recentAt: { [number]: number } = {}
	for i, r in recent do
		recentAt[r.userId] = i
	end
	local others: { any } = table.clone(state.others or {})
	for _, other in others do
		other.friend = isFriend(other.userId)
	end
	table.sort(others, function(a, b)
		if a.friend ~= b.friend then
			return a.friend
		end
		local ra, rb = recentAt[a.userId] or math.huge, recentAt[b.userId] or math.huge
		if ra ~= rb then
			return ra < rb
		end
		return tostring(a.name) < tostring(b.name)
	end)
	local full = #members >= 2
	for i, other in others do
		local mine = false
		for _, m in members do
			mine = mine or m.userId == other.userId
		end
		local sent = table.find(state.sent or {}, other.userId) ~= nil
		local label = (if other.friend then "⭐ " elseif recentAt[other.userId] then "🕘 " else "")
			.. tostring(other.name)
			.. togetherText(other.userId)
		if mine then
			row(i, label, Lang.t("party.inYours"), false, nil)
		elseif other.inParty then
			row(i, label, Lang.t("party.busy"), false, nil)
		elseif sent then
			row(i, label, Lang.t("party.sent"), false, nil)
		else
			local can = not full and (#members == 0 or state.leader)
			local userId = other.userId
			row(i, label, Lang.t("party.invite"), can, function()
				request(ClientNet.C2S.PartyInvite, { userId = userId })
			end)
		end
	end
	local order = #others + 1
	-- Roblox friends on other lobby servers (stage 7q): "Call here"; one who came here since the
	-- list was asked is in the list above already
	local canInvite = not full and (#members == 0 or state.leader)
	local away = {}
	for _, f in friendsAway do
		if not Players:GetPlayerByUserId(f.userId) then
			table.insert(away, f)
		end
	end
	if #away > 0 then
		row(order, "👥 " .. Lang.t("party.friendsAway"), nil, false, nil)
		order += 1
		for _, f in away do
			local userId = f.userId
			if table.find(state.sentRemote or {}, userId) then
				row(order, "⭐ " .. f.name, Lang.t("party.sent"), false, nil)
			else
				row(order, "⭐ " .. f.name, Lang.t("party.callHere"), canInvite, function()
					request(ClientNet.C2S.PartyInviteRemote, { userId = userId })
				end)
			end
			order += 1
		end
	end
	-- recent players who are not on this server: their card
	local here: { [number]: boolean } = {}
	for _, other in others do
		here[other.userId] = true
	end
	for _, f in friendsAway do
		here[f.userId] = true
	end
	local header = false
	for _, r in recent do
		if not here[r.userId] and type(r.userId) == "number" then
			if not header then
				header = true
				row(order, "🕘 " .. Lang.t("party.recent"), nil, false, nil)
				order += 1
			end
			local userId = r.userId
			local tag = Lang.t(if r.ally then "party.recentAlly" else "party.recentRival")
			row(
				order,
				tostring(r.name) .. "  ·  " .. tag .. togetherText(userId),
				Lang.t("party.card"),
				true,
				function()
					CareerView.openCard(userId)
				end
			)
			order += 1
		end
	end
	refs.empty.Visible = #others == 0 and not header and #away == 0
	refs.empty.Text = Lang.t("party.alone")
end

function PartyView.open()
	note = nil
	if not window.Visible then
		Anim.windowIn(window) -- stage 8h
	end
	window.Visible = true
	refreshFriends()
	PartyView.update()
end

function PartyView.start()
	gui = Ui.screen("FB_Party", 30, Players.LocalPlayer:WaitForChild("PlayerGui"))
	window = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		Parent = gui,
	}, { Ui.corner(14) :: Instance, Ui.padding(14) :: Instance }) :: Frame
	Art.skin(window, "kit_wood", 24)
	refs.title = Ui.label({
		Size = UDim2.new(1, -40, 0, 28),
		TextSize = 20,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = window,
	})
	Ui.titleStyle(refs.title)
	refs.close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(34, 30),
		TextSize = 16,
		Parent = window,
	})
	refs.close.Activated:Connect(function()
		window.Visible = false
	end)
	refs.status = Ui.label({
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 50),
		TextSize = 13,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextColor3 = Ui.colors.textDim,
		Parent = window,
	})
	refs.list = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 90),
		Size = UDim2.new(1, 0, 1, -136),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = window,
	})
	Ui.make("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder, Parent = refs.list })
	refs.empty = Ui.label({
		Position = UDim2.fromOffset(0, 100),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Ui.colors.textDim,
		Parent = window,
	})
	refs.leave = Ui.button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(180, 38),
		TextSize = 15,
		BackgroundColor3 = Ui.colors.bad,
		Parent = window,
	})
	refs.leave.Activated:Connect(function()
		request(ClientNet.C2S.PartyLeave, {})
	end)
	-- the invite banner (top of the screen)
	refs.banner = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(420, 92),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		Parent = gui,
	}, {
		Ui.corner(12) :: Instance,
		Ui.padding(10) :: Instance,
		Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2 }) :: Instance,
	})
	refs.bannerText = Ui.label({
		Size = UDim2.new(1, 0, 0, 30),
		TextSize = 15,
		FontFace = Ui.fontBold,
		TextWrapped = true,
		Parent = refs.banner,
	})
	refs.accept = Ui.button({
		Position = UDim2.new(0, 0, 1, -36),
		Size = UDim2.new(0.5, -5, 0, 36),
		TextSize = 15,
		BackgroundColor3 = Ui.colors.good,
		Parent = refs.banner,
	})
	refs.decline = Ui.button({
		Position = UDim2.new(0.5, 5, 1, -36),
		Size = UDim2.new(0.5, -5, 0, 36),
		TextSize = 15,
		Parent = refs.banner,
	})
	refs.accept.Activated:Connect(function()
		request(ClientNet.C2S.PartyAnswer, { accept = true })
	end)
	refs.decline.Activated:Connect(function()
		request(ClientNet.C2S.PartyAnswer, { accept = false })
	end)
	MatchStore.lobbyChanged:connect(PartyView.update)
	MatchStore.profileChanged:connect(PartyView.update)
	Lang.changed:connect(PartyView.update)
end

return PartyView
