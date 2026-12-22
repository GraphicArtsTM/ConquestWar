--!strict
-- The party window of the lobby (stage 7o): the players of this lobby server (Roblox friends
-- first) with an invite button, the party, "Leave". An invite to this player shows a banner with
-- "Accept" / "Decline" wherever the menu is. The server decides everything (Party.luau); this
-- only shows `lobby.party` and asks.
-- Stage 8l: drawn like the other windows of the concepts — a wood window on a 1280x720 canvas
-- scaled to the screen, the party's two seats with portraits on the left, the players with
-- their portraits and kit buttons on the right, the banner on wood with kit buttons.
-- Stage 9n: four seats (two by two); the leader sends one out with the small × on their seat.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Page = require(Common:WaitForChild("Page"))

local PlaceConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("PlaceConfig"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)

local PartyView = {}

local CANVAS_W, CANVAS_H = 1280, 720
local W, H = 900, 600
local ROW_H = 72

local gui: ScreenGui
local window: Frame
local shade: TextButton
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
			note = Lang.err(reply.err or "badRequest")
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
		if child:IsA("GuiObject") or child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
end

-- One row of the list: { kind = "header", text } or { kind = "player", userId, name, tag,
-- button, enabled, onClick }. Rows are rebuilt only when what they show changes (`rowsKey`).
type Row = { [string]: any }

local function headerRow(order: number, text: string)
	local frame = Ui.make("Frame", {
		Size = UDim2.new(1, -16, 0, 40),
		LayoutOrder = order,
		BackgroundTransparency = 1,
		ZIndex = 4,
		Parent = refs.list,
	})
	Page.ink(frame, {
		Position = UDim2.fromOffset(8, 6),
		Size = UDim2.new(1, -16, 1, -8),
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 4,
	}, 24)
end

local function playerRow(order: number, r: Row)
	local frame = Ui.panel("kit_row", {
		Size = UDim2.new(1, -16, 0, ROW_H - 8),
		LayoutOrder = order,
		ZIndex = 4,
		Parent = refs.list,
	}, 14)
	Page.portrait(frame, {
		Position = UDim2.fromOffset(8, 6),
		Size = UDim2.fromOffset(52, 52),
		ZIndex = 5,
	}, r.userId, r.name)
	local name = Page.heading(frame, {
		Position = UDim2.fromOffset(70, 6),
		Size = UDim2.fromOffset(250, 28),
		Text = r.name,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 5,
	}, 24, 1.5)
	Page.oneLine(name, 250, 24, 12)
	local tag = Page.heading(frame, {
		Position = UDim2.fromOffset(70, 36),
		Size = UDim2.fromOffset(250, 22),
		Text = r.tag or "",
		TextColor3 = if r.friend then Color3.fromRGB(255, 214, 120) else Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 5,
	}, 17, 1)
	Page.oneLine(tag, 250, 17, 10)
	if r.button then
		local enabled = r.enabled == true
		local button = Ui.kitButton(if enabled then "gold" else "wood", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(168, 48),
			Text = r.button,
			FontFace = Page.fontHeavy,
			TextSize = 22,
			AutoButtonColor = enabled,
			ZIndex = 5,
			Parent = frame,
		}, 14)
		Page.fit(button, 22, 10)
		local onClick = r.onClick
		button.Activated:Connect(function()
			if enabled and not busy and onClick then
				onClick()
			end
		end)
	end
end

local function rowsKey(rows: { Row }): string
	local parts = { Lang.current, tostring(busy) }
	for _, r in rows do
		table.insert(
			parts,
			table.concat({
				r.kind,
				tostring(r.userId),
				tostring(r.text or r.name),
				tostring(r.tag),
				tostring(r.button),
				tostring(r.enabled),
			}, "|")
		)
	end
	return table.concat(parts, "/")
end

