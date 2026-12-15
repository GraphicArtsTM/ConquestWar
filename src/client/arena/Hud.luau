--!nonstrict
-- Match HUD.
--   Top: four side badges with influence and the timer; under them the economy bar
--        (gold, wood, population, workers on gold / wood with - and + buttons).
--   Left: menu, map, home, the hero button (🎮 drive the hero / 🤖 let it act on its own),
--         "To commander" (while looking around with a driven hero).
--   Bottom right (clear of the movement stick): order buttons (Follow / Hold / Return, only
--        while an army is selected) and Build, and army cards: All and one card per unit type.
--   Above the cluster: the build panel or the panel of the selected building (training
--        queue, research, construction progress).
-- Also: placement bar, toasts, countdown, notices, hints and the eliminated overlay.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local HeroControl = require(script.Parent.HeroControl)
local MapPanel = require(script.Parent.MapPanel)
local SettingsView = require(script.Parent.SettingsView)
local BuildMode = require(script.Parent.BuildMode)

local Hud = {}

local gui: ScreenGui
local layer: Frame -- everything of the HUD, drawn larger on big screens (stage 8k)
local zoom = 1
local refs = {}
local lastGold: number?, lastWood: number? = nil, nil -- stage 8h: resource bumps
local toastUntil = 0
local ALERT_SECONDS = 20

local buildOpen = false
local leaveOpen = false
local lastAlarm = 0
local lastTowerWarn = -100
local panelFor: number? = nil -- building id the panel was built for
local panelType: string? = nil

local CLUSTER_W = 400
local GAP = 6
local STRIP_H = 32 -- "selected: ..." strip above the order buttons
local ORDER_H = 66 -- the order buttons (concept 11): a picture over the word
local CLUSTER_H = STRIP_H + GAP + ORDER_H + GAP + 64

local function showKeys(): boolean
	return UserInputService.KeyboardEnabled
end

local function keyHint(key: string): string
	return if showKeys() then " [" .. key .. "]" else ""
end

local function costText(gold: number, wood: number): string
	local parts = {}
	if gold > 0 then
		table.insert(parts, "💰" .. gold)
	end
	if wood > 0 then
		table.insert(parts, "🌲" .. wood)
	end
	return table.concat(parts, " ")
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

-- Top bar ---------------------------------------------------------------------------------

local function buildTop()
	local top = Ui.make("Frame", {
		Name = "Top",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.fromOffset(520, 52),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 5),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = top,
	})
	refs.badges = {}
	for seatId = 1, 4 do
		if seatId == 3 then
			local timer = Ui.make("Frame", {
				Name = "Timer",
				LayoutOrder = 25,
				Size = UDim2.fromOffset(80, 48),
				BackgroundColor3 = Ui.colors.panel,
				BackgroundTransparency = 0.15,
				Parent = top,
			}, { Ui.corner(10) })
			Art.skin(timer, "kit_plaque", 12)
			refs.timer = Ui.label({
				Size = UDim2.fromScale(1, 1),
				FontFace = Ui.fontBold,
				TextSize = 22,
				Text = "12:00",
				Parent = timer,
			})
			Ui.outline(refs.timer, nil, 1.5)
		end
		local badge = Ui.make("Frame", {
			Name = "Seat" .. seatId,
			LayoutOrder = seatId * 10,
			Size = UDim2.fromOffset(102, 50),
			BackgroundColor3 = Ui.colors.panel,
			BackgroundTransparency = 0.15,
			Parent = top,
		}, { Ui.corner(10) })
		local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, 1)
		stroke.Parent = badge
		-- wood under the badge (stage 8f); the stroke stays as the side colour ring
		Art.skin(badge, "kit_wood", 12, { textStroke = true })
		-- stage 8t: everything sits inside the wood border (the name used to cross its top edge)
		local symbol = Ui.label({
			Position = UDim2.fromOffset(8, 9),
			Size = UDim2.fromOffset(32, 32),
			BackgroundTransparency = 0,
			FontFace = Ui.fontBold,
			TextSize = 18,
			Parent = badge,
		})
		Ui.corner(16).Parent = symbol
		local name = Ui.label({
			Position = UDim2.fromOffset(44, 8),
			Size = UDim2.new(1, -52, 0, 13),
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			TextColor3 = Ui.colors.textDim,
			Parent = badge,
		})
		local score = Ui.label({
			Position = UDim2.fromOffset(44, 20),
			Size = UDim2.new(1, -52, 0, 22),
			TextSize = 19,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = badge,
		})
		refs.badges[seatId] = { frame = badge, stroke = stroke, symbol = symbol, name = name, score = score }
	end

	-- Economy bar
	local eco = Ui.make("Frame", {
		Name = "Economy",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 60),
		Size = UDim2.fromOffset(560, 40),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.15,
		Parent = layer,
	}, { Ui.corner(10) })
	Art.skin(eco, "kit_wood", 14)
	local function value(x: number, w: number)
		return Ui.label({
			Position = UDim2.fromOffset(x, 0),
			Size = UDim2.fromOffset(w, 40),
			FontFace = Ui.fontBold,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			Parent = eco,
		})
	end
	refs.gold = value(10, 80)
	refs.wood = value(92, 80)
	refs.pop = value(174, 84)
	Art.lead(refs.gold, "res_gold", 26)
	Art.lead(refs.wood, "res_wood", 26)
	Art.lead(refs.pop, "res_pop", 26)
	local minus = Ui.button({
		Position = UDim2.fromOffset(262, 3),
		Size = UDim2.fromOffset(34, 34),
		Text = "-",
		TextSize = 20,
		Parent = eco,
	})
	refs.goldWorkers = Ui.label({
		Position = UDim2.fromOffset(298, 0),
		Size = UDim2.fromOffset(62, 40),
		FontFace = Ui.fontBold,
		TextSize = 15,
		Parent = eco,
	})
	local plus = Ui.button({
		Position = UDim2.fromOffset(362, 3),
		Size = UDim2.fromOffset(34, 34),
		Text = "+",
		TextSize = 20,
		Parent = eco,
	})
	refs.woodWorkers = Ui.label({
		Position = UDim2.fromOffset(400, 0),
		Size = UDim2.fromOffset(64, 40),
		FontFace = Ui.fontBold,
		TextSize = 15,
		Parent = eco,
	})
	-- "-" moves a worker from gold to wood, "+" from wood to gold.
	minus.Activated:Connect(function()
		Controller.setGoldWorkers(Controller.goldWorkers() - 1)
	end)
	plus.Activated:Connect(function()
		Controller.setGoldWorkers(Controller.goldWorkers() + 1)
	end)
	refs.hero = Ui.label({
		Position = UDim2.fromOffset(468, 0),
		Size = UDim2.fromOffset(88, 40),
		FontFace = Ui.fontBold,
		TextSize = 15,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		Parent = eco,
	})
	refs.eco = eco

	refs.notice = Ui.label({
		Name = "Notice",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 104),
		Size = UDim2.fromOffset(520, 22),
		FontFace = Ui.fontBold,
		TextSize = 15,
		TextStrokeTransparency = 0.5,
		Parent = layer,
	})
	refs.toast = Ui.label({
		Name = "Toast",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 128),
		Size = UDim2.fromOffset(460, 30),
		BackgroundTransparency = 0.25,
		BackgroundColor3 = Ui.colors.panel,
		TextSize = 15,
		Visible = false,
		Parent = layer,
	})
	Ui.corner(8).Parent = refs.toast
	refs.hint = Ui.label({
		Name = "Hint",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 162),
		Size = UDim2.fromOffset(460, 42),
		BackgroundTransparency = 0.1,
		BackgroundColor3 = Ui.colors.accent,
		TextColor3 = Color3.fromRGB(60, 36, 18),
		FontFace = Ui.fontBold,
		TextSize = 15,
		Visible = false,
		Parent = layer,
	})
	Ui.corner(10).Parent = refs.hint
	Art.skin(refs.hint, "kit_caption", 14) -- stage 8t: the parchment caption of the kit
	refs.countdown = Ui.label({
		Name = "Countdown",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(300, 120),
		FontFace = Ui.fontBold,
		TextSize = 96,
		TextStrokeTransparency = 0.3,
		Visible = false,
		Parent = layer,
	})
end

-- Leave menu --------------------------------------------------------------------------------

