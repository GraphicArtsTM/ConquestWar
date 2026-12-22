--!nonstrict
-- The training (stage 9h, redone from the ground up). It runs the same MatchSim locally on the
-- client, so the rules, HUD, markers and taps are exactly those of a real match, but nothing is
-- sent to the server until the end. Opponents are idle training seats; construction and
-- training run faster (RulesConfig.tutorialSpeed).
--
-- Six chapters (Shared/Tutorial): the camp, economy, the army, the general, the map, the
-- defence. Each step is a card under the top bar: the advisor, the chapter, what to do, one
-- goal with a tick box and a counter, the training's progress. An arrow shows the button to
-- press (it follows the HUD as it opens and closes) or the place in the world; a step that
-- takes long shows more help and then a "Next" button. Each chapter opens with a banner.
-- At the end a window counts the reward in (Embers, a field key, xp and the "Academy cadet"
-- title, once per account: the server's Profile.claimTutorial) and offers a battle or the menu.
--
-- TutorialRunner.offer() is the window a new player sees in the menu: play the training or
-- skip it (the menu's "Training" button plays it any time later; its reward waits).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Tutorial = require(Shared:WaitForChild("Tutorial"))
local MatchSim = require(Shared:WaitForChild("Sim"):WaitForChild("MatchSim"))
local Placement = require(Shared:WaitForChild("Sim"):WaitForChild("Placement"))
local Grid = require(Shared:WaitForChild("Sim"):WaitForChild("Grid"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Sfx = require(Common:WaitForChild("Sfx"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local BeaconView = require(script.Parent.BeaconView)
local HeroControl = require(script.Parent.HeroControl)
local GroundHeight = require(script.Parent.GroundHeight)

local TutorialRunner = {}

TutorialRunner.seen = false -- this session (the profile remembers it across places)
TutorialRunner.onSeen = nil :: (() -> ())? -- set by the bootstrap: report it to the server
TutorialRunner.finished = nil :: ((string) -> ())? -- set by the bootstrap: ("battle" | "menu")

local MY_SEAT = 1
local START_GOLD = 400
local START_WOOD = 500
local MIN_GOLD = 300 -- each step tops the purse up: never stuck for lack of gold or wood
local MIN_WOOD = 300
local DEFEND_LIMIT = 90 -- seconds: the raid ends the lesson anyway
local OUTPOST: "Tower" = "Tower" -- stage 9s: the assault's enemy building
-- stage 9s: the lessons whose target the camera flies to when it is farther than this (studs)
-- from the view's centre; never while the player walks the general (the camera follows him)
local FLY_TO = { gather = true, capture = true, fortify = true, camp = true, defend = true, assault = true }
local FLY_DISTANCE = 60
-- stage 9s: the lessons that send the army: reinforcements first when it is too small
local ARMY_FOR = { capture = true, camp = true, defend = true, assault = true }
local CREAM = Color3.fromRGB(250, 238, 214)
local GOLD = Color3.fromRGB(255, 205, 90)
local GREEN = Color3.fromRGB(120, 214, 120)
local INK = Color3.fromRGB(58, 36, 20)
local CHAPTER_ICONS =
	{ "ub_TownHall", "ub_Worker", "ub_Guard", "general_1", "beacon_mine", "icon_shield", "icon_crown" }
local CHAPTER_GLYPHS = { "🏰", "👷", "🛡", "🎖", "🚩", "⚔", "👑" }
local PRAISE = 4 -- tutorial.praise1..4
-- the card at the top left of the HUD's 1280 x 540 canvas, under the resources and the workers'
-- row, above the minimap; the building panels open on the right, the world stays free
local CARD_W = 500
local CARD_H = 164
local CARD_X = 14
local CARD_Y = 126

local gui: ScreenGui
local refs: { [string]: any } = {}
local sim = nil
local index = 0 -- the step shown (0: none yet; Tutorial.count + 1: the final window)
local stepStartedAt = 0
local doneAt: number? = nil -- the goal was reached at (the tick shows, then the next step)
local chapterShown = 0
local accumulator = 0
local heartbeat: RBXScriptConnection? = nil
local connections = {}
local facts: { [string]: any } = {}
local lookFrom: Vector3? = nil
local targetBeacon = "O_NE"
local targetCamp: number? = nil
local enemySquadId: number? = nil
local scoutId: number? = nil -- stage 9s: the duel's scout
local outpostId: number? = nil -- stage 9s: the assault's enemy watchtower
local stars = 0 -- stage 9s: steps done within par
local startedAt = 0 -- os.clock() at the training's start (the final window shows the time)
local finishedIn: number? = nil
local flagAt: Vector3? = nil
local world: Folder? = nil
local marker: { part: BasePart, gui: BillboardGui, label: TextLabel, arrow: TextLabel }? = nil
local rewardState = "none" -- the final window: "none" | "asking" | "got" | "claimed" | "failed"
local rewardTries = 0
local rewardLevel: number? = nil -- the level the reward's xp lifted the player to, if any

local function player(): Player
	return Players.LocalPlayer
end

local function rootPart(): BasePart?
	local character = player().Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function touch(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

-- A text of the step for this device: "<key>Touch" on a phone when there is one.
local function say(key: string, ...: any): string
	if touch() then
		local touchKey = key .. "Touch"
		local text = Lang.t(touchKey, ...)
		if text ~= touchKey then
			return text
		end
	end
	return Lang.t(key, ...)
end

-- The training counts as seen; `tellServer` sends "done" once (the reward's request marks it
-- done on the server by itself).
local told = false
local function markSeen(tellServer: boolean)
	TutorialRunner.seen = true
	if tellServer and not told then
		told = true
		if TutorialRunner.onSeen then
			TutorialRunner.onSeen()
		end
	end
end

-- UI pieces ----------------------------------------------------------------------------------

local function text(props: { [string]: any }, maxSize: number, minSize: number?): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		FontFace = Ui.fontBold,
		TextColor3 = CREAM,
		TextWrapped = true,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
	}
	for key, value in props do
		defaults[key] = value
	end
	local label = Ui.label(defaults)
	Ui.make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = minSize or 9, Parent = label })
	Ui.outline(label, nil, if maxSize >= 22 then 2 else 1)
	return label
end

-- A square picture of the atlas with an emoji behind it (shown when the atlas is missing).
local function picture(parent: Instance, key: string, glyph: string, props: { [string]: any }): ImageLabel
	local holder = Ui.make("ImageLabel", {
		BackgroundTransparency = 1,
		Image = "",
		Parent = parent,
	}) :: ImageLabel
	for k, v in props do
		(holder :: any)[k] = v
	end
	if not Art.apply(holder, key) then
		Ui.label({
			Size = UDim2.fromScale(1, 1),
			Text = glyph,
			TextScaled = true,
			ZIndex = holder.ZIndex,
			Parent = holder,
		})
	end
	return holder
end

-- The task card, docked at the top left under the resources (stage 9k: it stood in the middle
-- of the screen, over the Town Hall the lesson asked to click).
local function buildCard(zone: Frame)
	local card = Ui.panel("kit_wood", {
		Name = "Card",
		Position = UDim2.fromOffset(CARD_X, CARD_Y),
		Size = UDim2.fromOffset(CARD_W, CARD_H),
		Parent = zone,
	}, 16)
	refs.card = card
	-- the advisor: a general's portrait in a ring
	local face = Ui.panel("kit_frame", {
		Name = "Advisor",
		Position = UDim2.fromOffset(12, 14),
		Size = UDim2.fromOffset(84, 84),
		Parent = card,
	}, 14)
	picture(face, "general_1", "🎖", {
		Position = UDim2.fromOffset(5, 5),
		Size = UDim2.new(1, -10, 1, -10),
		ZIndex = 2,
	})
	refs.chapterIcon = picture(card, CHAPTER_ICONS[1], CHAPTER_GLYPHS[1], {
		Name = "ChapterIcon",
		Position = UDim2.fromOffset(70, 74),
		Size = UDim2.fromOffset(34, 34),
		ZIndex = 3,
	})
	refs.chapter = text({
		Name = "Chapter",
		Position = UDim2.fromOffset(108, 8),
		Size = UDim2.new(1, -232, 0, 20),
		FontFace = Ui.fontTitle,
		TextColor3 = Ui.colors.accent,
	}, 14, 9)
	refs.chapter.Parent = card
	refs.title = text({
		Name = "Title",
		Position = UDim2.fromOffset(108, 30),
		Size = UDim2.new(1, -120, 0, 26),
		FontFace = Ui.fontTitle,
	}, 22, 11)
	refs.title.TextWrapped = false -- one line: it shrinks instead
	refs.title.Parent = card
	refs.body = text({
		Name = "Text",
		Position = UDim2.fromOffset(108, 58),
		Size = UDim2.new(1, -120, 0, 50),
		TextYAlignment = Enum.TextYAlignment.Top,
	}, 16, 9)
	refs.body.Parent = card
	-- the goal: a tick box, what to do and a counter on a parchment strip
	local goal = Ui.panel("kit_parch", {
		Name = "Goal",
		Position = UDim2.fromOffset(12, 112),
		Size = UDim2.new(1, -24, 0, 32),
		Parent = card,
	}, 10)
	refs.goal = goal
	refs.tick = Ui.make("Frame", {
		Name = "Tick",
		Position = UDim2.fromOffset(7, 5),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = Color3.fromRGB(250, 240, 220),
		Parent = goal,
	}, { Ui.corner(6) :: Instance, Ui.stroke(INK, 2, 0) :: Instance })
	refs.tickMark = Ui.label({
		Size = UDim2.fromScale(1, 1),
		Text = "✔",
		TextScaled = true,
		FontFace = Ui.fontTitle,
		TextColor3 = Color3.new(1, 1, 1),
		Visible = false,
		Parent = refs.tick,
	})
	refs.goalText = Ui.label({
		Name = "GoalText",
		Position = UDim2.fromOffset(36, 3),
		Size = UDim2.new(1, -170, 1, -6),
		FontFace = Ui.fontBold,
		TextColor3 = INK,
		TextScaled = true,
		TextWrapped = false,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = goal,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 8, Parent = refs.goalText })
	refs.goalCount = Ui.label({
		Name = "Count",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 3),
		Size = UDim2.fromOffset(64, 26),
		FontFace = Ui.fontTitle,
		TextColor3 = INK,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = goal,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 8, Parent = refs.goalCount })
	-- the training's progress: one notch a step, the chapters' gaps wider
	local bar = Ui.make("Frame", {
		Name = "Progress",
		Position = UDim2.new(0, 14, 1, -14),
		Size = UDim2.new(1, -28, 0, 6),
		BackgroundTransparency = 1,
		Parent = card,
	})
	refs.notches = {}
	local gaps = 0
	for i = 1, Tutorial.count do
		if i > 1 and Tutorial.steps[i].chapter ~= Tutorial.steps[i - 1].chapter then
			gaps += 1
		end
		local notch = Ui.make("Frame", {
			Name = "Notch" .. i,
			BackgroundColor3 = Color3.fromRGB(70, 50, 34),
			BorderSizePixel = 0,
			Parent = bar,
		}, { Ui.corner(3) :: Instance })
		refs.notches[i] = { frame = notch, gap = gaps }
	end
	local slots = Tutorial.count + gaps * 0.6
	for i, notch in refs.notches do
		local from = (i - 1 + notch.gap * 0.6) / slots
		notch.frame.Position = UDim2.new(from, 1, 0, 0)
		notch.frame.Size = UDim2.new(1 / slots, -3, 1, 0)
	end
	-- leave the training / go on when a step takes long
	refs.skip = Ui.kitButton("wood", {
		Name = "Skip",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 6),
		Size = UDim2.fromOffset(112, 26),
		TextSize = 12,
		Parent = card,
	}, 9)
	-- stage 9s: the stars earned so far, beside "Leave"
	refs.stars = text({
		Name = "Stars",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -128, 0, 6),
		Size = UDim2.fromOffset(64, 26),
		TextXAlignment = Enum.TextXAlignment.Right,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		ZIndex = 3,
	}, 18, 10)
	refs.stars.Parent = card
	refs.next = Ui.kitButton("gold", {
		Name = "Next",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 110),
		Size = UDim2.fromOffset(124, 36),
		TextSize = 14,
		Visible = false,
		ZIndex = 4,
		Parent = card,
	}, 10)
	-- "Well done!" under the card when a goal is reached
	refs.praise = text({
		Name = "Praise",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 2),
		Size = UDim2.fromOffset(280, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		TextColor3 = GREEN,
		Visible = false,
		ZIndex = 6,
	}, 28, 14)
	refs.praise.Parent = card
