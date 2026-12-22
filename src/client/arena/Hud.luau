--!nonstrict
-- Match HUD (stage 8u: the Generals Conquest HUD kit, its 1280 x 720 layout; each block keeps
-- its distance to the nearest edge of the screen).
--   Top left: gold, wood, population; under them the workers on gold / wood with - and +.
--   Top centre: the timer, "Influence" and the player plates (a tap opens the scoreboard).
--   Top right: the general (portrait, health, fallen / back in N s), the menu, the toast.
--   Centre: announcements (centre opens, last minute, the crystal), hints, the countdown.
--   Bottom left: the minimap (MapPanel) and the camera: home, to the general, to the attack.
--   Bottom centre: troop groups, troop cards (All and one per unit type), what is selected.
--     A driven general on a phone leaves room for the stick: the cards get narrower.
--   Bottom right: the general's mode, chat / ally mark / ally gift, the orders (follow, stop,
--     home), the queue toggle and the big Build button.
--   Right: the construction panel or the panel of the selected building or beacon.
-- Also: the placement buttons, toasts, the eliminated overlay and the leave menu.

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
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local HeroControl = require(script.Parent.HeroControl)
local MapPanel = require(script.Parent.MapPanel)
local SettingsView = require(script.Parent.SettingsView)
local SocialView = require(script.Parent.SocialView)
local BuildMode = require(script.Parent.BuildMode)

local Hud = {}

local gui: ScreenGui
local layer: Frame -- everything of the HUD, scaled so the kit's 1280 x 720 canvas fits
local zoom = 1
local refs = {}
local lastGold: number?, lastWood: number? = nil, nil -- stage 8h: resource bumps
local toastUntil = 0
local ALERT_SECONDS = 20

local buildOpen = false
local leaveOpen = false
local giftOpen = false
local lastAlarm = 0
local lastTowerWarn = -100
local panelFor: number? = nil -- building id the panel was built for
local panelType: string? = nil

-- The kit's canvas (HUD_Layout.json, mobile landscape). A block is placed by its rectangle on
-- the canvas and the edges it keeps to: ax 0 / 0.5 / 1 = left / centre / right, ay 0 / 1 = top
-- / bottom. On a wider or taller screen the blocks move apart, never closer.
local W, H = 1280, 720
local INK = Color3.fromRGB(58, 34, 16)
local CREAM = Color3.fromRGB(255, 236, 196)
local GOLD_TEXT = Color3.fromRGB(255, 214, 110)

local CARD_TYPES = { "All", "Guard", "Ranger", "Rider", "Ram" }
local cardsFlashUntil = 0

local function at(ax: number, ay: number, x: number, y: number): UDim2
	return UDim2.new(ax, x - ax * W, ay, y - ay * H)
end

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

-- A plain block with a kit piece behind it.
local function plate(props: { [string]: any }, key: string, corner: number): Frame
	props.BackgroundColor3 = props.BackgroundColor3 or Ui.colors.panel
	props.BackgroundTransparency = props.BackgroundTransparency or 0.1
	props.BorderSizePixel = 0
	local class = props.ClassName or "Frame"
	props.ClassName = nil
	local frame = Ui.make(class, props) :: Frame
	Ui.corner(8).Parent = frame
	Art.skin(frame, key, corner)
	return frame
end

local function text(props: { [string]: any }, outline: number?): TextLabel
	props.TextWrapped = if props.TextWrapped == nil then false else props.TextWrapped
	local label = Ui.label(props)
	if outline then
		Ui.outline(label, nil, outline)
	end
	return label
end

-- Text that shrinks to fit its box (long words in other languages).
local function fitText(label: TextLabel | TextButton, maxSize: number, minSize: number?)
	label.TextScaled = true
	Ui.make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = minSize or 8, Parent = label })
end

-- A kit button with a picture over a word, the key in the corner (orders, camera).
local function iconButton(
	kind: string,
	props: { [string]: any },
	icon: string,
	iconSize: number,
	wordHeight: number
): (TextButton, { [string]: any })
	props.Text = ""
	local button = Ui.kitButton(kind, props, 12)
	local picture = Art.image(icon, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 5),
		Size = UDim2.fromOffset(iconSize, iconSize),
		Parent = button,
	})
	local word = text({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -5),
		Size = UDim2.new(1, -8, 0, wordHeight),
		FontFace = Ui.fontTitle,
		TextColor3 = if kind == "gold" or kind == "build" then INK else CREAM,
		Parent = button,
	}, if kind == "gold" or kind == "build" then nil else 1.2)
	fitText(word, 14)
	local key = text({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -7, 0, 5),
		Size = UDim2.fromOffset(26, 13),
		FontFace = Ui.fontBold,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = if kind == "gold" or kind == "build" then INK else GOLD_TEXT,
		Parent = button,
	})
	return button, { word = word, key = key, picture = picture }
end

-- Top left: resources and workers ------------------------------------------------------------

local function buildResources()
	local row = Ui.make("Frame", {
		Name = "Resources",
		Position = at(0, 0, 16, 12),
		Size = UDim2.fromOffset(306, 44),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	local function slot(i: number, icon: string): TextLabel
		local box = plate({
			Name = "Slot" .. i,
			Position = UDim2.fromOffset((i - 1) * 103, 0),
			Size = UDim2.fromOffset(100, 44),
			Parent = row,
		}, "hud_plate", 14)
		Art.image(icon, {
			Position = UDim2.fromOffset(9, 7),
			Size = UDim2.fromOffset(30, 30),
			Parent = box,
		})
		return text({
			Position = UDim2.fromOffset(42, 0),
			Size = UDim2.new(1, -48, 1, 0),
			FontFace = Ui.fontBold,
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = CREAM,
			Parent = box,
		}, 1.3)
	end
	refs.gold = slot(1, "res_gold")
	refs.wood = slot(2, "res_wood")
	refs.pop = slot(3, "hud_pop")
	refs.resources = row

	-- "Workers: [-] gold N [+]  wood M": - sends a worker from gold to wood, + back to gold
	local workers = plate({
		Name = "Workers",
		Position = at(0, 0, 16, 62),
		Size = UDim2.fromOffset(306, 34),
		Parent = layer,
	}, "hud_plate", 12)
	Art.image("ub_Worker", {
		Position = UDim2.fromOffset(7, 3),
		Size = UDim2.fromOffset(28, 28),
		Parent = workers,
	})
	refs.workersLabel = text({
		Position = UDim2.fromOffset(38, 0),
		Size = UDim2.fromOffset(70, 34),
		TextSize = 14,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = workers,
	}, 1)
	fitText(refs.workersLabel, 14)
	local function small(x: number, word: string): TextButton
		return Ui.kitButton("wood", {
			Position = UDim2.fromOffset(x, 4),
			Size = UDim2.fromOffset(30, 26),
			Text = word,
			TextSize = 18,
			Parent = workers,
		}, 8)
	end
	local minus = small(110, "-")
	Art.image("res_gold", { Position = UDim2.fromOffset(145, 7), Size = UDim2.fromOffset(20, 20), Parent = workers })
	refs.goldWorkers = text({
		Position = UDim2.fromOffset(166, 0),
		Size = UDim2.fromOffset(28, 34),
		FontFace = Ui.fontBold,
		TextSize = 16,
		TextColor3 = CREAM,
		Parent = workers,
	}, 1)
	local plus = small(196, "+")
	Art.image("res_wood", { Position = UDim2.fromOffset(238, 7), Size = UDim2.fromOffset(20, 20), Parent = workers })
	refs.woodWorkers = text({
		Position = UDim2.fromOffset(260, 0),
		Size = UDim2.fromOffset(40, 34),
		FontFace = Ui.fontBold,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = workers,
	}, 1)
	minus.Activated:Connect(function()
		Controller.setGoldWorkers(Controller.goldWorkers() - 1)
	end)
	plus.Activated:Connect(function()
		Controller.setGoldWorkers(Controller.goldWorkers() + 1)
	end)
	refs.workers = workers
end

-- Top centre: the players with the timer between them, announcements --------------------------

local function buildCentreTop()
	-- stage 8u: one row: the player plates with the timer in their middle (it used to take a
	-- row of its own); a tap anywhere on the row shows the scoreboard
	local players = Ui.make("TextButton", {
		Name = "Players",
		Position = at(0.5, 0, 336, 10),
		Size = UDim2.fromOffset(608, 52),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		Parent = layer,
	}) :: TextButton
	players.Activated:Connect(function()
		SocialView.toggleBoard()
	end)
	local timer = plate({
		Name = "Timer",
		Position = UDim2.fromOffset(256, 0),
		Size = UDim2.fromOffset(96, 52),
		Parent = players,
	}, "hud_plaque", 16)
	refs.timer = text({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontTitle,
		TextSize = 24,
		Text = "12:00",
		TextColor3 = CREAM,
		Parent = timer,
	}, 1.6)
	refs.timerBox = timer
	refs.players = players
	refs.badges = {}
	for seatId = 1, 4 do
		local badge = plate({
			Name = "Seat" .. seatId,
			Size = UDim2.fromOffset(122, 52),
			Parent = players,
		}, "hud_plate", 14)
		local banner = Ui.make("ImageLabel", {
			Position = UDim2.fromOffset(6, 6),
			Size = UDim2.fromOffset(32, 40),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Fit,
			Parent = badge,
		}) :: ImageLabel
		local symbol = text({
			Position = UDim2.fromOffset(6, 6),
			Size = UDim2.fromOffset(32, 40),
			FontFace = Ui.fontBold,
			TextSize = 20,
			Parent = badge,
		}, 1.2)
		local name = text({
			Position = UDim2.fromOffset(41, 5),
			Size = UDim2.new(1, -48, 0, 17),
			TextSize = 13,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextColor3 = CREAM,
			Parent = badge,
		}, 1)
		local score = text({
			Position = UDim2.fromOffset(41, 22),
			Size = UDim2.new(1, -48, 0, 22),
			TextSize = 19,
			FontFace = Ui.fontTitle,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = badge,
		}, 1.4)
		local tag = text({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 26),
			Size = UDim2.fromOffset(60, 15),
			TextSize = 11,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = badge,
		}, 1)
		local line = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -4),
			Size = UDim2.new(1, -22, 0, 3),
			BorderSizePixel = 0,
			Parent = badge,
		}, { Ui.corner(2) })
		refs.badges[seatId] = {
			frame = badge,
			banner = banner,
			symbol = symbol,
			name = name,
			score = score,
			tag = tag,
			line = line,
		}
	end

	local notice = plate({
		Name = "Announcement",
		Position = at(0.5, 0, 400, 70),
		Size = UDim2.fromOffset(480, 42),
		Visible = false,
		Parent = layer,
	}, "hud_toast", 16)
	refs.notice = text({
		Position = UDim2.fromOffset(20, 0),
		Size = UDim2.new(1, -40, 1, 0),
		FontFace = Ui.fontBold,
		TextColor3 = CREAM,
		Parent = notice,
	}, 1.3)
	fitText(refs.notice, 17, 10)
	refs.noticeBox = notice
	refs.hint = Ui.label({
		Name = "Hint",
		Position = at(0.5, 0, 410, 120),
		Size = UDim2.fromOffset(460, 44),
		BackgroundTransparency = 0.1,
		BackgroundColor3 = Ui.colors.accent,
		TextColor3 = INK,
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
		FontFace = Ui.fontTitle,
		TextSize = 96,
		TextColor3 = CREAM,
		Visible = false,
		Parent = layer,
	})
	Ui.outline(refs.countdown, nil, 4)
