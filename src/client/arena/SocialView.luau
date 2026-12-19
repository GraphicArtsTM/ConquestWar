--!nonstrict
-- The social layer of a match:
--   * the scoreboard (Tab / 📊): every seat with its score, army, buildings, workers and
--     beacons; a tap on a row opens the player card (army and buildings by type, hero, research;
--     an ally's supplies) with a mute switch for its phrases;
--   * quick phrases (T / 💬): a fixed, localized list (no free text), shown in a short feed;
--   * team signals (V / 📍, team modes): "attack" / "defend" / "help" here. The next tap on the
--     field or the map places the mark; allies see it in the world, on the map and in the feed,
--     and ally bots answer it (BotBrain).
-- No avatars and no "bot" tags anywhere: players and bots look the same.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local ModeConfig = require(Shared:WaitForChild("ModeConfig"))
local Elo = require(Shared:WaitForChild("Elo"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local GroundHeight = require(script.Parent.GroundHeight)
local Fx = require(script.Parent.Fx)
local CareerView = require(script.Parent.CareerView)
local Looks = require(script.Parent.Looks)

local SocialView = {}

local FEED_LINES = 5
local FEED_SECONDS = 9
local ROW_H = 40
local ROW_COLOR = Color3.fromRGB(46, 30, 20)
local ROW_MINE = Color3.fromRGB(58, 74, 40)
local ROW_PICKED = Color3.fromRGB(52, 58, 92)
local boardZoom = 1
local BOARD_W = 640
local BOARD_TOP = 150
local BOARD_HEAD = 58
local SIGNAL_ICON = Ui.signalIcons
local SIGNAL_COLOR = {
	attack = Color3.fromRGB(230, 90, 70),
	defend = Color3.fromRGB(90, 150, 230),
	help = Color3.fromRGB(240, 196, 80),
}
local UNIT_ICON = { Guard = "🛡", Ranger = "🏹", Rider = "🐎", Ram = "🪵" }

local gui: ScreenGui
local refs: { [string]: any } = {}
local boardOpen = false
local phrasesOpen = false
local signalsOpen = false
local cardSeat: number? = nil
local muted: { [number]: boolean } = {}
local feed: { { text: string, color: Color3, at: number } } = {}
local marks: { { part: BasePart, untilAt: number } } = {}

-- A lobby party mate of mine in this match (stage 7q).
local function isPartyMate(seatId: number): boolean
	local snapshot = MatchStore.snapshot
	local seats = snapshot and snapshot.partySeats
	return type(seats) == "table" and table.find(seats, seatId) ~= nil
end

local function seatLabel(seatId: number?): string
	local seat = MatchStore.seat(seatId)
	if not seat then
		return "?"
	end
	if seatId == MatchStore.mySeat() then
		return Lang.t("hud.you")
	end
	return Ui.sideSymbol(seat.side) .. " " .. seat.name
end

local function teamMode(): boolean
	return MatchStore.mode().teams ~= nil
end

local function canTalk(): boolean
	local seat = MatchStore.mySeatInfo()
	local state = MatchStore.state
	return seat ~= nil
		and seat.alive
		and state ~= nil
		and state.phase == "Running"
		and MatchStore.results == nil
		and not MatchStore.isTutorial()
end

local function canSignal(): boolean
	local ally = MatchStore.seat(MatchStore.allySeat())
	return canTalk() and teamMode() and ally ~= nil and ally.alive
end

-- Feed ----------------------------------------------------------------------------------------

local function push(text: string, color: Color3)
	table.insert(feed, { text = text, color = color, at = os.clock() })
	while #feed > FEED_LINES do
		table.remove(feed, 1)
	end
end

-- Signals in the world ---------------------------------------------------------------------

local function signalSeconds(): number
	return RulesConfig.talk.signalLifeTicks / RulesConfig.ticksPerSecond / math.max(MatchStore.timeScale(), 0.1)
end

local function placeMark(kind: string, x: number, z: number, seatId: number)
	local seat = MatchStore.seat(seatId)
	local color = SIGNAL_COLOR[kind] or Ui.colors.accent
	local y = GroundHeight.at(x, z)
	local part = Ui.make("Part", {
		Name = "Signal",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.35,
		Size = Vector3.new(14, 0.6, 0.6),
		CFrame = CFrame.new(x, y + 7, z) * CFrame.Angles(0, 0, math.rad(90)),
	}) :: Part
	local ring = Ui.make("Part", {
		Name = "Ring",
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.55,
		Size = Vector3.new(0.2, 10, 10),
		CFrame = CFrame.new(x, y + 0.25, z) * CFrame.Angles(0, 0, math.rad(90)),
		Parent = part,
	})
	local board = Ui.make("BillboardGui", {
		Size = UDim2.fromOffset(150, 64),
		StudsOffsetWorldSpace = Vector3.new(0, 10, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 1000,
		Parent = part,
	})
	Ui.label({
		Size = UDim2.new(1, 0, 0, 36),
		Text = SIGNAL_ICON[kind] or "📍",
		TextSize = 30,
		Parent = board,
	})
	Ui.label({
		Position = UDim2.fromOffset(0, 36),
		Size = UDim2.new(1, 0, 0, 24),
		Text = (if seat then seat.name .. ": " else "") .. Lang.t("signal." .. kind),
		TextSize = 14,
		FontFace = Ui.fontBold,
		TextStrokeTransparency = 0.3,
		TextColor3 = Ui.sideColor(seat and seat.side),
		Parent = board,
	})
	ring.Parent = part
	part.Parent = Workspace
	local untilAt = os.clock() + signalSeconds()
	table.insert(marks, { part = part, untilAt = untilAt })
	table.insert(MatchStore.signals, { seat = seatId, kind = kind, x = x, z = z, untilAt = untilAt })
end

local function clearMarks()
	for _, mark in marks do
		mark.part:Destroy()
	end
	marks = {}
	table.clear(MatchStore.signals)
end

-- Events --------------------------------------------------------------------------------------

function SocialView.onEvents(events)
	for _, event in events do
		if event.kind == "say" and event.seat and type(event.text) == "string" then
			if not muted[event.seat] then
				local seat = MatchStore.seat(event.seat)
				push(seatLabel(event.seat) .. ": " .. Lang.t("phrase." .. event.text), Ui.sideColor(seat and seat.side))
				if event.seat ~= MatchStore.mySeat() then
					Fx.sound("pop") -- stage 8z: a word in the chat
				end
			end
		elseif event.kind == "signal" and event.seat and event.x and event.z and SIGNAL_ICON[event.text] then
			local seat = MatchStore.seat(event.seat)
			push(
				seatLabel(event.seat) .. ": " .. SIGNAL_ICON[event.text] .. " " .. Lang.t("signal." .. event.text),
				Ui.sideColor(seat and seat.side)
			)
			placeMark(event.text, event.x, event.z, event.seat)
			if event.seat ~= MatchStore.mySeat() then
				Fx.sound("ping")
			end
		end
	end
end

-- Menus -----------------------------------------------------------------------------------------

function SocialView.togglePhrases()
	phrasesOpen = not phrasesOpen and canTalk()
	signalsOpen = false
end

function SocialView.toggleSignals()
	signalsOpen = not signalsOpen and canSignal()
	phrasesOpen = false
end

function SocialView.toggleBoard()
	boardOpen = not boardOpen
	cardSeat = nil
end

-- Closes whatever is open; true when something was.
function SocialView.closeAll(): boolean
	local any = boardOpen or phrasesOpen or signalsOpen
	boardOpen, phrasesOpen, signalsOpen, cardSeat = false, false, false, nil
	return any
end

-- Stage 8u: the buttons for phrases, signals and the scoreboard live in the HUD (its social row
-- and the player plates); the menus open in the middle of the screen, the feed under the toast.
SocialView.canTalk = canTalk
SocialView.canSignal = canSignal

function SocialView.phrasesShown(): boolean
	return phrasesOpen
end

function SocialView.signalsShown(): boolean
	return signalsOpen
end

-- The HUD's zoom: the feed keeps to the right edge under the HUD's toast.
function SocialView.place(zoom: number)
	if refs.feedFrame then
		refs.feedFrame.Position = UDim2.new(1, -math.floor(16 * zoom), 0, math.floor(126 * zoom))
	end
	boardZoom = zoom
	for _, panel in { refs.board, refs.card, refs.phrases, refs.signals } do
		if panel then
			local scale = panel:FindFirstChild("Zoom") :: UIScale?
			if scale then
				scale.Scale = zoom
			end
		end
	end
	if refs.board then
		refs.board.Position = UDim2.new(0.5, 0, 0, math.floor(BOARD_TOP * zoom))
	end
end

-- A wood panel in the middle of the screen with a title and its buttons (stage 8x: the
-- phrase and signal menus were loose small buttons that cut longer phrases).
local MENU_BUTTON_W, MENU_BUTTON_H, MENU_GAP = 200, 48, 8

local function menuPanel(name: string, titleKey: string, cols: number, rows: number): (Frame, Frame)
	local panel = Ui.panel("kit_wood", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.48),
		Size = UDim2.fromOffset(
			cols * MENU_BUTTON_W + (cols - 1) * MENU_GAP + 36,
			rows * (MENU_BUTTON_H + MENU_GAP) - MENU_GAP + 36 + 34
		),
		Visible = false,
		Parent = gui,
	}, 20)
	Ui.zoomText(panel, Ui.make("UIScale", { Name = "Zoom", Parent = panel }) :: UIScale)
	local title = Ui.label({
		Name = "Title",
		Position = UDim2.fromOffset(18, 12),
		Size = UDim2.new(1, -36, 0, 26),
		Text = Lang.t(titleKey),
		FontFace = Ui.fontBold,
		TextSize = 19,
		TextColor3 = Color3.fromRGB(255, 226, 150),
		ZIndex = 3,
		Parent = panel,
	})
	Ui.outline(title)
	local body = Ui.make("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(18, 18 + 34),
		Size = UDim2.new(1, -36, 1, -36 - 34),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = panel,
	}) :: Frame
	return panel, body
end

local function buildMenus()
	-- Phrases: two columns in the middle of the screen (the kit's quick chat wheel).
	local phraseCount = #RulesConfig.talk.phrases
	local phrases, phraseBody = menuPanel("Phrases", "social.phrases", 2, math.ceil(phraseCount / 2))
	refs.phrases = phrases
	refs.phraseButtons = {}
	for i, id in RulesConfig.talk.phrases do
		local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
		local button = Ui.kitButton("wood", {
			Name = "Phrase_" .. id,
			Position = UDim2.fromOffset(col * (MENU_BUTTON_W + MENU_GAP), row * (MENU_BUTTON_H + MENU_GAP)),
			Size = UDim2.fromOffset(MENU_BUTTON_W, MENU_BUTTON_H),
			TextSize = 17,
			ZIndex = 3,
			Parent = phraseBody,
		})
		button.Activated:Connect(function()
			phrasesOpen = false
			Controller.say(id)
		end)
		refs.phraseButtons[id] = button
	end

	-- Signals: one column, then a tap on the field or the map.
	local signals, signalBody = menuPanel("Signals", "social.signals", 1, #RulesConfig.talk.signals)
	refs.signals = signals
	refs.signalButtons = {}
	for i, kind in RulesConfig.talk.signals do
		local button = Ui.kitButton(if kind == "attack" then "brown" elseif kind == "defend" then "blue" else "gold", {
			Name = "Signal_" .. kind,
			Position = UDim2.fromOffset(0, (i - 1) * (MENU_BUTTON_H + MENU_GAP)),
			Size = UDim2.fromOffset(MENU_BUTTON_W, MENU_BUTTON_H),
			TextSize = 17,
			ZIndex = 3,
			Parent = signalBody,
		})
		button.Activated:Connect(function()
			signalsOpen = false
			Controller.pickSignal(kind)
		end)
		refs.signalButtons[kind] = button
	end

	-- Feed: the last few phrases and signals, right side under the HUD's toast.
	local feedFrame = Ui.make("Frame", {
		Name = "Feed",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 126),
		Size = UDim2.fromOffset(280, FEED_LINES * 22),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	refs.feedFrame = feedFrame
	refs.feedLines = {}
	for i = 1, FEED_LINES do
		refs.feedLines[i] = Ui.label({
			Position = UDim2.fromOffset(0, (i - 1) * 22),
			Size = UDim2.new(1, 0, 0, 22),
			TextSize = 14,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			TextStrokeTransparency = 0.35,
			Parent = feedFrame,
		})
	end
end

-- Scoreboard and player card ---------------------------------------------------------------

-- The board and the card sit on the kit's wood, under the score plates; both follow the HUD's
-- zoom (stage 8x: the flat panel was small, its legend ran under the close button).

local function woodPanel(name: string, height: number): (Frame, Frame)
	local panel = Ui.panel("kit_wood", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, BOARD_TOP),
		Size = UDim2.fromOffset(BOARD_W, height),
		Visible = false,
		Parent = gui,
	}, 20)
	Ui.zoomText(panel, Ui.make("UIScale", { Name = "Zoom", Parent = panel }) :: UIScale)
	local body = Ui.make("Frame", {
		Name = "Body",
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.new(1, -32, 1, -24),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = panel,
	}) :: Frame
	return panel, body
end

local function boardHeight(rows: number): number
	return 24 + BOARD_HEAD + rows * ROW_H
end

local function buildBoard()
	local board, body = woodPanel("Scoreboard", boardHeight(4))
	refs.board = board
	refs.boardTitle = Ui.label({
		Size = UDim2.new(1, -52, 0, 26),
		FontFace = Ui.fontBold,
		TextSize = 20,
		TextColor3 = Color3.fromRGB(255, 226, 150),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
		Parent = body,
	})
	Ui.outline(refs.boardTitle)
	local close = Ui.kitButton("wood", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 4, 0, -4),
		Size = UDim2.fromOffset(40, 36),
		Text = "×",
		TextSize = 18,
		ZIndex = 3,
		Parent = body,
	})
	close.Activated:Connect(SocialView.closeAll)
	refs.header = Ui.label({
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 18),
		TextSize = 13,
		TextColor3 = Color3.fromRGB(236, 214, 170),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = body,
	})
	refs.rows = {}
	for i = 1, 4 do
		local row = Ui.make("TextButton", {
			Name = "Row" .. i,
			Position = UDim2.fromOffset(0, BOARD_HEAD + (i - 1) * ROW_H),
			Size = UDim2.new(1, 0, 0, ROW_H - 4),
			BackgroundColor3 = ROW_COLOR,
			BackgroundTransparency = 0.2,
			AutoButtonColor = true,
			Text = "",
			ZIndex = 3,
			Parent = body,
		}, { Ui.corner(8) }) :: TextButton
		local bar = Ui.make("Frame", {
			Size = UDim2.new(0, 6, 1, 0),
			BorderSizePixel = 0,
			ZIndex = 4,
			Parent = row,
		}, { Ui.corner(3) })
		-- the rating level badge (1..10), as in the leaderboard
		local badge = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 12, 0.5, 0),
			Size = UDim2.fromOffset(24, 24),
			ZIndex = 4,
			Parent = row,
		}, { Ui.corner(12) })
		local badgeText = Ui.label({
			Size = UDim2.fromScale(1, 1),
			FontFace = Ui.fontBold,
			TextSize = 13,
			TextColor3 = Color3.fromRGB(20, 20, 24),
			ZIndex = 4,
			Parent = badge,
		})
		local text = Ui.label({
			Position = UDim2.fromOffset(42, 0),
			Size = UDim2.new(1, -46, 1, 0),
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 4,
			Parent = row,
		})
		row.Activated:Connect(function()
			local seatId = row:GetAttribute("Seat")
			cardSeat = if cardSeat == seatId then nil else seatId
		end)
		refs.rows[i] = { button = row, bar = bar, text = text, badge = badge, badgeText = badgeText }
	end

	local card, cardBody = woodPanel("PlayerCard", 180)
	refs.card = card
	local cardParent = cardBody
	refs.cardTitle = Ui.label({
		Size = UDim2.new(1, -150, 0, 24),
		FontFace = Ui.fontBold,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = cardParent,
	})
	refs.cardText = Ui.label({
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 1, -30),
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 3,
		Parent = cardParent,
	})
	refs.mute = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 4, 0, -4),
		Size = UDim2.fromOffset(140, 40),
		TextSize = 14,
		ZIndex = 3,
		Parent = cardParent,
	})
	refs.mute.Activated:Connect(function()
		if cardSeat then
			muted[cardSeat] = not muted[cardSeat] or nil
		end
	end)
