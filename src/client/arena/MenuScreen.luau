--!nonstrict
-- Slice main menu: mode switch ("Every man for himself" / "2 v 2" / "Ranked duel"), big
-- "Find match", "Training", "Custom game", the search with everyone found so far, cancel,
-- return to a match after a disconnect, language switch. The first "Find match" of a session
-- starts the short training first. In the online beta this moves to the Lobby place.
--
-- Custom game room: the host picks the map, the format, the length, the bot level and two
-- options; the others see the same settings. "Start" fills empty places with bots.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ModeConfig = require(Shared:WaitForChild("ModeConfig"))
local Events = require(Shared:WaitForChild("Events"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Anim = require(Common:WaitForChild("Anim"))
local Page = require(Common:WaitForChild("Page"))
local ArtConfig = require(Shared:WaitForChild("ArtConfig"))
local Progress = require(Shared:WaitForChild("Progress"))
local PlaceConfig = require(Shared:WaitForChild("PlaceConfig"))
local Looks = require(script.Parent:WaitForChild("Looks"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)
local ShopView = require(script.Parent.ShopView)
CareerView.openShop = function(which: string)
	ShopView.open(which)
end
local SettingsView = require(script.Parent.SettingsView)
local PartyView = require(script.Parent.PartyView)
local CommunityView = require(script.Parent.CommunityView)
local BoxReel = require(script.Parent.BoxReel)

local MenuScreen = {}

-- "❄ Winter March starts in 6 d 3 h" in the two weeks before an event, "❄ Winter March: 12 d
-- left · 🌟 23 pts" during it, nil otherwise (stage 7r).
function MenuScreen.eventLine(): string?
	local title, text = MenuScreen.eventCard()
	if not title then
		return nil
	end
	return title .. ": " .. text
end

-- The event card of the menu (stage 8k): its name in big letters and a line under it, or nil.
-- A gift that just came (stage 7s) shows first; then the running event with the time left and
-- the points (and the shared goal, stage 7u); then an event that starts within two weeks.
function MenuScreen.eventCard(): (string?, string)
	local now = workspace:GetServerTimeNow()
	local profile = MatchStore.profile
	local gift = profile and profile.gift
	if gift then
		return Lang.t("menu.giftTitle"), Lang.t("gift." .. tostring(gift.id), gift.eventKeys or 0, gift.embers or 0)
	end
	local function days(seconds: number): string
		local h = math.max(0, math.floor(seconds / 3600))
		return if h >= 24
			then Lang.t("time.dh", h // 24, h % 24)
			else Lang.t("time.hm", h, math.floor(seconds % 3600 / 60))
	end
	local event = Events.eventAt(now)
	if event then
		local trail = profile and profile.event and profile.event.trail
		local line = Lang.t("event.card." .. event.id, days(event.to - now), if trail then trail.points or 0 else 0)
		local shared = profile and profile.event and profile.event.community
		local total = profile and profile.event and profile.event.communityTotal
		if shared and total then
			local nextStep = (shared.steps or {})[(shared.claimed or 0) + 1]
			if nextStep then
				line ..= "\n" .. Lang.t("community.menu", math.min(total, nextStep.goal), nextStep.goal)
			end
		end
		return Lang.t("event.title." .. event.id), line
	end
	local soon = Events.nextEvent(now, Events.teaserDays)
	if soon then
		return Lang.t("event.title." .. soon.id), Lang.t("event.cardSoon", days(soon.from - now))
	end
	return nil, ""
end

local gui: ScreenGui
local refs: { [string]: any } = {}
local inviting = false -- the invite window is being opened
local room: { [string]: any } = {} -- the custom game page
local busy = false
local lastError: string? = nil -- the last refused request, shown under the buttons
local callbacks = {
	training = function() end,
	needsTraining = function(): boolean
		return false
	end,
	-- stage 9h: the window that offers the training (play it or skip it)
	offerTraining = nil :: (() -> ())?,
	closeOffer = nil :: (() -> ())?,
	-- stage 9h: the training's reward still waits (a dot on the Training button)
	trainingReward = nil :: (() -> boolean)?,
	-- stage 9q: the training (or its offer) is on the screen: no community window then
	trainingShown = nil :: (() -> boolean)?,
}
-- stage 9q: the community window opens by itself only on a lobby server (never an arena's)
local onArena = PlaceConfig.role(game.PlaceId, RunService:IsStudio()) == "arena"
local offered = false -- the training was offered on this visit already

-- A short good news line on top of the status for a few seconds (a present, stage 7x).
local noticeText: string? = nil
local noticeUntil = 0
local searchStart = 0 -- os.clock() when the current search began (stage 8e)
local searchStartMode: string? = nil
-- stage 8h: what slides in when the menu appears, and the edges that start it
local intro: { { gui: GuiObject, kind: string, offset: Vector2?, delay: number } } = {}
local shownBefore = false
local searchShown = false
local embersTarget: number? = nil
local sGlass: ImageLabel? = nil
local slotNames: { [number]: string } = {}
local embersCount = Anim.counter()
local keysCount = Anim.counter()
local xpGlide, passGlide, pathGlide = Anim.glide(), Anim.glide(), Anim.glide()

local function slide(gui: GuiObject, x: number, y: number, delay: number?)
	table.insert(intro, { gui = gui, kind = "slide", offset = Vector2.new(x, y), delay = delay or 0 })
end
local function pop(gui: GuiObject, delay: number?)
	table.insert(intro, { gui = gui, kind = "pop", delay = delay or 0 })
end

local function playIntro()
	for _, item in intro do
		if item.kind == "slide" then
			Anim.slideIn(item.gui, item.offset :: Vector2, item.delay, 0.5)
		else
			Anim.popIn(item.gui, item.delay, 0.55)
		end
	end
end

function MenuScreen.notice(text: string)
	noticeText = text
	noticeUntil = os.clock() + 6
end

local function request(name: string, payload: { [string]: any }?)
	if busy then
		return
	end
	busy = true
	lastError = nil
	ClientNet.request(name, payload or {}, function(reply)
		busy = false
		if reply and reply.ok == false then
			lastError = Lang.err(reply.err or "badRequest")
			MenuScreen.update()
		end
	end)
end

-- Custom game room --------------------------------------------------------------------------

local ROW_Y, ROW_STEP = 80, 76
local LABEL_W = 190
local CHIPS_W = 500

-- The host changes one setting; the server checks it and sends the room back to everyone.
local function changeSetting(field: string, value: any)
	local lobby = MatchStore.lobby
	local custom = lobby and lobby.custom
	if not custom or not custom.isHost then
		return
	end
	local settings = table.clone(custom.settings)
	if field == "toggle" then
		settings[value] = not settings[value]
	else
		settings[field] = value
	end
	request(ClientNet.C2S.CustomSet, { settings = ModeConfig.sanitizeCustom(settings) })
end

-- One row of the room's parchment (concept 05): a caption on the left and up to `count` chips,
-- the chosen one blue.
local function makeRow(parent: Instance, index: number, count: number)
	local y = ROW_Y + (index - 1) * ROW_STEP
	local row = { chips = {}, values = {} }
	row.caption = Page.ink(parent, {
		Position = UDim2.fromOffset(30, y + 8),
		Size = UDim2.fromOffset(LABEL_W - 20, 40),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 24)
	local gap = 8
	local width = math.floor((CHIPS_W - gap * (count - 1)) / count)
	for i = 1, count do
		local chip = Ui.kitButton("light", {
			Position = UDim2.fromOffset(LABEL_W + 20 + (i - 1) * (width + gap), y),
			Size = UDim2.fromOffset(width, 56),
			FontFace = Page.fontHeavy,
			TextSize = 20,
			TextColor3 = Ui.colors.ink,
			Parent = parent,
		}, 16)
		chip.Activated:Connect(function()
			local value = row.values[i]
			if value ~= nil then
				changeSetting(row.field, value)
			end
		end)
		row.chips[i] = chip
	end
	Page.oneLineRow(row.chips :: any, width - 20, 20, 11) -- one size per row (8t)
	if index > 1 then
		Ui.make("Frame", {
			Name = "Line",
			Position = UDim2.fromOffset(30, y - 8),
			Size = UDim2.new(1, -60, 0, 2),
			BackgroundColor3 = Color3.fromRGB(120, 84, 48),
			BackgroundTransparency = 0.65,
			BorderSizePixel = 0,
			Parent = parent,
		})
	end
	return row
end

-- Fills a row: options[i] = { value, text, on }.
local function showRow(row, field: string, captionKey: string, options, isHost: boolean)
	row.field = field
	row.caption.Text = Page.plain(Lang.t(captionKey))
	for i, chip in row.chips do
		local option = options[i]
		chip.Visible = option ~= nil
		row.values[i] = if option then option.value else nil
		if option then
			chip.Text = option.text
			local skin = chip:FindFirstChild("ArtSkin")
			if skin and skin:GetAttribute("On") ~= option.on then
				skin:SetAttribute("On", option.on)
				Art.reskin(skin :: ImageLabel, if option.on then "kit_tab_on" else "kit_btn_light")
			end
			chip.BackgroundColor3 = if option.on then Color3.fromRGB(60, 100, 190) else Color3.fromRGB(236, 214, 170)
			chip.TextColor3 = if option.on then Ui.colors.text else Ui.colors.ink
			chip.AutoButtonColor = false
			chip.TextTransparency = if isHost or option.on then 0 else 0.4
		end
	end
end

-- The custom game room (concept 05) as a page of its own: the settings on the left, the map,
-- the players and "Start" on the right. The back arrow leaves the room.
local function buildRoom()
	local page = Page.new({
		name = "FB_Custom",
		order = 11,
		parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		title = Lang.t("mode.custom"),
		onBack = function()
			request(ClientNet.C2S.CustomLeave)
		end,
		picture = "menu",
	})
	page.gui.Enabled = false
	room.page = page
	local sheet = Page.panel(page.content, "parch", {
		Name = "Settings",
		Size = UDim2.fromOffset(760, 620),
	})
	room.heading = Page.ink(sheet, {
		Position = UDim2.fromOffset(30, 18),
		Size = UDim2.new(1, -60, 0, 42),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 34)
	room.map = makeRow(sheet, 1, #MapConfig.mapOrder)
	room.format = makeRow(sheet, 2, 2)
	room.minutes = makeRow(sheet, 3, #ModeConfig.customMinutes)
	room.bots = makeRow(sheet, 4, #RulesConfig.botLevelOrder)
	-- the emblem of the chosen bot level beside the caption
	room.botsArt = Art.image(Art.rank(RulesConfig.defaultBotLevel), {
		Position = UDim2.fromOffset(LABEL_W - 34, ROW_Y + 3 * ROW_STEP + 8),
		Size = UDim2.fromOffset(40, 40),
		Parent = sheet,
	})
	room.options = makeRow(sheet, 5, 2)
	-- the players in the room
	local people = Ui.panel("kit_btn_wood", {
		Name = "People",
		Position = UDim2.fromOffset(24, ROW_Y + 5 * ROW_STEP + 4),
		Size = UDim2.new(1, -48, 0, 128),
		Parent = sheet,
	}, 18)
	room.people = Page.heading(people, {
		Position = UDim2.fromOffset(20, 8),
		Size = UDim2.new(1, -300, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 24)
	Page.oneLine(room.people, 400, 24, 12)
	-- stage 9n: friends come in through the party (this server or "Call here" from another)
	room.invite = Ui.kitButton("gold", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 8),
		Size = UDim2.fromOffset(260, 40),
		FontFace = Page.fontHeavy,
		TextSize = 20,
		Parent = people,
	}, 12)
	Page.fit(room.invite, 20, 10)
	room.invite.Activated:Connect(function()
		PartyView.open()
	end)
	-- the seats in match order: people (the host crowned), bots on the empty ones; in 2 v 2
	-- each seat wears its team colour and the host taps a person to move them across
	room.seats = {}
	local SEAT_GAP = 8
	local seatW = math.floor((712 - 28 - SEAT_GAP * 3) / 4)
	for i = 1, 4 do
		local chip = Ui.kitButton("light", {
			Position = UDim2.fromOffset(14 + (i - 1) * (seatW + SEAT_GAP), 58),
			Size = UDim2.fromOffset(seatW, 56),
			FontFace = Page.fontHeavy,
			TextSize = 19,
			TextColor3 = Ui.colors.ink,
			AutoButtonColor = false,
			Parent = people,
		}, 14)
		chip.Activated:Connect(function()
			local lobby = MatchStore.lobby
			local custom = lobby and lobby.custom
			local userId = chip:GetAttribute("UserId")
			if custom and custom.isHost and chip:GetAttribute("Teams") and type(userId) == "number" then
				request(ClientNet.C2S.CustomTeam, { userId = userId })
			end
		end)
		room.seats[i] = chip
	end
	Page.oneLineRow(room.seats :: any, seatW - 16, 19, 10)

	-- the map: its name, a picture, the note; then start and leave
	local side = Page.panel(page.content, "wood", {
		Name = "Map",
		Position = UDim2.fromOffset(772, 0),
		Size = UDim2.fromOffset(468, 452),
	})
	local strip = Ui.panel("kit_btn_wood", {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -28, 0, 60),
		Parent = side,
	}, 16)
	room.mapName = Page.heading(strip, {
		Position = UDim2.fromOffset(14, 6),
		Size = UDim2.new(1, -28, 1, -12),
	}, 32)
	room.picture = Ui.make("ImageLabel", {
		Name = "Picture",
		Position = UDim2.fromOffset(16, 84),
		Size = UDim2.new(1, -32, 0, 230),
		BackgroundColor3 = Color3.fromRGB(70, 110, 150),
		ScaleType = Enum.ScaleType.Crop,
		Image = if Art.enabled and ArtConfig.backgrounds.menu then Art.url(ArtConfig.backgrounds.menu) else "",
		Parent = side,
	}, { Ui.corner(10) :: Instance }) :: ImageLabel
	Ui.stroke(Ui.colors.accent, 3, 0.1).Parent = room.picture
	local noteSheet = Ui.panel("kit_parch", {
		Position = UDim2.fromOffset(16, 324),
		Size = UDim2.new(1, -32, 0, 114),
		Parent = side,
	}, 16)
	room.note = Page.ink(noteSheet, {
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.new(1, -32, 1, -20),
		TextWrapped = true,
	}, 19)
	room.start = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(772, 464),
		Size = UDim2.fromOffset(468, 84),
		FontFace = Page.fontHeavy,
		TextSize = 40,
		Parent = page.content,
	}, 28)
	Page.fit(room.start, 38, 14)
	room.wait = Page.heading(page.content, {
		Position = UDim2.fromOffset(772, 464),
		Size = UDim2.fromOffset(468, 84),
		TextWrapped = true,
	}, 22)
	room.leave = Ui.kitButton("brown", {
		Position = UDim2.fromOffset(772, 558),
		Size = UDim2.fromOffset(468, 62),
		FontFace = Page.fontHeavy,
		TextSize = 24,
		Parent = page.content,
	}, 18)
	room.status = Page.heading(page.root, {
		Position = UDim2.fromOffset(560, 18),
		Size = UDim2.fromOffset(700, 50),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextWrapped = true,
		TextColor3 = Color3.fromRGB(255, 170, 150),
	}, 20)
	room.start.Activated:Connect(function()
		local lobby = MatchStore.lobby
		if lobby and lobby.custom and lobby.custom.isHost then
			request(ClientNet.C2S.CustomStart)
		end
	end)
	room.leave.Activated:Connect(function()
		request(ClientNet.C2S.CustomLeave)
	end)
end

local function updateRoom(lobby, custom)
	local settings = ModeConfig.sanitizeCustom(custom.settings)
	local mode = ModeConfig.resolve("custom", settings)
	local isHost = custom.isHost == true
	local matchRunning = lobby.phase == "Running" or lobby.phase == "Countdown"
	room.page.title.Text = Lang.t("mode.custom")
	room.heading.Text = Lang.t("custom.settings")
	room.people.Text = Lang.t("custom.playersShort", #custom.members, mode.seats)
	room.invite.Text = "👥 " .. Lang.t("custom.invite")
	room.invite.Visible = #custom.members < mode.seats
	local teams = mode.teams ~= nil
	local seatRows: { any } = if type(custom.seats) == "table" then custom.seats else {}
	for i, chip in room.seats do
		local seat = seatRows[i]
		chip.Visible = seat ~= nil
		if seat then
			local team = if teams then seat.team else nil
			local text = if seat.bot
				then "🤖 " .. Lang.t("custom.bot")
				else (if seat.host then "👑 " else "") .. tostring(seat.name)
			chip.Text = text
			chip:SetAttribute("UserId", if seat.bot then nil else seat.userId)
			chip:SetAttribute("Teams", teams and not seat.bot)
			local color = if team == 1
				then Color3.fromRGB(70, 110, 200)
				elseif team == 2 then Color3.fromRGB(196, 70, 60)
				else Color3.fromRGB(236, 214, 170)
			chip.BackgroundColor3 = color
			chip.TextColor3 = if team then Ui.colors.text else Ui.colors.ink
			chip.TextTransparency = if seat.bot then 0.35 else 0
			local skin = chip:FindFirstChild("ArtSkin")
			local key = if team == 1 then "kit_tab_on" elseif team == 2 then "kit_btn_orange" else "kit_btn_light"
			if skin and skin:GetAttribute("Skin") ~= key then
				skin:SetAttribute("Skin", key)
				Art.reskin(skin :: ImageLabel, key)
			end
		end
	end

	local maps = {}
	for _, key in MapConfig.mapOrder do
		table.insert(maps, { value = key, text = Lang.t("map." .. key), on = settings.map == key })
	end
	showRow(room.map, "map", "custom.map", maps, isHost)
	local formats = {}
	for _, format in ModeConfig.customFormats[settings.map] do
		table.insert(formats, {
			value = format,
			text = Lang.t("custom.format." .. format),
			on = settings.format == format,
		})
	end
	showRow(room.format, "format", "custom.format", formats, isHost)
	local minutes = {}
	for _, m in ModeConfig.customMinutes do
		table.insert(minutes, { value = m, text = Lang.t("custom.min", m), on = settings.minutes == m })
	end
	showRow(room.minutes, "minutes", "custom.minutes", minutes, isHost)
	local bots = {}
	for _, level in RulesConfig.botLevelOrder do
		table.insert(bots, {
			value = level,
			text = Lang.t("botLevel." .. level),
			on = settings.botLevel == level,
		})
	end
	showRow(room.bots, "botLevel", "custom.bots", bots, isHost)
	if room.botsArt then
		Art.apply(room.botsArt, Art.rank(settings.botLevel))
	end
	showRow(room.options, "toggle", "custom.options", {
		{ value = "richStart", text = Page.plain(Lang.t("custom.richStart")), on = settings.richStart },
		{ value = "fastBuild", text = Page.plain(Lang.t("custom.fastBuild")), on = settings.fastBuild },
	}, isHost)

	room.mapName.Text = Lang.t("map." .. settings.map)
	-- the winter map shows the picture in cold light, the desert canyon in a warm one
	room.picture.ImageColor3 = if settings.map == "frost"
		then Color3.fromRGB(190, 215, 255)
		elseif settings.map == "canyon" then Color3.fromRGB(255, 214, 168)
		else Color3.new(1, 1, 1)
	local note = Lang.t("custom.mapNote." .. settings.map)
	if #custom.members < mode.seats then
		note ..= " " .. Lang.t("custom.botsFill", mode.seats - #custom.members)
	end
	if teams and isHost and #custom.members > 1 then
		note ..= " " .. Lang.t("custom.teamHint")
	end
	room.note.Text = note
	room.start.Visible = isHost
	room.start.Text = Lang.t("custom.start")
	room.start.AutoButtonColor = not matchRunning
	room.start.TextTransparency = if matchRunning then 0.4 else 0
	room.leave.Text = Lang.t("custom.leave")
	room.wait.Visible = not isHost
	room.wait.Text = if matchRunning then Lang.t("custom.waitMatch") else Lang.t("custom.waitHost")
	local status = lastError or ""
	if status == "" and matchRunning and isHost then
		status = Lang.t("custom.waitMatch")
	end
	room.status.Text = status
end

-- Main menu layout (stage 8f, concept screen 01) ---------------------------------------------
-- A design canvas of CANVAS_W x CANVAS_H scaled to the screen: the profile card top left, the
-- title plaque with the daily login line in the middle, Embers / keys / settings top right,
-- wood buttons down the left, the pass / shop / event cards down the right, the modes and the
-- big gold "Find match" at the bottom, and the commander's path (the next level rewards)
-- along the bottom edge. While searching, a framed window in the middle shows the timer and
-- the seats (concept screen 09).

local CANVAS_W, CANVAS_H = 1280, 720
local M = 20 -- the edge margin
local LEFT_W, RIGHT_W = 260, 320
local TOP_Y = 152 -- the columns start under the profile card
local PATH_H = 80
local PATH_NODES = 5

local function fitText(label: TextLabel | TextButton, maxSize: number, minSize: number?)
	(label :: any).TextScaled = true
	Ui.make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = minSize or 8, Parent = label })
end

-- Cream text with a dark outline (headings over wood and pictures).
local function heading(parent: Instance, props: { [string]: any }, maxSize: number, outline: number?): TextLabel
	local defaults = {
		FontFace = Ui.fontTitle,
		TextColor3 = Ui.colors.text,
		TextWrapped = false,
		Parent = parent,
	}
	for key, value in props do
		defaults[key] = value
	end
	local label = Ui.label(defaults)
	fitText(label, maxSize, 9)
	Ui.outline(label, nil, outline or 1.5)
	return label
end

-- A clickable card: a transparent button with a kit piece behind it.
local function card(parent: Instance, key: string, props: { [string]: any }, corner: number?): TextButton
	local defaults = {
		BackgroundColor3 = Ui.colors.panel,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}
	for k, v in props do
		defaults[k] = v
	end
	local button = Ui.make("TextButton", defaults) :: TextButton
	Ui.corner(14).Parent = button
	Art.skin(button, key, corner or 22)
	button.Activated:Connect(function()
		Sfx.play("click")
	end)
	Anim.hover(button, 0.025)
	return button
end

-- A bar: a track and a fill (kit pieces) with a caption over them.
local function bar(parent: Instance, position: UDim2, size: UDim2)
	local track = Ui.panel("kit_bar_track", {
		Position = position,
		Size = size,
		BackgroundColor3 = Color3.fromRGB(30, 20, 14),
		ClipsDescendants = false,
		Parent = parent,
	}, 10)
	-- the fill lies inside the track's gold border
	local inner = Ui.make("Frame", {
		Position = UDim2.new(0, 4, 0.2, 0),
		Size = UDim2.new(1, -8, 0.6, 0),
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = track,
	})
	local fill = Ui.panel("kit_bar_fill", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(90, 160, 230),
		ZIndex = 2,
		Parent = inner,
	}, 8)
	local caption = Ui.label({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextWrapped = false,
		ZIndex = 3,
		Parent = track,
	})
	fitText(caption, 14, 8)
	Ui.outline(caption, nil, 1.2)
	return {
		track = track,
		caption = caption,
		set = function(share: number)
			share = math.clamp(share, 0, 1)
			fill.Visible = share > 0.01
			fill.Size = UDim2.fromScale(math.max(share, 0.08), 1)
		end,
	}
end

-- A round portrait: a head shot (or a letter) inside the gold ring.
local function portrait(parent: Instance, props: { [string]: any })
	local holder = Ui.make("Frame", props)
	holder.BackgroundTransparency = 1
	holder.Parent = parent
	local face = Ui.make("ImageLabel", {
		Name = "Face",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.84, 0.84),
		BackgroundColor3 = Color3.fromRGB(64, 92, 150),
		Image = "",
		ZIndex = 1,
		Parent = holder,
	}, { Ui.corner(200) }) :: ImageLabel
	local letter = Ui.label({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontTitle,
		TextWrapped = false,
		ZIndex = 2,
		Parent = face,
	})
	fitText(letter, 40, 10)
	Ui.outline(letter, nil, 1.5)
	local ring = Art.image("kit_ring", { Size = UDim2.fromScale(1, 1), ZIndex = 3, Parent = holder })
	if not ring then
		Ui.stroke(Ui.colors.accent, 3, 0).Parent = face
	end
	return { holder = holder, face = face, letter = letter }
end

-- Left column: the wood buttons of the concept, then training.
local LEFT_BUTTONS = {
	{ id = "rating", icon = "icon_trophy", glyph = "🏆" },
	{ id = "custom", icon = "icon_swords", glyph = "⚔" },
	{ id = "quests", icon = "icon_scroll", glyph = "📜" },
	{ id = "career", icon = "icon_castle", glyph = "🏰" },
	{ id = "collection", icon = "icon_banner", glyph = "🃏" },
	{ id = "training", icon = "icon_shield", glyph = "🎓" },
}

-- The picture of a level reward on the commander's path.
local function rewardIcon(r): (string, string)
	if (r.royalKeys or 0) > 0 then
		return "key_royal", "👑"
	elseif (r.fieldKeys or 0) > 0 then
		return "key_field", "🗝"
	elseif r.title then
		return "icon_crown", "🎖"
	elseif (r.items or 0) > 0 then
		return "icon_chest", "🎁"
	end
	return "res_embers", "🔶"
end

local function buildProfile(canvas: Instance)
	local box = card(canvas, "kit_wood", {
		Name = "Profile",
		Position = UDim2.fromOffset(M, 12),
		Size = UDim2.fromOffset(440, 128),
	})
	box.Activated:Connect(function()
		CareerView.open("career")
	end)
	slide(box, -60, -40)
	local player = Players.LocalPlayer
	-- stage 8l: the portrait wears the equipped frame, alive as in the shop (Looks.ring)
	refs.pFace = Page.portrait(
		box,
		{ Position = UDim2.fromOffset(10, 9), Size = UDim2.fromOffset(110, 110), ZIndex = box.ZIndex + 1 },
		player.UserId,
		player.DisplayName
	)
	refs.pName = heading(box, {
		Position = UDim2.fromOffset(132, 12),
		Size = UDim2.fromOffset(200, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = player.DisplayName,
	}, 28)
	Page.oneLine(refs.pName, 200, 28, 14)
	local plaque = Ui.panel("kit_plaque", {
		Position = UDim2.fromOffset(340, 12),
		Size = UDim2.fromOffset(88, 34),
		Parent = box,
	}, 12)
	refs.pLevel = heading(plaque, {
		Position = UDim2.fromOffset(6, 3),
		Size = UDim2.new(1, -12, 1, -6),
	}, 20)
	Art.image("icon_shield", { Position = UDim2.fromOffset(132, 52), Size = UDim2.fromOffset(28, 28), Parent = box })
	refs.pStep = Ui.label({
		Position = UDim2.fromOffset(166, 52),
		Size = UDim2.fromOffset(262, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(255, 214, 120),
		FontFace = Page.fontHeavy,
		TextWrapped = false,
		Parent = box,
	})
	fitText(refs.pStep, 20, 10)
	Ui.outline(refs.pStep, nil, 1.4)
	refs.pXp = bar(box, UDim2.fromOffset(132, 88), UDim2.fromOffset(296, 28))
end

local function buildTop(canvas: Instance, rightZone: Instance)
	local plaque = Ui.panel("kit_header", {
		Name = "Title",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(420, 84),
		Parent = canvas,
	}, 30)
	refs.title = heading(plaque, {
		Position = UDim2.fromOffset(30, 10),
		Size = UDim2.new(1, -60, 1, -20),
	}, 42, 2.5)
	slide(plaque, 0, -100)
	-- stage 8i: the game's logo over the plaque; the plaque shows only until it loads
	if Art.enabled and ArtConfig.backgrounds.logo then
		local logo = Ui.make("ImageLabel", {
			Name = "Logo",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, -4),
			Size = UDim2.fromOffset(390, 150),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			Image = Art.url(ArtConfig.backgrounds.logo),
			ZIndex = 3,
			Parent = canvas,
		}) :: ImageLabel
		-- stage 8j: the plaque hides at once (it showed through behind the logo while waiting
		-- for IsLoaded); it comes back only if the picture fails to load
		plaque.Visible = false
		task.spawn(function()
			local ok = pcall(function()
				ContentProvider:PreloadAsync({ logo }, function(_, status)
					if status == Enum.AssetFetchStatus.Failure then
						plaque.Visible = true
						logo.Visible = false
					end
				end)
			end)
			if not ok then
				plaque.Visible = true
				logo.Visible = false
			end
		end)
		slide(logo, 0, -120)
		Anim.pulse(logo, 0.018, 3.2)
	end
	-- the daily login line under the title (opens the daily rewards)
	refs.daily = card(canvas, "kit_caption", {
		Name = "Daily",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 148),
		Size = UDim2.fromOffset(420, 46),
		BackgroundColor3 = Color3.fromRGB(236, 214, 170),
		TextColor3 = Ui.colors.ink,
		FontFace = Page.fontHeavy,
		TextWrapped = false,
	}, 14)
	fitText(refs.daily, 20, 10)
	Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, 50),
		PaddingRight = UDim.new(0, 18),
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
		Parent = refs.daily,
	})
	Art.image("icon_chest", {
		Position = UDim2.new(0, -42, 0.5, -17),
		Size = UDim2.fromOffset(34, 34),
		Parent = refs.daily,
	})
	-- the red dot while today's reward waits
	refs.dailyDot = Art.image("icon_dot", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, 12, 0, -2),
		Size = UDim2.fromOffset(24, 24),
		ZIndex = 3,
		Visible = false,
		Parent = refs.daily,
	})
	if refs.dailyDot then
		Anim.pulse(refs.dailyDot, 0.18, 1.1)
	end
	pop(refs.daily, 0.15)
	refs.daily.Activated:Connect(function()
		CareerView.open("daily")
	end)

	-- top right (concept 01): Embers with "+", keys, settings; pinned to the right edge
	canvas = rightZone
	local right = CANVAS_W - M
	local gear = card(canvas, "kit_wood", {
		Name = "Settings",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right, 12),
		Size = UDim2.fromOffset(72, 68),
	}, 16)
	local cog = Ui.make("ImageLabel", {
		Name = "Cog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(48, 48),
		BackgroundTransparency = 1,
		Parent = gear,
	}) :: ImageLabel
	if not Art.apply(cog, "kit_gear") then
		heading(cog, { Size = UDim2.fromScale(1, 1), Text = "⚙" }, 30)
	end
	gear.Activated:Connect(function()
		SettingsView.open()
	end)
	gear.MouseEnter:Connect(function()
		Anim.tween(cog, 0.4, { Rotation = 60 }, Enum.EasingStyle.Back)
	end)
	gear.MouseLeave:Connect(function()
		Anim.tween(cog, 0.4, { Rotation = 0 }, Enum.EasingStyle.Back)
	end)
	slide(gear, 0, -70, 0.05)
	refs.keys = card(canvas, "kit_wood", {
		Name = "Keys",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right - 80, 12),
		Size = UDim2.fromOffset(120, 68),
	}, 16)
	Art.image("icon_key", { Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(40, 40), Parent = refs.keys })
	refs.keysText = heading(refs.keys, {
		Position = UDim2.fromOffset(56, 12),
		Size = UDim2.fromOffset(54, 44),
	}, 28)
	refs.keys.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("boxes")
		end
	end)
	refs.embers = card(canvas, "kit_wood", {
		Name = "Embers",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right - 208, 12),
		Size = UDim2.fromOffset(210, 68),
	}, 16)
	Art.image(
		"res_embers",
		{ Position = UDim2.fromOffset(12, 13), Size = UDim2.fromOffset(42, 42), Parent = refs.embers }
	)
	refs.embersText = heading(refs.embers, {
		Position = UDim2.fromOffset(58, 12),
		Size = UDim2.fromOffset(98, 44),
	}, 28)
	local plus = Ui.make("ImageLabel", {
		Position = UDim2.fromOffset(160, 15),
		Size = UDim2.fromOffset(38, 38),
		BackgroundTransparency = 1,
		Parent = refs.embers,
	}) :: ImageLabel
	if not Art.apply(plus, "kit_plus") then
		heading(plus, { Size = UDim2.fromScale(1, 1), Text = "+" }, 30)
	end
	refs.embers.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("embers")
		end
	end)

	-- under them: invite a friend and the party (the language moved to the settings, 8k)
	refs.invite = Ui.kitButton("blue", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right, 88),
		Size = UDim2.fromOffset(260, 50),
		FontFace = Page.fontHeavy,
		TextSize = 19,
		Parent = canvas,
	}, 16)
	fitText(refs.invite, 19, 10)
	refs.party = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right - 268, 88),
		Size = UDim2.fromOffset(62, 50),
		Text = "🤝",
		TextSize = 22,
		Parent = canvas,
	}, 16)
	-- stage 9q: the game's Roblox community (its window, the reward's dot until taken)
	refs.community = Ui.kitButton("wood", {
		Name = "Community",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(right - 338, 88),
		Size = UDim2.fromOffset(62, 50),
		Text = "🎖",
		TextSize = 24,
		Parent = canvas,
	}, 16)
	if
		Art.image("icon_banner", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(34, 38),
			Parent = refs.community,
		})
	then
		refs.community.Text = "" -- the community's banner (its emblem) over the button
	end
	refs.communityDot = Art.image("icon_dot", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -4, 0, 4),
		Size = UDim2.fromOffset(22, 22),
		ZIndex = 3,
		Visible = false,
		Parent = refs.community,
	})
	if refs.communityDot then
		Anim.pulse(refs.communityDot, 0.18, 1.1)
	end
	refs.community.Activated:Connect(function()
		CommunityView.open()
	end)
	slide(refs.embers, 0, -70, 0.08)
	slide(refs.keys, 0, -70, 0.11)
	for i, button in { refs.invite, refs.party, refs.community } do
		slide(button, 0, -80, 0.12 + i * 0.03)
	end