local function buildMenu()
	-- the gear in the top right corner (concept 11): leave the match, or the settings
	local button = Ui.kitButton("wood", {
		Name = "MenuButton",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(54, 54),
		Text = "",
		Parent = layer,
	}, 12)
	local cog = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(38, 38),
		BackgroundTransparency = 1,
		Parent = button,
	}) :: ImageLabel
	if not Art.apply(cog, "kit_gear") then
		button.Text = "⚙"
		button.TextSize = 26
	end
	local dialog = Ui.make("Frame", {
		Name = "LeaveDialog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(340, 150),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		ZIndex = 20,
		Parent = layer,
	}, { Ui.corner(14), Ui.padding(14) })
	local text = Ui.label({ Size = UDim2.new(1, -46, 0, 60), TextSize = 17, ZIndex = 21, Parent = dialog })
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
	-- the settings in a match (stage 7n): sound, snow, classic looks
	local settings = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(40, 36),
		Text = "⚙",
		TextSize = 18,
		ZIndex = 21,
		Parent = dialog,
	})
	settings.Activated:Connect(function()
		leaveOpen = false
		SettingsView.open()
	end)
	refs.leave = { button = button, dialog = dialog, text = text, yes = yes, no = no }
end

local function buildMapButtons()
	refs.map = Ui.button({
		Name = "MapButton",
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.fromOffset(132, 48),
		TextSize = 16,
		BackgroundColor3 = Ui.colors.panel,
		Parent = layer,
	})
	refs.map.Activated:Connect(function()
		MapPanel.toggle()
	end)
	refs.home = Ui.button({
		Name = "HomeButton",
		Position = UDim2.fromOffset(8, 64),
		Size = UDim2.fromOffset(96, 48),
		TextSize = 15,
		BackgroundColor3 = Ui.colors.panel,
		Parent = layer,
	})
	refs.home.Activated:Connect(function()
		local th = MatchStore.myTownHall()
		if th then
			Controller.selectBuilding(th.id)
			local x, z = MatchStore.buildingCenter(th)
			CameraController.inspect(Vector3.new(x, 0, z))
		end
	end)
	-- One button for the hero: take it over, or let it fight on its own.
	refs.heroMode = Ui.button({
		Name = "HeroMode",
		Position = UDim2.fromOffset(8, 120),
		Size = UDim2.fromOffset(236, 48),
		TextSize = 15,
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Visible = false,
		Parent = layer,
	})
	Art.lead(refs.heroMode, "unit_Hero", 36, 6)
	refs.heroMode.Activated:Connect(function()
		Hud.toggleHero()
	end)
	-- 2 v 2: send the ally 100 gold / 100 wood.
	refs.giftGold = Ui.button({
		Name = "GiftGold",
		Position = UDim2.fromOffset(252, 120),
		Size = UDim2.fromOffset(96, 48),
		TextSize = 14,
		BackgroundColor3 = Color3.fromRGB(150, 120, 50),
		Visible = false,
		Parent = layer,
	})
	refs.giftGold.Activated:Connect(function()
		Controller.gift("gold")
	end)
	refs.giftWood = Ui.button({
		Name = "GiftWood",
		Position = UDim2.fromOffset(354, 120),
		Size = UDim2.fromOffset(96, 48),
		TextSize = 14,
		BackgroundColor3 = Color3.fromRGB(110, 85, 55),
		Visible = false,
		Parent = layer,
	})
	refs.giftWood.Activated:Connect(function()
		Controller.gift("wood")
	end)
	refs.toCommander = Ui.button({
		Name = "ToCommander",
		Position = UDim2.fromOffset(8, 176),
		Size = UDim2.fromOffset(170, 48),
		TextSize = 15,
		BackgroundColor3 = Color3.fromRGB(70, 110, 170),
		Visible = false,
		Parent = layer,
	})
	refs.toCommander.Activated:Connect(function()
		CameraController.recenter()
	end)
	-- Appears for a while after an attack on my camp: one tap shows where.
	refs.alert = Ui.button({
		Name = "AlertButton",
		Position = UDim2.fromOffset(112, 64),
		Size = UDim2.fromOffset(150, 48),
		TextSize = 15,
		BackgroundColor3 = Color3.fromRGB(170, 60, 50),
		Visible = false,
		Parent = layer,
	})
	refs.alert.Activated:Connect(function()
		Hud.goToAlert()
	end)
end

-- Q / the hero button: drive the hero or let it act on its own.
function Hud.toggleHero()
	if not HeroControl.hasHero() then
		return
	end
	local auto = not HeroControl.isAuto()
	HeroControl.toggle()
	Hud.toast(if auto then "🤖 " .. Lang.t("hero.autoOn") else "🎮 " .. Lang.t("hero.manualOn"), "good")
end

-- The camera jumps to the last attack on my camp (G / the alert button).
function Hud.goToAlert(): boolean
	if MatchStore.alertAt and os.clock() - MatchStore.alertTime <= ALERT_SECONDS then
		CameraController.inspect(MatchStore.alertAt)
		return true
	end
	return false
end

-- Bottom cluster: orders and army cards ---------------------------------------------------------

local CARD_TYPES = { "All", "Guard", "Ranger", "Rider", "Ram" }
local cardsFlashUntil = 0

local function buildCluster()
	local cluster = Ui.make("Frame", {
		Name = "Cluster",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -10),
		Size = UDim2.fromOffset(CLUSTER_W, CLUSTER_H),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	-- What is selected, and a clear button.
	local strip = Ui.make("Frame", {
		Name = "Selection",
		Size = UDim2.fromOffset(CLUSTER_W, STRIP_H),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.15,
		Parent = cluster,
	}, { Ui.corner(8) })
	Art.skin(strip, "kit_wood", 10)
	refs.selText = Ui.label({
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -120, 1, 0),
		TextSize = 14,
		TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = strip,
	})
	refs.selClear = Ui.button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -3, 0.5, 0),
		Size = UDim2.fromOffset(108, STRIP_H - 6),
		TextSize = 13,
		BackgroundColor3 = Color3.fromRGB(96, 52, 48),
		Parent = strip,
	})
	refs.selClear.Activated:Connect(function()
		Controller.clearSelection()
	end)
	-- Phones have no Shift: this toggle makes taps on the ground / beacons queue up instead.
	refs.queueToggle = Ui.button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -114, 0.5, 0),
		Size = UDim2.fromOffset(92, STRIP_H - 6),
		TextSize = 13,
		Visible = false,
		Parent = strip,
	})
	refs.queueToggle.Activated:Connect(function()
		Controller.queueMode = not Controller.queueMode
	end)
	refs.selStrip = strip

	local orderY = STRIP_H + GAP
	local orderW = (CLUSTER_W - GAP * 3) / 4
	-- a big wood button: the picture over the word, the key in the corner (concept 11)
	refs.orderParts = {}
	local function orderButton(index: number, kind: string, icon: string): TextButton
		local button = Ui.kitButton(kind, {
			Position = UDim2.fromOffset((index - 1) * (orderW + GAP), orderY),
			Size = UDim2.fromOffset(orderW, ORDER_H),
			Text = "",
			Parent = cluster,
		}, 14)
		local picture = Art.image(icon, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 8),
			Size = UDim2.fromOffset(30, 30),
			Parent = button,
		})
		local word = Ui.label({
			Position = UDim2.new(0, 8, 1, -29),
			Size = UDim2.new(1, -16, 0, 22),
			FontFace = Ui.fontTitle,
			TextWrapped = false,
			Parent = button,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 8, Parent = word })
		word.TextScaled = true
		Ui.outline(word, nil, 1.4)
		local key = Ui.label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -11, 0, 9), -- stage 8t: inside the border, not on its corner
			Size = UDim2.fromOffset(22, 14),
			FontFace = Ui.fontBold,
			TextSize = 12,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = Color3.fromRGB(255, 220, 150),
			Parent = button,
		})
		refs.orderParts[button] = { word = word, key = key, picture = picture }
		return button
	end
	refs.follow = orderButton(1, "wood", "order_rally")
	refs.hold = orderButton(2, "wood", "order_stop")
	refs.returnBase = orderButton(3, "wood", "bld_TownHall")
	refs.buildButton = orderButton(4, "gold", "order_repair")
	refs.follow.Activated:Connect(function()
		Controller.order("Follow")
	end)
	refs.hold.Activated:Connect(function()
		Controller.order("Hold")
	end)
	refs.returnBase.Activated:Connect(function()
		Controller.order("ReturnBase")
	end)
	refs.buildButton.Activated:Connect(function()
		Hud.toggleBuildMenu()
	end)
	refs.cards = {}
	local cardY = orderY + ORDER_H + GAP
	local cardW = (CLUSTER_W - GAP * 4) / 5
	for i, kind in CARD_TYPES do
		local card = Ui.button({
			Name = "Card" .. kind,
			Position = UDim2.fromOffset((i - 1) * (cardW + GAP), cardY),
			Size = UDim2.fromOffset(cardW, 64),
			BackgroundColor3 = Ui.colors.panel,
			Parent = cluster,
		})
		local stroke = card:FindFirstChildOfClass("UIStroke")
		local title = Ui.label({
			Position = UDim2.fromOffset(0, 4),
			Size = UDim2.new(1, 0, 0, 26),
			TextSize = if kind == "All" then 15 else 22,
			FontFace = Ui.fontBold,
			Parent = card,
		})
		local count = Ui.label({
			Position = UDim2.fromOffset(0, 30),
			Size = UDim2.new(1, 0, 0, 24),
			TextSize = 15,
			TextColor3 = Ui.colors.textDim,
			Parent = card,
		})
		-- a check mark on the corner of a selected card: the pack's tick, sitting on the border
		-- so it never covers the word or the picture (8t)
		local mark: GuiObject = Art.image("icon_check", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -4, 0, 4),
			Size = UDim2.fromOffset(22, 22),
			ZIndex = card.ZIndex + 3,
			Visible = false,
			Parent = card,
		}) or Ui.label({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -4, 0, 4),
			Size = UDim2.fromOffset(18, 18),
			Text = "✔",
			TextSize = 15,
			FontFace = Ui.fontBold,
			TextColor3 = Ui.colors.accent,
			ZIndex = card.ZIndex + 3,
			Visible = false,
			Parent = card,
		})
		card.Activated:Connect(function()
			Controller.toggleCard(kind)
		end)
		local picture = if kind == "All"
			then nil
			else Art.image(Art.unit(kind), {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, 2),
				Size = UDim2.fromOffset(28, 28),
				Parent = card,
			})
		refs.cards[kind] =
			{ card = card, stroke = stroke, title = title, count = count, mark = mark, picture = picture }
	end
	refs.cluster = cluster
	-- An order with nothing selected: the cards blink to show where to choose.
	Controller.needSelection:connect(function()
		cardsFlashUntil = os.clock() + 1.2
	end)