end

-- The banner of a new chapter, in the middle of the screen for a moment.
local function buildBanner(zone: Frame)
	local banner = Ui.panel("kit_ribbon", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.42, 0),
		Size = UDim2.fromOffset(620, 140),
		BackgroundColor3 = Color3.fromRGB(50, 90, 180),
		Visible = false,
		ZIndex = 10,
		Parent = zone,
	}, 30)
	refs.banner = banner
	refs.bannerIcon = picture(banner, CHAPTER_ICONS[1], CHAPTER_GLYPHS[1], {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 70, 0.5, -6),
		Size = UDim2.fromOffset(76, 76),
		ZIndex = 11,
	})
	refs.bannerSmall = text({
		Position = UDim2.fromOffset(160, 24),
		Size = UDim2.new(1, -240, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		ZIndex = 11,
	}, 20, 10)
	refs.bannerSmall.Parent = banner
	refs.bannerTitle = text({
		Position = UDim2.fromOffset(160, 50),
		Size = UDim2.new(1, -240, 0, 50),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		ZIndex = 11,
	}, 42, 16)
	refs.bannerTitle.TextWrapped = false
	refs.bannerTitle.Parent = banner
end

-- One reward tile of the final window and of the offer.
local function rewardTile(parent: Instance, key: string, glyph: string, words: string, order: number): Frame
	local tile = Ui.panel("kit_parch", {
		Name = "Reward" .. order,
		LayoutOrder = order,
		Size = UDim2.fromOffset(150, 120),
		Parent = parent,
	}, 14)
	picture(tile, key, glyph, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(60, 60),
		ZIndex = 2,
	})
	local label = Ui.label({
		Name = "Words",
		Position = UDim2.fromOffset(6, 74),
		Size = UDim2.new(1, -12, 0, 38),
		FontFace = Ui.fontTitle,
		TextColor3 = INK,
		TextScaled = true,
		Text = words,
		ZIndex = 2,
		Parent = tile,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 18, MinTextSize = 9, Parent = label })
	return tile
end

local function rewardRow(parent: Instance, props: { [string]: any }): Frame
	local row = Ui.make("Frame", {
		Name = "Rewards",
		BackgroundTransparency = 1,
		Parent = parent,
	}) :: Frame
	for k, v in props do
		(row :: any)[k] = v
	end
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = row,
	})
	local r = Tutorial.reward
	rewardTile(row, "res_embers", "🔶", Lang.t("tutorial.rewardEmbers", r.embers), 1)
	rewardTile(row, "key_field", "🗝", Lang.t("tutorial.rewardKey", r.fieldKeys), 2)
	rewardTile(row, "icon_star", "⭐", Lang.t("tutorial.rewardXp", r.xp), 3)
	rewardTile(row, "icon_crown", "🎖", Lang.t("title." .. r.title), 4)
	return row
end