end

-- Top right: the general, the menu, the toast ----------------------------------------------------

local function heroPoint(): Vector3?
	local seat = MatchStore.mySeatInfo()
	local hero = seat and seat.hero
	if hero and hero.alive and hero.x and hero.z then
		return Vector3.new(hero.x, 0, hero.z)
	end
	return nil
end

-- The camera to the general: back behind a driven general, or a look at one acting alone.
local function toGeneral()
	if not HeroControl.isAuto() then
		CameraController.recenter()
		return
	end
	local point = heroPoint()
	if point then
		CameraController.inspect(point)
	end
end

local function buildGeneral()
	local box = plate({
		ClassName = "TextButton",
		Name = "General",
		Position = at(1, 0, 1001, 12),
		Size = UDim2.fromOffset(202, 52),
		Text = "",
		AutoButtonColor = false,
		Visible = false,
		Parent = layer,
	}, "hud_general", 52)
	box.Activated:Connect(toGeneral)
	refs.heroFace = Art.image("unit_Hero", {
		Position = UDim2.fromOffset(7, 7),
		Size = UDim2.fromOffset(38, 38),
		Parent = box,
	})
	refs.heroState = text({
		Position = UDim2.fromOffset(58, 5),
		Size = UDim2.fromOffset(136, 18),
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = box,
	}, 1)
	fitText(refs.heroState, 14)
	local track = plate({
		Position = UDim2.fromOffset(58, 27),
		Size = UDim2.fromOffset(134, 17),
		BackgroundColor3 = Color3.fromRGB(30, 22, 16),
		Parent = box,
	}, "kit_bar_track", 8)
	local fill = plate({
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.good,
		BackgroundTransparency = 0,
		Parent = track,
	}, "kit_bar_green", 8)
	refs.heroHp = text({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = 12,
		TextColor3 = CREAM,
		ZIndex = 3,
		Parent = track,
	}, 1)
	refs.heroFill = fill
	refs.heroBox = box

	-- the toast: under the general, growing down for a long line
	refs.toastBox = plate({
		Name = "Toast",
		Position = at(1, 0, 944, 72),
		Size = UDim2.fromOffset(320, 44),
		Visible = false,
		Parent = layer,
	}, "hud_toast", 16)
	Ui.padding(10).Parent = refs.toastBox
	refs.toastBox:FindFirstChildOfClass("UIPadding").PaddingLeft = UDim.new(0, 18)
	refs.toastBox:FindFirstChildOfClass("UIPadding").PaddingRight = UDim.new(0, 18)
	-- stage 9g: no AutomaticSize (under the HUD's UIScale it grew a one-line toast into a tall
	-- empty box on phones): one or two lines by the text's length, the text fitted to them
	refs.toast = text({
		Size = UDim2.fromScale(1, 1),
		TextSize = 15,
		FontFace = Ui.fontBold,
		TextWrapped = true,
		TextColor3 = CREAM,
		Parent = refs.toastBox,
	}, 1)
	fitText(refs.toast, 15, 9)
end

local function buildMenu()
	-- the gear in the top right corner: leave the match, or the settings
	local button = Ui.kitButton("wood", {
		Name = "MenuButton",
		Position = at(1, 0, 1215, 12),
		Size = UDim2.fromOffset(49, 49),
		Text = "",
		Parent = layer,
	}, 12)
	local cog = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(34, 34),
		BackgroundTransparency = 1,
		Parent = button,
	}) :: ImageLabel
	if not Art.apply(cog, "kit_gear") then
		button.Text = "⚙"
		button.TextSize = 24
	end
	local dialog = Ui.panel("kit_wood", {
		Name = "LeaveDialog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 190),
		Visible = false,
		ZIndex = 20,
		Parent = layer,
	}, 22)
	Ui.padding(18).Parent = dialog
	local words = text({
		Size = UDim2.new(1, -56, 0, 70),
		TextSize = 18,
		FontFace = Ui.fontBold,
		TextWrapped = true,
		TextColor3 = CREAM,
		ZIndex = 21,
		Parent = dialog,
	}, 1.2)
	local yes = Ui.kitButton("wood", {
		Position = UDim2.new(0, 0, 1, -54),
		Size = UDim2.new(0.5, -6, 0, 54),
		TextColor3 = Color3.fromRGB(255, 170, 150),
		ZIndex = 21,
		Parent = dialog,
	}, 14)
	local no = Ui.kitButton("gold", {
		Position = UDim2.new(0.5, 6, 1, -54),
		Size = UDim2.new(0.5, -6, 0, 54),
		ZIndex = 21,
		Parent = dialog,
	}, 14)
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
	local settings = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(46, 46),
		ZIndex = 21,
		Parent = dialog,
	}, 10)
	if
		not Art.image("kit_gear", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(30, 30),
			ZIndex = 22,
			Parent = settings,
		})
	then
		settings.Text = "⚙"
	end
	settings.Activated:Connect(function()
		leaveOpen = false
		SettingsView.open()
	end)
	refs.leave = { button = button, dialog = dialog, text = words, yes = yes, no = no }
end

-- Bottom left: camera buttons by the minimap ------------------------------------------------------

local MINI = { x = 16, bottom = 16, side = 180 } -- the corner minimap, drawn by MapPanel