end

local function buildLeft(canvas: Instance)
	refs.left = {}
	for i, spec in LEFT_BUTTONS do
		local button = Ui.kitButton("wood", {
			Name = spec.id,
			Position = UDim2.fromOffset(M, TOP_Y + (i - 1) * 76),
			Size = UDim2.fromOffset(LEFT_W, 68),
			FontFace = Page.fontHeavy,
			TextSize = 26,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			Parent = canvas,
		}, 18)
		fitText(button, 26, 12)
		Art.lead(button, spec.icon, 46, 14)
		refs.left[spec.id] = button
		slide(button, -300, 0, 0.1 + i * 0.05)
	end
	-- stage 9h: a dot on Training while its reward waits
	refs.trainingDot = Art.image("icon_dot", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(24, 24),
		ZIndex = 3,
		Visible = false,
		Parent = refs.left.training,
	})
	if refs.trainingDot then
		Anim.pulse(refs.trainingDot, 0.18, 1.1)
	end
	refs.left.rating.Activated:Connect(function()
		CareerView.open("rating")
	end)
	refs.left.quests.Activated:Connect(function()
		CareerView.open("quests")
	end)
	refs.left.career.Activated:Connect(function()
		CareerView.open("career")
	end)
	refs.left.collection.Activated:Connect(function()
		CareerView.open("awards")
	end)
	refs.left.custom.Activated:Connect(function()
		request(ClientNet.C2S.CustomOpen)
	end)
	refs.left.training.Activated:Connect(function()
		local lobby = MatchStore.lobby
		if lobby and lobby.inQueue then
			request(ClientNet.C2S.CancelQueue)
		end
		callbacks.training()
	end)