end

-- Per-seat counts from the replicated state.
local function tally(state)
	local out = {}
	for _, seat in state.seats do
		out[seat.seatId] = { squads = 0, byType = {}, buildings = 0, byBuilding = {}, beacons = 0 }
	end
	for _, s in state.squads do
		local t = out[s.seat]
		if t then
			t.squads += 1
			t.byType[s.unitType] = (t.byType[s.unitType] or 0) + 1
		end
	end
	for _, b in state.buildings do
		local t = out[b.seat]
		if t and b.built then
			t.buildings += 1
			t.byBuilding[b.btype] = (t.byBuilding[b.btype] or 0) + 1
		end
	end
	for _, beacon in state.beacons do
		local t = beacon.owner and out[beacon.owner]
		if t then
			t.beacons += 1
		end
	end
	return out
end

local function relation(seatId: number): string
	local mine = MatchStore.mySeat()
	if seatId == mine then
		return Lang.t("hud.you")
	elseif mine and MatchStore.isAlly(mine, seatId) then
		return Lang.t("social.ally")
	elseif teamMode() then
		return Lang.t("social.team", ModeConfig.teamOf(MatchStore.mode(), seatId))
	end
	return Lang.t("social.enemy")
end

local function cardText(seat, t): string
	local lines = {}
	local army = {}
	for _, kind in { "Guard", "Ranger", "Rider", "Ram" } do
		if (t.byType[kind] or 0) > 0 then
			table.insert(army, UNIT_ICON[kind] .. " " .. t.byType[kind])
		end
	end
	table.insert(lines, Lang.t("social.colArmy") .. ": " .. (if #army > 0 then table.concat(army, "   ") else "—"))
	local built = {}
	for btype, n in t.byBuilding do
		table.insert(built, Lang.t("building." .. btype) .. " " .. n)
	end
	table.sort(built)
	table.insert(lines, Lang.t("social.colBuild") .. ": " .. (if #built > 0 then table.concat(built, ", ") else "—"))
	local hero = seat.hero
	local heroText = if not hero
		then "—"
		elseif hero.alive then string.format("%d/%d ❤", hero.hp, hero.maxHp)
		else Lang.t("social.heroDown")
	table.insert(
		lines,
		Lang.t("social.hero") .. ": " .. heroText .. "    " .. Lang.t("social.research", #seat.upgrades)
	)
	local mine = MatchStore.mySeat()
	if mine and (seat.seatId == mine or MatchStore.isAlly(mine, seat.seatId)) then
		table.insert(
			lines,
			string.format("💰 %d   🪵 %d   👥 %d/%d", seat.gold, seat.wood, seat.pop, seat.popCap)
		)
	end
	return table.concat(lines, "\n")
end

local function updateBoard(state)
	local running = state ~= nil and state.phase == "Running" and MatchStore.results == nil
	if not running then
		boardOpen = false
	end
	refs.board.Visible = boardOpen
	refs.card.Visible = boardOpen and cardSeat ~= nil
	if not boardOpen then
		return
	end
	refs.boardTitle.Text = "📊 " .. Lang.t("social.scoreboard")
	refs.header.Text = Lang.t("social.header")
	local counts = tally(state)
	local order = {}
	for _, seat in state.seats do
		table.insert(order, seat)
	end
	table.sort(order, function(a, b)
		if a.alive ~= b.alive then
			return a.alive
		end
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.seatId < b.seatId
	end)
	local mine = MatchStore.mySeat()
	for i, row in refs.rows do
		local seat = order[i]
		row.button.Visible = seat ~= nil
		if seat then
			local t = counts[seat.seatId]
			row.button:SetAttribute("Seat", seat.seatId)
			row.bar.BackgroundColor3 = Ui.sideColor(seat.side)
			row.button.BackgroundColor3 = if seat.seatId == mine
				then ROW_MINE
				elseif cardSeat == seat.seatId then ROW_PICKED
				else ROW_COLOR
			local look = MatchStore.seatLook(seat.seatId)
			local name = Ui.sideSymbol(seat.side)
				.. " "
				.. Looks.glyph(look.emblem)
				.. " "
				.. seat.name
				.. (if isPartyMate(seat.seatId) then " 🤝" else "")
				.. "  ·  "
				.. relation(seat.seatId)
			if not seat.alive then
				name ..= "  ·  " .. Lang.t("social.out")
			end
			row.text.Text = string.format(
				"%s      ⭐ %d   ⚔ %d   🏠 %d   👷 %d   🚩 %d",
				name,
				seat.score,
				t.squads,
				t.buildings,
				seat.workers,
				t.beacons
			)
			row.text.TextTransparency = if seat.alive then 0 else 0.45
			local level = MatchStore.seatLevel(seat.seatId)
			row.badge.Visible = level ~= nil
			if level then
				row.badge.BackgroundColor3 = CareerView.levelColor(level)
				row.badgeText.Text = tostring(level)
				if row.frameShown ~= look.frame then
					row.frameShown = look.frame
					Looks.applyFrame(row.badge, look.frame)
				end
			end
		end
	end
	refs.board.Size = UDim2.fromOffset(BOARD_W, boardHeight(#order))
	local seat = cardSeat and MatchStore.seat(cardSeat)
	if not seat then
		cardSeat = nil
		refs.card.Visible = false
		return
	end
	refs.card.Position = UDim2.new(0.5, 0, 0, math.floor((BOARD_TOP + boardHeight(#order) + 8) * boardZoom))
	local look = MatchStore.seatLook(seat.seatId)
	refs.cardTitle.Text = Ui.sideSymbol(seat.side)
		.. " "
		.. Looks.glyph(look.emblem)
		.. " "
		.. seat.name
		.. "  ·  "
		.. relation(seat.seatId)
	local level = MatchStore.seatLevel(seat.seatId)
	if level then
		refs.cardTitle.Text ..= "  ·  " .. Lang.t(
			"rating.levelName",
			level,
			Lang.t("rating.name." .. Elo.levelName(level))
		)
	end
	refs.cardTitle.TextColor3 = Ui.sideColor(seat.side)
	refs.cardText.Text = cardText(seat, counts[seat.seatId])
	if look.title then
		refs.cardText.Text = "🏅 " .. CareerView.titleText(look.title) .. "\n" .. refs.cardText.Text
	end
	refs.mute.Visible = seat.seatId ~= mine
	refs.mute.Text = if muted[seat.seatId] then "🔊 " .. Lang.t("social.unmute") else "🔇 " .. Lang.t("social.mute")
end

-- Lifecycle ------------------------------------------------------------------------------------

function SocialView.start()
	gui = Ui.screen("FB_Social", 6, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	buildMenus()
	buildBoard()
	-- the HUD may have sent its zoom before these were built
	SocialView.place(boardZoom)
end

function SocialView.update(_dt: number)
	local state = MatchStore.state
	local running = state ~= nil and state.phase == "Running" and MatchStore.results == nil
	gui.Enabled = running
	local now = os.clock()
	for i = #marks, 1, -1 do
		if now >= marks[i].untilAt then
			marks[i].part:Destroy()
			table.remove(marks, i)
		end
	end
	for i = #MatchStore.signals, 1, -1 do
		if now >= MatchStore.signals[i].untilAt then
			table.remove(MatchStore.signals, i)
		end
	end
	if not running then
		phrasesOpen, signalsOpen = false, false
		return
	end
	local talk, signal = canTalk(), canSignal()
	if not talk then
		phrasesOpen = false
	end
	if not signal then
		signalsOpen = false
		if Controller.signalPick then
			Controller.pickSignal(nil)
		end
	end
	refs.phrases.Visible = phrasesOpen
	refs.signals.Visible = signalsOpen
	refs.phrases.Title.Text = Lang.t("social.phrases")
	refs.signals.Title.Text = Lang.t("social.signals")
	for id, button in refs.phraseButtons do
		button.Text = Lang.t("phrase." .. id)
	end
	for kind, button in refs.signalButtons do
		button.Text = SIGNAL_ICON[kind] .. " " .. Lang.t("signal." .. kind)
	end
	-- The feed hides under an open menu.
	refs.feedFrame.Visible = not phrasesOpen and not signalsOpen
	local shown = {}
	for _, line in feed do
		if now - line.at <= FEED_SECONDS then
			table.insert(shown, line)
		end
	end
	for i, label in refs.feedLines do
		local line = shown[i]
		label.Visible = line ~= nil
		if line then
			label.Text = line.text
			label.TextColor3 = line.color
			local fade = math.clamp((now - line.at - (FEED_SECONDS - 1.5)) / 1.5, 0, 1)
			label.TextTransparency = fade
			label.TextStrokeTransparency = 0.35 + fade * 0.65
		end
	end
	updateBoard(state)
end

function SocialView.reset()
	SocialView.closeAll()
	table.clear(feed)
	clearMarks()
	if Controller.signalPick then
		Controller.pickSignal(nil)
	end
end

return SocialView