local function buildCamera()
	-- without the corner minimap (settings) a button opens the big map
	refs.map = Ui.kitButton("wood", {
		Name = "MapButton",
		Position = at(0, 1, MINI.x, H - MINI.bottom - 48),
		Size = UDim2.fromOffset(MINI.side, 48),
		TextSize = 16,
		Visible = false,
		Parent = layer,
	}, 12)
	refs.map.Activated:Connect(function()
		MapPanel.toggle()
	end)
	local column = Ui.make("Frame", {
		Name = "Camera",
		Position = at(0, 1, 204, 524),
		Size = UDim2.fromOffset(70, 180),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	refs.camera = column
	refs.cameraParts = {}
	local function cam(i: number, icon: string, onTap: () -> ()): TextButton
		local button, parts = iconButton("wood", {
			Position = UDim2.fromOffset(0, (i - 1) * 61),
			Size = UDim2.fromOffset(70, 57),
			Parent = column,
		}, icon, 28, 15)
		button.Activated:Connect(onTap)
		refs.cameraParts[button] = parts
		return button
	end
	refs.home = cam(1, "act_home", function()
		local th = MatchStore.myTownHall()
		if th then
			Controller.selectBuilding(th.id)
			local x, z = MatchStore.buildingCenter(th)
			CameraController.inspect(Vector3.new(x, 0, z))
		end
	end)
	refs.toGeneral = cam(2, "act_general", toGeneral)
	refs.alert = cam(3, "act_battle", function()
		if not Hud.goToAlert() then
			Controller.toast:fire(Lang.t("hud.noAlert"), "info")
		end
	end)
end

-- Q / the general's button: drive the general or let it act on its own.
function Hud.toggleHero()
	if not HeroControl.hasHero() then
		return
	end
	local auto = not HeroControl.isAuto()
	HeroControl.toggle()
	Hud.toast(if auto then "🤖 " .. Lang.t("hero.autoOn") else "🎮 " .. Lang.t("hero.manualOn"), "good")
end

-- The camera jumps to the last attack on my camp (G / the attack button).
function Hud.goToAlert(): boolean
	if MatchStore.alertAt and os.clock() - MatchStore.alertTime <= ALERT_SECONDS then
		CameraController.inspect(MatchStore.alertAt)
		return true
	end
	return false
end

-- Bottom centre: troop cards; what is selected shows for a moment above them -------------------

local SELECTION_SECONDS = 2.5
local selectionShownUntil = 0

local function buildTroops()
	local centre = Ui.make("Frame", {
		Name = "Troops",
		Position = at(0, 1, 292, 579),
		Size = UDim2.fromOffset(518, 125),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	refs.troops = centre

	refs.cards = {}
	for i, kind in CARD_TYPES do
		local card = Ui.make("TextButton", {
			Name = "Card" .. kind,
			Position = UDim2.new((i - 1) / #CARD_TYPES, 2, 0, 48),
			Size = UDim2.new(1 / #CARD_TYPES, -4, 0, 77),
			BackgroundColor3 = Ui.colors.panel,
			BackgroundTransparency = 0.1,
			AutoButtonColor = false,
			Text = "",
			Parent = centre,
		}) :: TextButton
		card:SetAttribute("Tut", "card:" .. kind)
		Ui.corner(8).Parent = card
		local skin = Art.skin(card, "kit_slot", 14)
		Anim.hover(card)
		local picture = Art.image(if kind == "All" then "act_group" else "ub_" .. kind, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 5),
			Size = UDim2.fromOffset(if kind == "All" then 50 else 42, 42),
			Parent = card,
		})
		local title = text({
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -6),
			Size = UDim2.new(1, -10, 0, 18),
			FontFace = Ui.fontBold,
			TextColor3 = CREAM,
			Parent = card,
		}, 1.2)
		fitText(title, 14)
		local count = text({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -9, 0, 7),
			Size = UDim2.fromOffset(52, 20),
			FontFace = Ui.fontTitle,
			TextSize = 18,
			TextXAlignment = Enum.TextXAlignment.Right,
			TextColor3 = CREAM,
			ZIndex = 3,
			Parent = card,
		}, 1.4)
		fitText(count, 18, 10)
		local key = text({
			Position = UDim2.fromOffset(10, 7),
			Size = UDim2.fromOffset(20, 14),
			FontFace = Ui.fontBold,
			TextSize = 11,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = GOLD_TEXT,
			ZIndex = 3,
			Parent = card,
		}, 1)
		-- stage 8u: each tap adds one more squad of the type; past the last one it lets go
		card.Activated:Connect(function()
			Controller.addCard(kind)
		end)
		refs.cards[kind] =
			{ card = card, skin = skin, title = title, count = count, key = key, picture = picture, shown = "" }
	end

	-- what is selected, for a moment after it changes ("Selected: 🛡 2 · 🏹 1"), and a small
	-- ✕ that drops the selection while there is one
	refs.selBox = plate({
		Name = "Selection",
		Size = UDim2.fromOffset(380, 40),
		Visible = false,
		Parent = centre,
	}, "hud_toast", 14)
	refs.selText = text({
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(1, -32, 1, 0),
		FontFace = Ui.fontBold,
		TextColor3 = CREAM,
		Parent = refs.selBox,
	}, 1)
	fitText(refs.selText, 16, 9)
	-- stage 9l: a cross and a word, big enough for a finger (the bare 44 px cross was a 22 px
	-- speck on a phone)
	refs.selClear = Ui.kitButton("wood", {
		Name = "Deselect",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -2, 0, -2),
		Size = UDim2.fromOffset(132, 46),
		Visible = false,
		Parent = centre,
	}, 10)
	if
		not Art.image("kit_close", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 8, 0.5, 0),
			Size = UDim2.fromOffset(28, 28),
			Parent = refs.selClear,
		})
	then
		text({
			Position = UDim2.fromOffset(8, 0),
			Size = UDim2.new(0, 28, 1, 0),
			Text = "×",
			FontFace = Ui.fontBold,
			TextSize = 26,
			TextColor3 = CREAM,
			Parent = refs.selClear,
		}, 1)
	end
	refs.selClearText = text({
		Position = UDim2.fromOffset(40, 0),
		Size = UDim2.new(1, -46, 1, 0),
		FontFace = Ui.fontBold,
		TextColor3 = CREAM,
		Parent = refs.selClear,
	}, 1)
	fitText(refs.selClearText, 15, 9)
	refs.selClear.Activated:Connect(function()
		Controller.clearSelection()
	end)
	Controller.selectionChanged:connect(function(_, quiet)
		if not quiet then
			selectionShownUntil = os.clock() + SELECTION_SECONDS
		end
	end)

	-- a driven general on a phone: the stick's place on the left of the cards
	refs.stick = Ui.make("ImageLabel", {
		Name = "StickHint",
		Position = at(0, 1, 292, 553),
		Size = UDim2.fromOffset(150, 150),
		BackgroundTransparency = 1,
		ImageTransparency = 0.45,
		Active = true, -- stage 9g: the stick takes the finger (the camera does not pan with it)
		Visible = false,
		Parent = layer,
	}) :: ImageLabel
	Art.apply(refs.stick, "hud_joy_base")
	refs.stick:SetAttribute("Tut", "stick")
	local thumb = Art.image("hud_joy_thumb", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(66, 66),
		ImageTransparency = 0.45,
		Parent = refs.stick,
	})
	if thumb then
		thumb.Active = false
	end
	HeroControl.bindStick(refs.stick, thumb)

	-- an order with nothing selected: the cards blink to show where to choose
	Controller.needSelection:connect(function()
		cardsFlashUntil = os.clock() + 1.2
		selectionShownUntil = os.clock() + SELECTION_SECONDS
	end)
end

-- Bottom right: the general's mode, social, orders, queue, Build ------------------------------------

local GENERAL_ROW_X = 760 -- the row's left edge; it fills from the right (x 1264)
local HERO_MODE_W = 197 -- under the general's plate (1001..1203 + gap)
local SOCIAL_W = 58

local function buildCommand()
	local group = Ui.make("Frame", {
		Name = "Command",
		Position = at(1, 1, 826, 570),
		Size = UDim2.fromOffset(438, 134),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	refs.command = group

	-- stage 8v: under the general's health, a row: lead the general / chat / mark / gift
	-- (laid out from the right in updateCommand, hidden buttons take no room)
	local row = Ui.make("Frame", {
		Name = "GeneralRow",
		Position = at(1, 0, GENERAL_ROW_X, 68),
		Size = UDim2.fromOffset(1264 - GENERAL_ROW_X, 42),
		BackgroundTransparency = 1,
		Parent = layer,
	})
	refs.generalRow = row
	refs.heroMode = Ui.kitButton("wood", {
		Name = "HeroMode",
		Size = UDim2.fromOffset(HERO_MODE_W, 42),
		TextSize = 15,
		Visible = false,
		Parent = row,
	}, 12)
	Art.lead(refs.heroMode, "act_manual", 32, 6)
	refs.heroMode:SetAttribute("Tut", "lead")
	fitText(refs.heroMode, 15)
	refs.heroMode.Activated:Connect(function()
		Hud.toggleHero()
	end)

	-- chat, a mark for the ally, a gift to the ally
	local function social(icon: string, onTap: () -> ()): TextButton
		local button = Ui.kitButton("wood", {
			Size = UDim2.fromOffset(SOCIAL_W, 42),
			Parent = row,
		}, 10)
		Art.image(icon, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(34, 34),
			Parent = button,
		})
		button.Activated:Connect(onTap)
		return button
	end
	refs.chat = social("act_chat", function()
		giftOpen = false
		SocialView.togglePhrases()
	end)
	refs.ping = social("act_ping", function()
		giftOpen = false
		SocialView.toggleSignals()
	end)
	refs.gift = social("act_gift", function()
		giftOpen = not giftOpen
	end)

	-- the gift: 100 gold or 100 wood to the ally (2 v 2)
	local giftMenu = plate({
		Name = "GiftMenu",
		Position = at(1, 0, 1066, 116),
		Size = UDim2.fromOffset(198, 58),
		Visible = false,
		Parent = layer,
	}, "hud_plate", 14)
	local function giftButton(i: number, resource: string, icon: string): TextButton
		local button = Ui.kitButton("gold", {
			Position = UDim2.new((i - 1) / 2, 4, 0, 7),
			Size = UDim2.new(0.5, -8, 1, -14),
			Text = "+" .. RulesConfig.gift.amount,
			TextSize = 15,
			Parent = giftMenu,
		}, 10)
		Art.lead(button, icon, 22, 4)
		button.Activated:Connect(function()
			giftOpen = false
			Controller.gift(resource)
		end)
		return button
	end
	giftButton(1, "gold", "res_gold")
	giftButton(2, "wood", "res_wood")
	refs.giftMenu = giftMenu

	-- the orders: a picture over the word, the key in the corner
	refs.orderParts = {}
	local function order(i: number, icon: string, kind: string): TextButton
		local button, parts = iconButton("wood", {
			Position = UDim2.fromOffset((i - 1) * 78, 0),
			Size = UDim2.fromOffset(70, 75),
			Parent = group,
		}, icon, 36, 17)
		button.Activated:Connect(function()
			Controller.order(kind)
		end)
		refs.orderParts[button] = parts
		return button
	end
	refs.follow = order(1, "act_follow", "Follow")
	refs.hold = order(2, "act_stop", "Hold")
	refs.returnBase = order(3, "act_return", "ReturnBase")

	-- the queue (Shift on a keyboard): taps on the ground and beacons line up
	refs.queueToggle = Ui.kitButton("wood", {
		Name = "Queue",
		Position = UDim2.fromOffset(0, 84),
		Size = UDim2.fromOffset(226, 50),
		Parent = group,
	}, 12)
	Art.image(
		"act_queue",
		{ Position = UDim2.fromOffset(10, 8), Size = UDim2.fromOffset(34, 34), Parent = refs.queueToggle }
	)
	refs.queueWord = text({
		Position = UDim2.fromOffset(50, 0),
		Size = UDim2.new(1, -124, 1, 0),
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = refs.queueToggle,
	}, 1.2)
	fitText(refs.queueWord, 16)
	refs.queueSwitch = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(62, 28),
		BackgroundTransparency = 1,
		Parent = refs.queueToggle,
	}) :: ImageLabel
	refs.queueToggle.Activated:Connect(function()
		Controller.queueMode = not Controller.queueMode
	end)

	-- Build: the big gold button with the hammer
	local build, parts = iconButton("build", {
		Name = "BuildButton",
		Position = UDim2.fromOffset(240, 0),
		Size = UDim2.fromOffset(198, 134),
		Parent = group,
	}, "hud_hammer", 58, 34)
	parts.picture.Position = UDim2.new(0.5, 0, 0, 14)
	parts.word.Position = UDim2.new(0.5, 0, 1, -14)
	local limit = parts.word:FindFirstChildOfClass("UITextSizeConstraint")
	if limit then
		limit.MaxTextSize = 26
		limit.MinTextSize = 12
	end
	refs.orderParts[build] = parts
	build.Activated:Connect(function()
		Hud.toggleBuildMenu()
	end)
	refs.buildButton = build
	build:SetAttribute("Tut", "build") -- stage 9h: the training's arrow finds it