end

local function buildRight(canvas: Instance)
	local x = CANVAS_W - M - RIGHT_W
	-- battle pass: "Battle pass" and "Season 1" on two lines, the level and its bar under them
	local pass = card(canvas, "kit_wood", {
		Name = "Pass",
		Position = UDim2.fromOffset(x, TOP_Y),
		Size = UDim2.fromOffset(RIGHT_W, 140),
	})
	pass.Activated:Connect(function()
		CareerView.open("pass")
	end)
	local caption = heading(pass, {
		Position = UDim2.fromOffset(18, 12),
		Size = UDim2.fromOffset(206, 32),
		TextXAlignment = Enum.TextXAlignment.Left,
		Name = "Caption",
	}, 26)
	Page.oneLine(caption, 206, 26, 14)
	refs.passSeason = heading(pass, {
		Position = UDim2.fromOffset(18, 44),
		Size = UDim2.fromOffset(206, 30),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 26)
	refs.passLevel = heading(pass, {
		Position = UDim2.fromOffset(18, 78),
		Size = UDim2.fromOffset(200, 24),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(255, 226, 170),
	}, 20, 1.2)
	refs.passBar = bar(pass, UDim2.fromOffset(18, 106), UDim2.fromOffset(206, 22))
	Art.image("shop_pass", { Position = UDim2.fromOffset(224, 18), Size = UDim2.fromOffset(100, 100), Parent = pass })
	refs.passCard = pass
	slide(pass, 340, 0, 0.12)

	-- shop
	local shop = card(canvas, "kit_wood", {
		Name = "Shop",
		Position = UDim2.fromOffset(x, TOP_Y + 152),
		Size = UDim2.fromOffset(RIGHT_W, 124),
	})
	shop.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("showcase")
		end
	end)
	Art.image("icon_shop", { Position = UDim2.fromOffset(14, 16), Size = UDim2.fromOffset(92, 92), Parent = shop })
	refs.shopTitle = heading(shop, {
		Position = UDim2.fromOffset(116, 14),
		Size = UDim2.fromOffset(184, 48), -- inside the gold border
	}, 38, 2)
	local ribbon = Ui.panel("kit_ribbon_red", {
		Position = UDim2.fromOffset(112, 68),
		Size = UDim2.fromOffset(196, 40),
		BackgroundColor3 = Color3.fromRGB(170, 50, 40),
		Parent = shop,
	}, 12)
	refs.shopSub = heading(ribbon, {
		Position = UDim2.fromOffset(16, 6),
		Size = UDim2.new(1, -32, 1, -12),
	}, 19, 1.2)
	slide(shop, 340, 0, 0.18)
	Anim.shine(shop, 4.5, 18)

	-- the event (or a gift that just came): its name in big letters, the time left under it
	refs.eventCard = Ui.kitButton("blue", {
		Name = "Event",
		Position = UDim2.fromOffset(x, TOP_Y + 288),
		Size = UDim2.fromOffset(RIGHT_W, 124),
		Visible = false,
		Parent = canvas,
	}, 20)
	Art.image(
		"winter_tower",
		{ Position = UDim2.fromOffset(12, 14), Size = UDim2.fromOffset(96, 96), Parent = refs.eventCard }
	)
	refs.eventTitle = heading(refs.eventCard, {
		Position = UDim2.fromOffset(116, 14),
		Size = UDim2.fromOffset(186, 44), -- inside the gold border
	}, 30, 2)
	refs.eventText = heading(refs.eventCard, {
		Position = UDim2.fromOffset(116, 60),
		Size = UDim2.fromOffset(186, 52),
		TextWrapped = true,
		TextColor3 = Color3.fromRGB(220, 232, 255),
	}, 18, 1.4)
	refs.eventCard.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("boxes")
		end
	end)
	slide(refs.eventCard, 340, 0, 0.24)
