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
local ArtConfig = require(Shared:WaitForChild("ArtConfig"))
local Progress = require(Shared:WaitForChild("Progress"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)
local ShopView = require(script.Parent.ShopView)
local SettingsView = require(script.Parent.SettingsView)
local PartyView = require(script.Parent.PartyView)
local SquadView = require(script.Parent.SquadView)

local MenuScreen = {}

-- "❄ Winter March starts in 6 d 3 h" in the two weeks before an event, "❄ Winter March: 12 d
-- left · 🌟 23 pts" during it, nil otherwise (stage 7r).
function MenuScreen.eventLine(): string?
	local now = workspace:GetServerTimeNow()
	-- a gift of the day that just came (stage 7s) shows first
	local profile = MatchStore.profile
	local gift = profile and profile.gift
	if gift then
		return Lang.t("gift." .. tostring(gift.id), gift.eventKeys or 0, gift.embers or 0)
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
		local line = Lang.t("event.menu." .. event.id, days(event.to - now), if trail then trail.points or 0 else 0)
		-- the shared goal (stage 7u): how far everyone is to the next one
		local shared = profile and profile.event and profile.event.community
		local total = profile and profile.event and profile.event.communityTotal
		if shared and total then
			local nextStep = (shared.steps or {})[(shared.claimed or 0) + 1]
			if nextStep then
				line ..= "  ·  " .. Lang.t("community.menu", math.min(total, nextStep.goal), nextStep.goal)
			end
		end
		return line
	end
	local soon = Events.nextEvent(now, Events.teaserDays)
	if soon then
		return Lang.t("event.soon." .. soon.id, days(soon.from - now))
	end
	return nil
end

local gui: ScreenGui
local refs = {}
local inviting = false -- the invite window is being opened
local room = {} -- the custom game panel
local busy = false
local lastError: string? = nil -- the last refused request, shown under the buttons
local callbacks = {
	training = function() end,
	needsTraining = function(): boolean
		return false
	end,
}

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
			lastError = Lang.t("err." .. tostring(reply.err or "badRequest"))
			MenuScreen.update()
		end
	end)
end

-- Panels are laid out for 440 px; a small phone screen shrinks them to fit.
local function fitScale(target: GuiObject, width: number, height: number)
	local scale = Ui.make("UIScale", { Parent = target }) :: UIScale
	local function fit()
		local size = gui.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		scale.Scale = math.clamp(math.min((size.X - 16) / width, (size.Y - 16) / height), 0.5, 1)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
end

-- Custom game room --------------------------------------------------------------------------

local ROOM_W, ROOM_H = 460, 430
local LABEL_W = 112
local ON = Color3.fromRGB(200, 150, 60)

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

-- One row: a caption on the left and up to `count` chips on the right.
local function makeRow(parent: Instance, y: number, count: number)
	local row = { chips = {}, values = {} }
	row.caption = Ui.label({
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.fromOffset(LABEL_W - 6, 36),
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Ui.colors.textDim,
		Parent = parent,
	})
	local gap = 4
	local width = (ROOM_W - 28 - LABEL_W - gap * (count - 1)) / count
	for i = 1, count do
		local chip = Ui.button({
			Position = UDim2.fromOffset(LABEL_W + (i - 1) * (width + gap), y),
			Size = UDim2.fromOffset(width, 36),
			TextSize = 14,
			TextScaled = true,
			TextWrapped = true,
			Parent = parent,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 8, Parent = chip })
		Ui.make("UIPadding", {
			PaddingLeft = UDim.new(0, 3),
			PaddingRight = UDim.new(0, 3),
			Parent = chip,
		})
		chip.Activated:Connect(function()
			local value = row.values[i]
			if value ~= nil then
				changeSetting(row.field, value)
			end
		end)
		row.chips[i] = chip
	end
	return row
end

-- Fills a row: options[i] = { value, text, on }.
local function showRow(row, field: string, captionKey: string, options, isHost: boolean)
	row.field = field
	row.caption.Text = Lang.t(captionKey)
	for i, chip in row.chips do
		local option = options[i]
		chip.Visible = option ~= nil
		row.values[i] = if option then option.value else nil
		if option then
			chip.Text = option.text
			chip.BackgroundColor3 = if option.on then ON else Ui.colors.panelLight
			chip.AutoButtonColor = isHost
			chip.TextTransparency = if isHost or option.on then 0 else 0.35
		end
	end