end

-- Right: the construction panel / the selected building or beacon (mockups 02 and 03) -----------

local PANEL_W = 440
-- the tallest fixed panel height that fits the shortest layer (540 high at the largest zoom)
local PANEL_FIT_MAX = 540 - 120 - 16

local function buildPanel()
	local frame = Ui.panel("kit_wood", {
		Name = "SidePanel",
		Position = at(1, 0, W - 16 - PANEL_W, 120),
		Size = UDim2.new(0, PANEL_W, 1, -(120 + 16)),
		Visible = false,
		Parent = layer,
	}, 24)
	-- the header: a picture, the name, the level plaque, health; the close button
	local picture = Ui.make("ImageLabel", {
		Position = UDim2.fromOffset(16, 14),
		Size = UDim2.fromOffset(68, 68),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		Parent = frame,
	}) :: ImageLabel
	local title = text({
		Position = UDim2.fromOffset(92, 14),
		Size = UDim2.new(1, -150, 0, 28),
		FontFace = Ui.fontTitle,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = frame,
	}, 1.5)
	fitText(title, 22, 12)
	local level = plate({
		Position = UDim2.fromOffset(92, 46),
		Size = UDim2.fromOffset(72, 28),
		Parent = frame,
	}, "kit_header", 12)
	local levelText = text({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = 14,
		TextColor3 = CREAM,
		Parent = level,
	}, 1)
	local hpBack = plate({
		Position = UDim2.fromOffset(172, 50),
		Size = UDim2.new(1, -188, 0, 20),
		BackgroundColor3 = Color3.fromRGB(30, 22, 16),
		Parent = frame,
	}, "kit_bar_track", 9)
	local hpFill = plate({
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.good,
		BackgroundTransparency = 0,
		Parent = hpBack,
	}, "kit_bar_green", 9)
	local hpText = text({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = 13,
		TextColor3 = CREAM,
		ZIndex = 3,
		Parent = hpBack,
	}, 1)
	local close = Ui.kitButton("wood", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 12),
		Size = UDim2.fromOffset(42, 42),
		Parent = frame,
	}, 10)
	if
		not Art.image("kit_close", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(28, 28),
			Parent = close,
		})
	then
		close.Text = "×"
	end
	close.Activated:Connect(function()
		Hud.closePanels()
	end)

	-- the body scrolls on a short screen
	local body = Ui.make("ScrollingFrame", {
		Name = "Body",
		Position = UDim2.fromOffset(22, 94),
		Size = UDim2.new(1, -40, 1, -114),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = frame,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = body,
	})
	Ui.make("UIPadding", { PaddingRight = UDim.new(0, 8), Parent = body })
	local info = text({
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 20),
		AutomaticSize = Enum.AutomaticSize.Y,
		TextSize = 15,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = body,
	}, 1)
	local barBack = plate({
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = Color3.fromRGB(30, 22, 16),
		Parent = body,
	}, "kit_bar_track", 9)
	local barFill = plate({
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Ui.colors.good,
		BackgroundTransparency = 0,
		Parent = barBack,
	}, "kit_bar_green", 9)
	local barText = text({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = 13,
		TextColor3 = CREAM,
		ZIndex = 3,
		Parent = barBack,
	}, 1)
	-- the level-up: a gold row of its own above the cards (stage 8p)
	-- (the three blocks get their heights from updatePanel: no automatic sizes inside a list)
	local wide = Ui.make("Frame", {
		LayoutOrder = 3,
		Size = UDim2.new(1, 0, 0, 0),
		BackgroundTransparency = 1,
		Parent = body,
	})
	Ui.make("UIListLayout", { Padding = UDim.new(0, 6), Parent = wide })
	local section = text({
		LayoutOrder = 4,
		Size = UDim2.new(1, 0, 0, 22),
		FontFace = Ui.fontTitle,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = GOLD_TEXT,
		Parent = body,
	}, 1.3)
	local grid = Ui.make("Frame", {
		LayoutOrder = 5,
		Size = UDim2.new(1, 0, 0, 0),
		BackgroundTransparency = 1,
		Parent = body,
	})
	Ui.make("UIGridLayout", {
		CellSize = UDim2.new(0.5, -4, 0, 78),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	local actions = Ui.make("Frame", {
		LayoutOrder = 6,
		Size = UDim2.new(1, 0, 0, 0),
		BackgroundTransparency = 1,
		Parent = body,
	})
	Ui.make("UIGridLayout", {
		CellSize = UDim2.new(1 / 3, -6, 0, 58),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = actions,
	})
	refs.panel = {
		frame = frame,
		picture = picture,
		title = title,
		level = level,
		levelText = levelText,
		hpBack = hpBack,
		hpFill = hpFill,
		hpText = hpText,
		body = body,
		info = info,
		barBack = barBack,
		barFill = barFill,
		barText = barText,
		wide = wide,
		section = section,
		grid = grid,
		actions = actions,
		buttons = {}, -- { button, name, sub, update = () -> (), kind }
	}
end

-- A bar of the kit: its fill piece follows the colour of the job.
local BAR_KEYS = { good = "kit_bar_green", bad = "kit_bar_red", gold = "kit_bar_gold", blue = "kit_bar_fill" }

local function setBar(fill: Frame, share: number, tone: string)
	fill.Size = UDim2.fromScale(math.clamp(share, 0, 1), 1)
	fill.Visible = share > 0.005
	local skin = fill:FindFirstChild("ArtSkin")
	if skin and skin:GetAttribute("SkinKey") ~= BAR_KEYS[tone] then
		Art.reskin(skin :: ImageLabel, BAR_KEYS[tone])
	end
	fill.BackgroundColor3 = if tone == "bad"
		then Ui.colors.bad
		elseif tone == "gold" then Color3.fromRGB(255, 205, 90)
		elseif tone == "blue" then Color3.fromRGB(110, 150, 240)
		else Ui.colors.good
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
	local words = tipText()
	if words == "" then
		refs.tip.Visible = false
		return
	end
	refs.tip.Text = words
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

-- A button of the panel. `update()` returns (title, subtitle, blocked?); `tip()` (optional)
-- gives the hover text: health, damage, what a level or research does. Kinds (stage 8u):
--   "card"   a parchment card with the picture on the left (buildings, troops, research);
--   "main"   the gold row of the level-up;
--   "action" a small wood button under the cards (cancel, rally point, repair).
local function addPanelButton(
	order: number,
	onClick: () -> (),
	update: () -> (string, string, boolean),
	tip: (() -> string)?,
	artKey: string?,
	kind: string?
)
	kind = kind or "card"
	local button: TextButton
	local picture: ImageLabel? = nil
	local name: TextLabel
	local sub: TextLabel
	if kind == "card" then
		button = Ui.make("TextButton", {
			LayoutOrder = order,
			BackgroundColor3 = Color3.fromRGB(236, 214, 170),
			AutoButtonColor = false,
			Text = "",
			Parent = refs.panel.grid,
		}) :: TextButton
		Ui.corner(8).Parent = button
		Art.skin(button, "hud_card", 14)
		Anim.hover(button, 0.03)
		picture = Art.image(artKey, {
			Position = UDim2.fromOffset(8, 9),
			Size = UDim2.fromOffset(60, 60),
			Parent = button,
		})
		local x = if picture then 72 else 12
		name = text({
			Position = UDim2.fromOffset(x, 9),
			Size = UDim2.new(1, -(x + 10), 0, 22),
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = INK,
			Parent = button,
		})
		fitText(name, 16, 10)
		sub = text({
			Position = UDim2.fromOffset(x, 33),
			Size = UDim2.new(1, -(x + 10), 0, 36),
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			TextColor3 = Color3.fromRGB(96, 66, 40),
			Parent = button,
		})
		fitText(sub, 14, 9)
	else
		button = Ui.kitButton(if kind == "main" then "gold" else "wood", {
			LayoutOrder = order,
			Size = if kind == "main" then UDim2.new(1, 0, 0, 72) else nil,
			Parent = if kind == "main" then refs.panel.wide else refs.panel.actions,
		}, 14)
		picture = Art.image(artKey, {
			Position = UDim2.fromOffset(if kind == "main" then 14 else 6, if kind == "main" then 15 else 12),
			Size = UDim2.fromOffset(if kind == "main" then 40 else 32, if kind == "main" then 40 else 32),
			Parent = button,
		})
		local x = if picture then (if kind == "main" then 62 else 42) else 8
		local dark = kind == "main"
		name = text({
			Position = UDim2.fromOffset(x, 7),
			Size = UDim2.new(1, -(x + 6), 0, if kind == "main" then 26 else 22),
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = if dark then INK else CREAM,
			Parent = button,
		}, if dark then nil else 1)
		fitText(name, if kind == "main" then 19 else 14, 9)
		sub = text({
			Position = UDim2.fromOffset(x, if kind == "main" then 33 else 30),
			Size = UDim2.new(1, -(x + 10), 0, if kind == "main" then 32 else 20),
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextColor3 = if dark then Color3.fromRGB(90, 56, 24) else Color3.fromRGB(230, 205, 160),
			Parent = button,
		})
		fitText(sub, if kind == "main" then 14 else 12, 8)
	end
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
	table.insert(refs.panel.buttons, {
		button = button,
		name = name,
		sub = sub,
		update = update,
		picture = picture,
		kind = kind,
		main = kind == "main",
	})
end

-- Stage 9h: the training's arrow finds the newest panel button by this name.
local function tagLast(key: string)
	local last = refs.panel.buttons[#refs.panel.buttons]
	if last then
		last.button:SetAttribute("Tut", key)
	end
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

-- The kit's picture of a building or a troop, else the older one.
local function unitArt(kind: string): string
	return if Art.has("ub_" .. kind) then "ub_" .. kind else Art.unit(kind)
end

local function buildingArt(btype: string): string
	return if Art.has("ub_" .. btype) then "ub_" .. btype else Art.building(btype)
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
		end, buildingArt(btype))
		tagLast("build:" .. btype)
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
	end, "ub_Veteran", "main")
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
		local gold, wood = RulesConfig.trainCost(kind)
		local icon = if kind == "Worker" then "👷" else RulesConfig.units[kind].icon
		-- stage 9k: the Town Hall trains a gold worker or a wood worker
		local jobs: { string | false } = if kind == "Worker" then { "Gold", "Wood" } else { false }
		for _, job in jobs do
			order += 1
			local name = if job then Lang.t("unit.Worker" .. job) else Lang.t("unit." .. kind)
			local glyph = if job == "Gold" then "💰" elseif job == "Wood" then "🌲" else icon
			addPanelButton(order, function()
				Controller.train(b.id, kind, if job then job else nil)
			end, function()
				local reason = Controller.trainBlock(kind)
				local sub = costText(gold, wood)
				if reason == "pop" then
					sub = Lang.t("err.pop")
				end
				return glyph .. " " .. name, sub, reason ~= nil
			end, function()
				if job then
					return Lang.t("tip.worker" .. job)
				end
				local current = MatchStore.building(b.id)
				return unitTip(kind, (current and current.level) or 1)
			end, unitArt(kind))
			tagLast("train:" .. (if job then "Worker" .. job else kind))
		end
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
		end, "kit_close", "action")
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
	end, "act_repair", "action")
	tagLast("repair")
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
		end, "act_rally", "action")
	end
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
	giftOpen = false
	Controller.selectBeacon(nil)
