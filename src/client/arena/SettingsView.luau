--!strict
-- The settings window (stage 7m): sound and music volume (8a), the event snow and the "classic looks for all"
-- setting. Kept in the profile (C2S.SetSetting), so they follow the player to every server;
-- the volume applies at once, before the server answers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Profile = require(Shared:WaitForChild("Profile"))
local Reports = require(Shared:WaitForChild("Reports"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Anim = require(Common:WaitForChild("Anim"))

local ClientNet = require(script.Parent.ClientNet)
local Music = require(script.Parent.Music)
local MatchStore = require(script.Parent.MatchStore)

local SettingsView = {}

local W, H = 380, 370
local FW, FH = 420, 320 -- the "report a problem" window (stage 8d)

local gui: ScreenGui
local rows: { [string]: { label: TextLabel, button: TextButton, switch: ImageButton? } } = {}
local title: TextLabel
local local_: { [string]: any } = {} -- values changed here, until the profile has them
local busy = false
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
	open: TextButton,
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

-- The value a setting would take next (toggles flip; the volume steps round).
local function nextValue(key: string, current: any): any
	if key == "volume" or key == "music" then
		local i = table.find(Profile.volumeSteps, current) or #Profile.volumeSteps
		return Profile.volumeSteps[i % #Profile.volumeSteps + 1]
	end
	return not current
end

local function refresh()
	if not gui then
		return
	end
	local s = settings()
	Sfx.setVolume(s.volume)
	Music.setVolume(s.music)
	title.Text = "⚙ " .. Lang.t("settings.title")
	for key, row in rows do
		row.label.Text = Lang.t("settings." .. key)
		local value = s[key]
		if key == "volume" or key == "music" then
			local icon = if key == "music" then "🎵 " else "🔊 "
			row.button.Text = (if value > 0 then icon else "🔇 ") .. tostring(value) .. "%"
		else
			row.button.Text = if value then "✓ " .. Lang.t("setting.on") else Lang.t("setting.off")
		end
		row.button.BackgroundColor3 = if value == true or (type(value) == "number" and value > 0)
			then Ui.colors.good
			else Ui.colors.panelLight
		if row.switch then
			Art.apply(row.switch, if value then "kit_toggle_on" else "kit_toggle_off")
		end
	end
	if fb then
		fb.open.Text = "✉ " .. Lang.t("feedback.open")
		fb.title.Text = "✉ " .. Lang.t("feedback.title")
		fb.box.PlaceholderText = Lang.t("feedback.hint")
		fb.bug.Text = "🐞 " .. Lang.t("feedback.bug")
		fb.idea.Text = "💡 " .. Lang.t("feedback.idea")
		fb.bug.BackgroundColor3 = if fbKind == "bug" then Ui.colors.good else Ui.colors.panelLight
		fb.idea.BackgroundColor3 = if fbKind == "idea" then Ui.colors.good else Ui.colors.panelLight
		fb.send.Text = if fbBusy then "…" else Lang.t("feedback.send")
		fb.cancel.Text = Lang.t("feedback.cancel")
	end
end

local function change(key: string)
	if busy then
		return
	end
	local value = nextValue(key, settings()[key])
	local_[key] = value
	busy = true
	refresh()
	ClientNet.request(ClientNet.C2S.SetSetting, { key = key, value = value }, function(reply)
		busy = false
		if not reply.ok then
			local_[key] = nil -- not kept: back to the profile's value
		end
		refresh()
	end)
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
			f.status.Text = Lang.t("err." .. tostring(reply.err or "timeout"))
		end
		refresh()
	end)
end

local function buildFeedback(panel: Frame)
	local open = Ui.button({
		Position = UDim2.fromOffset(0, 44 + 4 * 58 + 6),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 15,
		BackgroundColor3 = Ui.colors.panelLight,
		Parent = panel,
	})
	local frame = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(FW, FH),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		ZIndex = 5,
		Parent = gui,
	}, { Ui.corner(14) :: Instance, Ui.padding(14) :: Instance }) :: Frame
	Art.skin(frame, "kit_wood", 24)
	local title = Ui.label({
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 20,
		FontFace = Ui.fontBold,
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
		open = open,
	}
end

function SettingsView.open()
	if gui then
		if not gui.Enabled then
			local window, shade = gui:FindFirstChild("Window"), gui:FindFirstChild("Shade")
			if window and shade then
				Anim.windowIn(window :: GuiObject, shade :: GuiObject, 0.5) -- stage 8h
			end
		end
		gui.Enabled = true
		refresh()
	end
end

function SettingsView.start()
	gui = Ui.screen("FB_Settings", 60, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	local backdrop = Ui.make("TextButton", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.5,
		AutoButtonColor = false,
		Text = "",
		Parent = gui,
	}) :: TextButton
	backdrop.Activated:Connect(function()
		gui.Enabled = false
	end)
	local panel = Ui.make("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	}, { Ui.corner(14) :: Instance, Ui.padding(14) :: Instance }) :: Frame
	Art.skin(panel, "kit_wood", 24)
	title = Ui.label({
		Size = UDim2.new(1, -40, 0, 30),
		TextSize = 22,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	Ui.titleStyle(title)
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(34, 30),
		Text = "✕",
		TextSize = 16,
		Parent = panel,
	})
	close.Activated:Connect(function()
		gui.Enabled = false
	end)
	for i, key in { "volume", "music", "snow", "classicLooks" } do
		local y = 44 + (i - 1) * 58
		local label = Ui.label({
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, -120, 0, 48),
			TextSize = 14,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = panel,
		})
		local button = Ui.button({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, y + 6),
			Size = UDim2.fromOffset(110, 36),
			TextSize = 15,
			Parent = panel,
		})
		button.Activated:Connect(function()
			change(key)
		end)
		-- on/off settings get the switch picture (stage 8g); the text button stays under it
		-- until the picture has loaded
		local switch: ImageButton? = nil
		if key ~= "volume" and key ~= "music" and Art.has("kit_toggle_on") then
			local s = Ui.make("ImageButton", {
				Name = "Switch",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -8, 0, y + 4),
				Size = UDim2.fromOffset(90, 40),
				BackgroundTransparency = 1,
				ScaleType = Enum.ScaleType.Fit,
				ZIndex = 3,
				Parent = panel,
			}) :: ImageButton
			Art.apply(s, "kit_toggle_off")
			local function loaded()
				if s.IsLoaded then
					button.Visible = false
				end
			end
			s:GetPropertyChangedSignal("IsLoaded"):Connect(loaded)
			loaded()
			s.Activated:Connect(function()
				Sfx.play("click")
				change(key)
			end)
			switch = s
		end
		rows[key] = { label = label, button = button, switch = switch }
	end
	buildFeedback(panel)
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
