--!strict
-- The settings window (stage 7m): sound and music volume (8a), the event snow and the "classic looks for all"
-- setting. Kept in the profile (C2S.SetSetting), so they follow the player to every server;
-- the volume applies at once, before the server answers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Profile = require(Shared:WaitForChild("Profile"))
local Reports = require(Shared:WaitForChild("Reports"))
local ArtConfig = require(Shared:WaitForChild("ArtConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Page = require(Common:WaitForChild("Page"))

local ClientNet = require(script.Parent.ClientNet)
local Music = require(script.Parent.Music)
local MatchStore = require(script.Parent.MatchStore)

local SettingsView = {}

local FW, FH = 420, 320 -- the "report a problem" window (stage 8d)
local TABS = { "graphics", "sound", "controls" }
local DEFAULTS: { [string]: any } = { volume = 75, music = 50, snow = true, classicLooks = false }
-- what the keys do in a match (InputController), shown on the "Controls" tab
local CONTROLS = {
	{ "controls.keyLmb", "controls.select" },
	{ "controls.keyRmb", "controls.order" },
	{ "1", "controls.all" },
	{ "2–5", "controls.types" },
	{ "Ctrl+1–5", "controls.saveGroup" },
	{ "Shift", "controls.queue" },
	{ "F", "controls.follow" },
	{ "X", "controls.hold" },
	{ "R", "controls.returnBase" },
	{ "B", "controls.build" },
	{ "H", "controls.townHall" },
	{ "Q", "controls.hero" },
	{ "G", "controls.alert" },
	{ "M", "controls.map" },
	{ "controls.keySpace", "controls.camera" },
	{ "Tab", "controls.board" },
	{ "T", "controls.phrases" },
	{ "V", "controls.signals" },
}

local gui: ScreenGui
local page: any
local tab = "graphics"
local panes: { [string]: Frame } = {}
local rows: {
	[string]: {
		label: TextLabel,
		hint: TextLabel?,
		value: TextLabel,
		switch: ImageButton?,
		button: TextButton?,
	},
} =
	{}
local bar: { defaults: TextButton, report: TextButton, done: TextButton }? = nil
local captions: { TextLabel } = {}
local controlRows: { { key: TextLabel, action: TextLabel, spec: { string } } } = {}
local local_: { [string]: any } = {} -- values changed here, until the profile has them
-- "report a problem" (stage 8d)
local fb: {
	frame: Frame,
	title: TextLabel,
	box: TextBox,
	bug: TextButton,
	idea: TextButton,
	send: TextButton,
	cancel: TextButton,
	status: TextLabel,
}? =
	nil
local fbKind = "bug"
local fbBusy = false

local function settings(): { [string]: any }
	local s = table.clone(((MatchStore.profile or {}).settings or {}) :: { [string]: any })
	for k, v in local_ do
		s[k] = v
	end
	if s.volume == nil then
		s.volume = 75
	end
	if s.music == nil then
		s.music = 50
	end
	if s.snow == nil then
		s.snow = true
	end
	return s
end

-- The value a setting would take next (toggles flip; the volume steps up or down, dir = 1 or -1).
local function nextValue(key: string, current: any, dir: number?): any
	if key == "volume" or key == "music" then
		local steps = Profile.volumeSteps
		local i = table.find(steps, current) or #steps
		return steps[math.clamp(i + (dir or 1), 1, #steps)]
	end
	return not current
end

local function isVolume(key: string): boolean
	return key == "volume" or key == "music"
end

local function refresh()
	if not gui then
		return
	end
	local s = settings()
	Sfx.setVolume(s.volume)
	Music.setVolume(s.music)
	page.title.Text = Lang.t("settings.title")
	page.retext()
	page.setTab(tab)
	for id, pane in panes do
		pane.Visible = id == tab
	end
	for key, row in rows do
		row.label.Text = Page.plain(Lang.t("settings." .. key .. "Short"))
		if row.hint then
			row.hint.Text = Lang.t("settings." .. key .. "Hint")
		end
		local value = s[key]
		if key == "language" then
			row.value.Text = if Lang.current == "ru" then "Русский" else "English"
		elseif isVolume(key) then
			row.value.Text = if value > 0 then tostring(value) .. "%" else Lang.t("settings.mute")
		else
			row.value.Text = Lang.t(if value then "setting.on" else "setting.off") .. "."
			if row.switch then
				Art.apply(row.switch, if value then "kit_toggle_on" else "kit_toggle_off")
			end
			if row.button then
				row.button.Text = Lang.t(if value then "setting.on" else "setting.off")
			end
		end
	end
	for _, row in controlRows do
		local key = row.spec[1]
		row.key.Text = if string.find(key, "^controls%.") then Lang.t(key) else key
		row.action.Text = Lang.t(row.spec[2])
	end
	if bar then
		bar.defaults.Text = Lang.t("settings.defaults")
		bar.report.Text = Lang.t("feedback.open")
		bar.done.Text = Lang.t("settings.done")
	end
	for _, caption in captions do
		caption.Text = Lang.t("settings.preview")
	end
	if fb then
		fb.title.Text = Lang.t("feedback.title")
		fb.box.PlaceholderText = Lang.t("feedback.hint")
		fb.bug.Text = Lang.t("feedback.bug")
		fb.idea.Text = Lang.t("feedback.idea")
		fb.bug.BackgroundColor3 = if fbKind == "bug" then Ui.colors.good else Ui.colors.panelLight
		fb.idea.BackgroundColor3 = if fbKind == "idea" then Ui.colors.good else Ui.colors.panelLight
		fb.send.Text = if fbBusy then "…" else Lang.t("feedback.send")
		fb.cancel.Text = Lang.t("feedback.cancel")
	end
end

-- Sets one setting: shown at once, kept by the server (a refused value goes back).
local pending: { [string]: boolean } = {}
local function set(key: string, value: any)
	if pending[key] or settings()[key] == value then
		return
	end
	local_[key] = value
	pending[key] = true
	refresh()
	ClientNet.request(ClientNet.C2S.SetSetting, { key = key, value = value }, function(reply)
		pending[key] = nil
		if not reply.ok then
			local_[key] = nil -- not kept: back to the profile's value
		end
		refresh()
	end)
end

local function change(key: string, dir: number?)
	set(key, nextValue(key, settings()[key], dir))
end

local function sendFeedback()
	local f = fb
	if not f or fbBusy then
		return
	end
	fbBusy = true
	f.status.Text = ""
	refresh()
	ClientNet.request(ClientNet.C2S.Feedback, { text = f.box.Text, kind = fbKind }, function(reply)
		fbBusy = false
		if reply.ok then
			f.box.Text = ""
			f.status.TextColor3 = Ui.colors.good
			f.status.Text = "✔ " .. Lang.t("feedback.sent")
			Sfx.play("reward")
		else
			f.status.TextColor3 = Ui.colors.bad
			f.status.Text = Lang.err(reply.err or "timeout")
		end
		refresh()
	end)
end

local function buildFeedback(parent: Instance, open: TextButton)
	local frame = Ui.make("Frame", {
		Name = "Feedback",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(FW, FH),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, { Ui.corner(14) :: Instance, Ui.padding(14) :: Instance }) :: Frame
	Ui.zoomText(frame, Ui.make("UIScale", { Scale = 1.4, Parent = frame }) :: UIScale)
	Art.skin(frame, "kit_wood", 24)
	local title = Ui.label({
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 20,
		FontFace = Page.fontHeavy,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = frame,
	})
	Ui.titleStyle(title)
	local function chip(x: number): TextButton
		return Ui.button({
			Position = UDim2.new(x, if x > 0 then 3 else 0, 0, 36),
			Size = UDim2.new(0.5, -3, 0, 34),
			TextSize = 15,
			Parent = frame,
		})
	end
	local bug, idea = chip(0), chip(0.5)
	local box = Ui.make("TextBox", {
		Position = UDim2.fromOffset(0, 78),
		Size = UDim2.new(1, 0, 0, 132),
		BackgroundColor3 = Ui.colors.panelLight,
		TextColor3 = Ui.colors.text,
		PlaceholderColor3 = Ui.colors.textDim,
		FontFace = Ui.font,
		TextSize = 15,
		Text = "",
		ClearTextOnFocus = false,
		MultiLine = true,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = frame,
	}, { Ui.corner(8) :: Instance, Ui.padding(8) :: Instance }) :: TextBox
	local status = Ui.label({
		Position = UDim2.fromOffset(0, 214),
		Size = UDim2.new(1, 0, 0, 22),
		TextSize = 13,
		TextWrapped = true,
		Parent = frame,
	})
	local send = Ui.button({
		Position = UDim2.new(0.5, 3, 1, -42),
		Size = UDim2.new(0.5, -3, 0, 42),
		TextSize = 17,
		BackgroundColor3 = Ui.colors.good,
		Parent = frame,
	})
	local cancel = Ui.button({
		Position = UDim2.new(0, 0, 1, -42),
		Size = UDim2.new(0.5, -3, 0, 42),
		TextSize = 17,
		BackgroundColor3 = Ui.colors.panelLight,
		Parent = frame,
	})
	box:GetPropertyChangedSignal("Text"):Connect(function()
		if #box.Text > Reports.maxFeedbackText then
			box.Text = Reports.cut(box.Text, Reports.maxFeedbackText)
		end
	end)
	bug.Activated:Connect(function()
		fbKind = "bug"
		refresh()
	end)
	idea.Activated:Connect(function()
		fbKind = "idea"
		refresh()
	end)
	send.Activated:Connect(sendFeedback)
	cancel.Activated:Connect(function()
		frame.Visible = false
	end)
	open.Activated:Connect(function()
		status.Text = ""
		frame.Visible = true
	end)
	fb = {
		frame = frame,
		title = title,
		box = box,
		bug = bug,
		idea = idea,
		send = send,
		cancel = cancel,
		status = status,
	}
end

-- One row of the parchment list: a name (and a hint under it) on the left, a control on the right.
local ROW_H = 120
local function rowFrame(parent: Instance, i: number, n: number): Frame
	local row = Ui.make("Frame", {
		Name = "Row" .. i,
		Position = UDim2.fromOffset(40, 30 + (i - 1) * ROW_H),
		Size = UDim2.new(1, -80, 0, ROW_H),
		BackgroundTransparency = 1,
		Parent = parent,
	}) :: Frame
	if i < n then
		Ui.make("Frame", {
			Name = "Line",
			Position = UDim2.new(0, 0, 1, -1),
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = Color3.fromRGB(120, 84, 48),
			BackgroundTransparency = 0.6,
			BorderSizePixel = 0,
			Parent = row,
		})
	end
	return row
end

local function rowLabels(row: Frame, key: string, hint: boolean): (TextLabel, TextLabel?)
	local label = Page.ink(row, {
		Position = UDim2.fromOffset(0, if hint then 18 else (ROW_H - 44) / 2),
		Size = UDim2.new(0, 400, 0, 44),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 32)
	local note: TextLabel? = nil
	if hint then
		note = Ui.label({
			Position = UDim2.fromOffset(0, 64),
			Size = UDim2.fromOffset(410, 40),
			TextSize = 17,
			FontFace = Ui.fontBold,
			TextColor3 = Color3.fromRGB(110, 78, 46),
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = row,
		})
	end
	rows[key] = { label = label, hint = note, value = label }
	return label, note
end

-- A blue "< 75% >" stepper (concept 10).
local function stepper(row: Frame, key: string)
	rowLabels(row, key, false)
	local box = Ui.panel("kit_panel_blue", {
		Name = "Stepper",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -20, 0.5, 0),
		Size = UDim2.fromOffset(330, 66),
		Parent = row,
	}, 22)
	local value = Page.heading(box, {
		Position = UDim2.fromOffset(70, 8),
		Size = UDim2.new(1, -140, 1, -16),
	}, 32)
	for _, dir in { -1, 1 } do
		local arrow = Ui.make("TextButton", {
			Name = if dir < 0 then "Less" else "More",
			AnchorPoint = Vector2.new(if dir < 0 then 0 else 1, 0.5),
			Position = UDim2.new(if dir < 0 then 0 else 1, if dir < 0 then 8 else -8, 0.5, 0),
			Size = UDim2.fromOffset(58, 54),
			BackgroundTransparency = 1,
			Text = if dir < 0 then "<" else ">",
			TextColor3 = Ui.colors.accent,
			FontFace = Page.fontBlack,
			TextSize = 40,
			Parent = box,
		}) :: TextButton
		Ui.outline(arrow, Color3.fromRGB(40, 24, 10), 2)
		arrow.Activated:Connect(function()
			Sfx.play("click")
			if key == "language" then
				Lang.toggle()
			else
				change(key, dir)
			end
		end)
	end
	rows[key].value = value
end

-- A switch with "On." / "Off." beside it (concept 10).
local function toggle(row: Frame, key: string)
	rowLabels(row, key, true)
	local value = Page.ink(row, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -20, 0.5, 0),
		Size = UDim2.fromOffset(130, 50),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 30)
	rows[key].value = value
	if Art.has("kit_toggle_on") then
		local switch = Ui.make("ImageButton", {
			Name = "Switch",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -166, 0.5, 0),
			Size = UDim2.fromOffset(164, 74),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			Parent = row,
		}) :: ImageButton
		Art.apply(switch, "kit_toggle_off")
		switch.Activated:Connect(function()
			Sfx.play("click")
			change(key)
		end)
		rows[key].switch = switch
	else
		local button = Ui.kitButton("blue", {
			Name = "Switch",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -166, 0.5, 0),
			Size = UDim2.fromOffset(150, 56),
			FontFace = Page.fontHeavy,
			TextSize = 24,
			Parent = row,
		})
		button.Activated:Connect(function()
			change(key)
		end)
		rows[key].button = button
	end
end

-- The picture panel on the right of the "Graphics" and "Sound" tabs.
local function previewPanel(parent: Instance): TextLabel
	local panel = Page.panel(parent, "wood", {
		Name = "Preview",
		Position = UDim2.fromOffset(842, 0),
		Size = UDim2.fromOffset(398, 462),
	})
	local strip = Ui.panel("kit_btn_wood", {
		Name = "Strip",
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.new(1, -24, 0, 60),
		Parent = panel,
	}, 16)
	local caption = Page.heading(strip, {
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 1, -12),
	}, 30)
	local picture = Ui.make("ImageLabel", {
		Name = "Picture",
		Position = UDim2.fromOffset(14, 82),
		Size = UDim2.new(1, -28, 1, -96),
		BackgroundColor3 = Color3.fromRGB(70, 110, 150),
		ScaleType = Enum.ScaleType.Crop,
		Image = if Art.enabled and ArtConfig.backgrounds.menu then Art.url(ArtConfig.backgrounds.menu) else "",
		Parent = panel,
	}, { Ui.corner(10) :: Instance }) :: ImageLabel
	Ui.stroke(Ui.colors.accent, 3, 0.1).Parent = picture
	return caption
end

local function buildList(parent: Instance, keys: { string }, kinds: { [string]: string })
	local sheet = Page.panel(parent, "parch", {
		Name = "List",
		Size = UDim2.fromOffset(830, 462),
	})
	for i, key in keys do
		local row = rowFrame(sheet, i, #keys)
		if kinds[key] == "step" then
			stepper(row, key)
		else
			toggle(row, key)
		end
	end
end

local function buildControls(parent: Instance)
	local sheet = Page.panel(parent, "parch", {
		Name = "Controls",
		Size = UDim2.fromOffset(1240, 462),
	})
	local perColumn = math.ceil(#CONTROLS / 2)
	for i, spec in CONTROLS do
		local column = if i <= perColumn then 0 else 1
		local line = (i - 1) % perColumn
		local cell = Ui.make("Frame", {
			Name = "Key" .. i,
			Position = UDim2.fromOffset(40 + column * 600, 26 + line * 47),
			Size = UDim2.fromOffset(560, 42),
			BackgroundTransparency = 1,
			Parent = sheet,
		})
		local plate = Ui.panel("kit_btn_light", {
			Name = "Plate",
			Size = UDim2.fromOffset(150, 40),
			Parent = cell,
		}, 12)
		local key = Page.heading(plate, {
			Position = UDim2.fromOffset(8, 4),
			Size = UDim2.new(1, -16, 1, -8),
		}, 22)
		local action = Page.ink(cell, {
			Position = UDim2.fromOffset(166, 0),
			Size = UDim2.new(1, -166, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Left,
		}, 22)
		table.insert(controlRows, { key = key, action = action, spec = spec })
	end
end

local function resetDefaults()
	for key, value in DEFAULTS do
		set(key, value)
	end
end

function SettingsView.open(which: string?)
	if gui then
		if which and table.find(TABS, which) then
			tab = which
		end
		page.show()
		refresh()
	end
end

-- Whether the settings page is open (stage 9q: the community window waits for it).
function SettingsView.isOpen(): boolean
	return page ~= nil and page.gui ~= nil and page.gui.Enabled
end

function SettingsView.start()
	page = Page.new({
		name = "FB_Settings",
		order = 60,
		parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		title = Lang.t("settings.title"),
		tabs = TABS,
		tabText = function(id: string): string
			return Lang.t("settings.tab." .. id)
		end,
		onTab = function(id: string)
			tab = id
			refresh()
		end,
		onBack = function()
			gui.Enabled = false
		end,
		picture = "menu",
	})
	gui = page.gui
	gui.Enabled = false
	for _, id in TABS do
		panes[id] = Ui.make("Frame", {
			Name = id,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = page.content,
		}) :: Frame
	end
	local function inner(pane: Frame): Frame
		return Ui.make("Frame", {
			Name = "Inner",
			Size = UDim2.new(1, 0, 0, 462),
			BackgroundTransparency = 1,
			Parent = pane,
		}) :: Frame
	end
	local graphics = inner(panes.graphics)
	buildList(graphics, { "language", "snow", "classicLooks" }, { language = "step" })
	table.insert(captions, previewPanel(graphics))
	local sound = inner(panes.sound)
	buildList(sound, { "volume", "music" }, { volume = "step", music = "step" })
	table.insert(captions, previewPanel(sound))
	buildControls(inner(panes.controls))
	-- the bottom bar: defaults, "report a problem", done
	local strip = Page.panel(page.content, "wood", {
		Name = "Bar",
		Position = UDim2.fromOffset(0, 474),
		Size = UDim2.new(1, 0, 0, 86),
	})
	local function barButton(kind: string, x: number, anchor: number, width: number): TextButton
		local button = Ui.kitButton(kind, {
			AnchorPoint = Vector2.new(anchor, 0.5),
			Position = UDim2.new(x, if anchor == 0 then 26 elseif anchor == 1 then -26 else 0, 0.5, 0),
			Size = UDim2.fromOffset(width, 58),
			FontFace = Page.fontHeavy,
			TextSize = 26,
			Parent = strip,
		})
		return button
	end
	local defaults = barButton("brown", 0, 0, 340)
	local report = barButton("wood", 0.5, 0.5, 420)
	local done = barButton("gold", 1, 1, 340)
	report.TextSize = 22
	defaults.Activated:Connect(resetDefaults)
	done.Activated:Connect(function()
		gui.Enabled = false
	end)
	bar = { defaults = defaults, report = report, done = done }
	buildFeedback(page.root, report)
	MatchStore.profileChanged:connect(function()
		-- the profile caught up with what was changed here
		local saved = (MatchStore.profile or {}).settings or {}
		for k, v in local_ do
			if saved[k] == v then
				local_[k] = nil
			end
		end
		refresh()
	end)
	Lang.changed:connect(refresh)
	refresh()
end

-- The current value of a setting (with the changes not yet saved).
function SettingsView.get(key: string): any
	return settings()[key]
end

return SettingsView