end

-- The middle (stage 8s): no model any more — a framed mode picker under the title, the quick
-- modes in one row and the ranked ones (the 4-player ranked game first: the main one) in the
-- next, a line about the chosen mode, the big play button under it.
local MODE_ROWS = {
	{ label = "menu.modesQuick", modes = { "quick_ffa", "quick_2v2" } },
	{ label = "menu.modesRanked", modes = { "ranked_ffa", "ranked_duel" } },
}
local PICKER_W, PICKER_Y = 572, 244

local function buildCenter(canvas: Instance)
	local picker = Ui.panel("kit_wood", {
		Name = "Modes",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, PICKER_Y),
		Size = UDim2.fromOffset(PICKER_W, 248),
		Parent = canvas,
	}, 20)
	refs.picker = picker
	pop(picker, 0.2)
	refs.modes = {}
	refs.modeLabels = {}
	local chipW, gap = (PICKER_W - 40 - 12) / 2, 12
	for r, row in MODE_ROWS do
		local y = 10 + (r - 1) * 92
		refs.modeLabels[r] = heading(picker, {
			Position = UDim2.fromOffset(22, y),
			Size = UDim2.new(1, -44, 0, 28),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 2,
		}, 22, 1.5)
		for i, modeId in row.modes do
			local chip = Ui.kitButton("tab", {
				Position = UDim2.fromOffset(20 + (i - 1) * (chipW + gap), y + 30),
				Size = UDim2.fromOffset(chipW, 52),
				FontFace = Page.fontHeavy,
				TextSize = 22,
				TextWrapped = false,
				ZIndex = 2,
				Parent = picker,
			}, 16)
			Page.oneLine(chip :: any, chipW - 30, 22, 11)
			if modeId == "ranked_ffa" then
				-- the main ranked mode wears a crown
				Art.image("icon_crown", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.new(0, 28, 0.5, 0), -- inside the chip: the main ranked mode
					Size = UDim2.fromOffset(30, 30),
					ZIndex = 4,
					Parent = chip,
				})
			end
			chip.Activated:Connect(function()
				local lobby = MatchStore.lobby
				if lobby and lobby.inQueue then
					return -- cancel the search first
				end
				MatchStore.selectedMode = modeId
				MenuScreen.update()
			end)
			refs.modes[modeId] = chip
		end
	end
	-- what the chosen mode is (players, teams, rating)
	refs.modeInfo = heading(picker, {
		Position = UDim2.fromOffset(20, 194),
		Size = UDim2.new(1, -40, 0, 44),
		TextWrapped = true,
		TextColor3 = Color3.fromRGB(255, 226, 160),
		ZIndex = 2,
	}, 18, 1.2)
	-- messages: errors, a present, the party, a match running on the arena
	refs.status = Ui.label({
		Name = "Status",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 200),
		Size = UDim2.fromOffset(PICKER_W - 40, 52),
		BackgroundColor3 = Color3.fromRGB(24, 16, 10),
		BackgroundTransparency = 0.3,
		FontFace = Page.fontHeavy,
		TextYAlignment = Enum.TextYAlignment.Center,
		ZIndex = 4,
		Parent = canvas,
	})
	Ui.corner(12).Parent = refs.status
	Ui.stroke(Ui.colors.accent, 2, 0.4).Parent = refs.status
	Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
		Parent = refs.status,
	})
	fitText(refs.status, 19, 10)
	Ui.outline(refs.status, nil, 1.2)
	-- back to a match after a disconnect
	refs.rejoin = Ui.kitButton("blue", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, PICKER_Y + 190), -- over the line about the mode
		Size = UDim2.fromOffset(340, 52),
		FontFace = Page.fontHeavy,
		TextSize = 24,
		Visible = false,
		ZIndex = 4,
		Parent = canvas,
	}, 18)
	refs.play = Ui.kitButton("gold", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 512),
		Size = UDim2.fromOffset(470, 74),
		FontFace = Page.fontHeavy,
		TextSize = 42,
		TextWrapped = false,
		Parent = canvas,
	}, 30)
	fitText(refs.play, 42, 16)
	Ui.make("UIPadding", {
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
		Parent = refs.play,
	})
	pop(refs.play, 0.45)
	Anim.pulse(refs.play, 0.03, 1.8)
	Anim.shine(refs.play, 2.6, 30)