end

local function buildRoom()
	local panel = Ui.make("Frame", {
		Name = "Room",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(ROOM_W, ROOM_H),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Visible = false,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(14) })
	Art.skin(panel, "kit_wood", 24)
	fitScale(panel, ROOM_W, ROOM_H)
	room.panel = panel
	room.title = Ui.label({
		Size = UDim2.new(1, 0, 0, 32),
		FontFace = Ui.fontBold,
		TextSize = 26,
		Parent = panel,
	})
	room.people = Ui.label({
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 14,
		TextWrapped = true,
		TextScaled = true,
		TextColor3 = Ui.colors.textDim,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = room.people })
	room.map = makeRow(panel, 80, #MapConfig.mapOrder)
	room.format = makeRow(panel, 120, 2)
	room.minutes = makeRow(panel, 160, #ModeConfig.customMinutes)
	room.bots = makeRow(panel, 200, #RulesConfig.botLevelOrder)
	-- the emblem of the chosen bot level beside the caption (the chips are too narrow for it)
	room.botsArt = Art.image(Art.rank(RulesConfig.defaultBotLevel), {
		Position = UDim2.fromOffset(LABEL_W - 40, 201),
		Size = UDim2.fromOffset(34, 34),
		Parent = panel,
	})
	room.options = makeRow(panel, 240, 2)
	room.note = Ui.label({
		Position = UDim2.fromOffset(0, 280),
		Size = UDim2.new(1, 0, 0, 36),
		TextSize = 13,
		TextWrapped = true,
		TextScaled = true,
		TextColor3 = Ui.colors.textDim,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 8, Parent = room.note })
	room.start = Ui.button({
		Position = UDim2.fromOffset(0, 322),
		Size = UDim2.new(0.6, -4, 0, 52),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 22,
		Parent = panel,
	})
	room.leave = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 322),
		Size = UDim2.new(0.4, -4, 0, 52),
		BackgroundColor3 = Color3.fromRGB(150, 70, 60),
		TextSize = 18,
		Parent = panel,
	})
	room.status = Ui.label({
		Position = UDim2.fromOffset(0, 378),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 14,
		TextColor3 = Color3.fromRGB(240, 150, 130),
		Parent = panel,
	})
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
	room.title.Text = Lang.t("mode.custom")
	room.people.Text = Lang.t("custom.host", custom.host)
		.. "\n"
		.. Lang.t("custom.players", #custom.members, mode.seats, table.concat(custom.members, ", "))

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
		{ value = "richStart", text = Lang.t("custom.richStart"), on = settings.richStart },
		{ value = "fastBuild", text = Lang.t("custom.fastBuild"), on = settings.fastBuild },
	}, isHost)

	local note = Lang.t("custom.mapNote." .. settings.map)
	if #custom.members < mode.seats then
		note ..= " " .. Lang.t("custom.botsFill", mode.seats - #custom.members)
	end
	room.note.Text = note
	room.start.Visible = isHost
	room.start.Text = Lang.t("custom.start")
	room.start.AutoButtonColor = not matchRunning
	room.start.BackgroundColor3 = if matchRunning then Ui.colors.panelLight else Color3.fromRGB(70, 150, 80)
	room.leave.Text = Lang.t("custom.leave")
	local status = lastError or ""
	if status == "" then
		if matchRunning then
			status = Lang.t("custom.waitMatch")
		elseif not isHost then
			status = Lang.t("custom.waitHost")
		end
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

local CANVAS_W, CANVAS_H = 1160, 640
local LEFT_W, RIGHT_W = 250, 300
local PATH_H = 64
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

-- Dark text with a faint light edge, for parchment (the search window).
local function ink(label: TextLabel)
	label.TextColor3 = Ui.colors.ink
	local stroke = label:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Color = Color3.fromRGB(255, 240, 205)
		stroke.Thickness = 1
		stroke.Transparency = 0.3
	end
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

-- The local player's head shot (empty until it arrives).
local function headshot(image: ImageLabel, userId: number)
	task.spawn(function()
		local ok, url = pcall(function()
			return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
		end)
		if ok and type(url) == "string" then
			image.Image = url
		end
	end)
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
		Size = UDim2.fromOffset(372, 116),
	})
	box.Activated:Connect(function()
		CareerView.open("career")
	end)
	slide(box, -60, -40)
	local face = portrait(box, { Position = UDim2.fromOffset(8, 8), Size = UDim2.fromOffset(100, 100) })
	local player = Players.LocalPlayer
	face.letter.Text = string.upper(string.sub(player.DisplayName, 1, 1))
	headshot(face.face, player.UserId)
	face.face:GetPropertyChangedSignal("Image"):Connect(function()
		face.letter.Visible = face.face.Image == ""
	end)
	refs.pName = heading(box, {
		Position = UDim2.fromOffset(118, 10),
		Size = UDim2.fromOffset(160, 30),
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = player.DisplayName,
	}, 24)
	local plaque = Ui.panel("kit_plaque", {
		Position = UDim2.fromOffset(282, 10),
		Size = UDim2.fromOffset(80, 30),
		Parent = box,
	}, 12)
	refs.pLevel = heading(plaque, { Size = UDim2.fromScale(1, 1), FontFace = Ui.fontBold }, 16)
	refs.pStep = Ui.label({
		Position = UDim2.fromOffset(118, 44),
		Size = UDim2.fromOffset(244, 24),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Ui.colors.accent,
		FontFace = Ui.fontBold,
		TextWrapped = false,
		Parent = box,
	})
	fitText(refs.pStep, 17, 9)
	Ui.outline(refs.pStep, nil, 1.2)
	refs.pXp = bar(box, UDim2.fromOffset(118, 76), UDim2.fromOffset(244, 26))
