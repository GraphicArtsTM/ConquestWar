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
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Page = require(Common:WaitForChild("Page"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)

local ResultsScreen = {}

local gui: ScreenGui
local refs: { [string]: any } = {}
local dismissedFor: string? = nil
local busy = false
local showSummary = false
local refused: string? = nil -- why "Play again" was refused, under the table until it is pressed again (9e)

-- The table of concept 12: the player (a band in the side's colour with its sign, the name),
-- then the numbers. x and width in the parchment's pixels.
local COLUMNS = {
	{ key = "results.side", x = 0, width = 300 },
	{ key = "results.status", x = 300, width = 112 },
	{ key = "results.score", x = 412, width = 70 },
	{ key = "results.gathered", x = 482, width = 72 },
	{ key = "results.kills", x = 554, width = 58 },
	{ key = "results.razed", x = 612, width = 58 },
	{ key = "results.deliveries", x = 670, width = 46 },
}
local TABLE_X, TABLE_W = 24, 716
local ROW_H = 58
local NUMBER_SIZE, HEADER_SIZE = 21, 13

-- a number that fits its column at NUMBER_SIZE: 12 400 -> "12k"
local function short(n: number): string
	if n >= 10000 then
		return string.format("%dk", math.floor(n / 1000))
	end
	return tostring(n)
end

local function row(parent: Instance, y: number, height: number, header: boolean)
	local frame = Ui.make("Frame", {
		Position = UDim2.fromOffset(TABLE_X, y),
		Size = UDim2.fromOffset(TABLE_W, height),
		BackgroundColor3 = Color3.fromRGB(255, 244, 220),
		BackgroundTransparency = 1,
		Parent = parent,
	}, { Ui.corner(8) }) :: Frame
	local cells = {}
	for i, column in COLUMNS do
		local left = if i == 1 and not header then 120 else 0
		cells[i] = Page.ink(frame, {
			Position = UDim2.fromOffset(column.x + left, if header then 0 else 6),
			Size = UDim2.fromOffset(column.width - left - 6, if header then height else height - 12),
			TextXAlignment = if i == 1 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
		}, if header then 16 else 24)
		if header then
			cells[i].TextColor3 = Color3.fromRGB(110, 78, 46)
		end
	end
	-- stage 8t: one text size per kind of cell (each number used to shrink on its own, so a
	-- four-digit gold looked half the size of its neighbours)
	if not header then
		Page.oneLine(cells[1], 168, 24, 13)
		Page.oneLine(cells[2], COLUMNS[2].width - 6, 20, 13)
		for i = 3, #cells do
			cells[i].TextScaled = false
			cells[i].TextSize = NUMBER_SIZE
		end
	else
		for _, cell in cells do
			cell.TextScaled = false
			cell.TextSize = HEADER_SIZE
		end
	end
	local out = { frame = frame, cells = cells }
	if not header then
		-- the band of the side: its colour, its sign and the place
		out.band = Ui.make("Frame", {
			Name = "Band",
			Size = UDim2.fromOffset(58, height),
			BackgroundColor3 = Color3.fromRGB(60, 100, 190),
			Parent = frame,
		}, { Ui.corner(8) }) :: Frame
		out.sign = Ui.make("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(40, 40),
			BackgroundTransparency = 1,
			Parent = out.band,
		}) :: ImageLabel
		out.place = Page.heading(frame, {
			Position = UDim2.fromOffset(64, 6),
			Size = UDim2.fromOffset(50, 28),
		}, 24)
		-- stage 8t: "You" under the place, so the name keeps the whole column
		out.you = Ui.panel("kit_panel_blue", {
			Name = "You",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 62, 1, -3),
			Size = UDim2.fromOffset(52, 20),
			Visible = false,
			Parent = frame,
		}, 8)
		out.youText = Page.heading(out.you, {
			Position = UDim2.fromOffset(4, 1),
			Size = UDim2.new(1, -8, 1, -2),
		}, 12)
		Ui.make("Frame", {
			Name = "Line",
			Position = UDim2.new(0, 0, 1, 2),
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = Color3.fromRGB(120, 84, 48),
			BackgroundTransparency = 0.7,
			BorderSizePixel = 0,
			Parent = frame,
		})
	end
	return out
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
		Position = UDim2.fromOffset(14, 40),
		Size = UDim2.new(1, -28, 0, 190),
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
			FontFace = Ui.fontBold,
			TextColor3 = Ui.colors.ink,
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
	local cardW = (GRAPH_W * 3 + 28 - 2 * 8) / 3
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
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.ink,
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

