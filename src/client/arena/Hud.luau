--!nonstrict
-- Match HUD. Top: four side badges with influence and the timer. Bottom right (clear of
-- the movement stick): order buttons and the three squad cards plus "All". Supplies sit
-- next to "Recruit". Also: recruit panel, toasts, countdown, notices and intro hints.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local MapPanel = require(script.Parent.MapPanel)

local Hud = {}

local gui: ScreenGui
local refs = {}
local toastUntil = 0
local recruitOpen = false
local leaveOpen = false

local function showKeys(): boolean
	return UserInputService.KeyboardEnabled
end

local function keyHint(key: string): string
	return if showKeys() then "  [" .. key .. "]" else ""
end

-- Top bar ---------------------------------------------------------------------------------

local function buildTop()
	local top = Ui.make("Frame", {
		Name = "Top",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(560, 54),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = top,
	})
	refs.badges = {}
	for seatId = 1, 4 do
		if seatId == 3 then
			local timer = Ui.make("Frame", {
				Name = "Timer",
				LayoutOrder = 25,
				Size = UDim2.fromOffset(92, 50),
				BackgroundColor3 = Ui.colors.panel,
				BackgroundTransparency = 0.15,
				Parent = top,
			}, { Ui.corner(10) })
			refs.timer = Ui.label({
				Size = UDim2.fromScale(1, 1),
				FontFace = Ui.fontBold,
				TextSize = 26,
				Text = "6:30",
				Parent = timer,
			})
		end
		local badge = Ui.make("Frame", {
			Name = "Seat" .. seatId,
			LayoutOrder = seatId * 10,
			Size = UDim2.fromOffset(110, 46),
			BackgroundColor3 = Ui.colors.panel,
			BackgroundTransparency = 0.15,
			Parent = top,
		}, { Ui.corner(10) })
		local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, 1)
		stroke.Parent = badge
		local symbol = Ui.label({
			Position = UDim2.fromOffset(4, 5),
			Size = UDim2.fromOffset(36, 36),
			BackgroundTransparency = 0,
			FontFace = Ui.fontBold,
			TextSize = 20,
			Parent = badge,
		})
		Ui.corner(18).Parent = symbol
		local name = Ui.label({
			Position = UDim2.fromOffset(44, 3),
			Size = UDim2.new(1, -48, 0, 16),
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			TextColor3 = Ui.colors.textDim,
			Parent = badge,
		})
		local score = Ui.label({
			Position = UDim2.fromOffset(44, 18),
			Size = UDim2.new(1, -48, 0, 26),
			TextSize = 22,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = badge,
		})
		refs.badges[seatId] = { frame = badge, stroke = stroke, symbol = symbol, name = name, score = score }
	end
	refs.notice = Ui.label({
		Name = "Notice",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 64),
		Size = UDim2.fromOffset(520, 24),
		FontFace = Ui.fontBold,
		TextSize = 16,
		TextStrokeTransparency = 0.5,
		Parent = gui,
	})
	refs.toast = Ui.label({
		Name = "Toast",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 92),
		Size = UDim2.fromOffset(460, 30),
		BackgroundTransparency = 0.25,
		BackgroundColor3 = Ui.colors.panel,
		TextSize = 15,
		Visible = false,
		Parent = gui,
	})
	Ui.corner(8).Parent = refs.toast
	refs.hint = Ui.label({
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -170),
		Size = UDim2.fromOffset(420, 40),
		BackgroundTransparency = 0.1,
		BackgroundColor3 = Ui.colors.accent,
		TextColor3 = Color3.new(0, 0, 0),
		FontFace = Ui.fontBold,
		TextSize = 16,
		Visible = false,
		Parent = gui,
	})
	Ui.corner(10).Parent = refs.hint
	refs.countdown = Ui.label({
		Name = "Countdown",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(300, 120),
		FontFace = Ui.fontBold,
		TextSize = 96,
		TextStrokeTransparency = 0.3,
		Visible = false,
		Parent = gui,
	})
end

-- Leave menu --------------------------------------------------------------------------------