end

local function buildPath(canvas: Instance)
	local strip = card(canvas, "kit_wood", {
		Name = "Path",
		-- stage 8w: the whole width of the screen, along the bottom edge
		Position = UDim2.new(0, M, 1, -PATH_H - 4),
		Size = UDim2.new(1, -2 * M, 0, PATH_H),
	}, 18)
	strip.Activated:Connect(function()
		CareerView.open("career")
	end)
	slide(strip, 0, 110, 0.2)
	refs.pathTitle = heading(strip, {
		Position = UDim2.fromOffset(26, 14),
		Size = UDim2.fromOffset(300, PATH_H - 28),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 32, 2)
	-- the track from x0 to 70 short of the right end, however wide the strip
	local x0, x1 = 360, 70
	refs.pathBar = bar(strip, UDim2.fromOffset(x0, 58), UDim2.new(1, -(x0 + x1), 0, 12))
	refs.pathBar.caption.Visible = false
	refs.pathNodes = {}
	for i = 1, PATH_NODES do
		local t = i / PATH_NODES
		local node = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(t, x0 * (1 - t) - x1 * t, 0, 0),
			Size = UDim2.fromOffset(110, PATH_H),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = strip,
		})
		local icon = Ui.make("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, -16, 0, 4),
			Size = UDim2.fromOffset(48, 48),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = node,
		}) :: ImageLabel
		local glyph = Ui.label({
			Size = UDim2.fromScale(1, 1),
			TextSize = 28,
			ZIndex = 5,
			Parent = icon,
		})
		-- the node on the track and the level beside the picture
		Ui.make("Frame", {
			Name = "Dot",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 64),
			Size = UDim2.fromOffset(18, 18),
			BackgroundColor3 = Color3.fromRGB(255, 214, 120),
			ZIndex = 5,
			Parent = node,
		}, { Ui.corner(9) :: Instance, Ui.stroke(Color3.fromRGB(70, 44, 20), 2, 0) :: Instance })
		local level = Ui.label({
			Position = UDim2.new(0.5, 12, 0, 14),
			Size = UDim2.fromOffset(48, 26),
			FontFace = Page.fontHeavy,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			ZIndex = 5,
			Parent = node,
		})
		fitText(level, 18, 9)
		Ui.outline(level, nil, 1.4)
		refs.pathNodes[i] = { icon = icon, glyph = glyph, level = level }
	end