end

function Hud.panelsOpen(): boolean
	return buildOpen or Controller.selectedBuildingId ~= nil or Controller.selectedBeaconId ~= nil
end

-- Placement (while BuildMode is active): what is placed, then Place / Cancel ------------------------

local function buildPlaceBar()
	local bar = Ui.make("Frame", {
		Name = "PlaceBar",
		Position = at(0, 1, 297, 560),
		Size = UDim2.fromOffset(384, 144),
		BackgroundTransparency = 1,
		Visible = false,
		Parent = layer,
	})
	local status = plate({
		Size = UDim2.new(1, 0, 0, 54),
		Parent = bar,
	}, "hud_plate", 16)
	local picture = Ui.make("ImageLabel", {
		Position = UDim2.fromOffset(10, 5),
		Size = UDim2.fromOffset(44, 44),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		Parent = status,
	}) :: ImageLabel
	local words = text({
		Position = UDim2.fromOffset(60, 0),
		Size = UDim2.new(1, -72, 1, 0),
		FontFace = Ui.fontBold,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = CREAM,
		Parent = status,
	}, 1)
	fitText(words, 15, 9)
	local place = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(0, 64),
		Size = UDim2.fromOffset(201, 80),
		TextSize = 22,
		FontFace = Ui.fontTitle,
		Parent = bar,
	}, 16)
	local cancel = Ui.kitButton("wood", {
		Position = UDim2.fromOffset(217, 64),
		Size = UDim2.fromOffset(167, 80),
		TextSize = 20,
		FontFace = Ui.fontTitle,
		Parent = bar,
	}, 16)
	fitText(cancel, 20, 10)
	place:SetAttribute("Tut", "place")
	place.Activated:Connect(function()
		BuildMode.confirm()
	end)
	cancel.Activated:Connect(function()
		BuildMode.cancel()
	end)
	refs.placeBar = { frame = bar, text = words, picture = picture, place = place, cancel = cancel }
end

-- Eliminated overlay ------------------------------------------------------------------------------

local function buildEliminated()
	local frame = Ui.panel("kit_wood", {
		Name = "Eliminated",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(440, 190),
		Visible = false,
		ZIndex = 15,
		Parent = layer,
	}, 22)
	Ui.padding(16).Parent = frame
	local title = text({
		Size = UDim2.new(1, 0, 0, 34),
		FontFace = Ui.fontTitle,
		TextSize = 26,
		TextColor3 = Color3.fromRGB(255, 150, 130),
		ZIndex = 16,
		Parent = frame,
	}, 1.6)
	local words = text({
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, 0, 0, 44),
		TextSize = 16,
		TextWrapped = true,
		TextColor3 = CREAM,
		ZIndex = 16,
		Parent = frame,
	}, 1)
	local leave = Ui.kitButton("wood", {
		Position = UDim2.new(0, 0, 1, -54),
		Size = UDim2.new(0.5, -6, 0, 54),
		ZIndex = 16,
		Parent = frame,
	}, 14)
	local watch = Ui.kitButton("gold", {
		Position = UDim2.new(0.5, 6, 1, -54),
		Size = UDim2.new(0.5, -6, 0, 54),
		ZIndex = 16,
		Parent = frame,
	}, 14)
	leave.Activated:Connect(function()
		Controller.leaveMatch()
	end)
	watch.Activated:Connect(function()
		refs.elim.dismissed = true
	end)
	refs.elim = { frame = frame, title = title, text = words, leave = leave, watch = watch, dismissed = false }
end

-- Toasts and events ----------------------------------------------------------------------------------

local shownMapFor: string? = nil -- the match whose map was announced (stage 7u)

-- The toast's height for its words: one line, or two for a long message (pure, for tests).
function Hud.toastHeight(words: string): number
	local ems = 0
	for _ in utf8.codes(words) do
		ems += 0.62
	end
	return if ems * 15 > 284 then 64 else 44
end

function Hud.toast(words: string, kind: string?)
	refs.toast.Text = words
	refs.toastBox.Size = UDim2.fromOffset(320, Hud.toastHeight(words))
	refs.toast.TextColor3 = if kind == "error"
		then Color3.fromRGB(255, 170, 155)
		elseif kind == "good" then Color3.fromRGB(180, 245, 170)
		else CREAM
	refs.toastBox.Visible = true
	toastUntil = os.clock() + 2.5
	if kind == nil then
		Sfx.play("notify") -- stage 8z: news of others (good and bad news have their own sounds)
	end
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
				-- my own capture sounds its fanfare already (Fx)
				Hud.toast(text, if event.seat == mine then "good" else nil)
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
			Sfx.play("warning")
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