local function buildMenu()
	local button = Ui.button({
		Name = "MenuButton",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.fromOffset(48, 48),
		Text = "≡",
		TextSize = 26,
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	})
	local dialog = Ui.make("Frame", {
		Name = "LeaveDialog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(340, 150),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		ZIndex = 20,
		Parent = gui,
	}, { Ui.corner(14), Ui.padding(14) })
	local text = Ui.label({ Size = UDim2.new(1, 0, 0, 60), TextSize = 17, ZIndex = 21, Parent = dialog })
	local yes = Ui.button({
		Position = UDim2.new(0, 0, 1, -52),
		Size = UDim2.new(0.5, -6, 0, 52),
		BackgroundColor3 = Ui.colors.bad,
		ZIndex = 21,
		Parent = dialog,
	})
	local no = Ui.button({
		Position = UDim2.new(0.5, 6, 1, -52),
		Size = UDim2.new(0.5, -6, 0, 52),
		ZIndex = 21,
		Parent = dialog,
	})
	button.Activated:Connect(function()
		leaveOpen = not leaveOpen
	end)
	yes.Activated:Connect(function()
		leaveOpen = false
		Controller.leaveMatch()
	end)
	no.Activated:Connect(function()
		leaveOpen = false
	end)
	refs.leave = { button = button, dialog = dialog, text = text, yes = yes, no = no }
end

-- Map and "To commander" (left side, under the menu button) ------------------------------

local function buildMapButtons()
	refs.map = Ui.button({
		Name = "MapButton",
		Position = UDim2.fromOffset(8, 64),
		Size = UDim2.fromOffset(96, 48),
		TextSize = 16,
		BackgroundColor3 = Ui.colors.panel,
		Parent = gui,
	})
	refs.map.Activated:Connect(function()
		MapPanel.toggle()
	end)
	refs.toCommander = Ui.button({
		Name = "ToCommander",
		Position = UDim2.fromOffset(8, 120),
		Size = UDim2.fromOffset(170, 48),
		TextSize = 16,
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Visible = false,
		Parent = gui,
	})
	refs.toCommander.Activated:Connect(function()
		CameraController.recenter()
	end)
end

-- Target chooser: shown when one tap hits several targets (e.g. cargo inside a beacon ring).
local function buildChooser()
	local frame = Ui.make("Frame", {
		Name = "Chooser",
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(220, 40),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Visible = false,
		ZIndex = 30,
		Parent = gui,
	}, { Ui.corner(12), Ui.padding(8) })
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = frame,
	})
	local title = Ui.label({
		LayoutOrder = 0,
		Size = UDim2.new(1, 0, 0, 22),
		FontFace = Ui.fontBold,
		TextSize = 14,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 31,
		Parent = frame,
	})
	refs.chooser = { frame = frame, title = title, buttons = {}, openedAt = 0 }
end

-- options: { { text = string, action = () -> () } }, best first.
function Hud.showChooser(screenPos: Vector2, options)
	local chooser = refs.chooser
	for _, button in chooser.buttons do
		button:Destroy()
	end
	chooser.buttons = {}
	chooser.title.Text = Lang.t("hud.chooseTarget")
	for i, option in options do
		local button = Ui.button({
			LayoutOrder = i,
			Size = UDim2.new(1, 0, 0, 48),
			Text = option.text,
			TextSize = 16,
			ZIndex = 31,
			Parent = chooser.frame,
		})
		button.Activated:Connect(function()
			chooser.frame.Visible = false
			option.action()
		end)
		table.insert(chooser.buttons, button)
	end
	local height = 16 + 22 + #options * 54
	chooser.frame.Size = UDim2.fromOffset(220, height)
	local inset = gui.AbsolutePosition
	local size = gui.AbsoluteSize
	local x = math.clamp(screenPos.X - inset.X, 120, size.X - 120)
	local y = math.clamp(screenPos.Y - inset.Y - 16, height + 8, size.Y - 8)
	chooser.frame.Position = UDim2.fromOffset(x, y)
	chooser.frame.Visible = true
	chooser.openedAt = os.clock()
end

function Hud.hideChooser()
	refs.chooser.frame.Visible = false
end

function Hud.isChooserOpen(): boolean
	return refs.chooser.frame.Visible
end

