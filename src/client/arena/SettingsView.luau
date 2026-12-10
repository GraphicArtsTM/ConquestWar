--!strict
-- The settings window (stage 7m): sound and music volume (8a), the event snow and the "classic looks for all"
-- setting. Kept in the profile (C2S.SetSetting), so they follow the player to every server;
-- the volume applies at once, before the server answers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Profile = require(Shared:WaitForChild("Profile"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Sfx = require(Common:WaitForChild("Sfx"))

local ClientNet = require(script.Parent.ClientNet)
local Music = require(script.Parent.Music)
local MatchStore = require(script.Parent.MatchStore)

local SettingsView = {}

local W, H = 380, 310

local gui: ScreenGui
local rows: { [string]: { label: TextLabel, button: TextButton } } = {}
local title: TextLabel
local local_: { [string]: any } = {} -- values changed here, until the profile has them
local busy = false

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

function SettingsView.open()
	if gui then
		gui.Enabled = true
		refresh()
	end
end

function SettingsView.start()
	gui = Ui.screen("FB_Settings", 60, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	local backdrop = Ui.make("TextButton", {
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
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(W, H),
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	}, { Ui.corner(14) :: Instance, Ui.padding(14) :: Instance })
	Art.skin(panel, "ui_window", 24)
	title = Ui.label({
		Size = UDim2.new(1, -40, 0, 30),
		TextSize = 20,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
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
		rows[key] = { label = label, button = button }
	end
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