-- The last window: the chapters ticked, the reward, a battle or the menu.
local function buildFinal(zone: Frame)
	local final = Ui.panel("kit_wood", {
		Name = "Final",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromOffset(760, 486),
		Visible = false,
		ZIndex = 20,
		Parent = zone,
	}, 22)
	refs.final = final
	local ribbon = Ui.panel("kit_ribbon", {
		Name = "Ribbon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.fromOffset(560, 96),
		BackgroundColor3 = Color3.fromRGB(50, 90, 180),
		ZIndex = 21,
		Parent = final,
	}, 26)
	refs.finalTitle = text({
		Position = UDim2.fromOffset(90, 16),
		Size = UDim2.new(1, -180, 0, 48),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		ZIndex = 22,
	}, 34, 14)
	refs.finalTitle.TextWrapped = false
	refs.finalTitle.Parent = ribbon
	refs.finalText = text({
		Position = UDim2.fromOffset(40, 60),
		Size = UDim2.new(1, -80, 0, 44),
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 21,
	}, 18, 10)
	refs.finalText.Parent = final
	-- the seven chapters, each with its tick
	local chapters = Ui.make("Frame", {
		Name = "Chapters",
		Position = UDim2.fromOffset(30, 108),
		Size = UDim2.new(1, -60, 0, 40),
		BackgroundTransparency = 1,
		ZIndex = 21,
		Parent = final,
	})
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = chapters,
	})
	refs.finalChapters = {}
	for i, id in Tutorial.chapters do
		local chip = Ui.panel("kit_plaque", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(94, 40),
			ZIndex = 21,
			Parent = chapters,
		}, 12)
		local label = Ui.label({
			Position = UDim2.fromOffset(6, 4),
			Size = UDim2.new(1, -12, 1, -8),
			FontFace = Ui.fontBold,
			TextColor3 = CREAM,
			TextScaled = true,
			Text = "✔ " .. Lang.t("tutorial.chapter." .. id),
			TextWrapped = false, -- one line: the word shrinks instead (seven chips since 9s)
			ZIndex = 22,
			Parent = chip,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 7, Parent = label })
		refs.finalChapters[i] = label
	end
	-- stage 9s: the grade (stars) and the time
	refs.finalGrade = text({
		Name = "Grade",
		Position = UDim2.fromOffset(40, 152),
		Size = UDim2.new(1, -80, 0, 32),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		ZIndex = 21,
	}, 24, 11)
	refs.finalGrade.Parent = final
	refs.finalRewards = rewardRow(final, {
		Position = UDim2.fromOffset(20, 190),
		Size = UDim2.new(1, -40, 0, 120),
		ZIndex = 21,
	})
	refs.finalStatus = text({
		Name = "Status",
		Position = UDim2.fromOffset(40, 318),
		Size = UDim2.new(1, -80, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextColor3 = GOLD,
		ZIndex = 21,
	}, 17, 9)
	refs.finalStatus.Parent = final
	refs.battle = Ui.kitButton("gold", {
		Name = "Battle",
		Position = UDim2.new(0, 40, 1, -110),
		Size = UDim2.new(0.6, -50, 0, 74),
		TextSize = 26,
		FontFace = Ui.fontTitle,
		ZIndex = 21,
		Parent = final,
	}, 16)
	refs.menu = Ui.kitButton("wood", {
		Name = "Menu",
		Position = UDim2.new(0.6, 10, 1, -110),
		Size = UDim2.new(0.4, -50, 0, 74),
		TextSize = 20,
		FontFace = Ui.fontTitle,
		ZIndex = 21,
		Parent = final,
	}, 16)
end

-- "Leave the training?" over the card.
local function buildConfirm(zone: Frame)
	local box = Ui.panel("kit_wood", {
		Name = "Confirm",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(520, 230),
		Visible = false,
		ZIndex = 30,
		Parent = zone,
	}, 20)
	refs.confirm = box
	refs.confirmTitle = text({
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -48, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		ZIndex = 31,
	}, 28, 12)
	refs.confirmTitle.Parent = box
	refs.confirmText = text({
		Position = UDim2.fromOffset(30, 60),
		Size = UDim2.new(1, -60, 0, 64),
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 31,
	}, 17, 10)
	refs.confirmText.Parent = box
	refs.stay = Ui.kitButton("gold", {
		Position = UDim2.new(0, 24, 1, -86),
		Size = UDim2.new(0.55, -30, 0, 62),
		TextSize = 20,
		ZIndex = 31,
		Parent = box,
	}, 14)
	refs.leave = Ui.kitButton("wood", {
		Position = UDim2.new(0.55, 6, 1, -86),
		Size = UDim2.new(0.45, -30, 0, 62),
		TextSize = 18,
		ZIndex = 31,
		Parent = box,
	}, 14)
end

-- The arrow at a HUD button: a ring round it and an arrow that bobs above (or below) it.
local function buildPointer()
	-- the arrow's own full-screen frame: positions are taken relative to it, so the screen
	-- insets of the HUD and of this screen cancel out
	local root = Ui.make("Frame", {
		Name = "Pointer",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 40,
		Parent = gui,
	})
	refs.pointerRoot = root
	local ring = Ui.make("Frame", {
		Name = "PointerRing",
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 40,
		Parent = root,
	}, { Ui.corner(14) :: Instance })
	refs.ringStroke = Ui.stroke(GOLD, 4, 0)
	refs.ringStroke.Parent = ring
	refs.ring = ring
	refs.arrow = Ui.label({
		Name = "PointerArrow",
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(56, 56),
		Text = "▼",
		TextScaled = true,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		Visible = false,
		ZIndex = 41,
		Parent = root,
	})
	Ui.outline(refs.arrow, Ui.colors.outline, 3)
end

local function build()
	gui = Ui.screen("FB_Tutorial", 7, player():WaitForChild("PlayerGui"))
	gui.Enabled = false
	-- the HUD's canvas: 1280 x 540 fitted to the screen, so the card sits under its top bar
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(1280, 540),
		BackgroundTransparency = 1,
		Parent = gui,
	}) :: Frame
	local zone = Ui.fitCanvas(gui, canvas, 1280, 540)
	local topLeft = zone(0, 0, "TopLeft")
	local middle = zone(0.5, 0.5, "Middle")
	refs.canvas = canvas
	refs.shade = Ui.fill(
		Ui.make("Frame", {
			Name = "Shade",
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 0,
			Parent = gui,
		}) :: Frame,
		gui
	)
	buildCard(topLeft)
	buildBanner(middle)
	buildFinal(middle)
	buildConfirm(middle)
	buildPointer()

	refs.skip.Activated:Connect(function()
		refs.confirm.Visible = true
		Anim.windowIn(refs.confirm)
	end)
	refs.stay.Activated:Connect(function()
		refs.confirm.Visible = false
	end)
	refs.leave.Activated:Connect(function()
		refs.confirm.Visible = false
		TutorialRunner.stop("menu")
	end)
	refs.next.Activated:Connect(function()
		if index >= 1 and index <= Tutorial.count and not doneAt then
			-- on at once, without the praise (and without a star: the goal was not reached)
			doneAt = os.clock() - Tutorial.doneHold
		end
	end)
	refs.battle.Activated:Connect(function()
		TutorialRunner.stop("battle")
	end)
	refs.menu.Activated:Connect(function()
		TutorialRunner.stop("menu")
	end)
end

-- Local backend ---------------------------------------------------------------------------------

local function backend(name: string, payload)
	if not sim then
		return { ok = false, err = "phase" }
	end
	local C2S = ClientNet.C2S
	if name == C2S.IssueOrder then
		local ok, err = MatchSim.issueOrder(sim, MY_SEAT, payload.squadIds or {}, payload.kind, {
			id = payload.targetId,
			x = payload.x,
			z = payload.z,
			building = payload.buildingId,
			camp = payload.campId,
			unit = payload.unitId,
			queued = payload.queued == true,
		})
		return { ok = ok, err = err }
	elseif name == C2S.Build then
		local ok, err, id = MatchSim.build(sim, MY_SEAT, payload.btype, payload.cx, payload.cz, payload.requestId)
		return { ok = ok, err = err, buildingId = id }
	elseif name == C2S.Train then
		local ok, err = MatchSim.train(sim, MY_SEAT, payload.buildingId, payload.kind, payload.requestId, payload.job)
		return { ok = ok, err = err }
	elseif name == C2S.CancelTrain then
		local ok, err = MatchSim.cancelTrain(sim, MY_SEAT, payload.buildingId)
		return { ok = ok, err = err }
	elseif name == C2S.SetRally then
		local ok, err = MatchSim.setRally(sim, MY_SEAT, payload.buildingId, payload.x, payload.z)
		return { ok = ok, err = err }
	elseif name == C2S.Research then
		local ok, err = MatchSim.research(sim, MY_SEAT, payload.buildingId, payload.research, payload.requestId)
		return { ok = ok, err = err }
	elseif name == C2S.Repair then
		local ok, err = MatchSim.setRepair(sim, MY_SEAT, payload.buildingId, payload.on)
		return { ok = ok, err = err }
	elseif name == C2S.Upgrade then
		local ok, err = MatchSim.upgrade(sim, MY_SEAT, payload.buildingId or payload.beaconId, payload.requestId)
		return { ok = ok, err = err }
	elseif name == C2S.SetGoldWorkers then
		local ok, err = MatchSim.setGoldWorkers(sim, MY_SEAT, payload.count)
		return { ok = ok, err = err }
	elseif name == C2S.HeroAuto then
		local ok, err = MatchSim.setHeroAuto(sim, MY_SEAT, payload.on)
		return { ok = ok, err = err }
	end
	return { ok = false, err = "badRequest" }
end

-- The local avatar freezes while the hero is down and rises again at home.
local function heroEvent(event)
	if event.seat ~= MY_SEAT then
		return
	end
	local character = player().Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if event.kind == "heroDeath" and humanoid then
		humanoid.WalkSpeed = 0
	elseif event.kind == "heroRespawn" and character then
		local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
		local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
		local pos = Vector3.new(base.x + fx * 18, 4, base.z + fz * 18)
		character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
		MatchSim.setCommander(sim, MY_SEAT, pos.X, pos.Z)
		if humanoid then
			humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
		end
	end
end

local function publish()
	MatchStore.applyState(MatchSim.toNetState(sim))
	local events = MatchSim.drainEvents(sim)
	for _, event in events do
		if event.kind == "heroDeath" or event.kind == "heroRespawn" then
			heroEvent(event)
		end
	end
	if #events > 0 then
		MatchStore.applyEvents(events)
	end
end

-- The lesson's world ---------------------------------------------------------------------------