-- Bottom cluster ----------------------------------------------------------------------------

local CARD_W, CARD_H, GAP = 100, 66, 8

local function buildCluster()
	local width = CARD_W * 3 + 70 + GAP * 3
	local cluster = Ui.make("Frame", {
		Name = "Cluster",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -10),
		Size = UDim2.fromOffset(width, CARD_H + 52 + GAP),
		BackgroundTransparency = 1,
		Parent = gui,
	})
	-- Order buttons row
	local orderW = (width - GAP * 2) / 3
	local function orderButton(index: number, color: Color3?)
		return Ui.button({
			Position = UDim2.fromOffset((index - 1) * (orderW + GAP), 0),
			Size = UDim2.fromOffset(orderW, 52),
			BackgroundColor3 = color or Ui.colors.panel,
			TextSize = 16,
			Parent = cluster,
		})
	end
	refs.follow = orderButton(1)
	refs.returnBase = orderButton(2)
	refs.recruit = orderButton(3, Color3.fromRGB(150, 110, 40))
	refs.recruit.TextYAlignment = Enum.TextYAlignment.Top
	refs.supplies = Ui.label({
		Position = UDim2.new(0, 0, 1, -22),
		Size = UDim2.new(1, 0, 0, 20),
		TextSize = 13,
		TextColor3 = Color3.fromRGB(255, 240, 200),
		Parent = refs.recruit,
	})
	refs.recruit.Text = ""
	refs.recruitTitle = Ui.label({
		Position = UDim2.fromOffset(0, 5),
		Size = UDim2.new(1, 0, 0, 22),
		FontFace = Ui.fontBold,
		TextSize = 16,
		Parent = refs.recruit,
	})
	refs.follow.Activated:Connect(function()
		Controller.order("Follow")
	end)
	refs.returnBase.Activated:Connect(function()
		Controller.order("ReturnBase")
	end)
	refs.recruit.Activated:Connect(function()
		Controller.recruitPanelToggle:fire(nil)
	end)

	-- Cards row: All + three squads
	local cardsY = 52 + GAP
	refs.all = Ui.button({
		Position = UDim2.fromOffset(0, cardsY),
		Size = UDim2.fromOffset(70, CARD_H),
		BackgroundColor3 = Ui.colors.panel,
		TextSize = 16,
		Parent = cluster,
	})
	refs.allStroke = refs.all:FindFirstChildOfClass("UIStroke")
	refs.all.Activated:Connect(function()
		Controller.select(nil)
	end)
	refs.cards = {}
	for slot = 1, 3 do
		local card = Ui.button({
			Position = UDim2.fromOffset(70 + GAP + (slot - 1) * (CARD_W + GAP), cardsY),
			Size = UDim2.fromOffset(CARD_W, CARD_H),
			BackgroundColor3 = Ui.colors.panel,
			Parent = cluster,
		})
		card.Text = ""
		local key = Ui.label({
			Position = UDim2.fromOffset(5, 3),
			Size = UDim2.fromOffset(16, 16),
			TextSize = 12,
			TextColor3 = Ui.colors.textDim,
			Text = tostring(slot),
			Parent = card,
		})
		local title = Ui.label({
			Position = UDim2.fromOffset(20, 3),
			Size = UDim2.new(1, -24, 0, 20),
			FontFace = Ui.fontBold,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = card,
		})
		local barBack = Ui.make("Frame", {
			Position = UDim2.fromOffset(6, 26),
			Size = UDim2.new(1, -12, 0, 7),
			BackgroundColor3 = Color3.fromRGB(20, 20, 20),
			BorderSizePixel = 0,
			Parent = card,
		}, { Ui.corner(3) })
		local barFill = Ui.make("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Ui.colors.good,
			BorderSizePixel = 0,
			Parent = barBack,
		}, { Ui.corner(3) })
		local status = Ui.label({
			Position = UDim2.fromOffset(4, 36),
			Size = UDim2.new(1, -8, 0, 28),
			TextSize = 12,
			TextColor3 = Ui.colors.textDim,
			Parent = card,
		})
		card.Activated:Connect(function()
			Controller.select(slot)
		end)
		refs.cards[slot] = {
			card = card,
			stroke = card:FindFirstChildOfClass("UIStroke"),
			key = key,
			title = title,
			barBack = barBack,
			barFill = barFill,
			status = status,
		}
	end