-- The four seats of the party on the left (stage 9n). `canKick`: this player leads.
local function fillSeats(members: { any }, canKick: boolean)
	local me = Players.LocalPlayer.UserId
	for i, seat in refs.seats do
		local m = members[i]
		local key = if m then tostring(m.userId) .. tostring(m.leader) else "free"
		seat.role.Text = Lang.t(if m == nil then "party.free" elseif m.leader then "party.leader" else "party.member")
		seat.name.Text = if m then tostring(m.name) else ""
		seat.crown.Visible = m ~= nil and m.leader == true
		seat.kick.Visible = canKick and m ~= nil and m.userId ~= me
		seat.kick:SetAttribute("UserId", if m then m.userId else nil)
		if seat.key ~= key then
			seat.key = key
			if seat.face then
				seat.face.holder:Destroy()
				seat.face = nil
			end
			if m then
				seat.face = Page.portrait(seat.card, {
					AnchorPoint = Vector2.new(0.5, 0),
					Position = UDim2.new(0.5, 0, 0, 10),
					Size = UDim2.fromOffset(78, 78),
					ZIndex = 5,
				}, m.userId, tostring(m.name))
			end
			seat.plus.Visible = m == nil
		end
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
		shade.Visible = false
		return
	end
	refs.title.Text = Lang.t("party.title")
	refs.yours.Text = Lang.t("party.yours")
	refs.nearby.Text = Lang.t("party.nearby")
	local members = state.members or {}
	fillSeats(members, state.leader == true)
	if #members > 0 then
		refs.status.Text = Lang.t(if state.leader then "party.leaderHint" else "party.memberHint")
	else
		refs.status.Text = Lang.t("party.hint")
	end
	if note then
		refs.status.Text = note
	end
	refs.leave.Visible = #members > 0
	refs.leave.Text = Lang.t("party.leave")
	local rows: { Row } = {}
	-- people met in recent matches (stage 7p), newest first
	local profile = MatchStore.profile
	local recent: { any } = if profile and type(profile.recent) == "table" then profile.recent else {}
	local pals: { [string]: any } = if profile and type(profile.pals) == "table" then profile.pals else {}
	local function togetherText(userId: number): string?
		local pal = pals[tostring(userId)]
		return if pal and (pal.matches or 0) > 0 then Lang.t("party.together", pal.matches, pal.wins or 0) else nil
	end
	local function tagOf(userId: number, friend: boolean, recentHere: boolean): string
		local parts = {}
		if friend then
			table.insert(parts, "⭐ " .. Lang.t("party.friend"))
		elseif recentHere then
			table.insert(parts, "🕘 " .. Lang.t("party.recentTag"))
		end
		local together = togetherText(userId)
		if together then
			table.insert(parts, together)
		end
		return table.concat(parts, "  ·  ")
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
	local full = #members >= (tonumber(state.size) or 4)
	local canInvite = not full and (#members == 0 or state.leader)
	for _, other in others do
		local mine = false
		for _, m in members do
			mine = mine or m.userId == other.userId
		end
		local sent = table.find(state.sent or {}, other.userId) ~= nil
		local userId = other.userId
		local r: Row = {
			kind = "player",
			userId = userId,
			name = tostring(other.name),
			friend = other.friend,
			tag = tagOf(userId, other.friend, recentAt[userId] ~= nil),
		}
		if mine then
			r.button, r.enabled = Lang.t("party.inYours"), false
		elseif other.inParty then
			r.button, r.enabled = Lang.t("party.busy"), false
		elseif sent then
			r.button, r.enabled = Lang.t("party.sent"), false
		else
			r.button, r.enabled = Lang.t("party.invite"), canInvite
			r.onClick = function()
				request(ClientNet.C2S.PartyInvite, { userId = userId })
			end
		end
		table.insert(rows, r)
	end
	-- Roblox friends on other lobby servers (stage 7q): "Call here"; one who came here since the
	-- list was asked is in the list above already
	local away = {}
	for _, f in friendsAway do
		if not Players:GetPlayerByUserId(f.userId) then
			table.insert(away, f)
		end
	end
	if #away > 0 then
		table.insert(rows, { kind = "header", text = Lang.t("party.friendsAway") })
		for _, f in away do
			local userId = f.userId
			local sent = table.find(state.sentRemote or {}, userId) ~= nil
			table.insert(rows, {
				kind = "player",
				userId = userId,
				name = f.name,
				friend = true,
				tag = tagOf(userId, true, false),
				button = Lang.t(if sent then "party.sent" else "party.callHere"),
				enabled = not sent and canInvite,
				onClick = if sent
					then nil
					else function()
						request(ClientNet.C2S.PartyInviteRemote, { userId = userId })
					end,
			})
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
				table.insert(rows, { kind = "header", text = Lang.t("party.recent") })
			end
			local userId = r.userId
			local together = togetherText(userId)
			table.insert(rows, {
				kind = "player",
				userId = userId,
				name = tostring(r.name),
				tag = Lang.t(if r.ally then "party.recentAlly" else "party.recentRival")
					.. (if together then "  ·  " .. together else ""),
				button = Lang.t("party.card"),
				enabled = true,
				onClick = function()
					CareerView.openCard(userId)
				end,
			})
		end
	end
	local key = rowsKey(rows)
	if refs.rowsKey ~= key then
		refs.rowsKey = key
		clearList()
		Ui.make("UIListLayout", {
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = refs.list,
		})
		for order, r in rows do
			if r.kind == "header" then
				headerRow(order, r.text)
			else
				playerRow(order, r)
			end
		end
	end
	local empty = #rows == 0
	refs.empty.Visible = empty
	if refs.emptyPic then
		refs.emptyPic.Visible = empty
	end
	refs.empty.Text = Lang.t("party.alone")
end

local function close()
	window.Visible = false
	shade.Visible = false
end

function PartyView.open()
	note = nil
	if not window.Visible then
		Anim.windowIn(window) -- stage 8h
	end
	window.Visible = true
	shade.Visible = true
	refreshFriends()
	PartyView.update()
end

-- Whether the party window is open (stage 9q: the community window waits for it).
function PartyView.isOpen(): boolean
	local w: Frame? = window
	return w ~= nil and w.Visible
end

function PartyView.start()
	gui = Ui.screen("FB_Party", 30, Players.LocalPlayer:WaitForChild("PlayerGui"))
	shade = Ui.make("TextButton", {
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		Parent = gui,
	}) :: TextButton
	Ui.fill(shade, gui) -- stage 9g: to the screen's edges, past the safe area
	shade.Activated:Connect(close)
	-- the 1280x720 canvas, scaled to fit the screen
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(CANVAS_W, CANVAS_H),
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = gui,
	})
	local scale = Ui.make("UIScale", { Parent = canvas }) :: UIScale
	Ui.zoomText(canvas, scale)
	local function fit()
		local size = gui.AbsoluteSize
		scale.Scale = math.max(math.min(size.X / CANVAS_W, size.Y / CANVAS_H), 0.3) -- 8w: no cap
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	window = Ui.panel("kit_wood", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 20),
		Size = UDim2.fromOffset(W, H),
		Visible = false,
		ZIndex = 2,
		Parent = canvas,
	}, 26)
	local plaque = Ui.panel("kit_header", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(400, 80),
		ZIndex = 6,
		Parent = window,
	}, 26)
	refs.title = Page.heading(plaque, {
		Position = UDim2.fromOffset(30, 10),
		Size = UDim2.new(1, -60, 1, -20),
		ZIndex = 7,
	}, 40, 2.5)
	refs.close = Ui.kitButton("brown", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 14),
		Size = UDim2.fromOffset(56, 52),
		Text = "×",
		FontFace = Page.fontHeavy,
		TextSize = 28,
		ZIndex = 6,
		Parent = window,
	}, 12)
	refs.close.Activated:Connect(close)
	-- left: the party's two seats, the hint and Leave
	local left = Page.panel(window, "parch", {
		Position = UDim2.fromOffset(20, 76),
		Size = UDim2.fromOffset(300, H - 96),
		ZIndex = 3,
	})
	refs.yours = Page.ink(left, {
		Position = UDim2.fromOffset(18, 16),
		Size = UDim2.new(1, -36, 0, 34),
		ZIndex = 4,
	}, 28)
	refs.seats = {}
	for i = 1, 4 do
		local col, rowN = (i - 1) % 2, (i - 1) // 2
		local card = Ui.panel("kit_card", {
			Position = UDim2.fromOffset(16 + col * 138, 56 + rowN * 146),
			Size = UDim2.fromOffset(130, 138),
			ZIndex = 4,
			Parent = left,
		}, 16)
		local plus = Page.heading(card, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.fromOffset(78, 78),
			Text = "+",
			TextColor3 = Color3.fromRGB(150, 120, 90),
			ZIndex = 5,
		}, 60, 2)
		local name = Page.heading(card, {
			Position = UDim2.fromOffset(6, 90),
			Size = UDim2.new(1, -12, 0, 24),
			ZIndex = 5,
		}, 19, 1.5)
		Page.oneLine(name, 118, 19, 10)
		local role = Page.heading(card, {
			Position = UDim2.fromOffset(6, 114),
			Size = UDim2.new(1, -12, 0, 18),
			TextColor3 = Color3.fromRGB(255, 214, 120),
			FontFace = Ui.fontBold,
			ZIndex = 5,
		}, 15, 1.2)
		Page.oneLine(role, 118, 15, 9)
		local crown = Art.image("icon_crown", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(22, 20),
			Size = UDim2.fromOffset(32, 32),
			ZIndex = 9,
			Parent = card,
		}) or Ui.label({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(22, 20),
			Size = UDim2.fromOffset(32, 32),
			Text = "👑",
			TextSize = 24,
			ZIndex = 9,
			Parent = card,
		})
		-- the leader sends this one out of the party (stage 9n)
		local kick = Ui.kitButton("brown", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -4, 0, 4),
			Size = UDim2.fromOffset(34, 34),
			Text = "×",
			FontFace = Page.fontHeavy,
			TextSize = 22,
			Visible = false,
			ZIndex = 9,
			Parent = card,
		}, 10)
		kick.Activated:Connect(function()
			local userId = kick:GetAttribute("UserId")
			if type(userId) == "number" then
				request(ClientNet.C2S.PartyKick, { userId = userId })
			end
		end)
		refs.seats[i] =
			{ card = card, plus = plus, name = name, role = role, crown = crown, kick = kick, key = nil, face = nil }
	end
	refs.status = Page.ink(left, {
		Position = UDim2.fromOffset(18, 350),
		Size = UDim2.fromOffset(264, 76),
		TextWrapped = true,
		FontFace = Ui.fontBold,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 4,
	}, 17)
	refs.leave = Ui.kitButton("brown", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.fromOffset(264, 56),
		FontFace = Page.fontHeavy,
		TextSize = 24,
		ZIndex = 4,
		Parent = left,
	}, 14)
	Page.fit(refs.leave, 24, 10)
	refs.leave.Activated:Connect(function()
		request(ClientNet.C2S.PartyLeave, {})
	end)
	-- right: the players
	local right = Page.panel(window, "parch", {
		Position = UDim2.fromOffset(336, 76),
		Size = UDim2.fromOffset(W - 356, H - 96),
		ZIndex = 3,
	})
	refs.nearby = Page.ink(right, {
		Position = UDim2.fromOffset(18, 16),
		Size = UDim2.new(1, -36, 0, 34),
		ZIndex = 4,
	}, 28)
	refs.list = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 58),
		Size = UDim2.new(1, -28, 1, -72),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 10,
		ScrollBarImageColor3 = Color3.fromRGB(120, 80, 40),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ZIndex = 4,
		Parent = right,
	})
	refs.emptyPic = Art.image("icon_banner", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 0),
		Size = UDim2.fromOffset(110, 110),
		ImageTransparency = 0.3,
		ZIndex = 4,
		Parent = right,
	})
	refs.empty = Page.ink(right, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.4, 70),
		Size = UDim2.new(1, -60, 0, 70),
		TextWrapped = true,
		ZIndex = 4,
	}, 22)
	-- the invite banner (top of the screen, on the canvas)
	refs.banner = Ui.panel("kit_wood", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 14),
		Size = UDim2.fromOffset(560, 136),
		Visible = false,
		ZIndex = 20,
		Parent = canvas,
	}, 22)
	refs.bannerText = Page.heading(refs.banner, {
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.new(1, -48, 0, 44),
		TextWrapped = true,
		ZIndex = 21,
	}, 24, 1.5)
	refs.accept = Ui.kitButton("gold", {
		Position = UDim2.new(0, 20, 1, -70),
		Size = UDim2.new(0.5, -26, 0, 54),
		FontFace = Page.fontHeavy,
		TextSize = 24,
		ZIndex = 21,
		Parent = refs.banner,
	}, 14)
	Page.fit(refs.accept, 24, 10)
	refs.decline = Ui.kitButton("brown", {
		Position = UDim2.new(0.5, 6, 1, -70),
		Size = UDim2.new(0.5, -26, 0, 54),
		FontFace = Page.fontHeavy,
		TextSize = 24,
		ZIndex = 21,
		Parent = refs.banner,
	}, 14)
	Page.fit(refs.decline, 24, 10)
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