local function myBuilding(btype: string)
	for _, b in sim.buildings do
		if b.seat == MY_SEAT and b.btype == btype and b.alive then
			return b
		end
	end
	return nil
end

local function countBuilt(btype: string): number
	local n = 0
	for _, b in sim.buildings do
		if b.seat == MY_SEAT and b.btype == btype and b.alive then
			n += 1
		end
	end
	return n
end

local function unitById(id: number?)
	if not id then
		return nil
	end
	for _, unit in sim.units do
		if unit.id == id then
			return unit
		end
	end
	return nil
end

local function ground(x: number, z: number): Vector3
	local ok, y = pcall(GroundHeight.at, x, z)
	return Vector3.new(x, if ok and type(y) == "number" then y else 0, z)
end

local function nearestEnemySeat(): number
	local beacon = MapConfig.node(targetBeacon)
	local best, bestD = 2, math.huge
	for seatId = 2, #sim.seats do
		local base = MapConfig.node(MapConfig.baseIdBySeat[seatId])
		local d = (base.x - beacon.x) ^ 2 + (base.z - beacon.z) ^ 2
		if d < bestD then
			best, bestD = seatId, d
		end
	end
	return best
end

-- A weakened training squad appears between the beacon and my camp and attacks the Town Hall.
local function sendEnemy()
	local seatId = nearestEnemySeat()
	local enemy = nil
	for _, unit in sim.units do
		if unit.seat == seatId and unit.alive then
			enemy = unit
			break
		end
	end
	local hall = myBuilding("TownHall")
	if not enemy or not hall then
		return
	end
	local node = MapConfig.node(targetBeacon)
	enemy.x = (node.x + hall.x) / 2
	enemy.z = (node.z + hall.z) / 2
	enemy.path = {}
	enemy.hp = math.min(enemy.hp, 70)
	enemySquadId = enemy.id
	MatchSim.issueOrder(sim, seatId, { enemy.id }, "Attack", { building = hall.id })
end

-- The beacon of the lesson: always the one nearest my camp, never the locked centre. Stage
-- 9s: the general takes no beacon before this lesson (heroHoldUntil); should that one be mine
-- all the same (an old save of the sim, a squad sent there early), it turns neutral again, so
-- the lesson never points at a beacon far across the map.
local function pickBeacon(): string?
	local hall = myBuilding("TownHall")
	local base = if hall then hall else MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
	local best, bestD = nil, math.huge
	for id, beacon in sim.beacons do
		if not beacon.isCenter and beacon.status ~= "Locked" then
			local node = MapConfig.node(id)
			local d = (node.x - base.x) ^ 2 + (node.z - base.z) ^ 2
			if d < bestD then
				best, bestD = id, d
			end
		end
	end
	local beacon = best and sim.beacons[best]
	if beacon and beacon.owner == MY_SEAT then
		beacon.owner = nil
		beacon.progressSeat = nil
		beacon.progress = 0
		beacon.status = "Neutral"
		beacon.scoring = false
		beacon.level = 1
		beacon.upgradeLeft = 0
		beacon.upgradeTotal = 0
		beacon.cooldown = 0
	end
	return best
end

-- The robbers' camp of the lesson: the one nearest my camp, weakened.
local function pickCamp()
	local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
	local best, bestD = nil, math.huge
	for _, camp in sim.camps do
		if camp.alive then
			local d = (camp.x - base.x) ^ 2 + (camp.z - base.z) ^ 2
			if d < bestD then
				best, bestD = camp, d
			end
		end
	end
	if best then
		best.hp = math.min(best.hp, math.ceil(best.maxHp * Tutorial.campShare))
		targetCamp = best.id
	else
		targetCamp = nil
	end
end

local function campById(id: number?)
	for _, camp in sim.camps do
		if camp.id == id then
			return camp
		end
	end
	return nil
end

-- The general's flag in front of the camp: a pole, a banner and a glowing ring on the ground.
local function placeFlag()
	local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
	local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
	local at = ground(base.x + fx * Tutorial.flagAhead, base.z + fz * Tutorial.flagAhead)
	flagAt = at
	if not world then
		return
	end
	local model = Instance.new("Model")
	model.Name = "Flag"
	local function part(props: { [string]: any }): BasePart
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CastShadow = false
		for k, v in props do
			(p :: any)[k] = v
		end
		p.Parent = model
		return p
	end
	part({
		Name = "Pole",
		Size = Vector3.new(0.5, 12, 0.5),
		CFrame = CFrame.new(at + Vector3.new(0, 6, 0)),
		Color = Color3.fromRGB(90, 60, 36),
		Material = Enum.Material.Wood,
	})
	part({
		Name = "Banner",
		Size = Vector3.new(0.2, 3, 4.6),
		CFrame = CFrame.new(at + Vector3.new(0, 10, 2.4)),
		Color = Color3.fromRGB(240, 190, 70),
		Material = Enum.Material.Fabric,
	})
	local ring = part({
		Name = "Ring",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.3, Tutorial.flagRadius * 2, Tutorial.flagRadius * 2),
		CFrame = CFrame.new(at + Vector3.new(0, 0.2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = GOLD,
		Material = Enum.Material.Neon,
		Transparency = 0.6,
	})
	ring.Name = "Ring"
	model.Parent = world
end

-- The arrow over a place in the world (a building, the flag, a beacon, the camp, the enemy).
local function ensureMarker()
	if marker or not world then
		return
	end
	local part = Instance.new("Part")
	part.Name = "MarkerAnchor"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.Transparency = 1
	part.Size = Vector3.new(1, 1, 1)
	part.Parent = world
	local board = Ui.make("BillboardGui", {
		Name = "Marker",
		Adornee = part,
		AlwaysOnTop = true,
		LightInfluence = 0,
		Size = UDim2.fromOffset(180, 120),
		StudsOffsetWorldSpace = Vector3.new(0, 14, 0),
		Parent = part,
	}) :: BillboardGui
	local label = Ui.label({
		Name = "Label",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(176, 34),
		BackgroundColor3 = Color3.fromRGB(43, 28, 20),
		BackgroundTransparency = 0.1,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		TextScaled = true,
		Parent = board,
	})
	Ui.corner(10).Parent = label
	Ui.make("UITextSizeConstraint", { MaxTextSize = 18, MinTextSize = 9, Parent = label })
	Ui.make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), Parent = label })
	Ui.stroke(GOLD, 2, 0).Parent = label
	local arrow = Ui.label({
		Name = "Arrow",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 36),
		Size = UDim2.fromOffset(70, 70),
		Text = "▼",
		TextScaled = true,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		Parent = board,
	})
	Ui.outline(arrow, Ui.colors.outline, 3)
	marker = { part = part, gui = board, label = label, arrow = arrow }
end

-- The world point and name of the step's world target, or nil.
local function worldTarget(kind: string?): (Vector3?, string?)
	if not kind or not sim then
		return nil, nil
	end
	if kind == "hall" then
		local b = myBuilding("TownHall")
		return b and ground(b.x, b.z), Lang.t("building.TownHall")
	elseif kind == "barracks" then
		local b = myBuilding("Barracks")
		return b and ground(b.x, b.z), Lang.t("building.Barracks")
	elseif kind == "flag" then
		return flagAt, Lang.t("tutorial.flag")
	elseif kind == "beacon" then
		local node = MapConfig.node(targetBeacon)
		return node and ground(node.x, node.z), Lang.t("tutorial.beacon")
	elseif kind == "camp" then
		local camp = campById(targetCamp)
		return camp and camp.alive and ground(camp.x, camp.z) or nil, Lang.t("tutorial.camp")
	elseif kind == "enemy" then
		local unit = unitById(enemySquadId)
		return unit and unit.alive and ground(unit.x, unit.z) or nil, Lang.t("tutorial.enemy")
	elseif kind == "scout" then
		local unit = unitById(scoutId)
		return unit and unit.alive and ground(unit.x, unit.z) or nil, Lang.t("tutorial.scout")
	elseif kind == "outpost" then
		local b = outpostId and sim.buildingById[outpostId]
		return b and b.alive and ground(b.x, b.z) or nil, Lang.t("tutorial.outpost")
	end
	return nil, nil
end

-- Stage 9s: the nearest open cell to a point (never a wood or the water) for a new squad.
local function openGround(x: number, z: number): (number, number)
	local cx, cz = MapConfig.cellOf(x, z)
	local nx, nz = Grid.nearestWalkable(sim.world, cx, cz, 8)
	if nx and nz then
		return MapConfig.cellCenter(nx, nz)
	end
	return x, z
end