end

-- Recruit panel -----------------------------------------------------------------------------

local function buildRecruitPanel()
	local panel = Ui.make("Frame", {
		Name = "RecruitPanel",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -(CARD_H + 52 + GAP + 20)),
		Size = UDim2.fromOffset(3 * 124 + 2 * GAP + 24, 232),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Visible = false,
		ZIndex = 10,
		Parent = gui,
	}, { Ui.corner(14) })
	local title = Ui.label({
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -80, 0, 28),
		FontFace = Ui.fontBold,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 11,
		Parent = panel,
	})
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 6),
		Size = UDim2.fromOffset(48, 32),
		Text = "✕",
		ZIndex = 11,
		Parent = panel,
	})
	close.Activated:Connect(function()
		Controller.recruitPanelToggle:fire(false)
	end)
	local cards = {}
	for i, unitType in RulesConfig.unitOrder do
		local stats = RulesConfig.units[unitType]
		local card = Ui.button({
			Position = UDim2.fromOffset(12 + (i - 1) * (124 + GAP), 42),
			Size = UDim2.fromOffset(124, 178),
			BackgroundColor3 = Ui.colors.panelLight,
			ZIndex = 11,
			Parent = panel,
		})
		card.Text = ""
		local icon = Ui.label({
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(1, 0, 0, 36),
			TextSize = 30,
			Text = stats.icon,
			ZIndex = 12,
			Parent = card,
		})
		local name = Ui.label({
			Position = UDim2.fromOffset(4, 40),
			Size = UDim2.new(1, -8, 0, 20),
			FontFace = Ui.fontBold,
			TextSize = 16,
			ZIndex = 12,
			Parent = card,
		})
		local cost = Ui.label({
			Position = UDim2.fromOffset(4, 60),
			Size = UDim2.new(1, -8, 0, 20),
			TextSize = 15,
			TextColor3 = Ui.colors.accent,
			FontFace = Ui.fontBold,
			ZIndex = 12,
			Parent = card,
		})
		local role = Ui.label({
			Position = UDim2.fromOffset(4, 82),
			Size = UDim2.new(1, -8, 0, 32),
			TextSize = 12,
			TextColor3 = Ui.colors.textDim,
			ZIndex = 12,
			Parent = card,
		})
		local counter = Ui.label({
			Position = UDim2.fromOffset(4, 114),
			Size = UDim2.new(1, -8, 0, 30),
			TextSize = 12,
			TextColor3 = Ui.colors.good,
			ZIndex = 12,
			Parent = card,
		})
		local reason = Ui.label({
			Position = UDim2.fromOffset(4, 146),
			Size = UDim2.new(1, -8, 0, 28),
			TextSize = 12,
			TextColor3 = Ui.colors.bad,
			ZIndex = 12,
			Parent = card,
		})
		card.Activated:Connect(function()
			Controller.recruit(unitType)
		end)
		cards[unitType] =
			{ card = card, icon = icon, name = name, cost = cost, role = role, counter = counter, reason = reason }
	end
	refs.recruitPanel = { panel = panel, title = title, cards = cards }
	Controller.recruitPanelToggle:connect(function(open)
		if open == nil then
			recruitOpen = not recruitOpen
		else
			recruitOpen = open
		end
	end)
end

-- Helpers -------------------------------------------------------------------------------------

local function recruitBlockReason(seat, unitType: string?): string?
	local state = MatchStore.state
	if not state or state.phase ~= "Running" or not MatchStore.isStarted() then
		return "phase"
	end
	if seat.recruitType then
		return "busy"
	end
	local alive = #MatchStore.mySquads()
	if alive >= RulesConfig.maxSquads then
		return "limit"
	end
	if unitType and seat.supplies < RulesConfig.units[unitType].cost then
		return "supplies"
	end
	return nil
end

-- Slot that the server will use for the pending recruit (lowest free).
local function recruitSlot(): number?
	local used = {}
	for _, squad in MatchStore.mySquads() do
		used[squad.slot] = true
	end
	for slot = 1, RulesConfig.maxSquads do
		if not used[slot] then
			return slot
		end
	end
	return nil