end

local function buildTop(canvas: Instance)
	local plaque = Ui.panel("kit_header", {
		Name = "Title",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(400, 78),
		Parent = canvas,
	}, 30)
	refs.title = heading(plaque, {
		Position = UDim2.fromOffset(30, 10),
		Size = UDim2.new(1, -60, 1, -20),
	}, 40, 2.5)
	slide(plaque, 0, -100)
	-- stage 8i: the game's logo over the plaque; the plaque shows only until it loads
	if Art.enabled and ArtConfig.backgrounds.logo then
		local logo = Ui.make("ImageLabel", {
			Name = "Logo",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, -10),
			Size = UDim2.fromOffset(340, 131),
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
		Position = UDim2.new(0.5, 0, 0, 122),
		Size = UDim2.fromOffset(380, 34),
		BackgroundColor3 = Color3.fromRGB(236, 214, 170),
		TextColor3 = Ui.colors.ink,
		FontFace = Ui.fontBold,
		TextWrapped = false,
	}, 12)
	fitText(refs.daily, 17, 9)
	-- the red dot while today's reward waits
	refs.dailyDot = Art.image("icon_dot", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(22, 22),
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

	-- top right: Embers (+ opens the Embers shop), keys, settings
	local gear = Ui.make("ImageButton", {
		Name = "Settings",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(58, 58),
		BackgroundTransparency = 1,
		Parent = canvas,
	}) :: ImageButton
	if not Art.apply(gear, "kit_gear") then
		gear.BackgroundTransparency = 0
		gear.BackgroundColor3 = Ui.colors.panelLight
		Ui.corner(12).Parent = gear
		heading(gear, { Size = UDim2.fromScale(1, 1), Text = "⚙", FontFace = Ui.fontBold }, 28)
	end
	gear.Activated:Connect(function()
		Sfx.play("click")
		SettingsView.open()
	end)
	Anim.hover(gear, 0.08)
	gear.MouseEnter:Connect(function()
		Anim.tween(gear, 0.4, { Rotation = 60 }, Enum.EasingStyle.Back)
	end)
	gear.MouseLeave:Connect(function()
		Anim.tween(gear, 0.4, { Rotation = 0 }, Enum.EasingStyle.Back)
	end)
	slide(gear, 0, -70, 0.05)
	refs.embers = card(canvas, "kit_wood", {
		Name = "Embers",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -64, 0, 0),
		Size = UDim2.fromOffset(180, 58),
	}, 16)
	Art.image(
		"res_embers",
		{ Position = UDim2.fromOffset(10, 11), Size = UDim2.fromOffset(36, 36), Parent = refs.embers }
	)
	refs.embersText = heading(refs.embers, {
		Position = UDim2.fromOffset(50, 8),
		Size = UDim2.fromOffset(80, 42),
		FontFace = Ui.fontBold,
	}, 22)
	local plus = Ui.make("ImageLabel", {
		Position = UDim2.fromOffset(132, 9),
		Size = UDim2.fromOffset(40, 40),
		BackgroundTransparency = 1,
		Parent = refs.embers,
	}) :: ImageLabel
	if not Art.apply(plus, "kit_plus") then
		heading(plus, { Size = UDim2.fromScale(1, 1), Text = "+", FontFace = Ui.fontBold }, 28)
	end
	refs.embers.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("embers")
		end
	end)
	refs.keys = card(canvas, "kit_wood", {
		Name = "Keys",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -252, 0, 0),
		Size = UDim2.fromOffset(110, 58),
	}, 16)
	Art.image("icon_key", { Position = UDim2.fromOffset(10, 11), Size = UDim2.fromOffset(36, 36), Parent = refs.keys })
	refs.keysText = heading(refs.keys, {
		Position = UDim2.fromOffset(50, 8),
		Size = UDim2.fromOffset(52, 42),
		FontFace = Ui.fontBold,
	}, 22)
	refs.keys.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("boxes")
		end
	end)

	-- second row: party, invite a friend, language
	refs.language = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 66),
		Size = UDim2.fromOffset(110, 44),
		TextSize = 15,
		Parent = canvas,
	}, 14)
	refs.invite = Ui.kitButton("blue", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -118, 0, 66),
		Size = UDim2.fromOffset(176, 44),
		TextSize = 15,
		Parent = canvas,
	}, 14)
	fitText(refs.invite, 15, 9)
	refs.party = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -302, 0, 66),
		Size = UDim2.fromOffset(60, 44),
		Text = "🤝",
		TextSize = 18,
		Parent = canvas,
	}, 14)
	slide(refs.embers, 0, -70, 0.08)
	slide(refs.keys, 0, -70, 0.11)
	for i, button in { refs.language, refs.invite, refs.party } do
		slide(button, 0, -80, 0.12 + i * 0.03)
	end