-- Stage 9s: a lone weak scout past the flag, for the general's sword.
local function sendScout()
	scoutId = nil
	if not flagAt then
		placeFlag()
	end
	local at = flagAt
	if not at then
		return
	end
	local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
	local seat = sim.seats[nearestEnemySeat()]
	local x, z = openGround(at.X + fx * Tutorial.scoutAhead, at.Z + fz * Tutorial.scoutAhead)
	local unit = MatchSim.spawnUnit(sim, seat, "Guard", x, z)
	unit.hp = math.min(unit.hp, Tutorial.scoutHp)
	unit.maxHp = unit.hp
	scoutId = unit.id
end

-- Stage 9s: the enemy watchtower of the assault, a little past the beacon (away from my camp),
-- standing and damaged; the nearest free spot of the ground.
local function placeOutpost()
	outpostId = nil
	local node = MapConfig.node(targetBeacon)
	local hall = myBuilding("TownHall")
	if not node or not hall then
		return
	end
	local dx, dz = node.x - hall.x, node.z - hall.z
	local d = math.max(1, math.sqrt(dx * dx + dz * dz))
	local x, z = node.x + dx / d * Tutorial.outpostAhead, node.z + dz / d * Tutorial.outpostAhead
	local size = RulesConfig.buildings[OUTPOST].size
	local ccx, ccz = MapConfig.cellOf(x, z)
	for r = 0, 8 do
		for oz = -r, r do
			for ox = -r, r do
				if math.max(math.abs(ox), math.abs(oz)) == r then
					local cx, cz = ccx + ox - size // 2, ccz + oz - size // 2
					if Placement.free(sim.world, OUTPOST, cx, cz) then
						local seat = sim.seats[nearestEnemySeat()]
						local b = MatchSim.addBuilding(sim, seat, OUTPOST, cx, cz, true)
						b.hp = math.ceil(b.maxHp * Tutorial.outpostShare)
						outpostId = b.id
						return
					end
				end
			end
		end
	end
end

-- Stage 9s: the lessons of the field need an army. Squads lost earlier (a slow player sent
-- them to a full camp, the raid) come back as reinforcements in front of the camp, so the
-- lesson never stalls with nothing to order.
local function ensureArmy()
	local have = 0
	for _, unit in sim.units do
		if unit.seat == MY_SEAT and unit.alive then
			have += 1
		end
	end
	local missing = Tutorial.minArmy - have
	if missing <= 0 then
		return
	end
	local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
	local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
	local seat = sim.seats[MY_SEAT]
	for i = 1, missing do
		local side = (i - (missing + 1) / 2) * 8
		local x, z = openGround(base.x + fx * 30 - fz * side, base.z + fz * 30 + fx * side)
		MatchSim.spawnUnit(sim, seat, if i % 2 == 1 then "Guard" else "Ranger", x, z)
	end
	Controller.toast:fire(Lang.t("tutorial.reinforce", missing), "info")
end

-- Steps -------------------------------------------------------------------------------------------

local function currentStep(): Tutorial.Step?
	return Tutorial.step(index)
end