end

local function isCarrier(squad): boolean
	local cargo = MatchStore.state and MatchStore.state.cargo
	return cargo ~= nil and cargo.carrier == squad.id
end

local function squadStatus(squad): string
	if isCarrier(squad) then
		return Lang.t("status.Carrying")
	end
	local target = squad.target
	if target == RulesConfig.cargoTargetId then
		return Lang.t("status.Cargo")
	end
	local targetName = if target and MapConfig.nodeById[target] then Lang.t(MapConfig.nodeById[target].nameKey) else ""
	if squad.mode == "Hold" then
		return Lang.t("status.Hold")
	elseif squad.mode == "Follow" then
		return Lang.t("status.Follow")
	elseif squad.mode == "ReturnBase" then
		return if squad.moving then Lang.t("status.ReturnBase") else Lang.t("status.AtBase")
	end
	return if squad.moving then Lang.t("status.Moving", targetName) else Lang.t("status.At", targetName)
end

function Hud.toast(text: string, kind: string?)
	refs.toast.Text = text
	refs.toast.TextColor3 = if kind == "error" then Color3.fromRGB(255, 160, 150) else Ui.colors.text
	refs.toast.Visible = true
	toastUntil = os.clock() + 2.5
end

function Hud.onEvents(events)
	local mine = MatchStore.mySeat()
	for _, event in events do
		if event.kind == "capture" then
			local seat = MatchStore.seat(event.seat)
			if seat and event.node then
				local who = if event.seat == mine
					then Lang.t("hud.you")
					else Ui.sideSymbol(seat.side) .. " " .. seat.name
				Hud.toast(Lang.t("hud.captured", who, Lang.t(MapConfig.node(event.node).nameKey)))
			end
		elseif event.kind == "recovery" and event.seat == mine then
			Hud.toast(Lang.t("hud.freeGuards"))
		elseif event.kind == "cargoSpawn" then
			Hud.toast(Lang.t("cargo.spawned"))
		elseif event.kind == "cargoPickup" then
			local seat = MatchStore.seat(event.seat)
			if event.seat == mine then
				Hud.toast(Lang.t("cargo.pickedYou"))
			elseif seat then
				Hud.toast(Lang.t("cargo.pickedOther", Ui.sideSymbol(seat.side) .. " " .. seat.name))
			end
		elseif event.kind == "cargoDrop" then
			Hud.toast(Lang.t("cargo.dropped"))
		elseif event.kind == "cargoDelivered" then
			local seat = MatchStore.seat(event.seat)
			local who = if event.seat == mine
				then Lang.t("hud.you")
				elseif seat then Ui.sideSymbol(seat.side) .. " " .. seat.name
				else "?"
			Hud.toast(Lang.t("cargo.deliveredBy", who, RulesConfig.cargoSupplies))
		elseif event.kind == "cargoExpired" then
			Hud.toast(Lang.t("cargo.expired"))
		end
	end
end

-- Per frame -----------------------------------------------------------------------------------