end

local function buildLeft(canvas: Instance)
	refs.left = {}
	for i, spec in LEFT_BUTTONS do
		local button = Ui.kitButton("wood", {
			Name = spec.id,
			Position = UDim2.fromOffset(0, 128 + (i - 1) * 68),
			Size = UDim2.fromOffset(LEFT_W, 60),
			FontFace = Ui.fontTitle,
			TextSize = 22,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			Parent = canvas,
		}, 18)
		fitText(button, 22, 10)
		Art.lead(button, spec.icon, 40, 12)
		refs.left[spec.id] = button
		slide(button, -300, 0, 0.1 + i * 0.05)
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
	local x = CANVAS_W - RIGHT_W
	-- battle pass
	local pass = card(canvas, "kit_wood", {
		Name = "Pass",
		Position = UDim2.fromOffset(x, 128),
		Size = UDim2.fromOffset(RIGHT_W, 128),
	})
	pass.Activated:Connect(function()
		CareerView.open("pass")
	end)
	heading(pass, {
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.fromOffset(186, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
		Name = "Caption",
	}, 21)
	refs.passSeason = heading(pass, {
		Position = UDim2.fromOffset(16, 38),
		Size = UDim2.fromOffset(186, 26),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 19)
	refs.passLevel = Ui.label({
		Position = UDim2.fromOffset(16, 66),
		Size = UDim2.fromOffset(186, 20),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Ui.colors.textDim,
		FontFace = Ui.fontBold,
		TextWrapped = false,
		Parent = pass,
	})
	fitText(refs.passLevel, 15, 8)
	refs.passBar = bar(pass, UDim2.fromOffset(16, 92), UDim2.fromOffset(180, 20))
	Art.image("shop_pass", { Position = UDim2.fromOffset(196, 14), Size = UDim2.fromOffset(96, 96), Parent = pass })
	refs.passCard = pass
	slide(pass, 340, 0, 0.12)

	-- shop
	local shop = card(canvas, "kit_wood", {
		Name = "Shop",
		Position = UDim2.fromOffset(x, 266),
		Size = UDim2.fromOffset(RIGHT_W, 100),
	})
	shop.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("showcase")
		end
	end)
	Art.image("icon_shop", { Position = UDim2.fromOffset(12, 12), Size = UDim2.fromOffset(76, 76), Parent = shop })
	refs.shopTitle = heading(shop, {
		Position = UDim2.fromOffset(98, 12),
		Size = UDim2.fromOffset(190, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 28, 2)
	local ribbon = Ui.panel("kit_ribbon_red", {
		Position = UDim2.fromOffset(98, 54),
		Size = UDim2.fromOffset(180, 32),
		BackgroundColor3 = Color3.fromRGB(170, 50, 40),
		Parent = shop,
	}, 12)
	refs.shopSub = heading(ribbon, {
		Position = UDim2.fromOffset(12, 3),
		Size = UDim2.new(1, -24, 1, -6),
		FontFace = Ui.fontBold,
	}, 15, 1.2)
	slide(shop, 340, 0, 0.18)
	Anim.shine(shop, 4.5, 18)

	-- the event (or a gift that just came)
	refs.eventCard = Ui.kitButton("blue", {
		Name = "Event",
		Position = UDim2.fromOffset(x, 376),
		Size = UDim2.fromOffset(RIGHT_W, 100),
		Visible = false,
		Parent = canvas,
	}, 20)
	Art.image(
		"winter_tower",
		{ Position = UDim2.fromOffset(10, 12), Size = UDim2.fromOffset(76, 76), Parent = refs.eventCard }
	)
	refs.eventText = heading(refs.eventCard, {
		Position = UDim2.fromOffset(92, 10),
		Size = UDim2.new(1, -102, 1, -20),
		TextWrapped = true,
		FontFace = Ui.fontBold,
	}, 17, 1.5)
	refs.eventCard.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("boxes")
		end
	end)
	slide(refs.eventCard, 340, 0, 0.24)

	-- faction sets (stage 8i): a soldier in the set the player wears, turning slowly
	local army = card(canvas, "kit_wood", {
		Name = "Army",
		Position = UDim2.fromOffset(x, 376),
		Size = UDim2.fromOffset(RIGHT_W, 88),
	})
	army.Activated:Connect(function()
		if MatchStore.profile and MatchStore.profile.loaded then
			ShopView.open("army")
		end
	end)
	local view = Ui.make("ViewportFrame", {
		Position = UDim2.fromOffset(10, 6),
		Size = UDim2.fromOffset(76, 76),
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(160, 160, 170),
		LightColor = Color3.fromRGB(255, 244, 225),
		LightDirection = Vector3.new(-0.5, -1, 0.4),
		ZIndex = 2,
		Parent = army,
	}) :: ViewportFrame
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	camera.Parent = view
	view.CurrentCamera = camera
	refs.armyTitle = heading(army, {
		Position = UDim2.fromOffset(94, 10),
		Size = UDim2.fromOffset(196, 34),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 26, 2)
	refs.armySub = heading(army, {
		Position = UDim2.fromOffset(94, 46),
		Size = UDim2.fromOffset(196, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		TextColor3 = Color3.fromRGB(255, 220, 140),
	}, 16, 1.4)
	refs.armyCard = army
	refs.armyView = view
	refs.armyCamera = camera
	pop(army, 0.3) -- not slid: its place moves with the event card
end

-- The soldier on the faction card: rebuilt when the set worn changes, turning slowly.
local armyFigure: Model? = nil
local armyFigureId: string? = nil
local armyFocus = Vector3.new(0, 2.5, 0)
local armyDistance = 14
local function updateArmyCard(profile)
	local looks = profile and profile.looks or {}
	local id = looks.army or "army_classic"
	refs.armyTitle.Text = Lang.t("shop.tab.army")
	refs.armySub.Text = Lang.t("item." .. id)
	if armyFigureId ~= id then
		armyFigureId = id
		if armyFigure then
			armyFigure:Destroy()
		end
		local figure = SquadView.preview("Guard", id, Ui.sideColor(1))
		figure.Parent = refs.armyView
		armyFigure = figure
		-- frame the whole soldier (stage 8j: it stood small and cut at the edge)
		local box, size = figure:GetBoundingBox()
		armyFocus = box.Position
		armyDistance = math.max(size.Y, size.X, size.Z) * 0.62 / math.tan(math.rad(15)) + size.Z
	end
	-- turning to and fro, his face to the player: a full turn showed his thin side
	local yaw = math.sin(os.clock() * 0.7) * 0.7
	local eye = armyFocus
		+ Vector3.new(math.sin(yaw) * armyDistance, armyDistance * 0.18, -math.cos(yaw) * armyDistance)
	refs.armyCamera.CFrame = CFrame.lookAt(eye, armyFocus)
	-- under the event card when one shows
	local at = UDim2.fromOffset(CANVAS_W - RIGHT_W, if refs.eventCard.Visible then 486 else 376)
	if refs.armyCard.Position ~= at then
		refs.armyCard.Position = at
	end
end

local function buildCenter(canvas: Instance)
	-- messages: errors, a present, the party, a match running on the arena
	refs.status = Ui.label({
		Name = "Status",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, 416),
		Size = UDim2.fromOffset(500, 84),
		BackgroundColor3 = Color3.fromRGB(24, 16, 10),
		BackgroundTransparency = 0.35,
		FontFace = Ui.fontBold,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = canvas,
	})
	Ui.corner(12).Parent = refs.status
	Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
		Parent = refs.status,
	})
	fitText(refs.status, 17, 9)
	Ui.outline(refs.status, nil, 1.2)
	-- back to a match after a disconnect
	refs.rejoin = Ui.kitButton("blue", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 362),
		Size = UDim2.fromOffset(320, 54),
		FontFace = Ui.fontTitle,
		TextSize = 22,
		Visible = false,
		Parent = canvas,
	}, 18)
	-- modes: blue for the chosen one, wood for the others
	refs.modes = {}
	local queueModes = ModeConfig.queueOrder
	local chipW, gap = 180, 10
	for i, modeId in queueModes do
		local chip = Ui.kitButton("tab", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, (i - (#queueModes + 1) / 2) * (chipW + gap), 0, 424),
			Size = UDim2.fromOffset(chipW, 46),
			TextSize = 17,
			TextWrapped = false,
			Parent = canvas,
		}, 16)
		Art.lead(chip, Art.mode(modeId), 28, 10)
		fitText(chip, 17, 9)
		chip.Activated:Connect(function()
			local lobby = MatchStore.lobby
			if lobby and lobby.inQueue then
				return -- cancel the search first
			end
			MatchStore.selectedMode = modeId
			MenuScreen.update()
		end)
		refs.modes[modeId] = chip
		pop(chip, 0.25 + i * 0.06)
	end
	refs.play = Ui.kitButton("gold", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 480),
		Size = UDim2.fromOffset(400, 86),
		FontFace = Ui.fontTitle,
		TextSize = 36,
		TextWrapped = false,
		Parent = canvas,
	}, 34)
	fitText(refs.play, 36, 14)
	pop(refs.play, 0.45)
	Anim.pulse(refs.play, 0.035, 1.8)
	Anim.shine(refs.play, 2.6, 30)