local function showBanner(chapter: number)
	chapterShown = chapter
	refs.bannerSmall.Text = Lang.t("tutorial.chapterOf", chapter, #Tutorial.chapters)
	refs.bannerTitle.Text = Lang.t("tutorial.chapter." .. Tutorial.chapters[chapter])
	local holder = refs.bannerIcon
	if not Art.apply(holder, CHAPTER_ICONS[chapter]) then
		holder.Image = ""
	end
	refs.banner.Visible = true
	Anim.popIn(refs.banner, 0, 0.7)
	Sfx.play(if chapter == 1 then "notify" else "rankUp")
	local shownFor = chapter
	task.delay(2.4, function()
		if chapterShown == shownFor and refs.banner then
			refs.banner.Visible = false
		end
	end)
end

local function startStep(newIndex: number)
	index = newIndex
	stepStartedAt = os.clock()
	doneAt = nil
	BeaconView.highlight(nil)
	if not sim then
		return
	end
	local seat = sim.seats[MY_SEAT]
	seat.gold = math.max(seat.gold, MIN_GOLD)
	seat.wood = math.max(seat.wood, MIN_WOOD)
	-- the step's counters start again (what was trained counts from the training's start: a
	-- worker ordered while looking round is not asked for twice)
	facts.trained = facts.trained or {}
	facts.army = facts.army or 0
	facts.built = {}
	facts.captured = 0
	facts.camps = 0
	facts.defended = 0
	facts.fortified = 0
	facts.gathered = 0
	facts.scout = false
	facts.razed = false
	lookFrom = CameraController.aimPoint()
	local step = currentStep()
	if not step then
		-- the end: the reward window (the raid's battle music gives way)
		finishedIn = os.clock() - startedAt
		MatchStore.tutorialFight = false
		markSeen(false)
		refs.banner.Visible = false
		TutorialRunner.claim()
		Sfx.play("victory")
		refs.final.Visible = true
		refs.shade.Visible = true
		Anim.windowIn(refs.final, refs.shade, 0.45)
		Anim.confetti(refs.canvas, 2.6, 80)
		return
	end
	if step.chapter ~= chapterShown then
		showBanner(step.chapter)
	end
	-- the raid brings the battle music in (Music: AudioConfig.mode)
	MatchStore.tutorialFight = step.goal == "defend" or step.goal == "assault"
	if ARMY_FOR[step.goal] then
		ensureArmy()
	end
	-- buildings already standing count (a player who ran ahead)
	if step.goal == "build" and step.btype then
		facts.built[step.btype] = countBuilt(step.btype)
	end
	if step.goal == "capture" then
		-- stage 9s: from now on the general may take beacons too (he helps the army)
		sim.seats[MY_SEAT].heroHoldUntil = 0
		local id = pickBeacon()
		if id then
			targetBeacon = id
			BeaconView.highlight(targetBeacon)
		else
			facts.captured = 1
		end
	elseif step.goal == "camp" then
		pickCamp()
		if not targetCamp then
			facts.camps = 1
		end
	elseif step.goal == "defend" then
		sendEnemy()
		if not enemySquadId then
			facts.defended = 1
		end
	elseif (step.goal == "reach" or step.goal == "gather") and not flagAt then
		placeFlag()
	elseif step.goal == "duel" then
		sendScout()
		if not scoutId then
			facts.scout = true
		end
	elseif step.goal == "fortify" then
		local beacon = sim.beacons[targetBeacon]
		if beacon and beacon.owner == MY_SEAT then
			BeaconView.highlight(targetBeacon)
			if (beacon.level or 1) > 1 then
				facts.fortified = 1
			end
		else
			facts.fortified = 1 -- the capture was skipped: nothing of mine to fortify
		end
	elseif step.goal == "repair" then
		local hall = myBuilding("TownHall")
		if hall then
			-- the raid's marks: the hall has work for the workers whatever the raid did
			hall.hp = math.min(hall.hp, math.floor(hall.maxHp * Tutorial.raidDamage))
			hall.lastHitTick = -math.huge
		end
	elseif step.goal == "assault" then
		placeOutpost()
		if not outpostId then
			facts.razed = true
		end
	end
	-- stage 9s: a target out of sight: the camera flies there, so the player sees where to go
	if FLY_TO[step.goal] then
		local at = worldTarget(step.world)
		if at then
			local aim = CameraController.aimPoint()
			if (Vector3.new(at.X, 0, at.Z) - Vector3.new(aim.X, 0, aim.Z)).Magnitude > FLY_DISTANCE then
				CameraController.inspect(at)
			end
		end
	end
	Anim.popIn(refs.card, 0, 0.92)
end

local function onEvents(events)
	if not sim then
		return
	end
	for _, event in events do
		if event.kind == "capture" and event.seat == MY_SEAT then
			facts.captured = (facts.captured or 0) + 1
			-- stage 9s: only the beacon lesson's capture moves the lesson's beacon: later the
			-- general takes others on his own, and the fortification and the enemy tower must
			-- stay by the near one
			local step = currentStep()
			if step and step.goal == "capture" and facts.captured == 1 then
				targetBeacon = event.node or targetBeacon
			end
		elseif event.kind == "campCleared" and (event.seat == MY_SEAT or event.a == targetCamp) then
			facts.camps = (facts.camps or 0) + 1
		elseif event.kind == "death" and event.a == enemySquadId then
			facts.defended = 1
		end
	end
end

-- The numbers read every frame (the camera, the general, the selection).
local function readFacts()
	local aim = CameraController.aimPoint()
	facts.moved = if lookFrom
		then (Vector3.new(aim.X, 0, aim.Z) - Vector3.new(lookFrom.X, 0, lookFrom.Z)).Magnitude
		else 0
	facts.looked = os.clock() - stepStartedAt
	facts.selected = #Controller.selectedSquads()
	facts.manual = HeroControl.hasHero() and not HeroControl.isAuto()
	local root = rootPart()
	if root and flagAt then
		facts.flagDistance = (Vector3.new(root.Position.X, 0, root.Position.Z) - Vector3.new(flagAt.X, 0, flagAt.Z)).Magnitude
	else
		facts.flagDistance = nil
	end
	-- stage 9s: the march, the duel, the repairs, the assault
	local gathered = 0
	if flagAt then
		local r2 = Tutorial.gatherRadius * Tutorial.gatherRadius
		for _, unit in sim.units do
			if unit.seat == MY_SEAT and unit.alive and (unit.x - flagAt.X) ^ 2 + (unit.z - flagAt.Z) ^ 2 <= r2 then
				gathered += 1
			end
		end
	end
	-- fewer squads than asked (the army lesson was passed by): all of them at the flag will do
	local total = 0
	for _, unit in sim.units do
		if unit.seat == MY_SEAT and unit.alive then
			total += 1
		end
	end
	facts.gathered = if gathered > 0 and gathered >= total then math.max(gathered, 2) else gathered
	if scoutId then
		local scout = unitById(scoutId)
		facts.scout = not scout or not scout.alive
	end
	local hall = myBuilding("TownHall")
	facts.repairing = hall ~= nil and (hall.repair == true or hall.hp >= hall.maxHp)
	if outpostId then
		local b = sim.buildingById[outpostId]
		facts.razed = not b or not b.alive
	end
	local step = currentStep()
	-- the lesson's camp stays weak however long the player takes (camps heal on their own)
	if step and step.goal == "camp" and targetCamp then
		local camp = campById(targetCamp)
		if camp and camp.alive then
			camp.hp = math.min(camp.hp, math.ceil(camp.maxHp * Tutorial.campShare))
		end
	end
	if step and step.goal == "defend" and enemySquadId then
		local unit = unitById(enemySquadId)
		-- beaten off, or the raid lasted long enough: the lesson ends anyway
		if not unit or not unit.alive or os.clock() - stepStartedAt > DEFEND_LIMIT then
			facts.defended = 1
		end
	end
end

local function onStep()
	local character = rootPart()
	if character then
		local look = character.CFrame.LookVector
		MatchSim.setCommander(sim, MY_SEAT, character.Position.X, character.Position.Z, look.X, look.Z)
	end
	MatchSim.step(sim)
	publish()
	if sim and sim.phase ~= "Running" and index <= Tutorial.count then
		startStep(Tutorial.count + 1)
	end
end

-- The reward -------------------------------------------------------------------------------------

-- Asks the server for the reward (it marks the training done too). Retries a little on a
-- timeout; "claimed" means an earlier run took it.
function TutorialRunner.claim()
	local profile = MatchStore.profile
	if profile and profile.loaded and profile.tutorialReward then
		rewardState = "claimed"
		markSeen(true)
		return
	end
	rewardState = "asking"
	rewardTries += 1
	ClientNet.request(ClientNet.C2S.TutorialReward, {}, function(reply)
		if reply.ok then
			rewardState = "got"
			local gain = reply.result
			if type(gain) == "table" and (gain.levelTo or 0) > (gain.levelFrom or 0) then
				rewardLevel = gain.levelTo
			end
			Sfx.play("reward")
			for i, tile in refs.finalRewards:GetChildren() do
				if tile:IsA("GuiObject") then
					Anim.popIn(tile, 0.12 * i, 0.4)
				end
			end
		elseif reply.err == "claimed" then
			rewardState = "claimed"
		elseif rewardTries < 3 then
			task.delay(2, TutorialRunner.claim)
		else
			rewardState = "failed"
			markSeen(true) -- at least the training counts as done
		end
	end)
end

-- Lifecycle ---------------------------------------------------------------------------------------

function TutorialRunner.isRunning(): boolean
	return sim ~= nil
end

function TutorialRunner.begin()
	if sim then
		return
	end
	MatchStore.enterLocal()
	local you = player()
	local seats = {
		{ mode = "Human", userId = you.UserId, name = you.DisplayName, side = 1 },
	}
	for seatId = 2, 4 do
		-- dummies: no heroes, so the lesson stays calm
		table.insert(
			seats,
			{ mode = "Bot", userId = nil, name = Lang.t("tutorial.dummy"), side = seatId, hero = false }
		)
	end
	sim = MatchSim.new({ matchId = "tutorial-" .. ClientNet.newRequestId(), seed = 1, seats = seats })
	sim.speed = RulesConfig.tutorialSpeed
	sim.cargoCount = #RulesConfig.cargoSpawnTicks -- no cargo in the first lesson
	-- no clock: a slow first lesson must not end as a 12-minute match (and pay the reward
	-- unearned), nor turn into the last minute
	sim.matchTicks = math.huge
	sim.lastMinuteTick = math.huge
	sim.seats[MY_SEAT].gold = START_GOLD
	-- stage 9s: the general takes no beacon on his own before the beacon lesson: otherwise he
	-- took the near ones while the player built, and the lesson pointed across the map
	sim.seats[MY_SEAT].heroHoldUntil = math.huge
	sim.seats[MY_SEAT].wood = START_WOOD
	targetBeacon = "O_NE"
	targetCamp = nil
	enemySquadId = nil
	scoutId = nil
	outpostId = nil
	stars = 0
	startedAt = os.clock()
	finishedIn = nil
	flagAt = nil
	chapterShown = 0
	rewardState = "none"
	rewardTries = 0
	rewardLevel = nil
	facts = {}

	local folder = Instance.new("Folder")
	folder.Name = "FB_Tutorial"
	folder.Parent = Workspace
	world = folder
	ensureMarker()

	Controller.localBackend = backend
	MatchStore.applySnapshot({
		matchId = sim.matchId,
		protocol = 2,
		rulesVersion = RulesConfig.rulesVersion,
		seed = sim.seed,
		yourSeat = MY_SEAT,
		countdownEndsAt = Workspace:GetServerTimeNow() - 1,
		timeScale = 1,
		humansAtStart = 1,
		tutorial = true,
		goneTrees = {},
		state = MatchSim.toNetState(sim),
	})
	CameraController.setSeat(MY_SEAT)

	-- Put the commander into the northern camp.
	local character = you.Character
	if character then
		local base = MapConfig.node(MapConfig.baseIdBySeat[MY_SEAT])
		local fx, fz = MapConfig.forwardOfSeat(MY_SEAT)
		local pos = Vector3.new(base.x + fx * 18, 4, base.z + fz * 18)
		character:PivotTo(CFrame.lookAt(pos, pos + Vector3.new(fx, 0, fz)))
	end
	CameraController.recenter()

	table.insert(connections, MatchStore.eventsReceived:connect(onEvents))
	table.insert(
		connections,
		Controller.trainAccepted:connect(function(kind, job)
			facts.trained = facts.trained or {}
			local key = if kind == "Worker" and job then kind .. job else kind
			facts.trained[key] = (facts.trained[key] or 0) + 1
			if kind ~= "Worker" then
				facts.army = (facts.army or 0) + 1
			end
		end)
	)
	table.insert(
		connections,
		Controller.upgradeAccepted:connect(function(target)
			if type(target) == "string" then
				facts.fortified = (facts.fortified or 0) + 1
			end
		end)
	)
	table.insert(
		connections,
		Controller.buildAccepted:connect(function(btype)
			facts.built = facts.built or {}
			facts.built[btype] = (facts.built[btype] or 0) + 1
		end)
	)

	accumulator = 0
	heartbeat = RunService.Heartbeat:Connect(function(dt)
		if not sim then
			return
		end
		accumulator = math.min(accumulator + dt, RulesConfig.tickSeconds * 5)
		while accumulator >= RulesConfig.tickSeconds and sim do
			accumulator -= RulesConfig.tickSeconds
			onStep()
		end
	end)
	gui.Enabled = true
	refs.card.Visible = true
	refs.final.Visible = false
	refs.shade.Visible = false
	refs.confirm.Visible = false
	startStep(1)
end

function TutorialRunner.stop(outcome: string)
	if not sim then
		return
	end
	markSeen(true)
	sim = nil
	index = 0
	doneAt = nil
	local character = player().Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
	end
	if heartbeat then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	for _, connection in connections do
		connection:disconnect()
	end
	connections = {}
	Controller.localBackend = nil
	BeaconView.highlight(nil)
	if world then
		world:Destroy()
		world = nil
	end
	marker = nil
	flagAt = nil
	MatchStore.tutorialFight = false
	gui.Enabled = false
	refs.ring.Visible = false
	refs.arrow.Visible = false
	MatchStore.leaveLocal()
	if TutorialRunner.finished then
		TutorialRunner.finished(outcome)
	end
end

-- The arrow -------------------------------------------------------------------------------------

local targetCache: { [string]: { GuiObject } } = {}
local cacheAt = -math.huge

local function shown(item: GuiObject): boolean
	local node: Instance? = item
	while node and node:IsA("GuiObject") do
		if not (node :: GuiObject).Visible then
			return false
		end
		node = node.Parent
	end
	if node and node:IsA("LayerCollector") and not (node :: LayerCollector).Enabled then
		return false
	end
	return item.AbsoluteSize.X > 2 and item.AbsoluteSize.Y > 2
end

local function findTarget(key: string): GuiObject?
	local now = os.clock()
	if now - cacheAt > 0.5 then
		cacheAt = now
		targetCache = {}
		for _, screen in player():WaitForChild("PlayerGui"):GetChildren() do
			if screen:IsA("ScreenGui") and screen ~= gui then
				for _, item in screen:GetDescendants() do
					local tag = item:GetAttribute("Tut")
					if tag and item:IsA("GuiObject") then
						targetCache[tag] = targetCache[tag] or {}
						table.insert(targetCache[tag], item)
					end
				end
			end
		end
	end
	local found = targetCache[key]
	if not found then
		return nil
	end
	for _, item in found do
		if item.Parent and shown(item) then
			return item
		end
	end
	return nil
end

local function zoom(): number
	local size = gui.AbsoluteSize
	return math.clamp(math.min(size.X / 1280, size.Y / 540), 0.4, 3)
end

local function pointAt(item: GuiObject?)
	if not item then
		refs.ring.Visible = false
		refs.arrow.Visible = false
		return
	end
	local t = os.clock()
	local k = zoom()
	local pos, size = item.AbsolutePosition - refs.pointerRoot.AbsolutePosition, item.AbsoluteSize
	local pad = math.floor(6 * k + 0.5) + math.floor(math.abs(math.sin(t * 4)) * 4 * k)
	refs.ring.Visible = true
	refs.ring.Position = UDim2.fromOffset(pos.X - pad, pos.Y - pad)
	refs.ring.Size = UDim2.fromOffset(size.X + 2 * pad, size.Y + 2 * pad)
	refs.ringStroke.Thickness = math.max(2, 4 * k)
	refs.ringStroke.Transparency = 0.15 + 0.35 * (0.5 + 0.5 * math.sin(t * 5))
	local arrowSize = math.floor(54 * k)
	local bob = math.sin(t * 6) * 8 * k
	refs.arrow.Visible = true
	refs.arrow.Size = UDim2.fromOffset(arrowSize, arrowSize)
	if pos.Y - pad - arrowSize > 8 then
		refs.arrow.Text = "▼"
		refs.arrow.AnchorPoint = Vector2.new(0.5, 1)
		refs.arrow.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y - pad - 4 + bob)
	else
		refs.arrow.Text = "▲"
		refs.arrow.AnchorPoint = Vector2.new(0.5, 0)
		refs.arrow.Position = UDim2.fromOffset(pos.X + size.X / 2, pos.Y + size.Y + pad + 4 - bob)
	end