end

-- The search window (concept screen 09): a wood frame over the darkened menu, the mode and
-- the format on blue plaques, the timer and the players found, a card per seat, cancel.
local SLOT_W, SLOT_H, SLOT_GAP = 150, 176, 16
local function buildSearch(canvas: Instance)
	local shade = Ui.make("Frame", {
		Name = "SearchShade",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(3, 3),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		ZIndex = 6,
		Visible = false,
		Parent = canvas,
	})
	refs.searchShade = shade
	local frame = Ui.panel("kit_wood", {
		Name = "Search",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(800, 600),
		Visible = false,
		ZIndex = 7,
		Parent = canvas,
	}, 34)
	refs.sTitle = heading(frame, {
		Position = UDim2.fromOffset(40, 14),
		Size = UDim2.new(1, -80, 0, 70),
		ZIndex = 8,
	}, 56, 3)
	local sheet = Ui.panel("kit_parch", {
		Name = "Sheet",
		Position = UDim2.fromOffset(28, 92),
		Size = UDim2.new(1, -56, 1, -120),
		ZIndex = 8,
		Parent = frame,
	}, 26)
	-- the mode and the format
	local modePlate = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(92, 22),
		Size = UDim2.fromOffset(372, 60),
		ZIndex = 9,
		Parent = sheet,
	}, 18)
	refs.sMode = heading(modePlate, {
		Position = UDim2.fromOffset(18, 8),
		Size = UDim2.new(1, -36, 1, -16),
		ZIndex = 10,
	}, 28, 2)
	local formatPlate = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(474, 22),
		Size = UDim2.fromOffset(178, 60),
		ZIndex = 9,
		Parent = sheet,
	}, 18)
	refs.sFormat = heading(formatPlate, {
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -28, 1, -16),
		ZIndex = 10,
	}, 28, 2)
	-- the clock and the players
	sGlass = Art.image("icon_hourglass", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(150, 136),
		Size = UDim2.fromOffset(54, 54),
		ZIndex = 9,
		Parent = sheet,
	})
	if sGlass then
		Anim.spin(sGlass, 1.6)
	end
	refs.sTimer = Page.ink(sheet, {
		Position = UDim2.fromOffset(186, 104),
		Size = UDim2.fromOffset(190, 64),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 9,
	}, 60)
	Ui.make("Frame", {
		Name = "Divider",
		Position = UDim2.fromOffset(388, 108),
		Size = UDim2.fromOffset(3, 56),
		BackgroundColor3 = Color3.fromRGB(120, 84, 48),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ZIndex = 9,
		Parent = sheet,
	})
	refs.sPlayers = Page.ink(sheet, {
		Position = UDim2.fromOffset(410, 110),
		Size = UDim2.fromOffset(260, 52),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 9,
	}, 38)
	Ui.make("Frame", {
		Name = "Line",
		Position = UDim2.fromOffset(40, 184),
		Size = UDim2.new(1, -80, 0, 2),
		BackgroundColor3 = Color3.fromRGB(120, 84, 48),
		BackgroundTransparency = 0.6,
		BorderSizePixel = 0,
		ZIndex = 9,
		Parent = sheet,
	})
	-- a card per seat: the portrait in its ring and the name
	refs.sSlots = {}
	for i = 1, 4 do
		local slot = Ui.panel("kit_card", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 198),
			Size = UDim2.fromOffset(SLOT_W, SLOT_H),
			BackgroundColor3 = Ui.colors.panelLight,
			ZIndex = 9,
			Parent = sheet,
		}, 18)
		local face = portrait(slot, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 12),
			Size = UDim2.fromOffset(112, 112),
		})
		for _, part in face.holder:GetDescendants() do
			if part:IsA("GuiObject") then
				part.ZIndex += 9
			end
		end
		local name = heading(slot, {
			Position = UDim2.fromOffset(10, 130),
			Size = UDim2.new(1, -20, 0, 32),
			ZIndex = 12,
		}, 20)
		Page.oneLine(name, SLOT_W - 20, 20, 10)
		refs.sSlots[i] = { frame = slot, face = face, name = name }
	end
	refs.sInfo = Page.ink(sheet, {
		Position = UDim2.fromOffset(40, 378),
		Size = UDim2.new(1, -80, 0, 26),
		TextWrapped = true,
		ZIndex = 9,
	}, 18)
	refs.sCancel = Ui.kitButton("brown", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.fromOffset(420, 64),
		FontFace = Page.fontHeavy,
		TextSize = 32,
		ZIndex = 10,
		Parent = sheet,
	}, 22)
	fitText(refs.sCancel, 32, 14)
	refs.sCancel.Activated:Connect(function()
		request(ClientNet.C2S.CancelQueue)
	end)
	refs.search = frame
	-- the local player's face for the slot that shows them
	refs.myFace = ""
	task.spawn(function()
		local ok, url = pcall(function()
			return Players:GetUserThumbnailAsync(
				Players.LocalPlayer.UserId,
				Enum.ThumbnailType.HeadShot,
				Enum.ThumbnailSize.Size150x150
			)
		end)
		if ok and type(url) == "string" then
			refs.myFace = url
		end
	end)
end

-- A new player pressing Play: the offer window (stage 9h), else the training at once.
local function startOrOffer()
	offered = true
	if callbacks.offerTraining then
		callbacks.offerTraining()
	else
		callbacks.training()
	end
end