-- The plates side by side: four alone, two pairs of allies, or two in a duel (the kit's widths).
local function seatOrder(state, mySeatId: number?): { number }
	local ids = {}
	for seatId in state.seats do
		table.insert(ids, seatId)
	end
	table.sort(ids)
	if #ids == 4 and mySeatId and MatchStore.mode().teams then
		-- 2 v 2: my pair first, then the other pair
		local first = { mySeatId }
		for _, id in ids do
			if id ~= mySeatId and MatchStore.isAlly(mySeatId, id) then
				table.insert(first, id)
			end
		end
		if #first == 2 then
			for _, id in ids do
				if not table.find(first, id) then
					table.insert(first, id)
				end
			end
			return first
		end
	end
	return ids
end

-- Left of the timer the first half, right of it the rest (my pair and theirs in 2 v 2).
local function layoutPlates(order: { number })
	local width = if #order <= 2 then 250 else 122
	local left = math.ceil(#order / 2)
	local used = {}
	for i, seatId in order do
		local badge = refs.badges[seatId]
		if badge then
			used[seatId] = true
			local x
			if i <= left then
				x = 256 - 6 - (left - i + 1) * width - (left - i) * 6
			else
				x = 256 + 96 + 6 + (i - left - 1) * (width + 6)
			end
			badge.frame.Position = UDim2.fromOffset(x, 0)
			badge.frame.Size = UDim2.fromOffset(width, 52)
		end
	end
	return used
end

local function updateTop(state, mySeatId: number?, tutorial: boolean, now: number, tick: number)
	local left = MatchStore.secondsLeft()
	refs.timer.Text = if tutorial then Lang.t("tutorial.title") else Lang.formatTime(left)
	refs.timer.TextSize = if tutorial then 13 else 24
	refs.timer.TextColor3 = if tick >= MatchStore.lastMinuteTick()
		then (if math.sin(now * 6) > 0 then Color3.fromRGB(255, 120, 100) else CREAM)
		else CREAM
	local best = -1
	for _, seat in state.seats do
		if seat.alive then
			best = math.max(best, seat.score)
		end
	end
	local order = seatOrder(state, mySeatId)
	local used = layoutPlates(order)
	for seatId, badge in refs.badges do
		local seat = state.seats[seatId]
		badge.frame.Visible = seat ~= nil and used[seatId] == true
		if seat then
			local ally = mySeatId ~= nil and seatId ~= mySeatId and MatchStore.isAlly(mySeatId, seatId)
			local info = RulesConfig.sides[seat.side]
			local color = Ui.sideColor(seat.side)
			local banner = info and Art.apply(badge.banner, "team_" .. info.id)
			badge.banner.Visible = banner == true
			badge.banner.ImageTransparency = if seat.alive then 0 else 0.6
			badge.symbol.Visible = not banner or not seat.alive
			badge.symbol.Text = if seat.alive then Ui.sideSymbol(seat.side) else "✖"
			badge.symbol.TextColor3 = if seat.alive then color else Color3.fromRGB(255, 120, 100)
			badge.name.Text = seat.name
			badge.name.TextColor3 = if seat.alive then CREAM else Ui.colors.textDim
			-- Bots are not marked (they play as ordinary rivals); a player who lost the
			-- connection is ("TakeoverBot" while the return window is open).
			if seatId == mySeatId then
				badge.tag.Text = Lang.t("hud.you")
				badge.tag.TextColor3 = GOLD_TEXT
			elseif seat.mode == "TakeoverBot" then
				badge.tag.Text = Lang.t("hud.offline")
				badge.tag.TextColor3 = Ui.colors.textDim
			elseif ally then
				badge.tag.Text = Lang.t("hud.ally")
				badge.tag.TextColor3 = Color3.fromRGB(150, 230, 140)
			else
				badge.tag.Text = ""
			end
			badge.score.Text = (if seat.alive and seat.score == best and best > 0 then "⭐" else "")
				.. tostring(seat.score)
			badge.score.TextColor3 = if seat.alive then CREAM else Ui.colors.textDim
			badge.line.BackgroundColor3 = color
			badge.line.BackgroundTransparency = if seat.alive then 0 else 0.6
			local skin = badge.frame:FindFirstChild("ArtSkin")
			if skin then
				skin.ImageColor3 = if seatId == mySeatId
					then Color3.fromRGB(255, 240, 200)
					elseif seat.alive then Color3.new(1, 1, 1)
					else Color3.fromRGB(150, 150, 150)
			end
		end
	end

	local countdown = MatchStore.countdownLeft()
	if countdown > 0 then
		refs.countdown.Visible = true
		refs.countdown.Text = tostring(math.ceil(countdown))
		-- the map of the match while it counts down (stage 7u: the Frost Vale; 9m: the canyon)
		local mapKey = MapConfig.key
		local matchId = MatchStore.matchId()
		local winter, desert = MapConfig.current.winter, MapConfig.current.desert
		if matchId and shownMapFor ~= matchId and (winter or desert) then
			shownMapFor = matchId
			local mark, hint = if winter then "❄ " else "🌵 ", if winter then "map.frostHint" else "map.canyonHint"
			Hud.toast(mark .. Lang.t("map." .. mapKey) .. ": " .. Lang.t(hint))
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
	refs.noticeBox.Visible = notice ~= ""
end

local function updateHero(seat)
	local hero = seat.hero
	refs.heroBox.Visible = hero ~= nil
	if not hero then
		return
	end
	if hero.alive then
		local share = hero.hp / math.max(1, hero.maxHp)
		refs.heroState.Text = Lang.t(if HeroControl.isAuto() then "hud.generalAuto" else "hud.generalFight")
		refs.heroState.TextColor3 = CREAM
		refs.heroHp.Text = string.format("%d / %d", hero.hp, hero.maxHp)
		setBar(refs.heroFill, share, if share < 0.35 then "bad" elseif share < 0.7 then "gold" else "good")
		if refs.heroFace then
			refs.heroFace.ImageTransparency = 0
		end
	else
		local left = math.max(0, math.ceil((hero.respawnTick - MatchStore.estimateTick()) / RulesConfig.ticksPerSecond))
		refs.heroState.Text = Lang.t("hud.generalDown", left)
		refs.heroState.TextColor3 = Color3.fromRGB(255, 150, 130)
		refs.heroHp.Text = ""
		local total = RulesConfig.hero.respawnTicks / RulesConfig.ticksPerSecond
		setBar(refs.heroFill, 1 - left / math.max(1, total), "blue")
		if refs.heroFace then
			refs.heroFace.ImageTransparency = 0.6
		end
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
	refs.gold.Text = tostring(seat.gold)
	refs.wood.Text = tostring(seat.wood)
	refs.pop.Text = string.format("%d/%d", seat.pop, seat.popCap)
	refs.pop.TextColor3 = if seat.pop >= seat.popCap then Color3.fromRGB(255, 140, 120) else CREAM
	local gold = math.min(Controller.goldWorkers(), seat.workers)
	refs.workersLabel.Text = Lang.t("hud.workers")
	refs.goldWorkers.Text = tostring(gold)
	refs.woodWorkers.Text = tostring(math.max(0, seat.workers - gold))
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
			-- words, not emoji: "Selected: Guards 2 · Rangers 1"
			table.insert(parts, Lang.t("unit." .. unitType) .. " " .. counts[unitType])
		end
	end
	return Lang.t("select.some", table.concat(parts, " · "))
end

-- A driven general on a phone: the stick on the left of the cards (the kit's touch layout).
local function stickLayout(): boolean
	return UserInputService.TouchEnabled and HeroControl.hasHero() and not HeroControl.isAuto()
end

local function updateTroops()
	local squads = Controller.selectedSquads()
	-- the drop-selection cross shows while anything is selected, "all troops" too (stage 9l: on
	-- a phone the army is picked with a double tap or the "All" card, and with no cross there
	-- the only way out was tapping "All" again, which nobody guesses)
	local any = Controller.selection.mode ~= "none" and #squads > 0
	local stick = stickLayout()
	refs.troops.Position = if stick then at(0, 1, 454, 579) else at(0, 1, 292, 579)
	refs.troops.Size = UDim2.fromOffset(if stick then 356 else 518, 125)
	refs.stick.Visible = stick
	-- the selection line leaves room for the "Deselect" button on its right
	refs.selBox.Size = UDim2.fromOffset(if stick then 216 else 378, 40)
	-- "Selected: ..." shows for a moment after a change; the cross stays while troops are picked
	local shown = os.clock() < selectionShownUntil
	refs.selBox.Visible = shown
	if shown then
		refs.selText.Text = selectionText(squads)
		refs.selText.TextColor3 = if #squads > 0 then CREAM else Color3.fromRGB(235, 210, 170)
	end
	refs.selClear.Visible = any
	if any then
		refs.selClearText.Text = Lang.t("select.clear")
	end

	local picked = {}
	for _, squad in squads do
		picked[squad.unitType] = (picked[squad.unitType] or 0) + 1
	end
	local counts = { All = 0, Guard = 0, Ranger = 0, Rider = 0, Ram = 0 }
	for _, squad in MatchStore.mySquads() do
		counts.All += 1
		counts[squad.unitType] = (counts[squad.unitType] or 0) + 1
	end
	local flash = os.clock() < cardsFlashUntil and math.floor(os.clock() * 6) % 2 == 0
	for i, kind in CARD_TYPES do
		local card = refs.cards[kind]
		local state = Controller.cardState(if kind == "All" then nil else kind)
		card.title.Text = if kind == "All" then Lang.t("hud.all") else Lang.t("unit." .. kind)
		-- picked squads of the type out of all of them: "2/5"
		local some = if kind == "All" then #squads else (picked[kind] or 0)
		card.count.Text = if some > 0 and some < counts[kind]
			then some .. "/" .. counts[kind]
			else tostring(counts[kind])
		card.key.Text = if showKeys() then tostring(i) else ""
		local empty = counts[kind] == 0
		if card.picture then
			card.picture.ImageTransparency = if empty then 0.5 else 0
		end
		card.title.TextColor3 = if empty then Color3.fromRGB(190, 170, 140) else CREAM
		-- selected: the kit's blue card (a part of the type: a paler blue)
		local key = if state ~= nil and not empty then "hud_troop_sel" else "kit_slot"
		local tint = if flash and not empty
			then Color3.fromRGB(255, 220, 120)
			elseif state == "partial" then Color3.fromRGB(190, 205, 235)
			elseif empty then Color3.fromRGB(170, 160, 150)
			else Color3.new(1, 1, 1)
		if card.skin and (card.shown ~= key or card.skin.ImageColor3 ~= tint) then
			card.shown = key
			Art.reskin(card.skin, key, tint)
		end
	end
end

local function updateCommand(tutorial: boolean, rowVisible: boolean)
	local squads = Controller.selectedSquads()
	local canOrder = #squads > 0
	for button, spec in
		{
			[refs.follow] = { "order.Follow", "F" },
			[refs.hold] = { "order.Hold", "X" },
			[refs.returnBase] = { "order.ReturnBase", "R" },
			[refs.buildButton] = { "order.build", "B" },
		}
	do
		local parts = refs.orderParts[button]
		parts.word.Text = Lang.t(spec[1])
		parts.key.Text = if showKeys() then spec[2] else ""
		if button ~= refs.buildButton then
			-- orders wait for a selection: dimmed, a tap makes the cards blink
			parts.word.TextTransparency = if canOrder then 0 else 0.35
			if parts.picture then
				parts.picture.ImageTransparency = if canOrder then 0 else 0.45
			end
		end
	end
	-- the row under the general stays while a panel is open (Q and the chat still work)
	refs.generalRow.Visible = rowVisible
	local hasHero = rowVisible and HeroControl.hasHero()
	local auto = HeroControl.isAuto()
	refs.heroMode.Visible = hasHero
	refs.heroMode.Text = Lang.t(if auto then "hero.take" else "hero.release") .. keyHint("Q")
	local ally = MatchStore.seat(MatchStore.allySeat())
	local canGift = rowVisible and not tutorial and ally ~= nil and ally.alive
	refs.chat.Visible = SocialView.canTalk()
	refs.ping.Visible = SocialView.canSignal()
	refs.gift.Visible = canGift
	if not canGift then
		giftOpen = false
	end
	local function lit(button: TextButton, on: boolean)
		local skin = button:FindFirstChild("ArtSkin")
		local key = if on then "kit_tab_on" else "kit_btn_wood"
		if skin and skin:GetAttribute("SkinKey") ~= key then
			Art.reskin(skin :: ImageLabel, key)
		end
	end
	-- the row from the right: chat under the gear, then mark and gift, the general's mode
	-- under his plate (left of them)
	local x = 1264 - GENERAL_ROW_X
	for _, button in { refs.chat, refs.ping, refs.gift } do
		if button.Visible then
			x -= SOCIAL_W
			button.Position = UDim2.fromOffset(x, 0)
			x -= 6
		end
	end
	refs.heroMode.Position = UDim2.fromOffset(x - HERO_MODE_W, 0)
	lit(refs.chat, SocialView.phrasesShown())
	lit(refs.ping, SocialView.signalsShown() or Controller.signalPick ~= nil)
	lit(refs.gift, giftOpen)
	refs.giftMenu.Visible = giftOpen and rowVisible
	if not Controller.hasSelection() then
		Controller.queueMode = false
	end
	refs.queueWord.Text = Lang.t("queue.toggle") .. keyHint("Shift")
	Art.apply(refs.queueSwitch, if Controller.queueMode then "kit_toggle_on" else "kit_toggle_off")
	lit(refs.queueToggle, Controller.queueMode)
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
		return false
	end
	local hp: number?, maxHp: number? = nil, nil
	local level: number? = nil
	local section = ""
	if beacon and not b and not buildOpen then
		local key = "beacon:" .. beacon.id
		if panelType ~= key then
			panelType = key
			panelFor = nil
			clearPanelButtons()
			addUpgradeButton(1, beacon.id, nil)
			tagLast("upgrade:beacon") -- stage 9s: the training's arrow finds it
		end
		level = beacon.level or 1
		local nodeDef = MapConfig.node(beacon.id)
		Art.apply(panel.picture, "beacon_mine")
		panel.title.Text = Lang.t(nodeDef.nameKey)
		local attack = RulesConfig.beaconAttack[level]
		panel.info.Text = if attack
			then Lang.t("upgrade.beaconShoots", attack.damage, beaconGold(beacon))
			else Lang.t("upgrade.beaconInfo", beaconGold(beacon))
		local progress = beacon.upgradeProgress or 0
		panel.barBack.Visible = progress > 0
		if progress > 0 then
			panel.barText.Text = Lang.t("upgrade.progress", level + 1, math.floor(progress * 100))
			setBar(panel.barFill, progress, "gold")
		end
	elseif buildOpen and not b then
		if panelType ~= "build" then
			panelType = "build"
			panelFor = nil
			buildMenuButtons()
		end
		Art.apply(panel.picture, "act_repair")
		panel.title.Text = Lang.t("build.title")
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
		if not Art.apply(panel.picture, buildingArt(b.btype)) then
			panel.picture.Image = ""
		end
		panel.title.Text = Lang.t("building." .. b.btype)
		if RulesConfig.levels[b.btype] then
			level = b.level or 1
		end
		hp, maxHp = b.hp, b.maxHp
		panel.barBack.Visible = true
		if not b.built then
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barText.Text = Lang.t("panel.constructing", math.floor(b.progress * 100))
			setBar(panel.barFill, b.progress, "gold")
		elseif (b.upgradeProgress or 0) > 0 then
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barText.Text = Lang.t("upgrade.progress", (b.level or 1) + 1, math.floor(b.upgradeProgress * 100))
			setBar(panel.barFill, b.upgradeProgress, "gold")
		elseif b.research then
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barText.Text = Lang.t("panel.researching", Lang.t("research." .. b.research))
			setBar(panel.barFill, b.researchProgress, "blue")
		elseif b.queueKind then
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barText.Text = Lang.t("panel.queue", Lang.t("unit." .. b.queueKind), b.queueLength)
			setBar(panel.barFill, b.queueProgress, "good")
		else
			panel.info.Text = Lang.t("buildingDesc." .. b.btype)
			panel.barBack.Visible = false
		end
		if b.built and #stats.trains > 0 then
			section = Lang.t("panel.training")
		elseif b.built and #stats.research > 0 then
			section = Lang.t("panel.researchTitle")
		end
	end
	panel.level.Visible = level ~= nil
	panel.levelText.Text = if level then Lang.t("upgrade.level", level) else ""
	panel.hpBack.Visible = hp ~= nil
	panel.hpBack.Position = UDim2.fromOffset(if level then 172 else 92, 50)
	panel.hpBack.Size = UDim2.new(1, if level then -188 else -108, 0, 20)
	if hp and maxHp then
		local share = hp / math.max(1, maxHp)
		panel.hpText.Text = string.format("❤ %d / %d", hp, maxHp)
		setBar(panel.hpFill, share, if share < 0.35 then "bad" elseif share < 0.7 then "gold" else "good")
	end
	panel.section.Text = section
	panel.section.Visible = section ~= ""
	local counts = { card = 0, main = 0, action = 0 }
	for _, entry in panel.buttons do
		counts[entry.kind] += 1
	end
	panel.wide.Size = UDim2.new(1, 0, 0, math.max(0, counts.main * 78 - 6))
	panel.grid.Size = UDim2.new(1, 0, 0, math.max(0, math.ceil(counts.card / 2) * 86 - 8))
	panel.actions.Size = UDim2.new(1, 0, 0, math.max(0, math.ceil(counts.action / 3) * 66 - 8))
	-- stage 8x: the panel is as tall as what it shows (a beacon's was a tall empty board); a long
	-- one still runs to the bottom and its body scrolls.
	local infoLines = math.max(1, math.ceil((utf8.len(panel.info.Text) or #panel.info.Text) * 8 / (PANEL_W - 48)))
	local infoH = math.max(panel.info.TextBounds.Y, infoLines * 19)
	local blocks = { infoH }
	if panel.barBack.Visible then
		table.insert(blocks, 22)
	end
	for _, h in { panel.wide.Size.Y.Offset, panel.grid.Size.Y.Offset, panel.actions.Size.Y.Offset } do
		if h > 0 then
			table.insert(blocks, h)
		end
	end
	if panel.section.Visible then
		table.insert(blocks, 22)
	end
	local content = 94 + 24
	for _, h in blocks do
		content += h + 8
	end
	panel.frame.Size = if content <= PANEL_FIT_MAX
		then UDim2.fromOffset(PANEL_W, content)
		else UDim2.new(0, PANEL_W, 1, -(120 + 16))
	for _, entry in panel.buttons do
		local title, sub, blocked = entry.update()
		if entry.picture then
			-- the picture stands for the emoji: "🛡 Guards" -> "Guards"
			title = string.match(title, "^%S+%s+(.+)$") or title
			entry.picture.ImageTransparency = if blocked then 0.45 else 0
		end
		entry.name.Text = title
		entry.sub.Text = sub
		local skin = entry.button:FindFirstChild("ArtSkin")
		if entry.kind == "card" then
			entry.sub.TextColor3 = if blocked then Color3.fromRGB(170, 50, 36) else Color3.fromRGB(96, 66, 40)
			if skin then
				skin.ImageColor3 = if blocked then Color3.fromRGB(190, 180, 165) else Color3.new(1, 1, 1)
			end
		elseif entry.kind == "main" then
			-- the level-up: gold while it can be bought, wood when not
			local key = if blocked then "kit_btn_wood" else "kit_btn_gold"
			if skin and skin:GetAttribute("SkinKey") ~= key then
				Art.reskin(skin :: ImageLabel, key)
			end
			entry.name.TextColor3 = if blocked then CREAM else INK
			entry.sub.TextColor3 = if blocked then Color3.fromRGB(230, 205, 160) else Color3.fromRGB(90, 56, 24)
		else
			entry.name.TextTransparency = if blocked then 0.4 else 0
			entry.sub.TextTransparency = if blocked then 0.4 else 0
		end
	end
	return true
end

local function updatePlaceBar(): boolean
	local bar = refs.placeBar
	local btype = BuildMode.btype
	bar.frame.Visible = btype ~= nil
	if not btype then
		return false
	end
	local name = Lang.t("building." .. btype)
	local status
	if not BuildMode.hasSpot or BuildMode.valid then
		status = Lang.t(if BuildMode.usesConfirm() then "build.hintTouch" else "build.hintPc")
	else
		status = Controller.errorText(BuildMode.reason)
	end
	if not Art.apply(bar.picture, buildingArt(btype)) then
		bar.picture.Image = ""
	end
	bar.text.Text = name .. " — " .. status
	-- the colour says it (a ✔ / ✖ glyph drew as a dim emoji on PC)
	bar.text.TextColor3 = if not BuildMode.hasSpot
		then CREAM
		elseif BuildMode.valid then Color3.fromRGB(170, 240, 150)
		else Color3.fromRGB(255, 160, 145)
	local confirm = BuildMode.usesConfirm()
	bar.place.Visible = confirm
	bar.place.Text = Lang.t("build.place")
	bar.cancel.Text = Lang.t("build.cancel") .. keyHint("Esc")
	bar.cancel.Position = UDim2.fromOffset(if confirm then 217 else 0, 64)
	bar.cancel.Size = UDim2.fromOffset(if confirm then 167 else 384, 80)
	return true
end

-- Each hint shows for a short while and then stays quiet, so a banner never sits on top
-- of the battlefield for the whole match.
local HINT_SECONDS = 12
local hintShownAt: { [string]: number } = {}

-- stage 9k: no mine with gold near my Town Hall or a Storehouse: the gold workers have nothing
-- to dig (they cut wood meanwhile). Checked once a second.
local noMineAt, noMine = -math.huge, false
local function goldStarved(seat): boolean
	local now = os.clock()
	if now - noMineAt < 1 then
		return noMine
	end
	noMineAt = now
	noMine = false
	local world = MatchStore.world
	if not world or not world.mines or (seat.goldWorkers or 0) <= 0 then
		return false
	end
	local drops = {}
	for _, b in MatchStore.myBuildings() do
		local def = RulesConfig.buildings[b.btype]
		if def and def.dropoff and b.built ~= false then
			local x, z = MatchStore.buildingCenter(b)
			table.insert(drops, { x = x, z = z })
		end
	end
	if #drops == 0 then
		return false
	end
	for _, mine in world.mines do
		local gold = MatchStore.mineGold(mine.id) or mine.gold
		if gold and gold > 0 then
			for _, d in drops do
				if math.sqrt((d.x - mine.x) ^ 2 + (d.z - mine.z) ^ 2) <= RulesConfig.mineDropoffReach then
					return false
				end
			end
		end
	end
	noMine = true
	return true
end

local function updateHint(seat, tick: number)
	local key = nil
	local lasting = false
	if MatchStore.isStarted() and not MatchStore.isTutorial() then
		if goldStarved(seat) then
			key = "hint.noMine"
			lasting = true -- it stays while it holds: the economy stands still without it
		elseif seat.pop >= seat.popCap and seat.popCap < RulesConfig.maxPop then
			key = "hint.pop"
		elseif #MatchStore.myBuildings("Barracks") == 0 and tick > 600 and tick < 2400 then
			key = "hint.barracks"
		elseif not Controller.firstOrderDone and tick > 1200 and #MatchStore.mySquads() > 0 then
			key = if Controller.hasSelection() then "hint.order" else "hint.select"
		end
	end
	if key and not lasting then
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

-- stage 9b: a foe starts to take one of my beacons: say it once per attempt, with the alarm
-- (G jumps there), so a beacon is never lost without a word.
local beaconWarned: { [string]: boolean } = {}
local beaconWarnedAt: { [string]: number } = {} -- when each beacon last raised the alarm (9e)
local BEACON_ALARM_GAP = 15 -- a foe stepping on and off a beacon does not ring every time
local function watchMyBeacons(state, mine: number?)
	if not mine or MatchStore.isTutorial() then
		return
	end
	for _, beacon in state.beacons or {} do
		local foe = beacon.progressSeat
		local taking = beacon.owner == mine
			and foe ~= nil
			and foe ~= mine
			and not MatchStore.isAlly(mine, foe)
			and (beacon.progress or 0) > 0
		if not taking then
			beaconWarned[beacon.id] = nil
		elseif not beaconWarned[beacon.id] then
			beaconWarned[beacon.id] = true
			local now = os.clock()
			if now - (beaconWarnedAt[beacon.id] or -math.huge) < BEACON_ALARM_GAP then
				continue
			end
			beaconWarnedAt[beacon.id] = now
			local node = MapConfig.node(beacon.id)
			MatchStore.alertAt = Vector3.new(node.x, 0, node.z)
			MatchStore.alertTime = os.clock()
			Hud.toast("⚠ " .. Lang.t("toast.beaconTaken", Lang.t(node.nameKey)) .. keyHint("G"), "error")
			Sfx.play("warning")
		end
	end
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
	refs.resources.Visible = visible
	refs.workers.Visible = visible
	refs.leave.button.Visible = running and mySeatId ~= nil and not tutorial
	refs.map.Visible = visible and not MapPanel.miniShown
	refs.map.Text = "🗺 " .. Lang.t("map.button") .. keyHint("M")
	refs.camera.Visible = visible
	local alerting = MatchStore.alertAt ~= nil and os.clock() - MatchStore.alertTime <= ALERT_SECONDS
	for button, spec in
		{
			[refs.home] = { "hud.home", "H" },
			[refs.toGeneral] = { "hud.toGeneral", "Space" },
			[refs.alert] = { "hud.toAlert", "G" },
		}
	do
		local parts = refs.cameraParts[button]
		parts.word.Text = Lang.t(spec[1])
		parts.key.Text = if showKeys() and #spec[2] == 1 then spec[2] else ""
	end
	refs.toGeneral.Visible = HeroControl.hasHero()
	-- the attack button glows red while an attack on the camp is fresh
	local alertSkin = refs.alert:FindFirstChild("ArtSkin")
	if alertSkin then
		alertSkin.ImageColor3 = if alerting and math.floor(os.clock() * 3) % 2 == 0
			then Color3.fromRGB(255, 120, 100)
			else Color3.new(1, 1, 1)
	end
	refs.cameraParts[refs.alert].picture.ImageTransparency = if alerting then 0 else 0.45
	if not state then
		return
	end
	if running then
		watchMyBeacons(state, mySeatId)
	end
	local now = os.clock()
	local tick = MatchStore.estimateTick()
	updateTop(state, mySeatId, tutorial, now, tick)
	-- under the general's row; left of an open side panel
	refs.toastBox.Position = if refs.panel.frame.Visible
		then at(1, 0, W - 16 - PANEL_W - 8 - 320, 118)
		else at(1, 0, 944, 118)
	if refs.toastBox.Visible and now > toastUntil then
		refs.toastBox.Visible = false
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
		refs.heroBox.Visible = false
		refs.troops.Visible = false
		refs.command.Visible = false
		refs.generalRow.Visible = false
		refs.giftMenu.Visible = false
		refs.stick.Visible = false
		refs.panel.frame.Visible = false
		refs.placeBar.frame.Visible = false
		hideTip()
		return
	end
	updateEconomy(seat)
	local placing = updatePlaceBar()
	local panelOpen = updatePanel()
	-- an open panel covers the right side; placing a building takes the troops' place
	refs.troops.Visible = not placing
	refs.command.Visible = not panelOpen and not placing
	updateTroops()
	if placing then
		refs.stick.Visible = false
	end
	updateCommand(tutorial, not placing)
	updateTip()
	updateHint(seat, tick)
	if panelOpen or tutorial then
		-- the hint would sit across the open panel; in the training the advisor's card (top
		-- left) already says what to do, and the hint would lie across it (stage 9k)
		refs.hint.Visible = false
	end
end

function Hud.start()
	gui = Ui.screen("FB_Hud", 5, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	-- stage 8u: the kit's 1280 x 720 canvas, scaled to fit the screen (phones in landscape draw
	-- it smaller, a big monitor larger); the blocks keep to their edges on other shapes
	layer = Ui.make("Frame", {
		Name = "Layer",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Parent = gui,
	}) :: Frame
	local scale = Ui.make("UIScale", { Parent = layer }) :: UIScale
	Ui.zoomText(layer, scale)
	local function fit()
		local size = gui.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			zoom = math.clamp(math.min(size.X / W, size.Y / 540), 0.5, 3) -- 8w: no small HUD on 2K / 4K
			scale.Scale = zoom
			layer.Size = UDim2.fromScale(1 / zoom, 1 / zoom)
			MapPanel.placeMini(MINI.x * zoom, MINI.bottom * zoom, MINI.side * zoom)
			SocialView.place(zoom)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	buildResources()
	buildCentreTop()
	buildGeneral()
	buildMenu()
	buildCamera()
	buildTroops()
	buildCommand()
	buildPanel()
	buildPlaceBar()
	buildEliminated()
	buildTip()
	fit()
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
	giftOpen = false
	panelFor = nil
	panelType = nil
	refs.toastBox.Visible = false
	MatchStore.alertAt = nil
	refs.elim.dismissed = false
	BuildMode.cancel()
end

return Hud