end

local function showMarker(at: Vector3?, name: string?)
	if not marker then
		return
	end
	marker.gui.Enabled = at ~= nil
	if at then
		marker.part.Position = at
		marker.label.Text = name or ""
		local k = Ui.worldScale()
		marker.gui.Size = UDim2.fromOffset(180 * k, 120 * k)
		marker.label.Size = UDim2.fromOffset(176 * k, 34 * k)
		marker.arrow.Size = UDim2.fromOffset(70 * k, 70 * k)
		marker.arrow.Position = UDim2.new(0.5, 0, 0, 36 * k + math.sin(os.clock() * 6) * 6 * k)
	end
end

-- Where the arrows point for the step: a HUD button, a place in the world, or both.
local function updatePointers(step: Tutorial.Step?)
	if not step or doneAt or refs.confirm.Visible then
		pointAt(nil)
		showMarker(nil)
		return
	end
	local goal = step.goal
	local wantsArmy = goal == "capture" or goal == "camp" or goal == "defend"
	local key = nil
	local wanted = step.ui
	if goal == "reach" and HeroControl.hasHero() and HeroControl.isAuto() then
		-- the general went back to acting alone: he has to be taken again to walk him
		wanted = { "lead" }
	end
	if not wantsArmy or not Controller.hasSelection() then
		key = Tutorial.pickTarget(wanted, function(k)
			return findTarget(k) ~= nil
		end)
	end
	local item = if key then findTarget(key) else nil
	pointAt(item)
	local at, name = worldTarget(step.world)
	-- a building's arrow gives way to its panel's button once the panel is open
	local both = wantsArmy or goal == "reach"
	if item and not both then
		at = nil
	end
	showMarker(at, name)
end

-- Every frame ------------------------------------------------------------------------------------

