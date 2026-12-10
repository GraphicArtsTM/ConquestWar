--!nonstrict
-- Results: places of all four seats (survivors first, then by influence; eliminated
-- seats by how long they held out), resources gathered, kills, razed buildings and cargo
-- deliveries. Main button "Play again", next to it "Menu".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))
local ModeConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ModeConfig"))
local MapConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("MapConfig"))
local Tips = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Tips"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)

local ResultsScreen = {}

local gui: ScreenGui
local refs: { [string]: any } = {}
local dismissedFor: string? = nil
local busy = false
local showSummary = false

-- Commends (stage 7w): one per match, to any other seat. The picker opens for one row.
local COMMEND_KINDS = { "tactician", "fighter", "fair" }
local COMMEND_ICONS = { tactician = "🧠", fighter = "⚔", fair = "🤝" }
local commended: { [string]: { seat: number, kind: string } } = {} -- matchId -> what I gave
local pickSeat: number? = nil
local commendBusy = false
local flashText: string? = nil
local flashGood = true
local flashUntil = 0

local COLUMNS = {
	{ key = "results.place", width = 0.08 },
	{ key = "results.side", width = 0.22 },
	{ key = "results.status", width = 0.14 },
	{ key = "results.score", width = 0.12 },
	{ key = "results.gathered", width = 0.12 },
	{ key = "results.kills", width = 0.1 },
	{ key = "results.razed", width = 0.1 },
	{ key = "results.deliveries", width = 0.06 },
	{ key = "results.commend", width = 0.06 },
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

-- The summary --------------------------------------------------------------------------------------

local GRAPHS = { "army", "gold", "score" }
local POINTS = 36 -- the most points of one line (the timeline is thinned to this)
local GRAPH_W, GRAPH_H = 180, 70

-- Every n-th sample so a line has at most POINTS points; the last one always stays.
local function thin(values: { number }): { number }
	local n = #values
	if n <= POINTS then
		return values
	end
	local out = {}
	for i = 1, POINTS do
		out[i] = values[math.max(1, math.round(i * n / POINTS))]
	end
	return out
end

local function segment(parent: Instance, a: Vector2, b: Vector2, color: Color3, thick: number)
	local d = b - a
	local mid = (a + b) / 2
	Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(mid.X, mid.Y),
		Size = UDim2.fromOffset(d.Magnitude + 1, thick),
		Rotation = math.deg(math.atan2(d.Y, d.X)),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = parent,
	})
end

local function drawGraph(plot: Frame, line, kind: string, places, mySeat: number?)
	for _, child in plot:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local top = 1
	local series = {}
	for _, entry in places do
		local values = line[kind] and line[kind][tostring(entry.seatId)]
		if values and #values > 0 then
			values = thin(values)
			for _, v in values do
				top = math.max(top, v)
			end
			table.insert(series, { entry = entry, values = values })
		end
	end
	-- my line last, so it lies on top
	table.sort(series, function(a, b)
		return (if a.entry.seatId == mySeat then 1 else 0) < (if b.entry.seatId == mySeat then 1 else 0)
	end)
	for _, s in series do
		local values = s.values
		local count = #values
		local color = Ui.sideColor(s.entry.side):Lerp(Color3.new(1, 1, 1), 0.2)
		local thick = if s.entry.seatId == mySeat then 3 else 2
		local function at(i: number): Vector2
			local x = if count > 1 then (i - 1) / (count - 1) * GRAPH_W else GRAPH_W / 2
			return Vector2.new(x, GRAPH_H - values[i] / top * (GRAPH_H - 4) - 2)
		end
		for i = 2, count do
			segment(plot, at(i - 1), at(i), color, thick)
		end
	end
	return top
end

-- The 10 s window in which both sides together lost the most units: (time in seconds, lost).
local function keyMoment(line): (number?, number)
	local best, bestAt = 0, nil
	local seats = {}
	for _, values in line.army or {} do
		table.insert(seats, values)
	end
	for i = 2, #(line.ticks or {}) do
		local lost = 0
		for _, values in seats do
			lost += math.max(0, (values[i - 1] or 0) - (values[i] or 0))
		end
		if lost > best then
			best, bestAt = lost, line.ticks[i]
		end
	end
	return if bestAt then bestAt * RulesConfig.tickSeconds else nil, best
end

-- The best seat by one stat (nil when nobody has any).
local function mvp(places, field: string)
	local best = nil
	for _, entry in places do
		local value = entry[field] or 0
		if value > 0 and (best == nil or value > (best[field] or 0)) then
			best = entry
		end
	end
	return best
end

local MVPS = {
	{ id = "economist", icon = "💰", field = "goldGathered" },
	{ id = "warrior", icon = "⚔", field = "kills" },
	{ id = "bearer", icon = "🚩", field = "score" },
}