end

-- Side panel (build menu / selected building) -------------------------------------------------

local function buildPanel()
	local panel = Ui.make("ScrollingFrame", {
		Name = "SidePanel",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -(10 + CLUSTER_H + 10)),
		Size = UDim2.fromOffset(CLUSTER_W, 230),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.08,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		BorderSizePixel = 0,
		Visible = false,
		Parent = layer,
	}, { Ui.corner(12), Ui.padding(8) })
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = panel,
	})
	local header = Ui.make("Frame", {
		LayoutOrder = 0,
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	local title = Ui.label({
		Size = UDim2.new(1, -44, 1, 0),
		FontFace = Ui.fontBold,
		TextSize = 17,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = header,
	})
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(40, 34),
		Text = "✕",
		TextSize = 16,
		Parent = header,
	})
	close.Activated:Connect(function()
		Hud.closePanels()
	end)
	local info = Ui.label({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 20),
		AutomaticSize = Enum.AutomaticSize.Y, -- stage 8p: two lines of a description fit
		TextSize = 14,
		TextWrapped = true,
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local barBack = Ui.make("Frame", {
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 8),
		BackgroundColor3 = Color3.fromRGB(20, 20, 20),
		BorderSizePixel = 0,
		Parent = panel,
	}, { Ui.corner(4) })
	local barFill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Ui.colors.good,
		BorderSizePixel = 0,
		Parent = barBack,
	}, { Ui.corner(4) })
	local grid = Ui.make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = panel,
	})
	-- stage 8p: the level-up gets a full-width row of its own above the grid
	local wide = Ui.make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = panel,
	})
	grid.LayoutOrder = 4
	Ui.make("UIGridLayout", {
		CellSize = UDim2.new(0.5, -4, 0, 58),
		CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	refs.panel = {
		frame = panel,
		title = title,
		info = info,
		barBack = barBack,
		barFill = barFill,
		grid = grid,
		wide = wide,
		buttons = {}, -- { button, name, sub, update = () -> () }
	}
end

-- Hover tooltip (PC): numbers behind a panel button, shown to the left of the panel.
local tipFor: GuiObject? = nil
local tipText: (() -> string)? = nil

local function buildTip()
	refs.tip = Ui.label({
		Name = "Tooltip",
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(260, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Color3.fromRGB(18, 20, 26),
		BackgroundTransparency = 0.05,
		TextSize = 14,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 20,
		Visible = false,
		Parent = layer,
	})
	Ui.corner(8).Parent = refs.tip
	Ui.padding(8).Parent = refs.tip
end

local function hideTip()
	tipFor = nil
	tipText = nil
	refs.tip.Visible = false
end

local function updateTip()
	local target = tipFor
	if not target or not tipText or not target.Parent or not refs.panel.frame.Visible then
		if refs.tip.Visible then
			hideTip()
		end
		return
	end
	local text = tipText()
	if text == "" then
		refs.tip.Visible = false
		return
	end
	refs.tip.Text = text
	local origin = layer.AbsolutePosition
	refs.tip.Position = UDim2.fromOffset(
		(target.AbsolutePosition.X - origin.X) / zoom - 8,
		(target.AbsolutePosition.Y - origin.Y) / zoom
	)
	refs.tip.Visible = true
end

local function clearPanelButtons()
	for _, entry in refs.panel.buttons do
		entry.button:Destroy()
	end
	refs.panel.buttons = {}
	hideTip()
end

-- A two-line action button in the panel grid. `update()` returns (title, subtitle, blocked?).
-- `tip()` (optional) gives the hover text: health, damage, what a level or research does.
local function addPanelButton(
	order: number,
	onClick: () -> (),
	update: () -> (string, string, boolean),
	tip: (() -> string)?,
	artKey: string?,
	wide: boolean?
)
	local button = Ui.button({
		LayoutOrder = order,
		Size = if wide then UDim2.new(1, 0, 0, 64) else nil,
		BackgroundColor3 = Ui.colors.panelLight,
		Parent = if wide then refs.panel.wide else refs.panel.grid,
	})
	-- A picture on the left replaces the emoji at the start of the title.
	local picture = Art.image(artKey, {
		Position = UDim2.fromOffset(4, 7),
		Size = UDim2.fromOffset(44, 44),
		Parent = button,
	})
	local textX = if picture then 52 else 4
	local name = Ui.label({
		Position = UDim2.fromOffset(textX, 4),
		Size = UDim2.new(1, -(textX + 4), 0, 24),
		FontFace = Ui.fontBold,
		TextSize = 14,
		TextScaled = true, -- stage 8p: a long name shrinks a little instead of losing its end
		TextWrapped = false,
		Parent = button,
	})
	Ui.make("UITextSizeConstraint", { MinTextSize = 10, MaxTextSize = 14, Parent = name })
	local sub = Ui.label({
		Position = UDim2.fromOffset(textX, 28),
		Size = UDim2.new(1, -(textX + 4), 0, if wide then 32 else 26),
		TextSize = 13,
		TextScaled = true,
		TextWrapped = true,
		TextColor3 = Ui.colors.textDim,
		Parent = button,
	})
	Ui.make("UITextSizeConstraint", { MinTextSize = 9, MaxTextSize = 13, Parent = sub })
	button.Activated:Connect(onClick)
	if tip then
		button.MouseEnter:Connect(function()
			-- Mouse only: a tap on a phone also "enters" the button and the tip would stay.
			local last = UserInputService:GetLastInputType()
			if
				last ~= Enum.UserInputType.MouseMovement
				and last ~= Enum.UserInputType.MouseButton1
				and last ~= Enum.UserInputType.MouseButton2
				and last ~= Enum.UserInputType.MouseWheel
			then
				return
			end
			tipFor = button
			tipText = tip
		end)
		button.MouseLeave:Connect(function()
			if tipFor == button then
				hideTip()
			end
		end)
	end
	table.insert(refs.panel.buttons, { button = button, name = name, sub = sub, update = update, picture = picture })
end

-- Tooltip texts -----------------------------------------------------------------------------
local function pct(multiplier: number): number
	return math.floor(math.abs(multiplier - 1) * 100 + 0.5)
end

local function unitTip(kind: string, trainerLevel: number): string
	if kind == "Worker" then
		return Lang.t("tip.worker")
	end
	local stats = RulesConfig.units[kind]
	local bonus = 1 + RulesConfig.levelEffects.unitBonus * (trainerLevel - 1)
	local hp = math.floor(stats.maxHp * bonus + 0.5)
	local damage = math.floor(stats.damage * bonus + 0.5)
	if stats.buildingsOnly then
		return Lang.t("tip.ram", hp, damage)
	end
	local beats = if stats.counters then Lang.t("unit." .. stats.counters) else "-"
	return Lang.t("tip.unit", hp, damage, stats.range, stats.vsBuildings, beats)
end

local function buildingTip(btype: string): string
	local stats = RulesConfig.buildings[btype]
	if stats.attack then
		return Lang.t("tip.buildingShoots", stats.maxHp, stats.attack.damage, stats.attack.range)
	end
	return Lang.t("tip.building", stats.maxHp)
end

local RESEARCH_TIP = {
	Axes = { "axesWood" },
	Picks = { "picksGold" },
	Weapons1 = { "weapons1" },
	Weapons2 = { "weapons2" },
	Armor1 = { "armor1" },
	Armor2 = { "armor2" },
	Masonry = { "masonryHp", "masonryTower" },
	HeroSword1 = { "heroSword1" },
	HeroSword2 = { "heroSword2" },
	HeroArmor1 = { "heroArmor1" },
	HeroArmor2 = { "heroArmor2" },
	HeroVitality1 = { "heroVitality1" },
	HeroVitality2 = { "heroVitality2" },
}

local function researchTip(rid: string): string
	local keys = RESEARCH_TIP[rid]
	if not keys then
		return ""
	end
	local values = {}
	for i, key in keys do
		values[i] = pct(RulesConfig.effects[key] or 1)
	end
	return Lang.t("tip.research." .. rid, table.unpack(values))
end

-- What the next level of a building (number id) or an own beacon (string id) gives.
local function upgradeTip(target: number | string): string
	local effects = RulesConfig.levelEffects
	if type(target) == "string" then
		local beacon = MatchStore.beacon(target)
		local nextLevel = ((beacon and beacon.level) or 1) + 1
		local attack = RulesConfig.beaconAttack[nextLevel]
		if not attack then
			return ""
		end
		return Lang.t("tip.beaconLevel", attack.damage, attack.range, RulesConfig.beaconLevelGold[nextLevel] or 0)
	end
	local b = MatchStore.building(target)
	if not b then
		return ""
	end
	local level = b.level or 1
	local nextLevel = level + 1
	if nextLevel > RulesConfig.maxLevel then
		return ""
	end
	local stats = RulesConfig.buildings[b.btype]
	local lines = {
		Lang.t(
			"tip.levelNext",
			nextLevel,
			math.floor(stats.maxHp * effects.hp[level] + 0.5),
			math.floor(stats.maxHp * effects.hp[nextLevel] + 0.5)
		),
	}
	if stats.attack then
		table.insert(
			lines,
			Lang.t(
				"tip.levelArrows",
				math.floor(stats.attack.damage * effects.attack[level] + 0.5),
				math.floor(stats.attack.damage * effects.attack[nextLevel] + 0.5),
				effects.range[nextLevel]
			)
		)
	end
	if #stats.trains > 0 and b.btype ~= "TownHall" then
		table.insert(lines, Lang.t("tip.levelSquads", math.floor(effects.unitBonus * 100 * (nextLevel - 1) + 0.5)))
	end
	if b.btype == "House" then
		table.insert(lines, Lang.t("tip.levelPop", effects.housePop))
	elseif b.btype == "TownHall" then
		table.insert(lines, Lang.t("tip.levelPop", effects.hallPop))
	end
	return table.concat(lines, "\n")
end

local function buildMenuButtons()
	clearPanelButtons()
	for i, btype in RulesConfig.buildingOrder do
		local stats = RulesConfig.buildings[btype]
		addPanelButton(i, function()
			local reason = Controller.buildBlock(btype)
			if reason then
				Controller.toast:fire(Controller.errorText(reason), "error")
				return
			end
			buildOpen = false
			BuildMode.begin(btype)
		end, function()
			local reason = Controller.buildBlock(btype)
			local sub = costText(stats.gold, stats.wood)
			if reason == "requires" and stats.requires then
				sub = Lang.t("err.needs", Lang.t("building." .. stats.requires))
			elseif reason == "limit" then
				sub = Lang.t("err.limit")
			end
			return stats.icon .. " " .. Lang.t("building." .. btype), sub, reason ~= nil
		end, function()
			return Lang.t("buildingDesc." .. btype) .. "\n" .. buildingTip(btype)
		end, Art.building(btype))
	end
end

-- "Upgrade to level N" for a building (number id) or an own beacon (string id).
local function addUpgradeButton(order: number, target: number | string, hintKey: string?)
	addPanelButton(order, function()
		local _, reason = Controller.upgradeBlock(target)
		if reason then
			Controller.toast:fire(Controller.errorText(reason), "error")
			return
		end
		Controller.upgrade(target)
	end, function()
		local cost, reason = Controller.upgradeBlock(target)
		local current = if type(target) == "number" then MatchStore.building(target) else MatchStore.beacon(target)
		local level = (current and current.level) or 1
		if reason == "maxLevel" or not cost then
			return "⭐ " .. Lang.t("upgrade.max"), Lang.t("upgrade.level", level), true
		end
		local sub = costText(cost.gold, cost.wood)
		if reason == "busy" then
			sub = Lang.t("panel.inProgress")
		elseif reason == "hallLevel" then
			sub = Lang.t("err.hallLevel")
		elseif reason == nil and hintKey then
			sub = sub .. "  " .. Lang.t(hintKey)
		end
		return "⬆ " .. Lang.t("upgrade.button", level + 1), sub, reason ~= nil
	end, function()
		return upgradeTip(target)
	end, nil, true)
	refs.panel.buttons[#refs.panel.buttons].main = true
end

local function buildBuildingButtons(b)
	clearPanelButtons()
	local stats = RulesConfig.buildings[b.btype]
	local order = 0
	-- Next level (better model, stronger building / squads): first, the panel's main choice
	-- (stage 8p), drawn in gold while it can be taken.
	if RulesConfig.levels[b.btype] then
		order += 1
		addUpgradeButton(order, b.id, "upgrade.hint." .. b.btype)
	end
	for _, kind in stats.trains do
		order += 1
		local gold, wood = RulesConfig.trainCost(kind)
		local icon = if kind == "Worker" then "👷" else RulesConfig.units[kind].icon
		addPanelButton(order, function()
			Controller.train(b.id, kind)
		end, function()
			local reason = Controller.trainBlock(kind)
			local sub = costText(gold, wood)
			if reason == "pop" then
				sub = Lang.t("err.pop")
			end
			return icon .. " " .. Lang.t("unit." .. kind), sub, reason ~= nil
		end, function()
			local current = MatchStore.building(b.id)
			return unitTip(kind, (current and current.level) or 1)
		end, Art.unit(kind))
	end
	for _, rid in stats.research do
		order += 1
		local rs = RulesConfig.researches[rid]
		addPanelButton(order, function()
			Controller.research(b.id, rid)
		end, function()
			local reason = Controller.researchBlock(rid)
			local sub = costText(rs.gold, rs.wood)
			if reason == "done" then
				sub = "✔ " .. Lang.t("panel.done")
			elseif reason == "requires" and rs.requires then
				sub = Lang.t("err.needs", Lang.t("research." .. rs.requires))
			elseif reason == "busy" then
				sub = Lang.t("panel.inProgress")
			end
			return rs.icon .. " " .. Lang.t("research." .. rid), sub, reason ~= nil
		end, function()
			return researchTip(rid)
		end, Art.research(rid))
	end
	-- Rally point: the next tap on the ground sets where new squads gather.
	if #stats.trains > 0 and b.btype ~= "TownHall" then
		order += 1
		addPanelButton(order, function()
			Controller.beginRally(b.id)
		end, function()
			local picking = Controller.rallyPick == b.id
			return "🚩 " .. Lang.t("rally.button"),
				if picking then Lang.t("rally.picking") else Lang.t("rally.sub"),
				false
		end, function()
			return Lang.t("tip.rally")
		end, "order_rally")
	end
	-- Cancel the last queued item (refund).
	if #stats.trains > 0 then
		order += 1
		addPanelButton(order, function()
			Controller.cancelTrain(b.id)
		end, function()
			local current = MatchStore.building(b.id)
			local empty = not current or current.queueLength == 0
			return "✖ " .. Lang.t("panel.cancel"), Lang.t("panel.refund"), empty
		end, function()
			return Lang.t("tip.cancel")
		end)
	end
	-- Repair: the nearest workers come and mend the building for wood.
	order += 1
	addPanelButton(order, function()
		local current = MatchStore.building(b.id)
		if not current then
			return
		end
		if not current.repair and current.hp >= current.maxHp then
			Controller.toast:fire(Controller.errorText("full"), "error")
			return
		end
		Controller.setRepair(b.id, not current.repair)
	end, function()
		local current = MatchStore.building(b.id)
		if current and current.repair then
			return Lang.t("repair.off"), Lang.t("repair.active"), false
		end
		local full = not current or current.hp >= current.maxHp
		return Lang.t("repair.on"), if full then Lang.t("repair.full") else Lang.t("repair.sub"), full
	end, function()
		return Lang.t("repair.tip", RulesConfig.repair.workers)
	end, "order_repair")
end

local function beaconGold(beacon): number
	local base = if beacon.id == "C" then RulesConfig.centerBeaconGold else RulesConfig.sideBeaconGold
	return base + (RulesConfig.beaconLevelGold[beacon.level or 1] or 0)
end

function Hud.toggleBuildMenu()
	if BuildMode.isActive() then
		BuildMode.cancel()
		return
	end
	buildOpen = not buildOpen
	if buildOpen then
		Controller.selectBuilding(nil)
	end
end

function Hud.closePanels()
	buildOpen = false
	Controller.selectBeacon(nil)
end

function Hud.panelsOpen(): boolean
	return buildOpen or Controller.selectedBuildingId ~= nil or Controller.selectedBeaconId ~= nil
end

-- Placement bar (while BuildMode is active) ----------------------------------------------------

local function buildPlaceBar()
	local bar = Ui.make("Frame", {
		Name = "PlaceBar",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -(10 + CLUSTER_H + 10)),
		Size = UDim2.fromOffset(CLUSTER_W, 96),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.08,
		Visible = false,
		Parent = layer,
	}, { Ui.corner(12), Ui.padding(8) })
	Art.skin(bar, "kit_wood", 18)
	local text = Ui.label({
		Size = UDim2.new(1, 0, 0, 30),
		TextSize = 14,
		Parent = bar,
	})
	local place = Ui.button({
		Position = UDim2.new(0, 0, 1, -48),
		Size = UDim2.new(0.5, -4, 0, 48),
		BackgroundColor3 = Color3.fromRGB(60, 130, 70),
		Parent = bar,
	})
	local cancel = Ui.button({
		Position = UDim2.new(0.5, 4, 1, -48),
		Size = UDim2.new(0.5, -4, 0, 48),
		Parent = bar,
	})
	place.Activated:Connect(function()
		BuildMode.confirm()
	end)
	cancel.Activated:Connect(function()
		BuildMode.cancel()
	end)
	refs.placeBar = { frame = bar, text = text, place = place, cancel = cancel }
end

-- Eliminated overlay ------------------------------------------------------------------------------

local function buildEliminated()
	local frame = Ui.make("Frame", {
		Name = "Eliminated",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(380, 150),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Visible = false,
		ZIndex = 15,
		Parent = layer,
	}, { Ui.corner(14), Ui.padding(12) })
	Art.skin(frame, "kit_wood", 22)
	local title = Ui.label({
		Size = UDim2.new(1, 0, 0, 30),
		FontFace = Ui.fontBold,
		TextSize = 22,
		TextColor3 = Ui.colors.bad,
		ZIndex = 16,
		Parent = frame,
	})
	local text = Ui.label({
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(1, 0, 0, 40),
		TextSize = 15,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 16,
		Parent = frame,
	})
	local leave = Ui.button({
		Position = UDim2.new(0, 0, 1, -48),
		Size = UDim2.new(0.5, -4, 0, 48),
		BackgroundColor3 = Ui.colors.bad,
		ZIndex = 16,
		Parent = frame,
	})
	local watch = Ui.button({
		Position = UDim2.new(0.5, 4, 1, -48),
		Size = UDim2.new(0.5, -4, 0, 48),
		ZIndex = 16,
		Parent = frame,
	})
	leave.Activated:Connect(function()
		Controller.leaveMatch()
	end)
	watch.Activated:Connect(function()
		refs.elim.dismissed = true
	end)
	refs.elim = { frame = frame, title = title, text = text, leave = leave, watch = watch, dismissed = false }
end

-- Toasts and events ----------------------------------------------------------------------------------

local shownMapFor: string? = nil -- the match whose map was announced (stage 7u)

function Hud.toast(text: string, kind: string?)
	refs.toast.Text = text
	refs.toast.TextColor3 = if kind == "error"
		then Color3.fromRGB(255, 160, 150)
		elseif kind == "good" then Color3.fromRGB(170, 240, 170)
		else Ui.colors.text
	refs.toast.Visible = true
	toastUntil = os.clock() + 2.5
end

local function myHeroId(): number?
	local seat = MatchStore.mySeatInfo()
	return seat and seat.hero and seat.hero.id
end

local function isMyWorker(id: number?): boolean
	local state = MatchStore.state
	if id and state then
		for _, w in state.workers do
			if w.id == id then
				return w.seat == MatchStore.mySeat()
			end
		end
	end
	return false
end

function Hud.onEvents(events)
	local mine = MatchStore.mySeat()
	local now = os.clock()
	for _, event in events do
		local kind = event.kind
		if kind == "capture" then
			if event.node then
				local text = Lang.t("hud.captured", seatLabel(event.seat), Lang.t(MapConfig.node(event.node).nameKey))
				if event.seat == mine then
					text ..= "  ⬆ " .. Lang.t("upgrade.beaconTip")
				end
				Hud.toast(text)
			end
		elseif kind == "upgraded" and event.seat == mine and event.amount then
			local what = if event.node
				then Lang.t(MapConfig.node(event.node).nameKey)
				else Lang.t("building." .. tostring(event.text))
			Hud.toast("⬆ " .. Lang.t("upgrade.done", what, event.amount), "good")
		elseif
			kind == "attack"
			and (MatchStore.building(event.a) or event.node)
			and myHeroId() == event.b
			and not HeroControl.isAuto() -- a hero on its own keeps out of tower range itself
			and now - lastTowerWarn > 12
		then
			lastTowerWarn = now
			Hud.toast("🏹 " .. Lang.t("hero.towerWarn"), "error")
		elseif kind == "hitBuilding" or kind == "attack" then
			-- Alarm only for my buildings and workers (not my army fighting abroad).
			local target = if kind == "hitBuilding" then MatchStore.building(event.b) else nil
			local underAttack = (target ~= nil and target.seat == mine) or (kind == "attack" and isMyWorker(event.b))
			if underAttack then
				local x, z
				if target then
					x, z = MatchStore.buildingCenter(target)
				else
					x, z = MatchStore.workerPose(event.b)
				end
				if x and z then
					MatchStore.alertAt = Vector3.new(x, 0, z)
					MatchStore.alertTime = now
				end
			end
			if underAttack and now - lastAlarm > 10 then
				lastAlarm = now
				Hud.toast("⚠ " .. Lang.t("toast.underAttack") .. keyHint("G"), "error")
			end
		elseif kind == "trophy" and event.seat == mine and event.amount then
			local what = if event.text == "Hero"
				then Lang.t("trophy.hero")
				else Lang.t("building." .. tostring(event.text))
			Hud.toast("🏆 " .. Lang.t("toast.trophy", event.amount, what), "good")
		elseif kind == "heroDeath" and event.seat == mine then
			-- (other heroes falling is not news: every seat has a hero; your own kills show as trophies)
			Hud.toast(
				"💀 "
					.. Lang.t("toast.heroDown", math.floor(RulesConfig.hero.respawnTicks / RulesConfig.ticksPerSecond)),
				"error"
			)
		elseif kind == "heroRespawn" and event.seat == mine then
			Hud.toast("⚔ " .. Lang.t("toast.heroBack"), "good")
		elseif kind == "built" and event.seat == mine and event.text then
			Hud.toast(Lang.t("toast.built", Lang.t("building." .. event.text)), "good")
		elseif kind == "razed" and event.text then
			if event.seat == mine then
				Hud.toast(Lang.t("toast.lost", Lang.t("building." .. event.text)), "error")
			end
		elseif kind == "rankUp" and event.seat == mine then
			local squad = MatchStore.squad(event.a)
			local icon = if squad then RulesConfig.units[squad.unitType].icon else "⚔"
			Hud.toast(Lang.t("toast.rankUp", icon, string.rep("⭐", event.amount or 1)), "good")
		elseif kind == "research" and event.seat == mine and event.text then
			Hud.toast(Lang.t("toast.research", Lang.t("research." .. event.text)), "good")
		elseif kind == "eliminated" then
			if event.seat == mine then
				Hud.toast(Lang.t("elim.title"), "error")
			else
				Hud.toast(Lang.t("toast.eliminated", seatLabel(event.seat)))
			end
		elseif kind == "campCleared" then
			if event.seat == mine and event.text == "Banner" then
				Hud.toast("⭐ " .. Lang.t("camp.clearedBanner"), "good")
			elseif event.seat == mine then
				Hud.toast("💰 " .. Lang.t("camp.cleared", event.amount or 0), "good")
			elseif event.seat then
				Hud.toast("⚔ " .. Lang.t("camp.clearedOther", seatLabel(event.seat)))
			end
		elseif kind == "seatLeft" and event.text then
			Hud.toast("🚪 " .. Lang.t("toast.seatLeft", event.text))
		elseif kind == "seatJoined" and event.text and event.seat ~= mine then
			Hud.toast("⚔ " .. Lang.t("toast.seatJoined", event.text))
		elseif kind == "gift" and event.amount then
			local what = if event.text == "wood" then "🪵" else "💰"
			if event.b == mine then
				Hud.toast("🤝 " .. Lang.t("toast.giftIn", event.amount, what, seatLabel(event.seat)), "good")
			elseif event.seat == mine then
				Hud.toast("🤝 " .. Lang.t("toast.giftOut", event.amount, what), "good")
			end
		elseif kind == "campBack" then
			Hud.toast("⚔ " .. Lang.t("camp.back"))
		elseif kind == "repaired" and event.seat == mine then
			local b = MatchStore.building(event.a)
			if b then
				Hud.toast("🔧 " .. Lang.t("repair.done", Lang.t("building." .. b.btype)), "good")
			end
		elseif kind == "mineEmpty" then
			Hud.toast("⛏ " .. Lang.t("toast.mineEmpty"))
		elseif kind == "cargoSpawn" then
			Hud.toast(Lang.t("cargo.spawned"))
		elseif kind == "cargoPickup" then
			if event.seat == mine then
				Hud.toast(Lang.t("cargo.pickedYou"))
			else
				Hud.toast(Lang.t("cargo.pickedOther", seatLabel(event.seat)))
			end
		elseif kind == "cargoDrop" then
			Hud.toast(Lang.t("cargo.dropped"))
		elseif kind == "cargoDelivered" then
			Hud.toast(
				Lang.t(
					"cargo.deliveredBy",
					seatLabel(event.seat),
					costText(RulesConfig.cargoGold, RulesConfig.cargoWood)
				)
			)
		elseif kind == "cargoExpired" then
			Hud.toast(Lang.t("cargo.expired"))
		end
	end
end

-- Per frame -----------------------------------------------------------------------------------------

local function updateTop(state, mySeatId: number?, tutorial: boolean, now: number, tick: number)
	local left = MatchStore.secondsLeft()
	refs.timer.Text = if tutorial then Lang.t("tutorial.title") else Lang.formatTime(left)
	refs.timer.TextSize = if tutorial then 14 else 22
	refs.timer.TextColor3 = if tick >= MatchStore.lastMinuteTick()
		then (if math.sin(now * 6) > 0 then Ui.colors.bad else Ui.colors.text)
		else Ui.colors.text
	local best = -1
	for _, seat in state.seats do
		if seat.alive then
			best = math.max(best, seat.score)
		end
	end
	for seatId, badge in refs.badges do
		local seat = state.seats[seatId]
		badge.frame.Visible = seat ~= nil -- a duel has two seats
		if seat then
			local ally = mySeatId ~= nil and seatId ~= mySeatId and MatchStore.isAlly(mySeatId, seatId)
			local color = Ui.sideColor(seat.side)
			badge.symbol.BackgroundColor3 = if seat.alive then color else Ui.colors.disabled
			badge.symbol.Text = if seat.alive then Ui.sideSymbol(seat.side) else "✖"
			local label = if seatId == mySeatId then Lang.t("hud.you") else seat.name
			-- Bots are not marked (they play as ordinary rivals); a player who lost the
			-- connection is ("TakeoverBot" while the return window is open).
			if seat.mode == "TakeoverBot" then
				label ..= " · " .. Lang.t("hud.offline")
			end
			if ally then
				label = "🤝 " .. label
			end
			badge.name.Text = label
			badge.score.Text = (if seat.alive and seat.score == best and best > 0 then "⭐ " else "")
				.. tostring(seat.score)
			badge.score.TextColor3 = if seat.alive then Ui.colors.text else Ui.colors.textDim
			badge.stroke.Color = color
			badge.stroke.Transparency = if seatId == mySeatId then 0 else 0.7
		end
	end

	local countdown = MatchStore.countdownLeft()
	if countdown > 0 then
		refs.countdown.Visible = true
		refs.countdown.Text = tostring(math.ceil(countdown))
		-- the map of the match while it counts down (stage 7u: the valley or the Frost Vale)
		local mapKey = MapConfig.key
		local matchId = MatchStore.matchId()
		if matchId and shownMapFor ~= matchId and MapConfig.current.winter then
			shownMapFor = matchId
			Hud.toast("❄ " .. Lang.t("map." .. mapKey) .. ": " .. Lang.t("map.frostHint"))
		end
	elseif countdown > -0.8 then
		refs.countdown.Visible = true
		refs.countdown.Text = Lang.t("countdown.go")
	else
		refs.countdown.Visible = false
	end

	local notice = ""
	local toCenter = (MapConfig.centerOpenTick - tick) * RulesConfig.tickSeconds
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
	elseif tick >= MatchStore.lastMinuteTick() and tick < MatchStore.lastMinuteTick() + 80 then
		notice = Lang.t("hud.lastMinute")
	elseif cargoIn then
		notice = "💎 " .. Lang.t("cargo.warning", Lang.formatTime(cargoIn))
	elseif toCenter > 0 and toCenter <= 30 then
		notice = Lang.t("hud.centerOpensIn", Lang.formatTime(toCenter))
	elseif toCenter <= 0 and toCenter > -5 then
		notice = Lang.t("hud.centerOpen")
	end
	refs.notice.Text = notice
end

local function updateHero(seat)
	local hero = seat.hero
	if not hero then
		refs.hero.Text = ""
		return
	end
	if hero.alive then
		refs.hero.Text = string.format("⚔ %d", hero.hp)
		local share = hero.hp / math.max(1, hero.maxHp)
		refs.hero.TextColor3 = if share < 0.35
			then Ui.colors.bad
			elseif share < 0.7 then Color3.fromRGB(240, 200, 90)
			else Ui.colors.text
	else
		local left = math.max(0, math.ceil((hero.respawnTick - MatchStore.estimateTick()) / RulesConfig.ticksPerSecond))
		refs.hero.Text = "💀 " .. left
		refs.hero.TextColor3 = Ui.colors.bad
	end
end

local function updateEconomy(seat)
	updateHero(seat)
	-- stage 8h: a resource swells a little when a delivery raises it
	if lastGold and seat.gold > lastGold + 1 then
		Anim.bump(refs.gold, 0.12)
	end
	if lastWood and seat.wood > lastWood + 1 then
		Anim.bump(refs.wood, 0.12)
	end
	lastGold, lastWood = seat.gold, seat.wood
	refs.gold.Text = Art.tag(refs.gold, "💰") .. seat.gold
	refs.wood.Text = Art.tag(refs.wood, "🌲") .. seat.wood
	refs.pop.Text = Art.tag(refs.pop, "👥") .. string.format("%d/%d", seat.pop, seat.popCap)
	refs.pop.TextColor3 = if seat.pop >= seat.popCap then Ui.colors.bad else Ui.colors.text
	local gold = math.min(Controller.goldWorkers(), seat.workers)
	refs.goldWorkers.Text = "⛏ " .. gold
	refs.woodWorkers.Text = "👷🌲 " .. math.max(0, seat.workers - gold)
end

-- "Selected: 🛡 3 · 🏹 2" or a prompt to choose.
local function selectionText(squads): string
	if not Controller.hasSelection() then
		return Lang.t("select.none")
	end
	if #squads == 0 then
		return Lang.t("select.empty")
	end
	local counts = {}
	for _, squad in squads do
		counts[squad.unitType] = (counts[squad.unitType] or 0) + 1
	end
	local parts = {}
	for _, unitType in RulesConfig.unitOrder do
		if counts[unitType] then
			table.insert(parts, RulesConfig.units[unitType].icon .. " " .. counts[unitType])
		end
	end
	return Lang.t("select.some", table.concat(parts, " · "))
end

local function updateCluster()
	local squads = Controller.selectedSquads()
	local any = Controller.hasSelection()
	local canOrder = #squads > 0
	for button, spec in
		{
			[refs.follow] = { "🚩", "order.Follow", "F" },
			[refs.hold] = { "✋", "order.Hold", "X" },
			[refs.returnBase] = { "🏰", "order.ReturnBase", "R" },
			[refs.buildButton] = { "🔨", "order.build", "B" },
		}
	do
		local parts = refs.orderParts[button]
		parts.word.Text = (if parts.picture then "" else spec[1] .. " ") .. Lang.t(spec[2])
		parts.key.Text = if showKeys() then spec[3] else ""
	end
	-- Orders only while an army is selected; otherwise Build takes the whole row.
	for _, button in { refs.follow, refs.hold, refs.returnBase } do
		button.Visible = canOrder
	end
	local orderW = (CLUSTER_W - GAP * 3) / 4
	refs.buildButton.Position = UDim2.fromOffset(if canOrder then 3 * (orderW + GAP) else 0, STRIP_H + GAP)
	refs.buildButton.Size = UDim2.fromOffset(if canOrder then orderW else CLUSTER_W, ORDER_H)
	local group = Controller.selectionGroup()
	refs.selText.Text = (if group then "[" .. group .. "] " else "") .. selectionText(squads)
	refs.selText.TextColor3 = if canOrder then Ui.colors.text else Ui.colors.textDim
	local touch = UserInputService.TouchEnabled
	refs.queueToggle.Visible = touch and any
	if not any then
		Controller.queueMode = false
	end
	refs.queueToggle.Text = (if Controller.queueMode then "✔ " else "➕ ") .. Lang.t("queue.toggle")
	refs.queueToggle.BackgroundColor3 = if Controller.queueMode then Color3.fromRGB(70, 110, 60) else Ui.colors.panel
	refs.selText.Size = UDim2.new(1, if refs.queueToggle.Visible then -214 else -120, 1, 0)
	refs.selClear.Visible = any
	refs.selClear.Text = "✖ " .. Lang.t("select.clear") .. keyHint("Esc")

	local counts = { All = 0, Guard = 0, Ranger = 0, Rider = 0, Ram = 0 }
	for _, squad in MatchStore.mySquads() do
		counts.All += 1
		counts[squad.unitType] = (counts[squad.unitType] or 0) + 1
	end
	local flash = os.clock() < cardsFlashUntil and math.floor(os.clock() * 6) % 2 == 0
	for i, kind in CARD_TYPES do
		local card = refs.cards[kind]
		local state = Controller.cardState(if kind == "All" then nil else kind)
		card.title.Text = if kind == "All"
			then Lang.t("hud.all")
			elseif card.picture then ""
			else RulesConfig.units[kind].icon
		card.count.Text = tostring(counts[kind]) .. (if showKeys() then " [" .. i .. "]" else "")
		card.mark.Text = if state == "partial" then "•" else "✔"
		card.mark.Visible = state ~= nil and counts[kind] > 0
		if flash and counts[kind] > 0 then
			card.stroke.Color = Ui.colors.accent
			card.stroke.Transparency = 0
			card.stroke.Thickness = 3
		else
			card.stroke.Color = if state then Ui.colors.accent else Ui.colors.stroke
			card.stroke.Transparency = if state == "full" then 0 elseif state == "partial" then 0.35 else 0.75
			card.stroke.Thickness = if state == "full" then 3 elseif state == "partial" then 2 else 1
		end
		card.card.BackgroundColor3 = if state == "full"
			then Ui.colors.panelLight
			elseif counts[kind] > 0 then Ui.colors.panel
			else Ui.colors.disabled
	end
end

local function updatePanel()
	local panel = refs.panel
	local selectedId = Controller.selectedBuildingId
	local b = MatchStore.building(selectedId)
	if b and b.seat ~= MatchStore.mySeat() then
		b = nil
	end
	local beacon = if Controller.selectedBeaconId then MatchStore.beacon(Controller.selectedBeaconId) else nil
	if beacon and beacon.owner ~= MatchStore.mySeat() then
		beacon = nil
	end
	local open = buildOpen or b ~= nil or beacon ~= nil
	panel.frame.Visible = open and not BuildMode.isActive()
	if not open then
		panelFor = nil
		panelType = nil
		return
	end
	if beacon and not b and not buildOpen then
		local key = "beacon:" .. beacon.id
		if panelType ~= key then
			panelType = key
			panelFor = nil
			clearPanelButtons()
			addUpgradeButton(1, beacon.id, nil)
		end
		local level = beacon.level or 1
		local nodeDef = MapConfig.node(beacon.id)
		panel.title.Text = string.format("🗼 %s · %s", Lang.t(nodeDef.nameKey), Lang.t("upgrade.level", level))
		local attack = RulesConfig.beaconAttack[level]
		panel.info.Text = if attack
			then Lang.t("upgrade.beaconShoots", attack.damage, beaconGold(beacon))
			else Lang.t("upgrade.beaconInfo", beaconGold(beacon))
		local progress = beacon.upgradeProgress or 0
		panel.barBack.Visible = progress > 0
		if progress > 0 then
			panel.info.Text = Lang.t("upgrade.progress", level + 1, math.floor(progress * 100))
			panel.barFill.Size = UDim2.fromScale(progress, 1)
			panel.barFill.BackgroundColor3 = Color3.fromRGB(255, 205, 90)
		end
	elseif buildOpen and not b then
		if panelType ~= "build" then
			panelType = "build"
			panelFor = nil
			buildMenuButtons()
		end
		panel.title.Text = "🔨 " .. Lang.t("build.title")
		panel.info.Text = Lang.t("build.info")
		panel.barBack.Visible = false
	else
		local key = b.btype .. (if b.built then "+" else "-")
		if panelFor ~= b.id or panelType ~= key then
			panelFor = b.id
			panelType = key
			if b.built then
				buildBuildingButtons(b)
			else
				clearPanelButtons()
			end
		end
		local stats = RulesConfig.buildings[b.btype]
		local levelText = if RulesConfig.levels[b.btype] then " · " .. Lang.t("upgrade.level", b.level or 1) else ""
		panel.title.Text =
			string.format("%s %s%s  ❤ %d/%d", stats.icon, Lang.t("building." .. b.btype), levelText, b.hp, b.maxHp)
		panel.barBack.Visible = true
		if not b.built then
			panel.info.Text = Lang.t("panel.constructing", math.floor(b.progress * 100))
			panel.barFill.Size = UDim2.fromScale(b.progress, 1)
			panel.barFill.BackgroundColor3 = Ui.colors.accent
		elseif (b.upgradeProgress or 0) > 0 then
			panel.info.Text = Lang.t("upgrade.progress", (b.level or 1) + 1, math.floor(b.upgradeProgress * 100))
			panel.barFill.Size = UDim2.fromScale(b.upgradeProgress, 1)
			panel.barFill.BackgroundColor3 = Color3.fromRGB(255, 205, 90)
		elseif b.research then
			panel.info.Text = Lang.t("panel.researching", Lang.t("research." .. b.research))
			panel.barFill.Size = UDim2.fromScale(b.researchProgress, 1)
			panel.barFill.BackgroundColor3 = Color3.fromRGB(130, 170, 255)
		elseif b.queueKind then
			panel.info.Text = Lang.t("panel.queue", Lang.t("unit." .. b.queueKind), b.queueLength)
			panel.barFill.Size = UDim2.fromScale(b.queueProgress, 1)
			panel.barFill.BackgroundColor3 = Ui.colors.good
		else
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barBack.Visible = false
		end
	end
	for _, entry in panel.buttons do
		local title, sub, blocked = entry.update()
		if entry.picture then
			-- the picture stands for the emoji: "🛡 Guards" -> "Guards"
			title = string.match(title, "^%S+%s+(.+)$") or title
			entry.picture.ImageTransparency = if blocked then 0.45 else 0
		end
		entry.name.Text = title
		entry.sub.Text = sub
		entry.sub.TextColor3 = if blocked then Color3.fromRGB(240, 140, 130) else Ui.colors.textDim
		entry.button.BackgroundColor3 = if blocked then Ui.colors.disabled else Ui.colors.panelLight
		if entry.main then
			-- the level-up: a gold edge while it can be bought
			if not entry.edge then
				entry.edge = Ui.stroke(Color3.fromRGB(255, 205, 90), 3, 0)
				entry.edge.Parent = entry.button
			end
			entry.edge.Enabled = not blocked
			entry.name.TextColor3 = if blocked then Ui.colors.text else Color3.fromRGB(255, 225, 140)
		end
	end
	-- stage 8p: the panel grows to show every choice at once (scrolling only on short screens)
	local wideCount = 0
	for _, entry in panel.buttons do
		if entry.main then
			wideCount += 1
		end
	end
	local rows = math.ceil((#panel.buttons - wideCount) / 2) + wideCount
	local content = 16
		+ 34
		+ 6
		+ panel.info.AbsoluteSize.Y / zoom
		+ 6
		+ (if panel.barBack.Visible then 14 else 0)
		+ rows * 64
	local room = layer.AbsoluteSize.Y / zoom - (10 + CLUSTER_H + 10) - 190
	panel.frame.Size = UDim2.fromOffset(CLUSTER_W, math.floor(math.clamp(content, 150, math.max(230, room))))
end

local function updatePlaceBar()
	local bar = refs.placeBar
	local btype = BuildMode.btype
	bar.frame.Visible = btype ~= nil
	if not btype then
		return
	end
	local name = RulesConfig.buildings[btype].icon .. " " .. Lang.t("building." .. btype)
	local status
	if not BuildMode.hasSpot then
		status = Lang.t(if BuildMode.usesConfirm() then "build.hintTouch" else "build.hintPc")
	elseif BuildMode.valid then
		status = "✔ " .. Lang.t(if BuildMode.usesConfirm() then "build.hintTouch" else "build.hintPc")
	else
		status = "✖ " .. Controller.errorText(BuildMode.reason)
	end
	bar.text.Text = name .. " — " .. status
	bar.text.TextColor3 = if BuildMode.hasSpot and not BuildMode.valid
		then Color3.fromRGB(255, 150, 140)
		else Ui.colors.text
	bar.place.Visible = BuildMode.usesConfirm()
	bar.place.Text = Lang.t("build.place")
	bar.cancel.Text = Lang.t("build.cancel") .. keyHint("Esc")
	bar.cancel.Position = if BuildMode.usesConfirm() then UDim2.new(0.5, 4, 1, -48) else UDim2.new(0, 0, 1, -48)
	bar.cancel.Size = if BuildMode.usesConfirm() then UDim2.new(0.5, -4, 0, 48) else UDim2.new(1, 0, 0, 48)
end

-- Each hint shows for a short while and then stays quiet, so a banner never sits on top
-- of the battlefield for the whole match.
local HINT_SECONDS = 12
local hintShownAt: { [string]: number } = {}

local function updateHint(seat, tick: number)
	local key = nil
	if MatchStore.isStarted() and not MatchStore.isTutorial() then
		if seat.pop >= seat.popCap and seat.popCap < RulesConfig.maxPop then
			key = "hint.pop"
		elseif #MatchStore.myBuildings("Barracks") == 0 and tick > 600 and tick < 2400 then
			key = "hint.barracks"
		elseif not Controller.firstOrderDone and tick > 1200 and #MatchStore.mySquads() > 0 then
			key = if Controller.hasSelection() then "hint.order" else "hint.select"
		end
	end
	if key then
		local now = os.clock()
		local since = hintShownAt[key]
		if not since then
			hintShownAt[key] = now
		elseif now - since > HINT_SECONDS then
			key = nil
		end
	end
	refs.hint.Visible = key ~= nil
	refs.hint.Text = if key then Lang.t(key) else ""
end

function Hud.update(_dt: number)
	local state = MatchStore.state
	local mySeatId = MatchStore.mySeat()
	local running = state ~= nil and state.phase == "Running" and MatchStore.results == nil
	local seat = MatchStore.mySeatInfo()
	local alive = seat ~= nil and seat.alive
	local visible = running and alive
	gui.Enabled = running
	local tutorial = MatchStore.isTutorial()
	refs.cluster.Visible = visible
	refs.eco.Visible = visible
	refs.leave.button.Visible = running and mySeatId ~= nil and not tutorial
	refs.map.Visible = running
	refs.map.Text = "🗺 " .. Lang.t("map.button") .. keyHint("M")
	refs.home.Visible = visible
	refs.home.Text = "🏰" .. keyHint("H")
	local hasHero = visible and HeroControl.hasHero()
	local auto = HeroControl.isAuto()
	refs.heroMode.Visible = hasHero
	refs.heroMode.Text = (
		if auto
			then Art.tag(refs.heroMode, "🎮") .. Lang.t("hero.take")
			else Art.tag(refs.heroMode, "🤖") .. Lang.t("hero.release")
	) .. keyHint("Q")
	refs.heroMode.BackgroundColor3 = if auto then Color3.fromRGB(70, 110, 170) else Color3.fromRGB(70, 130, 70)
	local ally = MatchStore.seat(MatchStore.allySeat())
	local canGift = visible and not tutorial and ally ~= nil and ally.alive
	refs.giftGold.Visible = canGift
	refs.giftWood.Visible = canGift
	refs.giftGold.Text = "🤝 +" .. RulesConfig.gift.amount .. " 💰"
	refs.giftWood.Text = "🤝 +" .. RulesConfig.gift.amount .. " 🪵"
	refs.toCommander.Visible = running and not auto and CameraController.isInspecting()
	refs.toCommander.Text = Lang.t("hud.toCommander") .. keyHint("Space")
	refs.alert.Visible = visible and MatchStore.alertAt ~= nil and os.clock() - MatchStore.alertTime <= ALERT_SECONDS
	refs.alert.Text = "⚠ " .. Lang.t("hud.toAlert") .. keyHint("G")
	-- The training card sits under the top bar: move toasts below it.
	refs.toast.Position = UDim2.new(0.5, 0, 0, if tutorial then 202 else 128)
	if not state then
		return
	end
	local now = os.clock()
	local tick = MatchStore.estimateTick()
	updateTop(state, mySeatId, tutorial, now, tick)
	if refs.toast.Visible and now > toastUntil then
		refs.toast.Visible = false
	end
	refs.leave.dialog.Visible = running and leaveOpen
	refs.leave.text.Text = Lang.t("hud.leaveConfirm")
	refs.leave.yes.Text = Lang.t("hud.yes")
	refs.leave.no.Text = Lang.t("hud.no")

	-- Eliminated: the overlay offers to leave or watch.
	local elim = refs.elim
	elim.frame.Visible = running and seat ~= nil and not seat.alive and not elim.dismissed
	elim.title.Text = Lang.t("elim.title")
	elim.text.Text = Lang.t("elim.text")
	elim.leave.Text = Lang.t("elim.leave")
	elim.watch.Text = Lang.t("elim.watch")

	if not visible then
		refs.hint.Visible = false
		refs.panel.frame.Visible = false
		refs.placeBar.frame.Visible = false
		hideTip()
		return
	end
	updateEconomy(seat)
	updateCluster()
	updatePanel()
	updateTip()
	updatePlaceBar()
	updateHint(seat, tick)
end

function Hud.start()
	gui = Ui.screen("FB_Hud", 5, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	-- stage 8k: on a big screen the whole HUD is drawn larger, as if the screen were 1280 x 720
	-- (phones keep it at 1: smaller would be too small for fingers)
	layer = Ui.make("Frame", {
		Name = "Layer",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	}) :: Frame
	local scale = Ui.make("UIScale", { Parent = layer }) :: UIScale
	local function fit()
		local size = gui.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			zoom = math.clamp(math.min(size.X / 1280, size.Y / 720), 1, 1.6)
			scale.Scale = zoom
			layer.Size = UDim2.fromScale(1 / zoom, 1 / zoom)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	buildTop()
	buildMenu()
	buildMapButtons()
	buildCluster()
	buildPanel()
	buildPlaceBar()
	buildEliminated()
	buildTip()
	Controller.toast:connect(Hud.toast)
	Controller.buildingSelected:connect(function(id)
		if id then
			buildOpen = false
		end
	end)
	Controller.beaconSelected:connect(function(id)
		if id then
			buildOpen = false
		end
	end)
end

function Hud.reset()
	buildOpen = false
	leaveOpen = false
	panelFor = nil
	panelType = nil
	refs.toast.Visible = false
	MatchStore.alertAt = nil
	refs.elim.dismissed = false
	BuildMode.cancel()
end

return Hud