local function updateCard(step: Tutorial.Step)
	local chapterId = Tutorial.chapters[step.chapter]
	refs.chapter.Text = Lang.t("tutorial.chapterOf", step.chapter, #Tutorial.chapters)
		.. " · "
		.. Lang.t("tutorial.chapter." .. chapterId)
	refs.title.Text = Lang.t("tutorial." .. step.id .. ".title")
	local help = Tutorial.helpLevel(os.clock() - stepStartedAt)
	local body = say("tutorial." .. step.id .. ".text")
	if doneAt then
		-- stage 9s: what the step gave, while the tick shows
		body = say("tutorial." .. step.id .. ".done")
	elseif help >= 1 then
		body = say("tutorial." .. step.id .. ".help")
	end
	refs.body.Text = body
	refs.body.TextColor3 = if doneAt then GREEN elseif help >= 1 then GOLD else CREAM
	refs.stars.Text = "⭐ " .. stars
	local have, done = Tutorial.progress(step, facts)
	if doneAt then
		have, done = step.need, true
	end
	refs.goalText.Text = say("tutorial." .. step.id .. ".goal")
	refs.goalCount.Text = have .. " / " .. step.need
	refs.tickMark.Visible = done
	refs.tick.BackgroundColor3 = if done then Color3.fromRGB(80, 170, 90) else Color3.fromRGB(250, 240, 220)
	refs.skip.Text = Lang.t("tutorial.skip")
	refs.next.Text = Lang.t("tutorial.next")
	refs.next.Visible = help >= 2 and not doneAt
	refs.goalCount.Visible = not refs.next.Visible
	if refs.chapterIconOf ~= step.chapter then
		refs.chapterIconOf = step.chapter
		if not Art.apply(refs.chapterIcon, CHAPTER_ICONS[step.chapter]) then
			refs.chapterIcon.Image = ""
		end
	end
	for i, notch in refs.notches do
		notch.frame.BackgroundColor3 = if i < index
			then GREEN
			elseif i == index then (if done then GREEN else GOLD)
			else Color3.fromRGB(70, 50, 34)
	end
	return done
end

local function updateFinal()
	refs.finalTitle.Text = Lang.t("tutorial.doneTitle")
	refs.finalText.Text = Lang.t("tutorial.doneText")
	refs.battle.Text = Lang.t("tutorial.fight")
	refs.menu.Text = Lang.t("tutorial.menu")
	refs.finalStatus.Text = if rewardState == "got" and rewardLevel
		then Lang.t("tutorial.rewardLevel", rewardLevel)
		elseif rewardState == "got" then Lang.t("tutorial.rewardGot")
		elseif rewardState == "claimed" then Lang.t("tutorial.rewardClaimed")
		elseif rewardState == "failed" then Lang.t("tutorial.rewardFailed")
		else Lang.t("tutorial.rewardAsking")
	refs.finalRewards.Visible = rewardState ~= "claimed"
	-- stage 9s: one to three stars, the rank they give and the time
	local grade = Tutorial.grade(stars, Tutorial.count)
	local seconds = math.floor(finishedIn or 0)
	refs.finalGrade.Text = string.rep("⭐", grade) -- the star glyphs are missing from the Roblox fonts (8j)
		.. "  "
		.. Lang.t("tutorial.grade" .. grade)
		.. "  ·  "
		.. Lang.t("tutorial.stars", stars, Tutorial.count)
		.. "  ·  "
		.. string.format("%d:%02d", seconds // 60, seconds % 60)
end

function TutorialRunner.update()
	if not sim then
		return
	end
	refs.confirmTitle.Text = Lang.t("tutorial.leaveTitle")
	refs.confirmText.Text = Lang.t("tutorial.leaveText")
	refs.stay.Text = Lang.t("tutorial.stay")
	refs.leave.Text = Lang.t("tutorial.leave")
	local step = currentStep()
	if not step then
		refs.card.Visible = false
		updateFinal()
		updatePointers(nil)
		return
	end
	refs.card.Visible = true
	readFacts()
	local wasDone = doneAt ~= nil
	local done = updateCard(step)
	local starred = false
	if done and not doneAt then
		doneAt = os.clock()
		-- stage 9s: a star for a step done within its par
		if os.clock() - stepStartedAt <= Tutorial.parOf(step) then
			stars += 1
			starred = true
			Anim.bump(refs.stars, 0.5)
		end
	end
	if doneAt and not wasDone and os.clock() - doneAt < Tutorial.doneHold * 0.5 then
		-- the goal was just reached: a tick, a word of praise, a sound
		refs.praise.Text = Lang.t("tutorial.praise" .. math.random(1, PRAISE)) .. (if starred then "  +⭐" else "")
		refs.praise.Visible = true
		Anim.popIn(refs.praise, 0, 0.5)
		Anim.bump(refs.tick, 0.4)
		Sfx.play(if Tutorial.endsChapter(index) then "upgrade" else "built")
	end
	updatePointers(step)
	if doneAt and os.clock() - doneAt >= Tutorial.doneHold then
		refs.praise.Visible = false
		startStep(index + 1)
	end
end

-- The first-visit offer ------------------------------------------------------------------------

local offer: { gui: ScreenGui, play: TextButton, skip: TextButton, [string]: any }? = nil

local function buildOffer()
	local screen = Ui.screen("FB_TutorialOffer", 13, player():WaitForChild("PlayerGui"))
	screen.Enabled = false
	local shade = Ui.fill(
		Ui.make("TextButton", {
			Name = "Shade",
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "",
			Parent = screen,
		}) :: TextButton,
		screen
	)
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(1280, 720),
		BackgroundTransparency = 1,
		Parent = screen,
	}) :: Frame
	local zone = Ui.fitCanvas(screen, canvas, 1280, 720)(0.5, 0.5, "Middle")
	local panel = Ui.panel("kit_wood", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(900, 560),
		Parent = zone,
	}, 24)
	-- the general on the left, the academy's ribbon under him
	local portrait = Ui.panel("kit_frame", {
		Name = "General",
		Position = UDim2.fromOffset(30, 40),
		Size = UDim2.fromOffset(250, 320),
		Parent = panel,
	}, 18)
	picture(portrait, "general_1", "🎖", {
		Position = UDim2.fromOffset(10, 10),
		Size = UDim2.new(1, -20, 1, -20),
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 2,
	})
	local academy = Ui.panel("kit_ribbon", {
		Name = "Academy",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(290, 70),
		BackgroundColor3 = Color3.fromRGB(50, 90, 180),
		ZIndex = 3,
		Parent = portrait,
	}, 20)
	local academyText = text({
		Position = UDim2.fromOffset(40, 12),
		Size = UDim2.new(1, -80, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		ZIndex = 4,
	}, 22, 10)
	academyText.Parent = academy
	local title = text({
		Name = "Title",
		Position = UDim2.fromOffset(306, 30),
		Size = UDim2.new(1, -336, 0, 50),
		FontFace = Ui.fontTitle,
	}, 36, 14)
	title.TextWrapped = false
	title.Parent = panel
	local body = text({
		Name = "Text",
		Position = UDim2.fromOffset(306, 84),
		Size = UDim2.new(1, -336, 0, 66),
		TextYAlignment = Enum.TextYAlignment.Top,
	}, 19, 10)
	body.Parent = panel
	-- what the seven chapters teach
	local list = Ui.make("Frame", {
		Name = "Chapters",
		Position = UDim2.fromOffset(306, 156),
		Size = UDim2.new(1, -336, 0, 110),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	Ui.make("UIGridLayout", {
		-- two columns with room to spare at any scale; four rows of the seven chapters (9s)
		CellSize = UDim2.new(0.5, -8, 0, 24),
		CellPadding = UDim2.fromOffset(10, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = list,
	})
	local chapterLabels = {}
	for i, id in Tutorial.chapters do
		local row = Ui.make("Frame", { LayoutOrder = i, BackgroundTransparency = 1, Parent = list })
		picture(row, CHAPTER_ICONS[i], CHAPTER_GLYPHS[i], {
			Size = UDim2.fromOffset(24, 24),
		})
		local label = text({
			Position = UDim2.fromOffset(30, 1),
			Size = UDim2.new(1, -32, 1, -2),
		}, 16, 9)
		label.Parent = row
		chapterLabels[id] = label
	end
	local rewardTitle = text({
		Name = "RewardTitle",
		Position = UDim2.fromOffset(306, 270),
		Size = UDim2.new(1, -336, 0, 26),
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
	}, 20, 10)
	rewardTitle.Parent = panel
	-- 636 wide at 0.86: 547 in the 564 beside the portrait
	local row = rewardRow(panel, {
		Position = UDim2.fromOffset(314, 300),
		Size = UDim2.fromOffset(636, 120),
	})
	local scale = Ui.make("UIScale", { Scale = 0.86, Parent = row }) :: UIScale
	Ui.zoomText(row, scale)
	local play = Ui.kitButton("gold", {
		Name = "Play",
		Position = UDim2.new(0, 306, 1, -130),
		Size = UDim2.fromOffset(330, 80),
		TextSize = 26,
		FontFace = Ui.fontTitle,
		Parent = panel,
	}, 18)
	Anim.shine(play, 2.6, 16)
	local skip = Ui.kitButton("wood", {
		Name = "Skip",
		Position = UDim2.new(0, 652, 1, -130),
		Size = UDim2.fromOffset(218, 80),
		TextSize = 20,
		FontFace = Ui.fontTitle,
		Parent = panel,
	}, 18)
	local note = text({
		Name = "Note",
		Position = UDim2.new(0, 306, 1, -42),
		Size = UDim2.new(1, -336, 0, 22),
		TextColor3 = Ui.colors.textDim,
	}, 14, 8)
	note.Parent = panel
	offer = {
		gui = screen,
		panel = panel,
		shade = shade,
		play = play,
		skip = skip,
		title = title,
		body = body,
		academy = academyText,
		chapters = chapterLabels,
		rewardTitle = rewardTitle,
		note = note,
	}
end

-- The window of a first visit: play the training (onPlay) or skip it (onSkip).
function TutorialRunner.offer(onPlay: () -> (), onSkip: () -> ())
	if not offer then
		buildOffer()
	end
	local o = offer :: any
	o.title.Text = Lang.t("tutorial.offerTitle")
	o.body.Text = Lang.t("tutorial.offerText")
	o.academy.Text = Lang.t("tutorial.academy")
	o.rewardTitle.Text = Lang.t("tutorial.offerReward")
	o.note.Text = Lang.t("tutorial.offerNote")
	o.play.Text = Lang.t("tutorial.offerPlay")
	o.skip.Text = Lang.t("tutorial.offerSkip")
	for id, label in o.chapters do
		label.Text = Lang.t("tutorial.learn." .. id)
	end
	if o.connections then
		for _, c in o.connections do
			c:Disconnect()
		end
	end
	local function close()
		o.gui.Enabled = false
	end
	o.connections = {
		o.play.Activated:Connect(function()
			close()
			onPlay()
		end),
		o.skip.Activated:Connect(function()
			close()
			onSkip()
		end),
	}
	o.gui.Enabled = true
	Anim.windowIn(o.panel, o.shade, 0.35)
end

-- "Skip" in the offer: the training counts as seen (the server keeps it), its reward waits
-- for a later run from the menu.
function TutorialRunner.skipOffer()
	markSeen(true)
end

function TutorialRunner.offerShown(): boolean
	return offer ~= nil and offer.gui.Enabled
end

function TutorialRunner.closeOffer()
	if offer then
		offer.gui.Enabled = false
	end
end

function TutorialRunner.init()
	build()
end

-- The UI preview (scripts/ui/preview.luau): the card at step `i` with `have` of its goal,
-- `seconds` into it (the help, the "Next" button), or the final window (i past the last step)
-- in reward state `state` ("level": got, with a new level).
function TutorialRunner.preview(i: number, have: number?, state: string?, seconds: number?)
	gui.Enabled = true
	index = i
	stepStartedAt = os.clock() - (seconds or 0)
	local step = currentStep()
	refs.card.Visible = step ~= nil
	refs.final.Visible = step == nil
	refs.shade.Visible = step == nil
	if step then
		facts = { trained = {}, built = {} }
		if (have or 0) > 0 then
			facts.army, facts.selected, facts.captured, facts.camps, facts.defended = have, have, have, have, have
			facts.gathered, facts.fortified = have, have
		end
		doneAt = if state == "done" then os.clock() else nil
		chapterShown = step.chapter
		updateCard(step)
		updatePointers(step)
	else
		rewardState = if state == "level" then "got" else state or "got"
		rewardLevel = if state == "level" then 5 else nil
		stars = math.max(stars, Tutorial.count - 3)
		finishedIn = finishedIn or 287
		updateFinal()
	end
end

return TutorialRunner