-- options: { training: () -> (), needsTraining: () -> boolean, offerTraining: (() -> ())?,
-- trainingReward: (() -> boolean)?, trainingShown: (() -> boolean)? }
function MenuScreen.start(options)
	callbacks = options or callbacks
	CommunityView.notice = MenuScreen.notice
	gui = Ui.screen("FB_Menu", 10, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local backdrop = Ui.fill(
		Ui.make("Frame", {
			Name = "Backdrop",
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			Parent = gui,
		}) :: Frame,
		gui
	)
	-- The menu picture (stage 8b): a general looks over the valley. It covers the screen
	-- and keeps its proportions.
	if Art.enabled and ArtConfig.backgrounds.menu then
		backdrop.BackgroundTransparency = 1
		local picture = Ui.make("ImageLabel", {
			Name = "Picture",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1.08, 1.08),
			BackgroundColor3 = Color3.new(0, 0, 0),
			Image = Art.url(ArtConfig.backgrounds.menu),
			ScaleType = Enum.ScaleType.Crop,
			Parent = backdrop,
		})
		-- stage 8h: the picture drifts slowly, as if the camera breathed over the valley
		game:GetService("TweenService")
			:Create(
				picture,
				TweenInfo.new(18, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Position = UDim2.fromScale(0.47, 0.52), Size = UDim2.fromScale(1.16, 1.16) }
			)
			:Play()
	end
	-- embers rising over the picture, behind the menu
	local sky = Ui.fill(
		Ui.make("Frame", {
			Name = "Embers",
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			Parent = gui,
		}) :: Frame,
		gui
	)
	Anim.embers(sky, function()
		return gui.Enabled and not MatchStore.localMode
	end, 34)
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(CANVAS_W, CANVAS_H),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	-- stage 8w: the canvas fills the screen at any size (phones a smaller copy, big monitors a
	-- bigger one); each block keeps to its edge on wide and tall screens: the top row to the
	-- top, the columns and the modes in the middle, the path along the bottom
	local zone = Ui.fitCanvas(gui, canvas, CANVAS_W, CANVAS_H)
	buildProfile(zone(0, 0, "TopLeft"))
	buildTop(zone(0.5, 0, "TopCentre"), zone(1, 0, "TopRight"))
	buildLeft(zone(0, 0.5, "Left"))
	buildRight(zone(1, 0.5, "Right"))
	buildCenter(zone(0.5, 0.5, "Centre"))
	buildPath(canvas)
	buildSearch(canvas)
	refs.backdrop = backdrop
	refs.panel = canvas

	refs.play.Activated:Connect(function()
		local lobby = MatchStore.lobby
		if lobby and lobby.inQueue then
			request(ClientNet.C2S.CancelQueue)
		elseif callbacks.needsTraining() then
			startOrOffer()
		else
			request(ClientNet.C2S.RequestQueue, { mode = MatchStore.selectedMode })
		end
	end)
	refs.rejoin.Activated:Connect(function()
		request(ClientNet.C2S.RequestRejoin)
	end)
	-- the ranked button of the rating page (stage 8k)
	CareerView.playRanked = function()
		MatchStore.selectedMode = "ranked_ffa" -- the main ranked mode (stage 8s)
		CareerView.close()
		local lobby = MatchStore.lobby
		if lobby and lobby.inQueue then
			return
		elseif callbacks.needsTraining() then
			startOrOffer()
		else
			request(ClientNet.C2S.RequestQueue, { mode = "ranked_ffa" })
		end
	end
	refs.party.Activated:Connect(function()
		PartyView.open()
	end)
	refs.invite.Activated:Connect(function()
		if inviting then
			return
		end
		inviting = true
		task.spawn(function()
			local player = Players.LocalPlayer
			local okCan, can = pcall(function()
				return SocialService:CanSendGameInviteAsync(player)
			end)
			if okCan and can then
				pcall(function()
					local options = Instance.new("ExperienceInviteOptions")
					options.PromptMessage = Lang.t("menu.inviteMessage", Events.inviteLevel)
					options.LaunchData = Events.invitePrefix .. tostring(player.UserId)
					SocialService:PromptGameInvite(player, options)
				end)
			else
				refs.invite.Text = Lang.t("menu.inviteOff")
				task.wait(2)
			end
			inviting = false
			MenuScreen.update()
		end)
	end)
	buildRoom()
end

-- Profile card, resources, cards and the commander's path from the profile.
local function updateProfile(profile)
	local loaded = profile ~= nil and profile.loaded
	if not loaded then
		refs.pLevel.Text = "…"
		refs.pStep.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
		refs.pXp.set(0)
		refs.pXp.caption.Text = ""
		refs.embersText.Text = "—"
		refs.keysText.Text = "—"
		refs.daily.Visible = false
		refs.passSeason.Text = ""
		refs.passLevel.Text = ""
		refs.passBar.set(0)
		for _, node in refs.pathNodes do
			node.icon.Visible = false
			node.level.Text = ""
		end
		refs.pathBar.set(0)
		return
	end
	refs.pLevel.Text = Lang.t("pass.levelShort", profile.level)
	Looks.ring(refs.pFace.holder, profile.looks and profile.looks.frame)
	refs.pStep.Text = Lang.t("progress.step." .. tostring(profile.step or "recruit"))
	local need = math.max(1, profile.xpNeed or 1)
	local share = (profile.xpInto or 0) / need
	refs.pXp.set(xpGlide(math.clamp(share, 0, 1)))
	refs.pXp.caption.Text = Lang.t("profile.xp", profile.xpInto or 0, need)
	-- stage 8h: the numbers run up to their new values
	local embersNow = profile.embers or 0
	if embersTarget and embersNow > embersTarget then
		Anim.bump(refs.embers, 0.1)
		Sfx.play("reward")
	end
	embersTarget = embersNow
	refs.embersText.Text = Page.number(tonumber(embersCount.set(embersNow)) or embersNow)
	local keys = profile.keys or {}
	refs.keysText.Text = keysCount.set((keys.field or 0) + (keys.royal or 0) + (keys.event or 0))
	-- daily login
	local login = profile.login
	refs.daily.Visible = login ~= nil
	if login then
		local claim = login.canClaim == true
		if refs.dailyDot then
			refs.dailyDot.Visible = claim
		end
		refs.daily.Text = Page.plain(
			if claim then Lang.t("menu.dailyClaim", login.day or 1) else Lang.t("menu.dailyDay", login.day or 1)
		)
		local skin = refs.daily:FindFirstChild("ArtSkin")
		if skin and skin:GetAttribute("Claim") ~= claim then
			skin:SetAttribute("Claim", claim)
			Art.reskin(skin :: ImageLabel, "kit_caption", if claim then Color3.fromRGB(255, 226, 150) else nil)
		end
	end
	-- battle pass
	local pass = profile.pass
	if pass then
		refs.passSeason.Text = Lang.t("menu.passSeason", pass.season)
		refs.passLevel.Text = Lang.t("menu.passLevel", pass.level, pass.levels)
		refs.passBar.set(
			passGlide(if pass.level >= pass.levels then 1 else (pass.into or 0) / math.max(1, pass.need or 1))
		)
	else
		refs.passSeason.Text = ""
		refs.passLevel.Text = ""
		refs.passBar.set(0)
	end
	refs.passBar.caption.Text = ""
	-- commander's path: the next level rewards, the first one filling with experience
	for i, node in refs.pathNodes do
		local level = profile.level + i
		local key, glyph = rewardIcon(Progress.levelReward(level))
		node.icon.Visible = true
		if Art.apply(node.icon, key) then
			node.glyph.Text = ""
		else
			node.glyph.Text = glyph
		end
		node.level.Text = Lang.t("pass.levelShort", level)
	end
	refs.pathBar.set(pathGlide(math.clamp(share, 0, 1) / PATH_NODES))
end