local function buildSummary(parent: Instance)
	local frame = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 190),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = parent,
	})
	refs.summary = frame
	refs.graphs = {}
	for i, kind in GRAPHS do
		local box = Ui.make("Frame", {
			Position = UDim2.fromOffset((i - 1) * (GRAPH_W + 14), 0),
			Size = UDim2.fromOffset(GRAPH_W, GRAPH_H + 20),
			BackgroundTransparency = 1,
			Parent = frame,
		})
		local title = Ui.label({
			Size = UDim2.new(1, 0, 0, 18),
			TextSize = 13,
			TextColor3 = Ui.colors.textDim,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			Parent = box,
		})
		local plot = Ui.make("Frame", {
			Position = UDim2.fromOffset(0, 20),
			Size = UDim2.fromOffset(GRAPH_W, GRAPH_H),
			BackgroundColor3 = Ui.colors.panelLight,
			BackgroundTransparency = 0.4,
			ClipsDescendants = true,
			Parent = box,
		}, { Ui.corner(6) })
		refs.graphs[kind] = { title = title, plot = plot }
	end
	refs.mvps = {}
	local cardW = (568 - 2 * 8) / 3
	for i, m in MVPS do
		local card = Ui.make("Frame", {
			Position = UDim2.fromOffset((i - 1) * (cardW + 8), GRAPH_H + 28),
			Size = UDim2.fromOffset(cardW, 52),
			BackgroundColor3 = Ui.colors.panelLight,
			Parent = frame,
		}, { Ui.corner(8) })
		local title = Ui.label({
			Position = UDim2.fromOffset(8, 2),
			Size = UDim2.new(1, -16, 0, 20),
			TextSize = 13,
			TextColor3 = Ui.colors.accent,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			Parent = card,
		})
		local who = Ui.label({
			Position = UDim2.fromOffset(8, 24),
			Size = UDim2.new(1, -16, 0, 24),
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			Parent = card,
		})
		refs.mvps[i] = { title = title, who = who, def = m }
	end
	refs.moment = Ui.label({
		Position = UDim2.fromOffset(0, GRAPH_H + 86),
		Size = UDim2.new(1, 0, 0, 20),
		TextSize = 14,
		TextColor3 = Ui.colors.text,
		TextWrapped = false,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = refs.moment })
end

local function fillSummary(results, places)
	local line = results.result.timeline
	for _, kind in GRAPHS do
		local g = refs.graphs[kind]
		if line then
			local top = drawGraph(g.plot, line, kind, places, results.yourSeat)
			g.title.Text = Lang.t("summary." .. kind, top)
		else
			g.title.Text = Lang.t("summary." .. kind, 0)
		end
	end
	for _, card in refs.mvps do
		local best = mvp(places, card.def.field)
		card.title.Text = card.def.icon .. " " .. Lang.t("summary.mvp." .. card.def.id)
		if best then
			local name = if best.seatId == results.yourSeat then Lang.t("hud.you") else best.name
			card.who.Text = Ui.sideSymbol(best.side) .. " " .. name .. "  ·  " .. tostring(best[card.def.field])
			card.who.TextColor3 = Ui.sideColor(best.side):Lerp(Color3.new(1, 1, 1), 0.35)
		else
			card.who.Text = "—"
			card.who.TextColor3 = Ui.colors.textDim
		end
	end
	local at, lost = nil, 0
	if line then
		at, lost = keyMoment(line)
	end
	refs.moment.Text = if at and lost > 0
		then Lang.t("summary.moment", Lang.formatTime(at), lost)
		else Lang.t("summary.noMoment")
end

-- A short line in place of the tip (a commend sent or received, or why it failed).
function ResultsScreen.flash(text: string, good: boolean?)
	flashText = text
	flashGood = good ~= false
	flashUntil = os.clock() + 4
end

function ResultsScreen.isOpen(): boolean
	return gui ~= nil and gui.Enabled
end

local function canCommend(results): boolean
	local mode = ModeConfig.resolve(results.mode, results.custom)
	return not results.custom and mode.id ~= "training" and mode.id ~= "custom"
end

local function sendCommend(kind: string)
	local results = MatchStore.results
	local seat = pickSeat
	pickSeat = nil
	if commendBusy or not results or not seat or commended[results.matchId] then
		return
	end
	commendBusy = true
	local matchId = results.matchId
	ClientNet.request(ClientNet.C2S.Commend, { matchId = matchId, seat = seat, kind = kind }, function(reply)
		commendBusy = false
		if reply.ok then
			commended[matchId] = { seat = seat, kind = kind }
			ResultsScreen.flash(Lang.t("commend.done", Lang.t("commend." .. kind)))
		else
			if reply.err == "commendDone" then
				commended[matchId] = { seat = 0, kind = kind }
			end
			ResultsScreen.flash(Lang.t("err." .. tostring(reply.err or "badRequest")), false)
		end
	end)
end