end

local function buildPath(canvas: Instance)
	local strip = card(canvas, "kit_wood", {
		Name = "Path",
		Position = UDim2.fromOffset(0, CANVAS_H - PATH_H),
		Size = UDim2.fromOffset(CANVAS_W, PATH_H),
	}, 18)
	strip.Activated:Connect(function()
		CareerView.open("career")
	end)
	slide(strip, 0, 110, 0.2)
	refs.pathTitle = heading(strip, {
		Position = UDim2.fromOffset(22, 10),
		Size = UDim2.fromOffset(240, PATH_H - 20),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 26, 2)
	local x0, x1 = 300, CANVAS_W - 50
	refs.pathBar = bar(strip, UDim2.fromOffset(x0, 26), UDim2.fromOffset(x1 - x0, 12))
	refs.pathBar.caption.Visible = false
	refs.pathNodes = {}
	for i = 1, PATH_NODES do
		local cx = x0 + (x1 - x0) * i / PATH_NODES
		local node = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(cx, 0),
			Size = UDim2.fromOffset(64, PATH_H),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = strip,
		})
		local icon = Ui.make("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 2),
			Size = UDim2.fromOffset(42, 42),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = node,
		}) :: ImageLabel
		local glyph = Ui.label({
			Size = UDim2.fromScale(1, 1),
			TextSize = 26,
			ZIndex = 5,
			Parent = icon,
		})
		local level = Ui.label({
			Position = UDim2.fromOffset(0, 44),
			Size = UDim2.new(1, 0, 0, 18),
			FontFace = Ui.fontBold,
			TextWrapped = false,
			ZIndex = 5,
			Parent = node,
		})
		fitText(level, 14, 8)
		Ui.outline(level, nil, 1.2)
		refs.pathNodes[i] = { icon = icon, glyph = glyph, level = level }
	end
