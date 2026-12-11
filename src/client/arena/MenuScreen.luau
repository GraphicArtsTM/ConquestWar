--!nonstrict
-- Slice main menu: mode switch ("Every man for himself" / "2 v 2" / "Ranked duel"), big
-- "Find match", "Training", "Custom game", the search with everyone found so far, cancel,
-- return to a match after a disconnect, language switch. The first "Find match" of a session
-- starts the short training first. In the online beta this moves to the Lobby place.
--
-- Custom game room: the host picks the map, the format, the length, the bot level and two
-- options; the others see the same settings. "Start" fills empty places with bots.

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
local ArtConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ArtConfig"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)
local ShopView = require(script.Parent.ShopView)
local SettingsView = require(script.Parent.SettingsView)
local PartyView = require(script.Parent.PartyView)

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

local STRIP_H = 58 -- the profile strip above the menu
local PANEL_H = 396 + STRIP_H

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
	Art.skin(panel, "ui_window", 24)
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
	-- and keeps its proportions; the panel stands over the calm right part.
	if Art.enabled and ArtConfig.backgrounds.menu then
		backdrop.BackgroundTransparency = 1
		Ui.make("ImageLabel", {
			Name = "Picture",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.new(0, 0, 0),
			Image = Art.url(ArtConfig.backgrounds.menu),
			ScaleType = Enum.ScaleType.Crop,
			Parent = backdrop,
		})
	end
	local panel = Ui.make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(440, PANEL_H),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(18) })
	Ui.make("UISizeConstraint", { MaxSize = Vector2.new(440, PANEL_H), Parent = panel })
	Art.skin(panel, "ui_window", 26)
	fitScale(panel, 440, PANEL_H)
	-- Level, experience and Embers on top; the menu itself below.
	refs.profile = CareerView.strip(panel, function()
		CareerView.open("career")
	end, function()
		ShopView.open("showcase")
	end)
	local body = Ui.make("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(0, STRIP_H),
		Size = UDim2.new(1, 0, 1, -STRIP_H),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	refs.title = Ui.label({
		Size = UDim2.new(1, 0, 0, 40),
		FontFace = Ui.fontBold,
		TextSize = 32,
		Parent = body,
	})
	refs.banners = Ui.label({
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 20,
		RichText = true,
		Text = string.format(
			'<font color="#%s">%s</font>  <font color="#%s">%s</font>  <font color="#%s">%s</font>  <font color="#%s">%s</font>',
			Ui.sideColor(1):ToHex(),
			Ui.sideSymbol(1),
			Ui.sideColor(2):ToHex(),
			Ui.sideSymbol(2),
			Ui.sideColor(3):ToHex(),
			Ui.sideSymbol(3),
			Ui.sideColor(4):ToHex(),
			Ui.sideSymbol(4)
		),
		Parent = body,
	})
	-- the four side emblems as pictures in place of the coloured signs
	if Art.has("side_1") then
		refs.banners.Text = ""
		local row = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 38),
			Size = UDim2.fromOffset(4 * 28 + 3 * 8, 28),
			BackgroundTransparency = 1,
			Parent = body,
		}, {
			Ui.make("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		for side = 1, 4 do
			Art.image(Art.side(side), { Size = UDim2.fromOffset(28, 28), LayoutOrder = side, Parent = row })
		end
	end
	refs.subtitle = Ui.label({
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 42),
		TextSize = 15,
		TextScaled = true, -- the rules line is long: shrink it to fit (at most 15 px)
		TextWrapped = true,
		TextColor3 = Ui.colors.textDim,
		Parent = body,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = refs.subtitle })
	-- The event line (stage 7r): a teaser before it starts, then the time left and the trail
	-- points; opens the shop's boxes (the event box and the trail).
	refs.event = Ui.button({
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 20),
		TextSize = 14,
		BackgroundColor3 = Color3.fromRGB(60, 90, 140),
		Visible = false,
		Parent = body,
	})
	-- the line grew with the shared goal (stage 7u): it shrinks to fit rather than cut off
	refs.event.TextScaled = true
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = refs.event })
	refs.event.Activated:Connect(function()
		ShopView.open("boxes")
	end)
	-- Mode switch: one chip per queueable mode.
	refs.modes = {}
	local queueModes = ModeConfig.queueOrder
	for i, modeId in queueModes do
		local chip = Ui.button({
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, (i - (#queueModes + 1) / 2) * 134, 0, 112),
			Size = UDim2.fromOffset(128, 34),
			TextSize = 15,
			Parent = body,
		})
		if Art.lead(chip, Art.mode(modeId), 24, 4) then
			chip.TextScaled = true
			Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = chip })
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
	refs.play = Ui.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 156),
		Size = UDim2.fromOffset(260, 72),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 28,
		Parent = body,
	})
	refs.training = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(0.5, -4, 0, 236),
		Size = UDim2.fromOffset(176, 48),
		BackgroundColor3 = Ui.colors.panelLight,
		TextSize = 17,
		Parent = body,
	})
	refs.custom = Ui.button({
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.new(0.5, 4, 0, 236),
		Size = UDim2.fromOffset(176, 48),
		BackgroundColor3 = Ui.colors.panelLight,
		TextSize = 17,
		Parent = body,
	})
	for button, key in { [refs.training] = "mode_training", [refs.custom] = "mode_custom" } do
		Art.lead(button, key, 30, 8)
	end
	refs.status = Ui.label({
		Position = UDim2.fromOffset(0, 288),
		-- down to the bottom row of buttons: a search can show four lines (stage 8e)
		Size = UDim2.new(1, 0, 0, 66),
		TextSize = 15,
		TextScaled = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = body,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = refs.status })
	-- Takes the place of "Training" while a return to the match is possible.
	refs.rejoin = Ui.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 236),
		Size = UDim2.fromOffset(260, 48),
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Visible = false,
		Parent = body,
	})
	refs.language = Ui.button({
		Position = UDim2.new(0, 0, 1, -36),
		Size = UDim2.fromOffset(110, 36),
		TextSize = 14,
		Parent = body,
	})
	-- Invite a friend (stage 7f): Roblox's own invite window; the invite carries the inviter's
	-- id, and both get a Royal key when the friend reaches level 5.
	refs.invite = Ui.button({
		Position = UDim2.new(0, 116, 1, -36),
		Size = UDim2.fromOffset(170, 36),
		TextSize = 14,
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Parent = body,
	})
	-- Settings (stage 7m): sound, snow, classic looks
	refs.settings = Ui.button({
		Position = UDim2.new(0, 292, 1, -36),
		Size = UDim2.fromOffset(44, 36),
		Text = "⚙",
		TextSize = 18,
		Parent = body,
	})
	-- Party (stage 7o): play together with a friend on this server
	refs.party = Ui.button({
		Position = UDim2.new(0, 342, 1, -36),
		Size = UDim2.fromOffset(56, 36),
		Text = "🤝",
		TextSize = 18,
		BackgroundColor3 = Color3.fromRGB(120, 90, 160),
		Parent = body,
	})
	refs.backdrop = backdrop
	refs.panel = panel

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
	refs.training.Activated:Connect(function()
		local lobby = MatchStore.lobby
		if lobby and lobby.inQueue then
			request(ClientNet.C2S.CancelQueue)
		end
		callbacks.training()
	end)
	refs.custom.Activated:Connect(function()
		request(ClientNet.C2S.CustomOpen)
	end)
	refs.rejoin.Activated:Connect(function()
		request(ClientNet.C2S.RequestRejoin)
	end)
	refs.language.Activated:Connect(function()
		Lang.toggle()
	end)
	refs.settings.Activated:Connect(function()
		SettingsView.open()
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
		updateRoom(lobby, custom)
		return
	end
	refs.profile.update(MatchStore.profile)
	refs.title.Text = Lang.t("game.title")
	refs.subtitle.Text = Lang.t("menu.hint")
	local eventLine = MenuScreen.eventLine()
	refs.event.Visible = eventLine ~= nil
	refs.event.Text = eventLine or ""
	-- the rules line moves below the event line while it shows
	refs.subtitle.Position = UDim2.fromOffset(0, if eventLine then 88 else 66)
	refs.subtitle.Size = UDim2.new(1, 0, 0, if eventLine then 22 else 42)
	refs.language.Text = Lang.t("menu.language")
	if not inviting then
		local invite = (MatchStore.profile or {}).invite
		refs.invite.Text = "👥 "
			.. Lang.t("menu.invite")
			.. (if invite and (invite.friends or 0) > 0 then " " .. invite.friends .. "/" .. invite.max else "")
	end
	refs.play.Text = if lobby.inQueue then Lang.t("menu.cancel") else Lang.t("menu.play")
	refs.play.BackgroundColor3 = if lobby.inQueue then Color3.fromRGB(150, 70, 60) else Color3.fromRGB(70, 150, 80)
	local selected = if lobby.inQueue and lobby.queueMode then lobby.queueMode else MatchStore.selectedMode
	for modeId, chip in refs.modes do
		local on = modeId == selected
		chip.Text = Lang.t(ModeConfig.get(modeId).nameKey)
		chip.BackgroundColor3 = if on then Color3.fromRGB(200, 150, 60) else Ui.colors.panelLight
		chip.AutoButtonColor = not lobby.inQueue
	end
	local status = ""
	if not lobby.inQueue then
		searchStartMode = nil
	end
	refs.play.Visible = not lobby.teleporting
	if lobby.teleporting then
		-- the lineup is complete: on the way to (or gathering on) the arena
		status = Lang.t("menu.teleporting")
		if #lobby.queuedNames > 0 then
			status ..= "\n" .. table.concat(lobby.queuedNames, ", ")
		end
	elseif lobby.inQueue then
		-- Everyone found so far, people and bots alike, as they arrive.
		local names = table.concat(lobby.queuedNames, ", ")
		local seats = ModeConfig.get(selected).seats
		status = Lang.t("menu.found", #lobby.queuedNames, seats, names)
		if selected == "ranked_duel" and #lobby.queuedNames < seats then
			status = Lang.t("menu.waitOpponent")
		end
		local search = lobby.search
		if search then
			-- stage 8e: the clock runs here between two lobby states
			if searchStartMode ~= selected then
				searchStartMode = selected
				searchStart = os.clock() - (search.waited or 0)
			end
			status ..= "\n⏱ " .. Lang.formatTime(os.clock() - searchStart)
			if ModeConfig.get(selected).ranked then
				local count = math.max(1, search.searching or 1)
				status ..= " · " .. if (search.window or 0) < 0
					then Lang.t("menu.searchAny", count)
					else Lang.t("menu.searchWindow", count, search.window or 0)
				if search.botsIn then
					status ..= "\n" .. Lang.t("menu.botsIn", Lang.formatTime(search.botsIn))
				end
			end
		end
		if matchRunning then
			status ..= "\n" .. Lang.t("menu.matchRunning")
		end
	elseif matchRunning then
		status = Lang.t("menu.matchRunning")
	end
	-- the party (stage 7o): who plays together, and who starts the search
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
		status = line .. (if status ~= "" then "\n" .. status else "")
	end
	refs.party.Visible = party ~= nil -- lobby servers only
	refs.party.Text = if party and party.members and #party.members > 1 then "🤝2" else "🤝"
	if lastError then
		status = lastError .. (if status ~= "" then "\n" .. status else "")
	end
	if noticeText and os.clock() < noticeUntil then
		status = noticeText .. (if status ~= "" then "\n" .. status else "")
	else
		noticeText = nil
	end
	refs.status.Text = status
	refs.rejoin.Visible = lobby.canRejoin == true
	refs.rejoin.Text = Lang.t("menu.rejoin")
	refs.training.Visible = not refs.rejoin.Visible
	refs.training.Text = Art.tag(refs.training, "🎓") .. Lang.t("menu.training")
	refs.custom.Visible = not refs.rejoin.Visible
	-- Someone is gathering a custom game: the button joins it.
	refs.custom.Text = Art.tag(refs.custom, "⚙")
		.. (if custom then Lang.t("custom.join", #custom.members) else Lang.t("mode.custom"))
end

return MenuScreen