local function buildPicker(panel: Instance)
	local picker = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(360, 112),
		BackgroundColor3 = Ui.colors.panelLight,
		Visible = false,
		ZIndex = 5,
		Parent = panel,
	}, { Ui.corner(12) })
	refs.picker = picker
	refs.pickTitle = Ui.label({
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -52, 0, 28),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextWrapped = false,
		ZIndex = 6,
		Parent = picker,
	})
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(32, 28),
		Text = "✖",
		TextSize = 14,
		ZIndex = 6,
		Parent = picker,
	})
	close.Activated:Connect(function()
		pickSeat = nil
	end)
	refs.pickButtons = {}
	for i, kind in COMMEND_KINDS do
		local button = Ui.button({
			Position = UDim2.new((i - 1) / 3, 6, 0, 44),
			Size = UDim2.new(1 / 3, -12, 0, 58),
			TextSize = 15,
			TextScaled = true,
			ZIndex = 6,
			Parent = picker,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 8, Parent = button })
		button.Activated:Connect(function()
			sendCommend(kind)
		end)
		refs.pickButtons[kind] = button
	end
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
		Size = UDim2.fromOffset(600, 410),
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(16) })
	Ui.make("UISizeConstraint", { MaxSize = Vector2.new(600, 410), Parent = panel })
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
	refs.table = tableFrame
	buildSummary(panel)
	-- "📊 Summary" / "📋 Table" in the top right corner
	refs.toggle = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(112, 32),
		TextSize = 14,
		TextScaled = true,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 8, Parent = refs.toggle })
	refs.toggle.Activated:Connect(function()
		showSummary = not showSummary
		refs.drawnFor = nil
	end)
	refs.header = row(tableFrame, 0, 26)
	for _, cell in refs.header.cells do
		cell.TextColor3 = Ui.colors.textDim
		cell.TextSize = 13
	end
	refs.rows = {}
	local commendX = 1 - COLUMNS[#COLUMNS].width
	for i = 1, 4 do
		local r = row(tableFrame, 26 + (i - 1) * 40, 36)
		-- 👍 over the last cell: opens the commend picker for this row's seat
		r.commend = Ui.button({
			Position = UDim2.new(commendX, 2, 0, 3),
			Size = UDim2.new(COLUMNS[#COLUMNS].width, -4, 1, -6),
			Text = "👍",
			TextSize = 16,
			Parent = r.frame,
		})
		r.commend.Activated:Connect(function()
			local results = MatchStore.results
			if r.seatId and results and not commended[results.matchId] then
				pickSeat = if pickSeat == r.seatId then nil else r.seatId
			end
		end)
		refs.rows[i] = r
	end
	-- One line under the table in both views: a tip for the next match (stage 7w), or a flash.
	refs.tip = Ui.label({
		Position = UDim2.fromOffset(0, 260),
		Size = UDim2.new(1, 0, 0, 22),
		TextSize = 14,
		TextColor3 = Ui.colors.text,
		TextWrapped = false,
		TextScaled = true,
		Parent = panel,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 8, Parent = refs.tip })
	buildPicker(panel)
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
	showSummary = false
	pickSeat = nil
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
	if MapConfig.isMap(results.map) then
		subtitle ..= "  ·  " .. Lang.t("map." .. tostring(results.map)) -- the map (stage 7u)
	end
	refs.subtitle.Text = subtitle
	for i, column in COLUMNS do
		refs.header.cells[i].Text = Lang.t(column.key)
	end
	local commendable = canCommend(results)
	local given = commended[results.matchId]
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
		r.seatId = entry.seatId
		r.cells[9].Text = if given and given.seat == entry.seatId then COMMEND_ICONS[given.kind] or "✓" else ""
		r.commend.Visible = commendable and not isMe and given == nil
		r.commend.BackgroundColor3 = if pickSeat == entry.seatId
			then Color3.fromRGB(70, 130, 70)
			else Ui.colors.panelLight
	end
	local pickEntry = nil
	for _, entry in places do
		if entry.seatId == pickSeat then
			pickEntry = entry
		end
	end
	if not commendable or given or not pickEntry or showSummary then
		pickSeat = nil
	end
	refs.picker.Visible = pickSeat ~= nil
	if pickEntry and pickSeat then
		local name = if pickEntry.seatId == results.yourSeat then Lang.t("hud.you") else pickEntry.name
		refs.pickTitle.Text = Lang.t("commend.pick", Ui.sideSymbol(pickEntry.side) .. " " .. name)
		for kind, button in refs.pickButtons do
			button.Text = Lang.t("commend." .. kind)
		end
	end
	if flashText and os.clock() < flashUntil then
		refs.tip.Text = flashText
		refs.tip.TextColor3 = if flashGood then Ui.colors.good else Ui.colors.bad
	else
		flashText = nil
		local tip = Tips.after(places, results.yourSeat)
		refs.tip.Text = if tip then "💡 " .. Lang.t("advice." .. tip) else ""
		refs.tip.TextColor3 = Ui.colors.text
	end
	refs.table.Visible = not showSummary
	refs.summary.Visible = showSummary
	refs.toggle.Text = if showSummary then "📋 " .. Lang.t("summary.table") else "📊 " .. Lang.t("summary.open")
	-- the graphs are frames: draw them once per match and language, not every frame
	local drawKey = tostring(results.matchId) .. tostring(Lang.current)
	if showSummary and refs.drawnFor ~= drawKey then
		refs.drawnFor = drawKey
		fillSummary(results, places)
	end
	refs.note.Text, refs.note.TextColor3 = CareerView.rewardText(results)
	refs.again.Text = Lang.t("results.playAgain")
	refs.menu.Text = Lang.t("results.menu")
end

return ResultsScreen