end

-- The search window (concept screen 09): mode plaque, timer, seats, cancel.
local function buildSearch(canvas: Instance)
	local frame = Ui.panel("kit_frame", {
		Name = "Search",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 140),
		Size = UDim2.fromOffset(560, 420),
		Visible = false,
		Parent = canvas,
	}, 40)
	local plaque = Ui.panel("kit_header", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -18),
		Size = UDim2.fromOffset(360, 58),
		ZIndex = 2,
		Parent = frame,
	}, 22)
	refs.sMode = heading(plaque, {
		Position = UDim2.fromOffset(30, 8),
		Size = UDim2.new(1, -60, 1, -16),
		ZIndex = 3,
	}, 24, 2)
	refs.sTitle = heading(frame, {
		Position = UDim2.fromOffset(30, 48),
		Size = UDim2.new(1, -60, 0, 34),
	}, 30, 2)
	refs.sTimer = heading(frame, {
		Position = UDim2.fromOffset(30, 84),
		Size = UDim2.new(1, -60, 0, 46),
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	}, 44, 2.5)
	sGlass = Art.image("icon_hourglass", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, -96, 0, 107),
		Size = UDim2.fromOffset(44, 44),
		ZIndex = 3,
		Parent = frame,
	})
	if sGlass then
		Anim.spin(sGlass, 1.6)
	end
	refs.sPlayers = heading(frame, {
		Position = UDim2.fromOffset(30, 132),
		Size = UDim2.new(1, -60, 0, 24),
		FontFace = Ui.fontBold,
	}, 19)
	refs.sSlots = {}
	for i = 1, 4 do
		local slot = Ui.panel("kit_slot", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 164),
			Size = UDim2.fromOffset(112, 128),
			BackgroundColor3 = Ui.colors.panelLight,
			Parent = frame,
		}, 14)
		local face = portrait(slot, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 8),
			Size = UDim2.fromOffset(82, 82),
		})
		local name = Ui.label({
			Position = UDim2.fromOffset(6, 94),
			Size = UDim2.new(1, -12, 0, 28),
			FontFace = Ui.fontBold,
			TextWrapped = false,
			Parent = slot,
		})
		fitText(name, 15, 8)
		Ui.outline(name, nil, 1.2)
		refs.sSlots[i] = { frame = slot, face = face, name = name }
	end
	refs.sInfo = Ui.label({
		Position = UDim2.fromOffset(30, 296),
		Size = UDim2.new(1, -60, 0, 50),
		TextColor3 = Ui.colors.textDim,
		FontFace = Ui.fontBold,
		Parent = frame,
	})
	fitText(refs.sInfo, 15, 8)
	Ui.outline(refs.sInfo, nil, 1.2)
	for _, label in { refs.sTitle, refs.sPlayers, refs.sInfo } do
		ink(label)
	end
	refs.sCancel = Ui.kitButton("brown", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 352),
		Size = UDim2.fromOffset(280, 52),
		FontFace = Ui.fontTitle,
		TextSize = 21,
		Parent = frame,
	}, 18)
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

