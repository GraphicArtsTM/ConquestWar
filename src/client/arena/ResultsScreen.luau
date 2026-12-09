--!nonstrict
-- Results: places of all four seats (survivors first, then by influence; eliminated
-- seats by how long they held out), resources gathered, kills, razed buildings and cargo
-- deliveries. Main button "Play again", next to it "Menu".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))
local ModeConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ModeConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)

local ResultsScreen = {}

local gui: ScreenGui
local refs = {}
local dismissedFor: string? = nil
local busy = false

local COLUMNS = {
	{ key = "results.place", width = 0.08 },
	{ key = "results.side", width = 0.28 },
	{ key = "results.status", width = 0.14 },
	{ key = "results.score", width = 0.12 },
	{ key = "results.gathered", width = 0.12 },
	{ key = "results.kills", width = 0.1 },
	{ key = "results.razed", width = 0.1 },
	{ key = "results.deliveries", width = 0.06 },
}

local function row(parent: Instance, y: number, height: number)
	local frame = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, height),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 1,
		Parent = parent,
	}, { Ui.corner(8) })
	local cells = {}
	local x = 0
	for i, column in COLUMNS do
		cells[i] = Ui.label({
			Position = UDim2.new(x, 4, 0, 0),
			Size = UDim2.new(column.width, -8, 1, 0),
			TextSize = 15,
			TextXAlignment = if i == 2 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			Parent = frame,
		})
		x += column.width
	end
	return { frame = frame, cells = cells }
end

function ResultsScreen.start()
	gui = Ui.screen("FB_Results", 12, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Parent = gui,
	})
	local panel = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(600, 380),
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(16) })
	Ui.make("UISizeConstraint", { MaxSize = Vector2.new(600, 380), Parent = panel })
	refs.title = Ui.label({
		Size = UDim2.new(1, 0, 0, 34),
		FontFace = Ui.fontBold,
		TextSize = 28,
		Parent = panel,
	})
	refs.subtitle = Ui.label({
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 16,
		TextColor3 = Ui.colors.accent,
		Parent = panel,
	})
	local tableFrame = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 190),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	refs.header = row(tableFrame, 0, 26)
	for _, cell in refs.header.cells do
		cell.TextColor3 = Ui.colors.textDim
		cell.TextSize = 13
	end
	refs.rows = {}
	for i = 1, 4 do
		refs.rows[i] = row(tableFrame, 26 + (i - 1) * 40, 36)
	end
	-- The career reward of this match: "+115 XP · +120 ✦ · Level 4!" once the server saved it.
	refs.note = Ui.label({
		Position = UDim2.new(0, 0, 1, -88),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.textDim,
		TextWrapped = false,
		TextScaled = true,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 9, Parent = refs.note })
	refs.again = Ui.button({
		Position = UDim2.new(0, 0, 1, -58),
		Size = UDim2.new(0.62, -6, 0, 58),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 24,
		Parent = panel,
	})
	refs.menu = Ui.button({
		Position = UDim2.new(0.62, 6, 1, -58),
		Size = UDim2.new(0.38, -6, 0, 58),
		TextSize = 20,
		Parent = panel,
	})
	refs.again.Activated:Connect(function()
		if busy then
			return
		end
		busy = true
		local again = MatchStore.results and MatchStore.results.mode
		if ModeConfig.isMode(again) and ModeConfig.get(again).queueable then
			MatchStore.selectedMode = again
		end
		ClientNet.request(ClientNet.C2S.RequestQueue, { mode = MatchStore.selectedMode }, function(reply)
			busy = false
			if reply.ok then
				ResultsScreen.dismiss()
			end
		end)
	end)
	refs.menu.Activated:Connect(function()
		ClientNet.send(ClientNet.C2S.ReturnToMenu, {})
		ResultsScreen.dismiss()
	end)
end

function ResultsScreen.dismiss()
	local results = MatchStore.results
	dismissedFor = if results then results.matchId else nil
	MatchStore.results = nil
end

function ResultsScreen.update()
	local results = MatchStore.results
	local visible = results ~= nil and results.yourSeat ~= nil and results.matchId ~= dismissedFor
	gui.Enabled = visible
	if not visible then
		return
	end
	local places = results.result.places
	local mine = nil
	local winners = {}
	for _, entry in places do
		if entry.seatId == results.yourSeat then
			mine = entry
		end
		if entry.place == 1 then
			table.insert(winners, if entry.seatId == results.yourSeat then Lang.t("hud.you") else entry.name)
		end
	end
	refs.title.Text = if mine then Lang.t("results.youPlace", mine.place) else Lang.t("results.title")
	local subtitle = Lang.t(if #winners > 1 then "results.winners" else "results.winner", table.concat(winners, ", "))
	local mode = ModeConfig.resolve(results.mode, results.custom)
	if mode.teams and mine then
		-- 2 v 2: the result of my team, then the mode.
		subtitle = Lang.t(if mine.place == 1 then "results.teamWon" else "results.teamLost")
	end
	subtitle ..= "  ·  " .. Lang.t(mode.nameKey)
	refs.subtitle.Text = subtitle
	for i, column in COLUMNS do
		refs.header.cells[i].Text = Lang.t(column.key)
	end
	for i, r in refs.rows do
		r.frame.Visible = places[i] ~= nil -- a duel has two rows
	end
	for i, entry in places do
		local r = refs.rows[i]
		local isMe = entry.seatId == results.yourSeat
		local name = if isMe then Lang.t("hud.you") else entry.name
		if mode.teams and mine and entry.seatId ~= mine.seatId and entry.team == mine.team then
			name = "🤝 " .. name
		end
		r.cells[1].Text = "#" .. entry.place
		r.cells[2].Text = Ui.sideSymbol(entry.side) .. "  " .. name
		r.cells[2].TextColor3 = Ui.sideColor(entry.side):Lerp(Color3.new(1, 1, 1), 0.35)
		if entry.alive then
			r.cells[3].Text = "✔ " .. Lang.t("results.alive")
			r.cells[3].TextColor3 = Ui.colors.good
		else
			local survived = (entry.eliminatedTick or 0) * RulesConfig.tickSeconds
			r.cells[3].Text = "✖ " .. Lang.formatTime(survived)
			r.cells[3].TextColor3 = Ui.colors.bad
		end
		r.cells[4].Text = tostring(entry.score)
		r.cells[4].FontFace = Ui.fontBold
		r.cells[5].Text = tostring(entry.gathered or 0)
		r.cells[6].Text = tostring(entry.kills or 0)
		r.cells[7].Text = tostring(entry.razed or 0)
		r.cells[8].Text = tostring(entry.deliveries or 0)
		r.frame.BackgroundTransparency = if isMe then 0.2 else 0.7
	end
	refs.note.Text, refs.note.TextColor3 = CareerView.rewardText(results)
	refs.again.Text = Lang.t("results.playAgain")
	refs.menu.Text = Lang.t("results.menu")
end

return ResultsScreen