-- A reward tile of the right panel: a picture and a big number.
local function rewardTile(parent: Instance, y: number)
	local tile = Ui.panel("kit_btn_wood", {
		Position = UDim2.fromOffset(20, y),
		Size = UDim2.new(1, -40, 0, 74),
		Parent = parent,
	}, 16)
	local icon = Ui.make("ImageLabel", {
		Position = UDim2.fromOffset(18, 9),
		Size = UDim2.fromOffset(56, 56),
		BackgroundTransparency = 1,
		Parent = tile,
	}) :: ImageLabel
	local value = Page.heading(tile, {
		Position = UDim2.fromOffset(88, 10),
		Size = UDim2.new(1, -104, 1, -20),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 34, 2)
	return { frame = tile, icon = icon, value = value }
end

function ResultsScreen.start()
	gui = Ui.screen("FB_Results", 12, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	refs.shade = Ui.make("Frame", {
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Parent = gui,
	})
	Ui.fill(refs.shade, gui) -- stage 9g: to the screen's edges, past the safe area
	-- a 1280 x 720 canvas scaled to the screen, like the pages (stage 8k, concept 12)
	local canvas = Ui.make("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(Page.W, Page.H),
		BackgroundTransparency = 1,
		Parent = gui,
	}) :: Frame
	local scale = Ui.make("UIScale", { Parent = canvas }) :: UIScale
	Ui.zoomText(canvas, scale)
	local function fit()
		local size = gui.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			scale.Scale = math.min(size.X / Page.W, size.Y / Page.H)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	refs.panel = canvas
	-- the place on a blue ribbon, the general's sign over it
	local ribbon = Ui.panel("kit_ribbon", {
		Name = "Ribbon",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 44),
		Size = UDim2.fromOffset(640, 124),
		BackgroundColor3 = Color3.fromRGB(50, 90, 180),
		ZIndex = 3,
		Parent = canvas,
	}, 30)
	refs.ribbon = ribbon
	refs.title = Page.heading(ribbon, {
		Position = UDim2.fromOffset(110, 22),
		Size = UDim2.new(1, -220, 0, 70),
		ZIndex = 4,
	}, 64, 3)
	refs.general = Art.image("general_1", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -4),
		Size = UDim2.fromOffset(74, 74),
		Visible = false,
		ZIndex = 5,
		Parent = canvas,
	})
	local plaque = Ui.panel("kit_header", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 166),
		Size = UDim2.fromOffset(760, 48),
		Parent = canvas,
	}, 16)
	refs.subtitle = Page.heading(plaque, {
		Position = UDim2.fromOffset(30, 8),
		Size = UDim2.new(1, -60, 1, -16),
	}, 20, 1.4)

	local frame = Page.panel(canvas, "wood", {
		Name = "Board",
		Position = UDim2.fromOffset(40, 222),
		Size = UDim2.fromOffset(1200, 392),
	})
	local sheet = Page.panel(frame, "parch", {
		Name = "Table",
		Position = UDim2.fromOffset(18, 18),
		Size = UDim2.fromOffset(764, 356),
	})
	-- Page.caption returns the label itself; its plaque is also named "Caption", so finding it by
	-- name got the plaque (a Frame) and `.Text =` stopped the whole update in the game (9c)
	refs.caption = Page.caption(sheet, Lang.t("results.title"), 300)
	local tableFrame = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = sheet,
	})
	refs.table = tableFrame
	refs.header = row(tableFrame, 34, 28, true)
	refs.rows = {}
	for i = 1, 4 do
		refs.rows[i] = row(tableFrame, 64 + (i - 1) * (ROW_H + 6), ROW_H, false)
	end
	buildSummary(Page.zoom(sheet, 1.25))
	-- "Summary" / "Table" in the top right corner of the sheet
	refs.toggle = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, -14),
		Size = UDim2.fromOffset(150, 40),
		FontFace = Page.fontHeavy,
		TextSize = 17,
		ZIndex = 6,
		Parent = sheet,
	}, 12)
	Page.fit(refs.toggle, 17, 9)
	refs.toggle.Activated:Connect(function()
		showSummary = not showSummary
		refs.drawnFor = nil
	end)
	-- One line under the table in both views: a tip for the next match (stage 7w).
	refs.tip = Page.ink(sheet, {
		Position = UDim2.fromOffset(24, 322),
		Size = UDim2.new(1, -48, 0, 22),
	}, 16)

	-- the rewards of the match
	local side = Ui.make("Frame", {
		Name = "Rewards",
		Position = UDim2.fromOffset(796, 18),
		Size = UDim2.fromOffset(386, 356),
		BackgroundTransparency = 1,
		Parent = frame,
	})
	refs.rewardsTitle = Page.heading(side, {
		Position = UDim2.fromOffset(20, 4),
		Size = UDim2.new(1, -40, 0, 44),
	}, 32, 2)
	refs.tiles = {}
	for i = 1, 3 do
		refs.tiles[i] = rewardTile(side, 54 + (i - 1) * 82)
	end
	-- The rest of the reward ("Level 4!", achievements...), or why there is none.
	refs.note = Page.heading(side, {
		Position = UDim2.fromOffset(20, 302),
		Size = UDim2.new(1, -40, 0, 52),
		TextWrapped = true,
	}, 17, 1.2)

	refs.menu = Ui.kitButton("brown", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(0.5, -10, 0, 626),
		Size = UDim2.fromOffset(340, 80),
		FontFace = Page.fontHeavy,
		TextSize = 34,
		Parent = canvas,
	}, 26)
	refs.again = Ui.kitButton("gold", {
		Position = UDim2.new(0.5, 10, 0, 626),
		Size = UDim2.fromOffset(460, 80),
		FontFace = Page.fontHeavy,
		TextSize = 38,
		Parent = canvas,
	}, 28)
	Anim.shine(refs.again, 2.8, 30)
	refs.again.Activated:Connect(function()
		if busy then
			return
		end
		busy = true
		refused = nil
		local again = MatchStore.results and MatchStore.results.mode
		if ModeConfig.isMode(again) and ModeConfig.get(again).queueable then
			MatchStore.selectedMode = again
		end
		-- stage 9n: after a custom game the same room again (the party gathers in it)
		local mode = if again == "custom" then "custom" else MatchStore.selectedMode
		ClientNet.request(ClientNet.C2S.RequestQueue, { mode = mode }, function(reply)
			busy = false
			if reply.ok then
				ResultsScreen.dismiss()
			else
				-- a refusal says why (a full party, a rank the mode needs...), never nothing at all
				refused = Lang.err(reply.err or "failed")
			end
		end)
	end)
	refs.menu.Activated:Connect(function()
		ClientNet.send(ClientNet.C2S.ReturnToMenu, {})
		ResultsScreen.dismiss()
	end)
	-- stage 8h: confetti falls over everything after a win
	refs.confetti = Ui.make("Frame", {
		Name = "Confetti",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 20,
		Parent = gui,
	})