-- options: { training: () -> (), needsTraining: () -> boolean }
function MenuScreen.start(options)
	callbacks = options or callbacks
	gui = Ui.screen("FB_Menu", 10, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local backdrop = Ui.make("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Parent = gui,
	})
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
	local sky = Ui.make("Frame", {
		Name = "Embers",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Parent = gui,
	})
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
	-- the canvas fills the screen at any size; phones get a smaller copy of the same layout
	local scale = Ui.make("UIScale", { Parent = canvas }) :: UIScale
	local function fit()
		local size = gui.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		scale.Scale = math.clamp(math.min((size.X - 12) / CANVAS_W, (size.Y - 12) / CANVAS_H), 0.3, 1.6)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	buildProfile(canvas)
	buildTop(canvas)
	buildLeft(canvas)
	buildRight(canvas)
	buildCenter(canvas)
	buildPath(canvas)
	buildSearch(canvas)
	refs.backdrop = backdrop
	refs.panel = canvas

	refs.play.Activated:Connect(function()
		local lobby = MatchStore.lobby
		if lobby and lobby.inQueue then
			request(ClientNet.C2S.CancelQueue)
		elseif callbacks.needsTraining() then
			callbacks.training()
		else
			request(ClientNet.C2S.RequestQueue, { mode = MatchStore.selectedMode })
		end
	end)
	refs.rejoin.Activated:Connect(function()
		request(ClientNet.C2S.RequestRejoin)
	end)
	refs.language.Activated:Connect(function()
		Lang.toggle()
	end)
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
	refs.embersText.Text = embersCount.set(embersNow)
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
		refs.daily.Text = if claim
			then Lang.t("menu.dailyClaim", login.day or 1)
			else Lang.t("menu.dailyDay", login.day or 1)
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
	refs.sTitle.Text = Lang.t(if lobby.teleporting then "menu.foundTitle" else "menu.searchTitle")
		.. (if lobby.teleporting then "" else string.rep(".", math.floor(os.clock() * 2.5) % 4))
	if sGlass then
		sGlass.Visible = not lobby.teleporting
	end
	local clock = if sGlass then "" else "⏱ "
	refs.sPlayers.Text = Lang.t("menu.players", math.min(#names, seats), seats)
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
	local width, gap = 112, 10
	local player = Players.LocalPlayer
	for i, slot in refs.sSlots do
		slot.frame.Visible = i <= shown
		if i <= shown then
			slot.frame.Position = UDim2.new(0.5, (i - (shown + 1) / 2) * (width + gap), 0, 164)
			local name = names[i]
			if name and slotNames[i] ~= name then
				Anim.bump(slot.frame, 0.12)
				Sfx.play("click")
			end
			slotNames[i] = name
			slot.name.Text = name or Lang.t("menu.waiting")
			slot.name.TextColor3 = if name then Ui.colors.text else Ui.colors.textDim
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

function MenuScreen.update()
	local lobby = MatchStore.lobby
	local playing = MatchStore.mySeat() ~= nil and MatchStore.state ~= nil and MatchStore.state.phase == "Running"
	local showingResults = MatchStore.results ~= nil and MatchStore.results.yourSeat ~= nil
	local visible = not playing
		and not showingResults
		and not MatchStore.localMode
		and lobby ~= nil
		and not lobby.inMatch
	gui.Enabled = visible
	if not visible then
		shownBefore = false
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
	room.panel.Visible = inRoom
	refs.panel.Visible = not inRoom
	if inRoom then
		shownBefore = false
		updateRoom(lobby, custom)
		return
	end
	if not shownBefore then
		shownBefore = true
		playIntro()
	end
	local profile = MatchStore.profile
	updateProfile(profile)
	refs.title.Text = Lang.t("game.title")
	refs.passCard.Caption.Text = Lang.t("menu.passCard")
	refs.shopTitle.Text = Lang.t("menu.shopCard")
	refs.shopSub.Text = Lang.t("menu.shopSub")
	refs.pathTitle.Text = Lang.t("menu.path")
	local eventLine = MenuScreen.eventLine()
	refs.eventCard.Visible = eventLine ~= nil
	refs.eventText.Text = eventLine or ""
	updateArmyCard(profile)
	refs.language.Text = Lang.t("menu.language")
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
			then (if custom then Lang.t("custom.join", #custom.members) else Lang.t("mode.custom"))
			elseif spec.id == "training" then Lang.t("menu.training")
			else Lang.t("menu." .. spec.id)
		button.Text = Art.tag(button, spec.glyph) .. text
	end

	local searching = lobby.inQueue or lobby.teleporting
	local selected = if lobby.inQueue and lobby.queueMode then lobby.queueMode else MatchStore.selectedMode
	if not lobby.inQueue then
		searchStartMode = nil
	end
	for modeId, chip in refs.modes do
		local on = modeId == selected
		chip.Visible = not searching
		chip.Text = Lang.t(ModeConfig.get(modeId).nameKey)
		local skin = chip:FindFirstChild("ArtSkin")
		if skin and skin:GetAttribute("Mode") ~= on then
			skin:SetAttribute("Mode", on)
			Art.reskin(skin :: ImageLabel, if on then "kit_tab_on" else "kit_tab_off")
		end
		chip.BackgroundColor3 = if on then Color3.fromRGB(60, 100, 190) else Ui.colors.panelLight
	end
	refs.play.Visible = not searching
	refs.play.Text = Lang.t("menu.play")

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
	local status = table.concat(lines, "\n")
	refs.status.Text = status
	refs.status.Visible = status ~= ""
	-- the messages sit above the rejoin button while it shows
	refs.status.Position = UDim2.new(0.5, 0, 0, if refs.rejoin.Visible then 354 else 416)
end

return MenuScreen