-- The search window while queued or on the way to the arena.
local function updateSearch(lobby, selected: string, matchRunning: boolean, extra: string)
	local mode = ModeConfig.get(selected)
	local seats = mode.seats
	local names = lobby.queuedNames or {}
	refs.sMode.Text = Lang.t(mode.nameKey)
	refs.sFormat.Text = if mode.teams
		then Lang.t("search.format.teams", #mode.teams // 2)
		elseif seats == 2 then Lang.t("search.format.duel")
		else Lang.t("search.format.ffa", seats)
	refs.sTitle.Text = Lang.t(if lobby.teleporting then "menu.foundTitle" else "menu.searchTitle")
	if sGlass then
		sGlass.Visible = not lobby.teleporting
	end
	local clock = if sGlass then "" else "⏱ "
	refs.sPlayers.Text = Lang.t("search.players", math.min(#names, seats), seats)
	local info = {}
	if extra ~= "" then
		table.insert(info, extra)
	end
	local search = lobby.search
	if lobby.teleporting then
		refs.sTimer.Text = "✔"
		table.insert(info, Lang.t("menu.teleporting"))
	else
		if search then
			-- stage 8e: the clock runs here between two lobby states
			if searchStartMode ~= selected then
				searchStartMode = selected
				searchStart = os.clock() - (search.waited or 0)
			end
			refs.sTimer.Text = clock .. Lang.formatTime(os.clock() - searchStart)
			if mode.ranked then
				local count = math.max(1, search.searching or 1)
				table.insert(
					info,
					if (search.window or 0) < 0
						then Lang.t("menu.searchAny", count)
						else Lang.t("menu.searchWindow", count, search.window or 0)
				)
				if search.botsIn then
					table.insert(info, Lang.t("menu.botsIn", Lang.formatTime(search.botsIn)))
				end
			end
		else
			refs.sTimer.Text = if sGlass then "…" else "⏱"
		end
		if selected == "ranked_duel" and #names < seats then
			table.insert(info, Lang.t("menu.waitOpponent"))
		end
	end
	if matchRunning then
		table.insert(info, Lang.t("menu.matchRunning"))
	end
	refs.sInfo.Text = table.concat(info, "\n")
	-- the seats: everyone found so far, the rest waiting
	local shown = math.min(seats, #refs.sSlots)
	local player = Players.LocalPlayer
	for i, slot in refs.sSlots do
		slot.frame.Visible = i <= shown
		if i <= shown then
			slot.frame.Position = UDim2.new(0.5, (i - (shown + 1) / 2) * (SLOT_W + SLOT_GAP), 0, 198)
			local name = names[i]
			if name and slotNames[i] ~= name then
				Anim.bump(slot.frame, 0.12)
				Sfx.play("click")
			end
			slotNames[i] = name
			slot.name.Text = name or Lang.t("menu.waiting")
			slot.name.TextColor3 = if name then Ui.colors.text else Color3.fromRGB(200, 180, 150)
			local isMe = name ~= nil and (name == player.DisplayName or name == player.Name)
			slot.face.face.Image = if isMe then refs.myFace or "" else ""
			slot.face.letter.Text = if name then string.upper(string.sub(name, 1, 1)) else "?"
			slot.face.letter.Visible = slot.face.face.Image == ""
			slot.face.face.BackgroundColor3 = if name then Color3.fromRGB(64, 92, 150) else Color3.fromRGB(60, 46, 34)
		end
	end
	refs.sCancel.Visible = not lobby.teleporting
	refs.sCancel.Text = Lang.t("menu.cancelSearch")
end

-- Whether another window or the training covers the menu (stage 9q: the community window
-- waits for a free menu).
local function covered(): boolean
	return ShopView.isOpen()
		or CareerView.isOpen()
		or SettingsView.isOpen()
		or PartyView.isOpen()
		or BoxReel.isOpen()
		or (callbacks.trainingShown ~= nil and callbacks.trainingShown())
		or callbacks.needsTraining()
end

function MenuScreen.update(dt: number?)
	local lobby = MatchStore.lobby
	local playing = MatchStore.mySeat() ~= nil and MatchStore.state ~= nil and MatchStore.state.phase == "Running"
	local showingResults = MatchStore.results ~= nil and MatchStore.results.yourSeat ~= nil
	local visible = not playing
		and not showingResults
		and not MatchStore.localMode
		and lobby ~= nil
		and not lobby.inMatch
	gui.Enabled = visible
	-- queued or sent into a match meanwhile (a party leader's search): the offer gives way
	if callbacks.closeOffer and (lobby == nil or lobby.inQueue or lobby.inMatch or playing) then
		callbacks.closeOffer()
	end
	-- stage 9q: so does the community window (never over a match or a search)
	if not visible or lobby.inQueue or lobby.teleporting then
		CommunityView.close()
	end
	if not visible then
		shownBefore = false
		room.page.gui.Enabled = false
	end
	CareerView.update(visible and not (lobby.custom and lobby.custom.member))
	ShopView.update(visible and not (lobby.custom and lobby.custom.member))
	if not visible then
		return
	end
	local matchRunning = lobby.phase == "Running" or lobby.phase == "Countdown"
	refs.backdrop.BackgroundTransparency = if matchRunning then 0.8 else 0.45
	local custom = lobby.custom
	local inRoom = custom ~= nil and custom.member == true
	if inRoom and not room.page.gui.Enabled then
		room.page.show()
	end
	room.page.gui.Enabled = inRoom
	refs.panel.Visible = not inRoom
	if inRoom then
		shownBefore = false
		CommunityView.close()
		updateRoom(lobby, custom)
		return
	end
	if not shownBefore then
		shownBefore = true
		playIntro()
	end
	local profile = MatchStore.profile
	updateProfile(profile)
	-- stage 9h: a first visit shows the training's offer once the profile is read
	if
		not offered
		and profile
		and profile.loaded
		and callbacks.offerTraining
		and callbacks.needsTraining()
		and not (lobby.inQueue or lobby.phase == "Running" or lobby.phase == "Countdown")
	then
		startOrOffer()
	end
	if refs.trainingDot then
		refs.trainingDot.Visible = callbacks.trainingReward ~= nil and callbacks.trainingReward()
	end
	-- stage 9q: the community: its dot, and its window at a random moment of a free menu
	if refs.communityDot then
		refs.communityDot.Visible = CommunityView.waiting()
	end
	local free = not onArena
		and not (lobby.inQueue or lobby.teleporting or lobby.phase == "Running" or lobby.phase == "Countdown")
		and not covered()
	CommunityView.update(dt or 0, free)
	refs.title.Text = Lang.t("game.title")
	refs.passCard.Caption.Text = Lang.t("menu.passCard")
	refs.shopTitle.Text = Lang.t("menu.shopCard")
	refs.shopSub.Text = Lang.t("menu.shopSub")
	refs.pathTitle.Text = Lang.t("menu.path")
	local eventTitle, eventText = MenuScreen.eventCard()
	refs.eventCard.Visible = eventTitle ~= nil
	refs.eventTitle.Text = eventTitle or ""
	refs.eventText.Text = eventText
	if not inviting then
		local invite = (profile or {}).invite
		refs.invite.Text = "👥 "
			.. Lang.t("menu.invite")
			.. (if invite and (invite.friends or 0) > 0 then " " .. invite.friends .. "/" .. invite.max else "")
	end
	-- left column
	for _, spec in LEFT_BUTTONS do
		local button = refs.left[spec.id]
		local text = if spec.id == "custom"
			then (if custom
				then Lang.t("custom.join", #custom.members)
				elseif type(lobby.partyRoom) == "number" then Lang.t("custom.join", lobby.partyRoom)
				else Lang.t("mode.custom"))
			elseif spec.id == "training" then Lang.t("menu.training")
			else Lang.t("menu." .. spec.id)
		button.Text = Art.tag(button, spec.glyph) .. text
	end

	local searching = lobby.inQueue or lobby.teleporting
	local selected = if lobby.inQueue and lobby.queueMode then lobby.queueMode else MatchStore.selectedMode
	if not lobby.inQueue then
		searchStartMode = nil
	end
	refs.picker.Visible = not searching
	for r, row in MODE_ROWS do
		refs.modeLabels[r].Text = Lang.t(row.label)
	end
	for modeId, chip in refs.modes do
		local on = modeId == selected
		chip.Text = Lang.t("menu.chip." .. modeId)
		local skin = chip:FindFirstChild("ArtSkin")
		if skin and skin:GetAttribute("Mode") ~= on then
			skin:SetAttribute("Mode", on)
			Art.reskin(skin :: ImageLabel, if on then "kit_tab_on" else "kit_tab_off")
		end
		chip.BackgroundColor3 = if on then Color3.fromRGB(60, 100, 190) else Ui.colors.panelLight
	end
	refs.play.Visible = not searching
	refs.play.Text = Page.upper(Lang.t("menu.play"))

	-- messages: an error, a present, the party, a match on the arena
	local lines = {}
	if noticeText and os.clock() < noticeUntil then
		table.insert(lines, noticeText)
	else
		noticeText = nil
	end
	if lastError then
		table.insert(lines, lastError)
	end
	local party = lobby.party
	if party and party.members and #party.members > 1 then
		local mates = {}
		for _, member in party.members do
			table.insert(mates, (if member.leader then "👑 " else "") .. tostring(member.name))
		end
		local line = "🤝 " .. table.concat(mates, " + ")
		if not party.leader and not lobby.inQueue then
			line ..= " · " .. Lang.t("party.memberHint")
		end
		table.insert(lines, line)
	end
	refs.party.Visible = party ~= nil -- lobby servers only
	refs.party.Text = if party and party.members and #party.members > 1 then "🤝2" else "🤝"

	refs.search.Visible = searching
	refs.searchShade.Visible = searching
	if searching and not searchShown then
		Anim.popIn(refs.search, 0, 0.7)
		table.clear(slotNames)
	end
	searchShown = searching
	if searching then
		refs.status.Visible = false
		refs.rejoin.Visible = false
		updateSearch(lobby, selected, matchRunning, table.concat(lines, "\n"))
		return
	end
	if matchRunning then
		table.insert(lines, Lang.t("menu.matchRunning"))
	end
	refs.rejoin.Visible = lobby.canRejoin == true
	refs.rejoin.Text = Lang.t("menu.rejoin")
	refs.modeInfo.Text = Lang.t("menu.modeInfo." .. tostring(selected))
	refs.modeInfo.Visible = not refs.rejoin.Visible -- the rejoin button takes its place
	local status = table.concat(lines, "\n")
	refs.status.Text = status
	refs.status.Visible = status ~= ""
end

return MenuScreen