end

-- The reward tiles: the rating change, the experience, the Embers; under them the rest.
local function fillRewards(results)
	local reward = MatchStore.rewardFor(results.matchId)
	local shown = {}
	if reward and reward.qualified and not reward.failed and not reward.duplicate then
		local rating = reward.rating
		if rating then
			local sign = if rating.change > 0 then "+" else ""
			table.insert(shown, { "icon_shield", Lang.t("rating.elo", sign .. tostring(rating.change)) })
		end
		table.insert(shown, { "icon_star", Lang.t("results.xpTile", reward.xp or 0) })
		table.insert(shown, { "res_embers", Lang.t("results.embersTile", reward.embers or 0) })
		refs.note.Text = table.concat(CareerView.rewardExtras(reward), "\n") -- one line each (8t)
		refs.note.TextColor3 = Color3.fromRGB(255, 220, 150)
	else
		local text, color = CareerView.rewardText(results)
		refs.note.Text = text
		refs.note.TextColor3 = color
	end
	for i, tile in refs.tiles do
		local spec = shown[i]
		tile.frame.Visible = spec ~= nil
		if spec then
			Art.apply(tile.icon, spec[1])
			tile.value.Text = spec[2]
		end
	end
	-- with no tiles the line moves up into their place
	refs.note.Position = UDim2.fromOffset(20, if #shown > 0 then 54 + #shown * 82 else 60)
	refs.note.Size = UDim2.new(1, -40, 0, if #shown > 0 then 356 - 54 - #shown * 82 else 200)
end

local shownFor: any = nil -- the match whose results last arrived (stage 8h)

function ResultsScreen.dismiss()
	local results = MatchStore.results
	dismissedFor = if results then results.matchId else nil
	MatchStore.results = nil
	showSummary = false
	refused = nil
end

function ResultsScreen.update()
	local results = MatchStore.results
	local visible = results ~= nil
		and results.yourSeat ~= nil
		and results.result ~= nil -- a match that ended without a result shows no empty window
		and results.matchId ~= dismissedFor
		and MatchStore.resultsOpen() -- after the finale (stage 9b)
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
	local mode = ModeConfig.resolve(results.mode, results.custom)
	refs.title.Text = if not mine
		then Lang.t("results.title")
		elseif mine.place == 1 then Lang.t("results.victory")
		elseif mode.teams or #places == 2 then Lang.t("results.defeat")
		else Lang.t("results.youPlace", mine.place)
	-- a win under the blue ribbon, any other place under the wood plaque
	local won = mine ~= nil and mine.place == 1
	-- stage 8h: the window arrives, the ribbon drops onto it, a win rains confetti
	if shownFor ~= results.matchId then
		shownFor = results.matchId
		Anim.windowIn(refs.panel, refs.shade, 0.4)
		Anim.slideIn(refs.ribbon, Vector2.new(0, -70), 0.15, 0.5)
		Anim.popIn(refs.ribbon, 0.15, 0.7)
		if won then
			Anim.confetti(refs.confetti, 2.6, 90)
		end
	end
	local skin = refs.ribbon:FindFirstChild("ArtSkin")
	if skin and skin:GetAttribute("Won") ~= won then
		skin:SetAttribute("Won", won)
		Art.reskin(skin, if won then "kit_ribbon" else "kit_header")
		refs.ribbon.BackgroundColor3 = if won then Color3.fromRGB(50, 90, 180) else Ui.colors.panel
	end
	if refs.general then
		refs.general.Visible = mine ~= nil and Art.apply(refs.general, Art.side(mine.side))
	end
	local parts = {}
	if not (mode.teams and mine) then
		table.insert(
			parts,
			Lang.t(if #winners > 1 then "results.winners" else "results.winner", table.concat(winners, ", "))
		)
	end
	table.insert(parts, Lang.t(mode.nameKey))
	if MapConfig.isMap(results.map) then
		table.insert(parts, Lang.t("map." .. tostring(results.map))) -- the map (stage 7u)
	end
	refs.subtitle.Text = table.concat(parts, "  •  ")
	if refs.caption then
		refs.caption.Text = Lang.t("results.title")
	end
	refs.rewardsTitle.Text = Lang.t("results.rewards")
	for i, column in COLUMNS do
		refs.header.cells[i].Text = if i == 1 then Lang.t("results.player") else Page.plain(Lang.t(column.key))
	end
	for i, r in refs.rows do
		r.frame.Visible = places[i] ~= nil -- a duel has two rows
	end
	for i, entry in places do
		local r = refs.rows[i]
		local isMe = entry.seatId == results.yourSeat
		local name = entry.name
		if mode.teams and mine and entry.seatId ~= mine.seatId and entry.team == mine.team then
			name = "🤝 " .. name
		end
		r.place.Text = "#" .. entry.place
		r.band.BackgroundColor3 = Ui.sideColor(entry.side)
		r.sign.Visible = Art.apply(r.sign, Art.side(entry.side))
		r.cells[1].Text = name
		r.you.Visible = isMe
		-- the place sits in the middle of the row, above the "You" chip on my own row
		r.place.Position = UDim2.fromOffset(64, if isMe then 4 else math.floor((ROW_H - 28) / 2))
		r.youText.Text = Lang.t("rating.you")
		if entry.alive then
			r.cells[2].Text = Lang.t("results.alive")
			r.cells[2].TextColor3 = Color3.fromRGB(40, 120, 50)
		else
			local survived = (entry.eliminatedTick or 0) * RulesConfig.tickSeconds
			r.cells[2].Text = "✖ " .. Lang.formatTime(survived)
			r.cells[2].TextColor3 = Color3.fromRGB(160, 50, 40)
		end
		r.cells[3].Text = short(entry.score)
		r.cells[4].Text = short(entry.gathered or 0)
		r.cells[5].Text = short(entry.kills or 0)
		r.cells[6].Text = short(entry.razed or 0)
		r.cells[7].Text = short(entry.deliveries or 0)
		-- my side's rows tinted blue, the others warm (concept 12)
		local mineSide = mine and (entry.seatId == mine.seatId or (mode.teams and entry.team == mine.team))
		r.frame.BackgroundColor3 = if mineSide then Color3.fromRGB(205, 220, 245) else Color3.fromRGB(250, 228, 190)
		r.frame.BackgroundTransparency = if isMe then 0.1 else 0.45
	end
	local tip = Tips.after(places, results.yourSeat)
	refs.tip.Text = refused or (if tip then Lang.t("advice." .. tip) else "")
	refs.tip.TextColor3 = if refused then Color3.fromRGB(170, 40, 30) else Ui.colors.ink
	refs.table.Visible = not showSummary
	refs.summary.Visible = showSummary
	refs.toggle.Text = if showSummary then Lang.t("summary.table") else Lang.t("summary.open")
	-- the graphs are frames: draw them once per match and language, not every frame
	local drawKey = tostring(results.matchId) .. tostring(Lang.current)
	if showSummary and refs.drawnFor ~= drawKey then
		refs.drawnFor = drawKey
		fillSummary(results, places)
	end
	fillRewards(results)
	refs.again.Text = Lang.t(if results.mode == "custom" then "results.againRoom" else "results.playAgain")
	refs.menu.Text = Lang.t("results.menu")
end

return ResultsScreen