function Hud.update(_dt: number)
	local state = MatchStore.state
	local mySeatId = MatchStore.mySeat()
	local running = state ~= nil and state.phase == "Running" and MatchStore.results == nil
	local visible = running and mySeatId ~= nil
	gui.Enabled = running
	refs.cluster = refs.cluster or gui:FindFirstChild("Cluster")
	local tutorial = MatchStore.isTutorial()
	refs.cluster.Visible = visible
	refs.leave.button.Visible = visible and not tutorial
	refs.map.Visible = visible
	refs.map.Text = "🗺 " .. Lang.t("map.button") .. (if showKeys() then " [M]" else "")
	refs.toCommander.Visible = visible and CameraController.isInspecting()
	-- The training card sits under the top bar: move toasts below it.
	refs.toast.Position = UDim2.new(0.5, 0, 0, if tutorial then 168 else 92)
	refs.toCommander.Text = Lang.t("hud.toCommander") .. keyHint("Space")
	if not visible or MapPanel.isOpen() then
		refs.chooser.frame.Visible = false
	end
	if not state then
		return
	end
	local now = os.clock()
	local tick = MatchStore.estimateTick()

	-- Timer and badges
	local left = MatchStore.secondsLeft()
	refs.timer.Text = if tutorial then Lang.t("tutorial.title") else Lang.formatTime(left)
	refs.timer.TextSize = if tutorial then 16 else 26
	refs.timer.TextColor3 = if tick >= RulesConfig.lastMinuteTick
		then (if math.sin(now * 6) > 0 then Ui.colors.bad else Ui.colors.text)
		else Ui.colors.text
	local best = -1
	for _, seat in state.seats do
		best = math.max(best, seat.score)
	end
	for seatId, badge in refs.badges do
		local seat = state.seats[seatId]
		if seat then
			local color = Ui.sideColor(seat.side)
			badge.symbol.BackgroundColor3 = color
			badge.symbol.Text = Ui.sideSymbol(seat.side)
			local label = if seatId == mySeatId then Lang.t("hud.you") else seat.name
			if seat.mode ~= "Human" then
				label ..= " · " .. Lang.t("hud.bot")
			end
			badge.name.Text = label
			badge.score.Text = (if seat.score == best and best > 0 then "★ " else "") .. tostring(seat.score)
			badge.stroke.Color = color
			badge.stroke.Transparency = if seatId == mySeatId then 0 else 0.7
		end
	end

	-- Countdown
	local countdown = MatchStore.countdownLeft()
	if countdown > 0 then
		refs.countdown.Visible = true
		refs.countdown.Text = tostring(math.ceil(countdown))
	elseif countdown > -0.8 then
		refs.countdown.Visible = true
		refs.countdown.Text = Lang.t("countdown.go")
	else
		refs.countdown.Visible = false
	end

	-- Notices by priority: last minute, cargo warning, center timers
	local notice = ""
	local toCenter = (RulesConfig.centerOpenTick - tick) * RulesConfig.tickSeconds
	local cargoIn = nil
	if not state.cargo then
		for _, spawnTick in RulesConfig.cargoSpawnTicks do
			if tick >= spawnTick - RulesConfig.cargoWarningTicks and tick < spawnTick then
				cargoIn = (spawnTick - tick) * RulesConfig.tickSeconds
			end
		end
	end
	if tutorial then
		notice = ""
	elseif tick >= RulesConfig.lastMinuteTick and tick < RulesConfig.lastMinuteTick + 50 then
		notice = Lang.t("hud.lastMinute")
	elseif cargoIn then
		notice = "💎 " .. Lang.t("cargo.warning", Lang.formatTime(cargoIn))
	elseif toCenter > 0 and toCenter <= 30 then
		notice = Lang.t("hud.centerOpensIn", Lang.formatTime(toCenter))
	elseif toCenter <= 0 and toCenter > -5 then
		notice = Lang.t("hud.centerOpen")
	end
	refs.notice.Text = notice

	if refs.toast.Visible and now > toastUntil then
		refs.toast.Visible = false
	end

	-- Leave dialog
	refs.leave.dialog.Visible = visible and leaveOpen
	refs.leave.text.Text = Lang.t("hud.leaveConfirm")
	refs.leave.yes.Text = Lang.t("hud.yes")
	refs.leave.no.Text = Lang.t("hud.no")

	if not visible then
		refs.hint.Visible = false
		refs.recruitPanel.panel.Visible = false
		return
	end
	local seat = state.seats[mySeatId]

	-- Hints
	local hint = nil
	if MatchStore.isStarted() and not tutorial then
		if not Controller.firstOrderDone then
			hint = Lang.t("hud.firstHint")
		elseif not Controller.firstRecruitDone and tick > 50 and #MatchStore.mySquads() < 2 then
			hint = Lang.t("hud.recruitHint")
		end
	end
	refs.hint.Visible = hint ~= nil
	refs.hint.Text = hint or ""

	-- Order buttons
	refs.follow.Text = Lang.t("order.Follow") .. keyHint("F")
	refs.returnBase.Text = Lang.t("order.ReturnBase") .. keyHint("R")
	refs.recruitTitle.Text = Lang.t("hud.recruit") .. keyHint("B")
	refs.supplies.Text = string.format("⛁ %d / %d", seat.supplies, RulesConfig.maxSupplies)

	-- Cards
	local selectedSlot = Controller.selectedSlot
	refs.all.Text = Lang.t("hud.all") .. (if showKeys() then "\n[4]" else "")
	refs.allStroke.Transparency = if selectedSlot == nil then 0 else 0.75
	refs.allStroke.Thickness = if selectedSlot == nil then 3 else 1
	local pendingSlot = if seat.recruitType then recruitSlot() else nil
	for slot, card in refs.cards do
		local squad = MatchStore.squadBySlot(slot)
		local isSelected = squad ~= nil and (selectedSlot == nil or selectedSlot == slot)
		card.stroke.Transparency = if isSelected then 0 elseif selectedSlot == slot then 0.2 else 0.75
		card.stroke.Thickness = if isSelected or selectedSlot == slot then 3 else 1
		card.key.Visible = showKeys()
		if squad then
			local stats = RulesConfig.units[squad.unitType]
			card.title.Text = (if isCarrier(squad) then "💎 " else "")
				.. stats.icon
				.. " "
				.. Lang.t("unit." .. squad.unitType)
			card.barBack.Visible = true
			local ratio = squad.hp / squad.maxHp
			card.barFill.Size = UDim2.fromScale(ratio, 1)
			card.barFill.BackgroundColor3 = if ratio > 0.5
				then Ui.colors.good
				elseif ratio > 0.25 then Ui.colors.accent
				else Ui.colors.bad
			card.status.Text = squadStatus(squad)
			card.card.BackgroundColor3 = Ui.colors.panel
		elseif pendingSlot == slot then
			local secondsLeft = math.max(0, ((seat.recruitReadyTick or tick) - tick) * RulesConfig.tickSeconds)
			card.title.Text = RulesConfig.units[seat.recruitType].icon .. " " .. Lang.t("unit." .. seat.recruitType)
			card.barBack.Visible = true
			card.barFill.Size = UDim2.fromScale(
				1
					- secondsLeft
						/ (math.max(1, seat.recruitTotalTicks or RulesConfig.recruitTicks) * RulesConfig.tickSeconds),
				1
			)
			card.barFill.BackgroundColor3 = Ui.colors.accent
			card.status.Text = Lang.t("hud.recruiting", string.format("%.1f", secondsLeft))
			card.card.BackgroundColor3 = Ui.colors.panelLight
		else
			card.title.Text = Lang.t("hud.empty")
			card.barBack.Visible = false
			card.status.Text = ""
			card.card.BackgroundColor3 = Ui.colors.disabled
		end
	end

	-- Recruit panel
	local panel = refs.recruitPanel
	panel.panel.Visible = recruitOpen
	if recruitOpen then
		panel.title.Text = Lang.t("recruit.title") .. "   ⛁ " .. seat.supplies
		for unitType, card in panel.cards do
			local stats = RulesConfig.units[unitType]
			local reason = recruitBlockReason(seat, unitType)
			card.name.Text = Lang.t("unit." .. unitType)
			card.cost.Text = "⛁ " .. stats.cost
			card.role.Text = Lang.t("role." .. unitType)
			card.counter.Text = Lang.t("recruit.counter", Lang.t("unit." .. stats.counters))
			card.reason.Text = if reason then Lang.t("err." .. reason) else Lang.t("recruit.arrives")
			card.reason.TextColor3 = if reason then Ui.colors.bad else Ui.colors.textDim
			card.card.BackgroundColor3 = if reason then Ui.colors.disabled else Ui.colors.panelLight
			card.card.AutoButtonColor = reason == nil
		end
	end
end

function Hud.start()
	gui = Ui.screen("FB_Hud", 5, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	buildTop()
	buildMenu()
	buildMapButtons()
	buildChooser()
	buildCluster()
	buildRecruitPanel()
	refs.cluster = gui:FindFirstChild("Cluster")
	Controller.toast:connect(Hud.toast)
end

function Hud.reset()
	recruitOpen = false
	leaveOpen = false
	refs.toast.Visible = false
	refs.chooser.frame.Visible = false
end

return Hud
