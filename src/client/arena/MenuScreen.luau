--!nonstrict
-- Slice main menu: mode switch ("Every man for himself" / "2 v 2"), big "Find match",
-- "Training", the search with everyone found so far, cancel, return to a match after a
-- disconnect, language switch. The first "Find match" of a session starts the short training
-- first. In the online beta this moves to the Lobby place.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ModeConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ModeConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)

local MenuScreen = {}

local gui: ScreenGui
local refs = {}
local busy = false
local callbacks = {
	training = function() end,
	needsTraining = function(): boolean
		return false
	end,
}

local function request(name: string, payload: { [string]: any }?)
	if busy then
		return
	end
	busy = true
	ClientNet.request(name, payload or {}, function()
		busy = false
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
	local panel = Ui.make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(440, 396),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(18) })
	Ui.make("UISizeConstraint", { MaxSize = Vector2.new(440, 396), Parent = panel })
	refs.title = Ui.label({
		Size = UDim2.new(1, 0, 0, 40),
		FontFace = Ui.fontBold,
		TextSize = 32,
		Parent = panel,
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
		Parent = panel,
	})
	refs.subtitle = Ui.label({
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 42),
		TextSize = 15,
		TextScaled = true, -- the rules line is long: shrink it to fit (at most 15 px)
		TextWrapped = true,
		TextColor3 = Ui.colors.textDim,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = refs.subtitle })
	-- Mode switch: one chip per queueable mode.
	refs.modes = {}
	local queueModes = ModeConfig.queueOrder
	for i, modeId in queueModes do
		local chip = Ui.button({
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, (i - (#queueModes + 1) / 2) * 134, 0, 112),
			Size = UDim2.fromOffset(128, 34),
			TextSize = 15,
			Parent = panel,
		})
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
		Parent = panel,
	})
	refs.training = Ui.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 236),
		Size = UDim2.fromOffset(260, 48),
		BackgroundColor3 = Ui.colors.panelLight,
		TextSize = 18,
		Parent = panel,
	})
	refs.status = Ui.label({
		Position = UDim2.fromOffset(0, 288),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 15,
		Parent = panel,
	})
	-- Takes the place of "Training" while a return to the match is possible.
	refs.rejoin = Ui.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 236),
		Size = UDim2.fromOffset(260, 48),
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Visible = false,
		Parent = panel,
	})
	refs.language = Ui.button({
		Position = UDim2.new(0, 0, 1, -36),
		Size = UDim2.fromOffset(110, 36),
		TextSize = 14,
		Parent = panel,
	})
	refs.slice = Ui.label({
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, 0),
		Size = UDim2.new(1, -120, 0, 30),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = panel,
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
	refs.rejoin.Activated:Connect(function()
		request(ClientNet.C2S.RequestRejoin)
	end)
	refs.language.Activated:Connect(function()
		Lang.toggle()
	end)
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
		return
	end
	local matchRunning = lobby.phase == "Running" or lobby.phase == "Countdown"
	refs.backdrop.BackgroundTransparency = if matchRunning then 0.8 else 0.45
	refs.title.Text = Lang.t("game.title")
	refs.subtitle.Text = Lang.t("menu.hint")
	refs.language.Text = Lang.t("menu.language")
	refs.slice.Text = Lang.t("menu.slice")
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
	if lobby.inQueue then
		-- Everyone found so far, people and bots alike, as they arrive.
		local names = table.concat(lobby.queuedNames, ", ")
		status = Lang.t("menu.found", #lobby.queuedNames, names)
		if matchRunning then
			status ..= "\n" .. Lang.t("menu.matchRunning")
		end
	elseif matchRunning then
		status = Lang.t("menu.matchRunning")
	end
	refs.status.Text = status
	refs.rejoin.Visible = lobby.canRejoin == true
	refs.rejoin.Text = Lang.t("menu.rejoin")
	refs.training.Visible = not refs.rejoin.Visible
	refs.training.Text = "🎓 " .. Lang.t("menu.training")
end

return MenuScreen
