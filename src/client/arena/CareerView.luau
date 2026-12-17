--!nonstrict
-- Career: the profile strip on top of the main menu (level badge, step name, experience bar,
-- Embers, the daily reward / quests button, "Career") and the panel with three tabs:
--   * Career — wallet, the next level reward, stats by mode, the last 20 matches;
--   * Quests — 3 daily and 3 weekly quests with progress, the free daily replacement, timers;
--   * Daily reward — the 7-day login row and the "Claim" button;
--   * Rating — the season's banner rating, its level 1..10 and the leaderboard;
--   * Pass — the season's battle pass: level, both tracks, premium for Embers or Robux.
-- Also the reward line of the results screen. All numbers come from the server
-- (S2C.Profile, S2C.Reward, the replies of ClaimDaily / ReplaceQuest); the client only shows them.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ModeConfig = require(Shared:WaitForChild("ModeConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Quests = require(Shared:WaitForChild("Quests"))
local Elo = require(Shared:WaitForChild("Elo"))
local Pass = require(Shared:WaitForChild("Pass"))
local Achievements = require(Shared:WaitForChild("Achievements"))
local Mastery = require(Shared:WaitForChild("Mastery"))
local Collection = require(Shared:WaitForChild("Collection"))
local Catalog = require(Shared:WaitForChild("Catalog"))
local Products = require(Shared:WaitForChild("Products"))
local Events = require(Shared:WaitForChild("Events"))
local Progress = require(Shared:WaitForChild("Progress"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Page = require(Common:WaitForChild("Page"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local Looks = require(script.Parent.Looks)

local CareerView = {}

-- Opens the shop on a tab; the menu sets it (the shop needs this module, not the other way).
CareerView.openShop = function(_: string) end
-- Puts the player in the ranked queue; the menu sets it (it owns the queue buttons).
CareerView.playRanked = function() end

local STAT_MODES = { "quick_ffa", "quick_2v2", "ranked_ffa", "ranked_duel" }
local STAT_NAMES = { ranked_ffa = "career.statMode.ranked_ffa", ranked_duel = "career.statMode.ranked_duel" }
local TABS = { "career", "quests", "daily", "rating", "pass", "awards", "history" }
-- The plaque over the window names the open tab (stage 8f).
local WINDOW_TITLES = {
	career = "menu.career",
	quests = "menu.quests",
	daily = "menu.dailyTitle",
	rating = "menu.rating",
	pass = "menu.passCard",
	awards = "menu.collection",
	history = "menu.career",
}
local DONE_COLOR = Color3.fromRGB(110, 200, 120)

local gui: ScreenGui
local refs: { [string]: any } = {}
local pages: { [string]: Frame } = {}
local page: any = nil -- the full-screen page (stage 8k)
local tab = "career"
local dirty = true
local busy = false
local message: string? = nil -- the last answer of a claim or a replacement

local board: { rows: { any }?, season: number?, at: number, loading: boolean, failed: boolean } =
	{ rows = nil, season = nil, at = -math.huge, loading = false, failed = false }

-- The colour of a rating level: bronze, silver, gold, emerald, sapphire, then crimson at 10.
local LEVEL_COLORS = {
	Color3.fromRGB(165, 115, 80),
	Color3.fromRGB(190, 135, 90),
	Color3.fromRGB(160, 170, 185),
	Color3.fromRGB(185, 195, 210),
	Color3.fromRGB(225, 180, 70),
	Color3.fromRGB(245, 205, 90),
	Color3.fromRGB(80, 190, 140),
	Color3.fromRGB(70, 200, 175),
	Color3.fromRGB(90, 150, 240),
	Color3.fromRGB(215, 70, 90),
}
function CareerView.levelColor(level: number): Color3
	return LEVEL_COLORS[math.clamp(level, 1, #LEVEL_COLORS)]
end

-- A round level badge (1..10) inside `parent`; returns (frame, label).
local function levelBadge(parent: Instance, size: number, position: UDim2)
	local frame = Ui.make("Frame", {
		Position = position,
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = LEVEL_COLORS[4],
		Parent = parent,
	}, { Ui.corner(size // 2) })
	Ui.make("UIStroke", { Thickness = 2, Color = Color3.new(1, 1, 1), Transparency = 0.5, Parent = frame })
	local label = Ui.label({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = math.floor(size * 0.5),
		TextColor3 = Color3.fromRGB(20, 20, 24),
		Parent = frame,
	})
	return frame, label
end

local function setBadge(frame: Frame, label: TextLabel, level: number)
	frame.BackgroundColor3 = LEVEL_COLORS[math.clamp(level, 1, #LEVEL_COLORS)]
	label.Text = tostring(level)
end

local function stepName(profile): string
	return Lang.t("progress.step." .. tostring(profile.step or "recruit"))
end

-- "5 h 12 min" / "12 min" / "40 s".
local function duration(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h, m = seconds // 3600, (seconds % 3600) // 60
	if h >= 48 then
		return Lang.t("time.dh", h // 24, h % 24)
	elseif h > 0 then
		return Lang.t("time.hm", h, m)
	elseif m > 0 then
		return Lang.t("time.m", m)
	end
	return Lang.t("time.s", seconds)
end

-- Seconds since the shown profile arrived (its timers count down from then).
local function since(): number
	return os.clock() - (MatchStore.profileAt or os.clock())
end

-- A title as the player reads it: a level title ("title.<id>") or a season title
-- ("season:<n>:<level name>" -> "Centurion of season 1").
-- One event trail step's reward in words (stage 7r).
function CareerView.trailRewardText(step: { [string]: any }): string
	local parts = {}
	if (step.eventKeys or 0) > 0 then
		table.insert(parts, Lang.t("trail.keys", step.eventKeys))
	end
	if (step.embers or 0) > 0 then
		table.insert(parts, Lang.t("reward.embers", step.embers))
	end
	if step.item then
		table.insert(parts, Lang.t("item." .. step.item))
	end
	return table.concat(parts, " + ")
end

function CareerView.titleText(id: string): string
	local season, name = string.match(id, "^season:(%d+):(%a+)$")
	if season and name then
		return Lang.t("title.season", Lang.t("rating.name." .. name), season)
	end
	local achievement = string.match(id, "^ach:([%w_]+)$")
	if achievement then
		return Lang.t("ach." .. achievement)
	end
	local set = string.match(id, "^col:([%w_]+)$")
	if set then
		return Lang.t("col." .. set)
	end
	local kind, level = string.match(id, "^mastery:(%a+):(%d+)$")
	if kind and level then
		return Lang.t("mastery.title" .. level .. "." .. kind)
	end
	return Lang.t("title." .. id)
end

-- "🔶 100", "🗝 field key", ... of one level reward.
function CareerView.levelRewardText(r): string
	local parts = {}
	if (r.embers or 0) > 0 then
		table.insert(parts, Lang.t("reward.embers", r.embers))
	end
	if (r.fieldKeys or 0) > 0 then
		table.insert(parts, Lang.t("reward.fieldKey"))
	end
	if (r.royalKeys or 0) > 0 then
		table.insert(parts, Lang.t("reward.royalKey"))
	end
	if (r.items or 0) > 0 then
		table.insert(parts, Lang.t("reward.item"))
	end
	if r.title then
		table.insert(parts, Lang.t("reward.title", Lang.t("title." .. r.title)))
	end
	return table.concat(parts, " + ")
end

-- The parts of one login day ("🔶 250", "+100 XP", "⚡ +50% XP 30 min", ...).
local function loginRewardText(r): string
	local parts = {}
	if (r.embers or 0) > 0 then
		table.insert(parts, Lang.t("reward.embers", r.embers))
	end
	if (r.xp or 0) > 0 then
		table.insert(parts, Lang.t("career.xpGain", r.xp))
	end
	if (r.passXp or 0) > 0 then
		table.insert(parts, Lang.t("reward.passXp", r.passXp))
	end
	if (r.fieldKeys or 0) > 0 then
		table.insert(parts, Lang.t("reward.fieldKey"))
	end
	if (r.royalKeys or 0) > 0 then
		table.insert(parts, Lang.t("reward.royalKey"))
	end
	if (r.items or 0) > 0 then
		table.insert(parts, Lang.t("reward.item"))
	end
	if (r.boostMinutes or 0) > 0 then
		table.insert(parts, Lang.t("reward.boost", r.boostMinutes))
	end
	return table.concat(parts, "\n")
end

function CareerView.questText(id: string, goal: number?): string
	local def = Quests.def(id)
	return Lang.t("quest." .. id, goal or (def and def.goal) or 0)
end

-- The profile strip --------------------------------------------------------------------------

-- A 48 px row inside `parent`. Returns { update = (profile) -> () }.
function CareerView.strip(parent: Instance, onCareer: () -> (), onShop: (() -> ())?)
	local frame = Ui.make("Frame", {
		Name = "Profile",
		Size = UDim2.new(1, 0, 0, 48),
		BackgroundTransparency = 1,
		Parent = parent,
	})
	local badge = Ui.make("Frame", {
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = Ui.colors.accent,
		Parent = frame,
	}, { Ui.corner(24) })
	local levelText = Ui.label({
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		TextSize = 22,
		TextColor3 = Ui.colors.panel,
		Parent = badge,
	})
	local name = Ui.label({
		Position = UDim2.fromOffset(58, 0),
		Size = UDim2.fromOffset(162, 22),
		TextSize = 15,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = name })
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(58, 28),
		Size = UDim2.fromOffset(162, 16),
		BackgroundColor3 = Ui.colors.panelLight,
		ClipsDescendants = true,
		Parent = frame,
	}, { Ui.corner(8) })
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(110, 170, 230),
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(8) })
	local xpText = Ui.label({
		Size = UDim2.fromScale(1, 1),
		TextSize = 11,
		ZIndex = 2,
		Parent = bar,
	})
	-- the Embers counter opens the shop
	local embers = Ui.button({
		Position = UDim2.fromOffset(224, 4),
		Size = UDim2.fromOffset(56, 40),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
		TextWrapped = false,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 9, Parent = embers })
	embers.Activated:Connect(function()
		local profile = MatchStore.profile
		if onShop and profile and profile.loaded then
			onShop()
		end
	end)
	-- 🎁 when today's login reward waits, 📜 (quests) otherwise
	local extra = Ui.button({
		Position = UDim2.fromOffset(284, 4),
		Size = UDim2.fromOffset(40, 40),
		TextSize = 20,
		Parent = frame,
	})
	local career = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 4),
		Size = UDim2.fromOffset(74, 40),
		TextSize = 14,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 8, Parent = career })
	career.Activated:Connect(function()
		onCareer()
	end)
	extra.Activated:Connect(function()
		local profile = MatchStore.profile
		local claim = profile and profile.login and profile.login.canClaim
		CareerView.open(if claim then "daily" else "quests")
	end)

	local function update(profile)
		career.Text = Lang.t("profile.career")
		if not profile or not profile.loaded then
			levelText.Text = "…"
			name.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
			fill.Size = UDim2.fromScale(0, 1)
			xpText.Text = ""
			embers.Text = "🔶 —"
			career.Visible = false
			extra.Visible = false
			return
		end
		career.Visible = true
		extra.Visible = true
		local claim = profile.login and profile.login.canClaim
		extra.Text = if claim then "🎁" else "📜"
		extra.BackgroundColor3 = if claim then Ui.colors.accent else Ui.colors.panelLight
		levelText.Text = tostring(profile.level)
		name.Text = Lang.t("profile.stepLevel", stepName(profile), profile.level)
		local need = math.max(1, profile.xpNeed or 1)
		fill.Size = UDim2.fromScale(math.clamp((profile.xpInto or 0) / need, 0, 1), 1)
		xpText.Text = Lang.t("profile.xp", profile.xpInto or 0, need)
		-- the largest xp bonus of the moment (the server uses the same order)
		local left = since()
		if (profile.doubleLeft or 0) - left > 0 or ((profile.starter or {}).boostLeft or 0) - left > 0 then
			xpText.Text ..= "  ⚡" .. Lang.t("reward.doubleShort")
		elseif (profile.returnLeft or 0) - left > 0 or (profile.boostLeft or 0) - left > 0 then
			xpText.Text ..= "  ⚡" .. Lang.t("reward.boostShort")
		end
		embers.Text = "🔶 " .. tostring(profile.embers or 0)
		Looks.applyFrame(badge, profile.looks and profile.looks.frame)
	end
	return { frame = frame, update = update }
end

-- Panel helpers ----------------------------------------------------------------------------------

local function formatDate(unix: number): string
	local ok, text = pcall(function()
		return DateTime.fromUnixTimestamp(unix):FormatLocalTime("D MMM, HH:mm", Lang.t("career.dateLocale"))
	end)
	return if ok then text else ""
end

local function request(name: string, payload: { [string]: any })
	if busy then
		return
	end
	busy = true
	message = nil
	ClientNet.request(name, payload, function(reply)
		busy = false
		if reply.ok then
			message = nil
		else
			message = Lang.t("err." .. tostring(reply.err or "badRequest"))
		end
		if reply.ok and reply.kind == "pass" then
			message = Lang.t("pass.premiumOn")
		end
		if reply.ok and reply.kind == "daily" and reply.result then
			Sfx.play("reward")
			message = Lang.t("daily.claimed", reply.result.day)
				.. (if reply.result.month then "  ·  " .. Lang.t("month.done") else "")
				.. (if reply.result.monthItem
					then Lang.t("month.itemGot", Lang.t("item." .. tostring(reply.result.monthItem)))
					elseif reply.result.month then Lang.t("month.itemOwned", Events.monthOwnedEmbers)
					else "")
				.. (if reply.result.eventKey then "  ·  " .. Lang.t("event.key") else "")
		end
		dirty = true
	end)
end

-- Career page (stage 8k, concept 07) ----------------------------------------------------------------
-- The profile card (portrait, name, level, experience), three stat tiles and the commander's
-- path: the reward of the level reached, of the next one and of the two after it.

local PATH_NODES = 4

local function rewardIcon(r): (string, string)
	if (r.royalKeys or 0) > 0 then
		return "key_royal", "👑"
	elseif (r.fieldKeys or 0) > 0 then
		return "key_field", "🗝"
	elseif r.title then
		return "icon_crown", "🎖"
	elseif (r.items or 0) > 0 then
		return "icon_chest", "🎁"
	end
	return "res_embers", "🔶"
end

local function buildCareerPage(page: Frame)
	local W = Page.W - 2 * Page.MARGIN
	-- profile card
	local card = Page.panel(page, "parch", { Name = "Profile", Size = UDim2.fromOffset(612, 236) })
	local player = Players.LocalPlayer
	refs.cFace = Page.portrait(card, {
		Position = UDim2.fromOffset(22, 22),
		Size = UDim2.fromOffset(192, 192),
		ZIndex = 2,
	}, player.UserId, player.DisplayName)
	local name = Page.ink(card, {
		Position = UDim2.fromOffset(236, 26),
		Size = UDim2.fromOffset(352, 60),
		Text = player.DisplayName,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 2,
	}, 50)
	Page.oneLine(name, 352, 50, 18)
	refs.cLevel = Page.ink(card, {
		Position = UDim2.fromOffset(236, 88),
		Size = UDim2.fromOffset(352, 42),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 2,
	}, 34)
	refs.cXp = Page.bar(card, {
		Position = UDim2.fromOffset(236, 146),
		Size = UDim2.fromOffset(352, 50),
		ZIndex = 2,
	})
	-- stat tiles
	local tiles = Page.panel(page, "wood", {
		Name = "Stats",
		Position = UDim2.fromOffset(624, 0),
		Size = UDim2.fromOffset(W - 624, 236),
	})
	refs.cTiles = {}
	local tileLabels = {}
	local tw = math.floor((W - 624 - 24 - 24) / 3)
	for i, icon in { "icon_banner", "icon_trophy", "icon_castle" } do
		local tile = Page.panel(tiles, "parch", {
			Position = UDim2.fromOffset(12 + (i - 1) * (tw + 12), 12),
			Size = UDim2.fromOffset(tw, 212),
			ZIndex = 2,
		})
		Art.image(icon, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 14),
			Size = UDim2.fromOffset(84, 84),
			ZIndex = 3,
			Parent = tile,
		})
		local value = Page.ink(tile, {
			Position = UDim2.fromOffset(8, 100),
			Size = UDim2.new(1, -16, 0, 56),
			ZIndex = 3,
		}, 52)
		local label = Page.ink(tile, {
			Position = UDim2.fromOffset(10, 158),
			Size = UDim2.new(1, -20, 0, 32),
			ZIndex = 3,
		}, 26)
		refs.cTiles[i] = { value = value, label = label }
		tileLabels[i] = label
	end
	Page.oneLineRow(tileLabels :: any, tw - 20, 26, 14)
	-- commander's path
	local path = Page.panel(page, "wood", {
		Name = "Path",
		Position = UDim2.fromOffset(0, 266),
		Size = UDim2.fromOffset(W, 294),
	})
	local inner = Page.panel(path, "parch", {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -28, 1, -28),
		ZIndex = 2,
	})
	refs.cPathTitle = Page.caption(path, "", 440)
	local iw = W - 28
	-- the track under the rewards
	local x0, x1 = iw / (2 * PATH_NODES), iw - iw / (2 * PATH_NODES)
	local track = Ui.make("Frame", {
		Position = UDim2.fromOffset(x0, 228),
		Size = UDim2.fromOffset(x1 - x0, 12),
		BackgroundColor3 = Color3.fromRGB(150, 140, 125),
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = inner,
	}, { Ui.corner(6) })
	refs.cTrackFill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(50, 110, 220),
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = track,
	}, { Ui.corner(6) })
	refs.cNodes = {}
	for i = 1, PATH_NODES do
		local cx = iw * (i - 0.5) / PATH_NODES
		local level = Page.ink(inner, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(cx, 30),
			Size = UDim2.fromOffset(220, 42),
			ZIndex = 4,
		}, 38)
		local glow = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, 134),
			Size = UDim2.fromOffset(150, 150),
			BackgroundColor3 = Color3.fromRGB(255, 220, 120),
			BackgroundTransparency = 0.45,
			ZIndex = 3,
			Visible = false,
			Parent = inner,
		}, { Ui.corner(200) })
		Ui.make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = glow,
		})
		local icon = Ui.make("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, 134),
			Size = UDim2.fromOffset(112, 112),
			BackgroundTransparency = 1,
			ZIndex = 4,
			Parent = inner,
		}) :: ImageLabel
		local glyph = Ui.label({ Size = UDim2.fromScale(1, 1), TextSize = 64, ZIndex = 5, Parent = icon })
		local badge = Ui.make("ImageLabel", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -8, 1, -10),
			Size = UDim2.fromOffset(52, 52),
			BackgroundTransparency = 1,
			ZIndex = 6,
			Parent = icon,
		}) :: ImageLabel
		local badgeGlyph = Ui.label({ Size = UDim2.fromScale(1, 1), TextSize = 36, ZIndex = 7, Parent = badge })
		local reward = Page.ink(inner, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(cx, 194),
			Size = UDim2.fromOffset(270, 26),
			FontFace = Ui.fontBold,
			ZIndex = 4,
		}, 20)
		local dot = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, 234),
			Size = UDim2.fromOffset(34, 34),
			BackgroundColor3 = Color3.fromRGB(150, 150, 150),
			ZIndex = 5,
			Parent = inner,
		}, { Ui.corner(20) })
		Ui.make("UIStroke", { Color = Color3.fromRGB(255, 250, 235), Thickness = 3, Parent = dot })
		refs.cNodes[i] = {
			level = level,
			glow = glow,
			icon = icon,
			glyph = glyph,
			badge = badge,
			badgeGlyph = badgeGlyph,
			reward = reward,
			dot = dot,
		}
	end
end

local function fillCareerPage(profile)
	Looks.ring(refs.cFace.holder, profile.looks and profile.looks.frame)
	refs.cLevel.Text = Lang.t("pass.levelShort", profile.level)
		.. "  ·  "
		.. Lang.t("progress.step." .. tostring(profile.step or "recruit"))
	local need = math.max(1, profile.xpNeed or 1)
	local share = math.clamp((profile.xpInto or 0) / need, 0, 1)
	refs.cXp.set(share)
	refs.cXp.caption.Text = Lang.t("profile.xp", Page.number(profile.xpInto or 0), Page.number(need))
	local matches, wins, captures = 0, 0, 0
	for _, s in profile.stats or {} do
		matches += s.matches or 0
		wins += s.wins or 0
		captures += s.captures or 0
	end
	local values = { matches, wins, captures }
	for i, key in { "career.tileMatches", "career.tileWins", "career.tileCaptures" } do
		refs.cTiles[i].value.Text = Page.number(values[i])
		refs.cTiles[i].label.Text = Lang.t(key)
	end
	refs.cPathTitle.Text = Lang.t("menu.path")
	for i, node in refs.cNodes do
		local level = profile.level + i - 1
		local r = Progress.levelReward(level)
		local key, glyph = rewardIcon(r)
		if Art.apply(node.icon, key) then
			node.glyph.Text = ""
		else
			node.glyph.Text = glyph
		end
		node.level.Text = Lang.t("pass.levelShort", level)
		node.reward.Text = CareerView.levelRewardText(r)
		local done, next_ = i == 1, i == 2
		node.glow.Visible = next_
		node.icon.ImageTransparency = if done or next_ then 0 else 0.25
		local badgeKey = if done then "icon_check" elseif next_ then nil else "icon_lock"
		node.badge.Visible = badgeKey ~= nil
		if badgeKey and Art.apply(node.badge, badgeKey) then
			node.badgeGlyph.Text = ""
		else
			node.badgeGlyph.Text = if done then "✔" else "🔒"
		end
		node.dot.BackgroundColor3 = if done or next_
			then Color3.fromRGB(50, 110, 220)
			else Color3.fromRGB(150, 150, 150)
	end
	-- the blue track reaches the reached level, then fills towards the next with experience
	refs.cTrackFill.Size = UDim2.fromScale(share / (PATH_NODES - 1), 1)
end

-- Quests page (stage 8k, concept 06) ---------------------------------------------------------------
-- Left: the daily or weekly quests on parchment (icon, bar, count, reward, replace); right: the
-- daily login with its chest, the seven day badges and the claim button.

local QUEST_ICONS = {
	play2 = "icon_swords",
	capture4 = "icon_castle",
	deliver1 = "icon_chest",
	build6 = "bld_Barracks",
	gold1500 = "res_gold",
	heroes2 = "icon_crown",
	camps2 = "icon_shield",
	camps10 = "icon_shield",
	top3 = "icon_star",
	manual3 = "icon_crown",
	win3 = "icon_trophy",
	ranked5 = "icon_trophy",
	halls2 = "bld_TownHall",
	teamWins3 = "icon_banner",
	upgrade5 = "icon_star",
	influence1000 = "icon_banner",
	modes3 = "icon_scroll",
}
local questKind = "daily"
local QUEST_ROW_H = 118

local function questPageRow(parent: Instance, y: number, index: number)
	local row = Page.panel(parent, "parch", {
		Position = UDim2.fromOffset(16, y),
		Size = UDim2.new(1, -32, 0, QUEST_ROW_H - 8),
		ZIndex = 3,
	})
	local ring = Ui.make("Frame", {
		Position = UDim2.fromOffset(14, 9),
		Size = UDim2.fromOffset(92, 92),
		BackgroundColor3 = Color3.fromRGB(40, 54, 92),
		ZIndex = 4,
		Parent = row,
	}, { Ui.corner(60) })
	Art.image("kit_ring", { Size = UDim2.fromScale(1, 1), ZIndex = 6, Parent = ring })
	local icon = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.66, 0.66),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = ring,
	}) :: ImageLabel
	local title = Page.ink(row, {
		Position = UDim2.fromOffset(122, 14),
		Size = UDim2.fromOffset(418, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 4,
	}, 26)
	-- the count rides inside the bar, at the bar's caption size, so "0 / 1 500" stays readable
	local bar = Page.bar(row, {
		Position = UDim2.fromOffset(122, 58),
		Size = UDim2.fromOffset(366, 36),
		ZIndex = 4,
	})
	local count = bar.caption
	local chip = Page.panel(row, "parch", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Size = UDim2.fromOffset(170, 72),
		ZIndex = 4,
	})
	Art.image("res_embers", {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.fromOffset(44, 44),
		ZIndex = 5,
		Parent = chip,
	})
	local reward = Page.ink(chip, {
		Position = UDim2.fromOffset(62, 10),
		Size = UDim2.new(1, -72, 1, -20),
		ZIndex = 5,
	}, 32)
	-- replace: a small blue button with the arrows (the word is its tooltip-less fallback)
	local swap = Ui.kitButton("blue", {
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(498, 54),
		Size = UDim2.fromOffset(46, 44),
		FontFace = Page.fontHeavy,
		TextSize = 18,
		ZIndex = 5,
		Parent = row,
	}, 12)
	local arrows = Art.image("icon_refresh", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(30, 30),
		ZIndex = 8,
		Parent = swap,
	})
	swap:SetAttribute("Icon", arrows ~= nil)
	swap.Activated:Connect(function()
		request(ClientNet.C2S.ReplaceQuest, { index = index })
	end)
	local done = Art.image("icon_check", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -196, 0.5, 0),
		Size = UDim2.fromOffset(52, 52),
		ZIndex = 5,
		Parent = row,
	})
	return { row = row, icon = icon, title = title, bar = bar, count = count, reward = reward, swap = swap, done = done }
end

local function buildQuestsPage(pageFrame: Frame)
	local left = Page.panel(pageFrame, "wood", { Size = UDim2.fromOffset(800, 560) })
	refs.qKinds = {}
	for i, kind in { "daily", "weekly" } do
		local button = Ui.kitButton("wood", {
			Position = UDim2.fromOffset(16 + (i - 1) * 388, 14),
			Size = UDim2.fromOffset(380, 60),
			FontFace = Page.fontHeavy,
			TextSize = 28,
			ZIndex = 3,
			Parent = left,
		}, 16)
		Page.fit(button, 28, 12)
		button.Activated:Connect(function()
			questKind = kind
			dirty = true
		end)
		refs.qKinds[kind] = button
	end
	local sheet = Page.panel(left, "parch", {
		Position = UDim2.fromOffset(14, 84),
		Size = UDim2.new(1, -28, 1, -98),
		ZIndex = 2,
	})
	Art.image("icon_hourglass", {
		Position = UDim2.fromOffset(200, 12),
		Size = UDim2.fromOffset(40, 40),
		ZIndex = 3,
		Parent = sheet,
	})
	refs.qTimer = Page.ink(sheet, {
		Position = UDim2.fromOffset(246, 14),
		Size = UDim2.fromOffset(360, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
	}, 24)
	refs.qRows = {}
	for i = 1, 3 do
		refs.qRows[i] = questPageRow(sheet, 60 + (i - 1) * QUEST_ROW_H, i)
	end
	refs.qNote = Page.ink(sheet, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -10),
		Size = UDim2.new(1, -48, 0, 40),
		FontFace = Ui.fontBold,
		TextWrapped = true,
		ZIndex = 3,
	}, 17)
	-- daily login
	local right = Page.panel(pageFrame, "wood", {
		Position = UDim2.fromOffset(816, 0),
		Size = UDim2.fromOffset(Page.W - 2 * Page.MARGIN - 816, 560),
	})
	refs.dTitle = Page.heading(right, {
		Position = UDim2.fromOffset(16, 16),
		Size = UDim2.new(1, -32, 0, 44),
		ZIndex = 3,
	}, 34)
	local dayPlaque = Ui.panel("kit_panel_blue", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 66),
		Size = UDim2.fromOffset(220, 50),
		ZIndex = 3,
		Parent = right,
	}, 14)
	refs.dDay = Page.heading(dayPlaque, {
		Position = UDim2.fromOffset(12, 6),
		Size = UDim2.new(1, -24, 1, -12),
		ZIndex = 4,
	}, 28)
	-- the chest stands on the pack's blue panel (was a flat gradient box)
	local stage = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(16, 124),
		Size = UDim2.new(1, -32, 0, 230),
		ZIndex = 2,
		Parent = right,
	}, 18)
	refs.dChest = Art.image("icon_chest", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(190, 190),
		ZIndex = 4,
		Parent = stage,
	})
	if refs.dChest then
		Anim.pulse(refs.dChest, 0.04, 2.2)
	end
	refs.dBadges = {}
	local bw = math.floor((Page.W - 2 * Page.MARGIN - 816 - 32 - 6 * 6) / 7)
	for d = 1, 7 do
		local badge = Ui.panel("kit_slot", {
			Position = UDim2.fromOffset(16 + (d - 1) * (bw + 6), 366),
			Size = UDim2.fromOffset(bw, 76),
			ZIndex = 3,
			Parent = right,
		}, 12)
		local num = Page.heading(badge, {
			Position = UDim2.fromOffset(4, 4),
			Size = UDim2.new(1, -8, 0, 34),
			Text = tostring(d),
			ZIndex = 4,
		}, 30)
		local check = Art.image("icon_check", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 38),
			Size = UDim2.fromOffset(30, 30),
			ZIndex = 4,
			Parent = badge,
		})
		refs.dBadges[d] = { badge = badge, num = num, check = check }
	end
	refs.dClaim = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(16, 456),
		Size = UDim2.new(1, -32, 0, 84),
		FontFace = Page.fontHeavy,
		TextSize = 34,
		ZIndex = 3,
		Parent = right,
	}, 18)
	Page.fit(refs.dClaim, 34, 12)
	refs.dClaim.Activated:Connect(function()
		local login = (MatchStore.profile or {}).login
		if login and login.canClaim then
			request(ClientNet.C2S.ClaimDaily, {})
		end
	end)
end

local function fillQuestsPage(profile)
	local quests = profile.quests or {}
	local left = since()
	for kind, button in refs.qKinds do
		local on = kind == questKind
		local skin = button:FindFirstChild("ArtSkin")
		if skin then
			Art.reskin(skin :: any, if on then "kit_tab_on" else "kit_btn_wood")
		end
		button.Text = Lang.t(if kind == "daily" then "quests.tabDaily" else "quests.tabWeekly")
	end
	local weekly = questKind == "weekly"
	refs.qTimer.Text =
		Lang.t("quests.refresh", duration(((if weekly then quests.untilWeek else quests.untilDay) or 0) - left))
	local list = (if weekly then quests.weekly else quests.daily) or {}
	local reward = if weekly then Quests.weeklyReward else Quests.dailyReward
	for i, r in refs.qRows do
		local q = list[i]
		r.row.Visible = q ~= nil
		if q then
			if not Art.apply(r.icon, QUEST_ICONS[q.id] or "icon_scroll") then
				Art.apply(r.icon, "icon_scroll")
			end
			r.title.Text = CareerView.questText(q.id, q.goal)
			r.bar.set(q.progress / math.max(1, q.goal))
			r.bar.fill.BackgroundColor3 = if q.done then DONE_COLOR else Color3.fromRGB(70, 130, 230)
			r.count.Text = Page.number(math.min(q.progress, q.goal)) .. " / " .. Page.number(q.goal)
			r.reward.Text = tostring(reward.embers) .. (if weekly and i == 1 then " +🗝" else "")
			r.swap.Visible = not weekly and quests.canReplace == true and not q.done
			r.swap.Text = if r.swap:GetAttribute("Icon") then "" else "🔄"
			if r.done then
				r.done.Visible = q.done == true
			end
		end
	end
	refs.qNote.Text = message or Lang.t("quests.note")
	-- daily login
	local login = profile.login or {}
	refs.dTitle.Text = Lang.t("daily.loginTitle")
	refs.dDay.Text = Lang.t("daily.day", login.day or 1)
	for d, b in refs.dBadges do
		local claimed = d < (login.day or 1) or (d == login.day and not login.canClaim)
		local current = d == login.day and login.canClaim
		local skin = b.badge:FindFirstChild("ArtSkin")
		if skin then
			Art.reskin(skin :: any, if current then "kit_rar_legendary" else "kit_slot")
		end
		if b.check then
			b.check.Visible = claimed
		end
		b.num.TextColor3 = if current then Ui.colors.accent else Ui.colors.text
	end
	refs.dClaim.Text = if login.canClaim
		then Lang.t("daily.claimChest")
		else Lang.t("daily.next", duration((login.untilNext or 0) - left))
	refs.dClaim.AutoButtonColor = login.canClaim == true
	local skin = refs.dClaim:FindFirstChild("ArtSkin")
	if skin then
		Art.reskin(skin :: any, if login.canClaim then "kit_btn_gold" else "kit_btn_wood")
	end
	refs.dClaim.TextColor3 = if login.canClaim then Ui.colors.ink else Ui.colors.text
end

-- Daily, awards and statistics pages (stage 8l) ---------------------------------------------------
-- The three tabs that were still the old 600 px window drawn larger, laid out like the other
-- pages: wood panels with parchment, cards with pictures, kit bars and buttons.

local CONTENT_W = Page.W - 2 * Page.MARGIN
local CONTENT_H = 560

-- A picture from the atlas, with an emoji in its place when the art is missing.
local function picture(parent: Instance, props: { [string]: any }, glyphSize: number?)
	local image = Ui.make("ImageLabel", props) :: ImageLabel
	image.BackgroundTransparency = 1
	image.Parent = parent
	local glyph = Ui.label({
		Size = UDim2.fromScale(1, 1),
		TextSize = glyphSize or 40,
		ZIndex = image.ZIndex + 1,
		Parent = image,
	})
	return {
		image = image,
		set = function(key: string?, fallback: string)
			if key and Art.apply(image, key) then
				glyph.Text = ""
			else
				image.Image = ""
				glyph.Text = fallback
			end
		end,
	}
end

-- A kit tab button that is "on" or not (the quests page's daily / weekly pair).
local function setTabOn(button: TextButton, on: boolean)
	local skin = button:FindFirstChild("ArtSkin")
	if skin then
		Art.reskin(skin :: any, if on then "kit_tab_on" else "kit_btn_wood")
	end
end

-- A bar's fill turns green when the goal is reached.
local function setBarDone(bar, done: boolean)
	local skin = bar.fill:FindFirstChild("ArtSkin")
	if skin then
		Art.reskin(skin :: any, if done then "kit_bar_green" else "kit_bar_fill")
	end
	bar.fill.BackgroundColor3 = if done then DONE_COLOR else Color3.fromRGB(70, 130, 230)
end

-- Daily reward page ---------------------------------------------------------------------------------
-- Seven day cards (picture, reward, a check on the claimed ones, a glow and a ribbon on today's),
-- the month calendar under them and the claim corner with the chest.

-- The picture of a login day: its best part.
local function dayPicture(r): (string, string)
	if (r.royalKeys or 0) > 0 then
		return "key_royal", "👑"
	elseif (r.fieldKeys or 0) > 0 then
		return "key_field", "🗝"
	elseif (r.items or 0) > 0 then
		return "icon_chest", "🎟"
	elseif (r.boostMinutes or 0) > 0 then
		return "icon_star", "⚡"
	elseif (r.embers or 0) > 0 then
		return "res_embers", "🔶"
	end
	return "icon_scroll", "📜"
end

local function buildDailyPage(pageFrame: Frame)
	-- the panels start 24 px down: the caption plaque hangs over their top edge
	local week = Page.panel(pageFrame, "wood", {
		Name = "Week",
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.fromOffset(CONTENT_W, 308),
	})
	refs.dyCaption = Page.caption(week, "", 520)
	local sheet = Page.panel(week, "parch", {
		Position = UDim2.fromOffset(14, 34),
		Size = UDim2.new(1, -28, 1, -48),
		ZIndex = 2,
	})
	local gap = 12
	local cw = math.floor((CONTENT_W - 28 - 24 - gap * 6) / 7)
	refs.dyCards = {}
	for d = 1, 7 do
		local x = 12 + (d - 1) * (cw + gap)
		local glow = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(x + cw / 2, 128),
			Size = UDim2.fromOffset(cw + 16, 244),
			BackgroundColor3 = Color3.fromRGB(255, 214, 110),
			BackgroundTransparency = 0.35,
			Visible = false,
			ZIndex = 3,
			Parent = sheet,
		}, { Ui.corner(26) })
		Anim.pulse(glow, 0.03, 1.6)
		local card = Ui.panel("kit_card", {
			Position = UDim2.fromOffset(x, 14),
			Size = UDim2.fromOffset(cw, 228),
			ZIndex = 4,
			Parent = sheet,
		}, 18)
		local plaque = Ui.panel("kit_plaque", {
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.new(1, -16, 0, 44),
			ZIndex = 5,
			Parent = card,
		}, 12)
		local title = Page.heading(plaque, {
			Position = UDim2.fromOffset(8, 5),
			Size = UDim2.new(1, -16, 1, -10),
			ZIndex = 6,
		}, 24)
		local pic = picture(card, {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 58),
			Size = UDim2.fromOffset(88, 88),
			ZIndex = 5,
		}, 52)
		local check = Art.image("icon_check", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 40, 0, 136),
			Size = UDim2.fromOffset(46, 46),
			ZIndex = 7,
			Parent = card,
		})
		-- cream words with an outline: the card is dark wood
		local text = Page.heading(card, {
			Position = UDim2.fromOffset(10, 150),
			Size = UDim2.new(1, -20, 0, 66),
			TextWrapped = true,
			ZIndex = 5,
		}, 20, 1.5)
		local ribbon = Ui.panel("kit_ribbon_red", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 1, 2),
			Size = UDim2.fromOffset(cw + 14, 40),
			Visible = false,
			ZIndex = 8,
			Parent = card,
		}, 10)
		local today = Page.heading(ribbon, {
			Position = UDim2.fromOffset(14, 4),
			Size = UDim2.new(1, -28, 1, -10),
			ZIndex = 9,
		}, 22)
		refs.dyCards[d] = {
			card = card,
			glow = glow,
			title = title,
			pic = pic,
			check = check,
			text = text,
			ribbon = ribbon,
			today = today,
		}
	end
	-- the month calendar
	local month = Page.panel(pageFrame, "wood", {
		Name = "Month",
		Position = UDim2.fromOffset(0, 346),
		Size = UDim2.fromOffset(CONTENT_W - 440, 214),
	})
	refs.dyMonthTitle = Page.heading(month, {
		Position = UDim2.fromOffset(30, 12),
		Size = UDim2.new(1, -44, 0, 40),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
	}, 30)
	local msheet = Page.panel(month, "parch", {
		Position = UDim2.fromOffset(14, 58),
		Size = UDim2.new(1, -28, 1, -72),
		ZIndex = 2,
	})
	local mw = CONTENT_W - 440 - 28
	refs.dyMonthPic = picture(msheet, {
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 3,
	}, 44)
	refs.dyMonthBar = Page.bar(msheet, {
		Position = UDim2.fromOffset(96, 14),
		Size = UDim2.fromOffset(mw - 96 - 290, 42),
		ZIndex = 3,
	})
	refs.dyMonthPrize = Page.ink(msheet, {
		Position = UDim2.fromOffset(mw - 280, 14),
		Size = UDim2.fromOffset(266, 42),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
	}, 24)
	refs.dyMonthItem = Page.ink(msheet, {
		Position = UDim2.fromOffset(96, 62),
		Size = UDim2.fromOffset(mw - 110, 28),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 3,
	}, 20)
	refs.dyNote = Page.ink(msheet, {
		Position = UDim2.fromOffset(26, 96),
		Size = UDim2.fromOffset(mw - 52, 30),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 3,
	}, 19)
	-- the claim corner
	local claim = Page.panel(pageFrame, "wood", {
		Name = "Claim",
		Position = UDim2.fromOffset(CONTENT_W - 424, 346),
		Size = UDim2.fromOffset(424, 214),
	})
	refs.dyChest = Art.image("icon_chest", {
		Position = UDim2.fromOffset(16, 10),
		Size = UDim2.fromOffset(104, 104),
		ZIndex = 3,
		Parent = claim,
	})
	if refs.dyChest then
		Anim.pulse(refs.dyChest, 0.05, 2.2)
	end
	refs.dyStatus = Page.heading(claim, {
		Position = UDim2.fromOffset(128, 16),
		Size = UDim2.fromOffset(280, 92),
		TextWrapped = true,
		ZIndex = 3,
	}, 28)
	refs.dyClaim = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(16, 120),
		Size = UDim2.new(1, -32, 0, 78),
		FontFace = Page.fontHeavy,
		TextSize = 34,
		ZIndex = 3,
		Parent = claim,
	}, 18)
	Page.fit(refs.dyClaim, 34, 12)
	refs.dyClaim.Activated:Connect(function()
		local login = (MatchStore.profile or {}).login
		if login and login.canClaim then
			request(ClientNet.C2S.ClaimDaily, {})
		end
	end)
end

local function fillDailyPage(profile)
	local login = profile.login or { day = 1, row = {} }
	local day = login.day or 1
	refs.dyCaption.Text = Lang.t("daily.loginTitle")
	for d, c in refs.dyCards do
		local claimed = d < day or (d == day and not login.canClaim)
		local current = d == day and login.canClaim == true
		local r = (login.row or {})[d] or {}
		c.title.Text = Lang.t("daily.day", d)
		local key, glyph = dayPicture(r)
		c.pic.set(key, glyph)
		c.pic.image.ImageTransparency = if claimed then 0.4 else 0
		c.text.Text = loginRewardText(r)
		c.text.TextTransparency = if claimed then 0.4 else 0
		if c.check then
			c.check.Visible = claimed
		end
		c.glow.Visible = current
		c.ribbon.Visible = current
		c.today.Text = Lang.t("daily.today")
	end
	-- the month calendar
	local month = profile.month
	refs.dyMonthTitle.Text = Lang.t("daily.calendar")
	refs.dyMonthPic.set("key_royal", "👑")
	if month then
		local need = math.max(1, month.need or 1)
		local days = math.min(month.days or 0, need)
		refs.dyMonthBar.set(if month.rewarded then 1 else days / need)
		setBarDone(refs.dyMonthBar, month.rewarded == true)
		refs.dyMonthBar.caption.Text = Lang.t("daily.days", days, need)
		refs.dyMonthPrize.Text = if month.rewarded
			then Lang.t("daily.calendarDone")
			else Lang.t("daily.calendarPrize", month.embers or 0)
		refs.dyMonthItem.Text = if month.item then Lang.t("month.item", Lang.t("item." .. tostring(month.item))) else ""
	else
		refs.dyMonthBar.set(0)
		refs.dyMonthBar.caption.Text = ""
		refs.dyMonthPrize.Text = ""
		refs.dyMonthItem.Text = ""
	end
	local note = Lang.t("daily.rule")
	if (login.weeks or 0) > 0 then
		note = Lang.t("daily.weeks", login.weeks, math.min(login.weeks * Quests.weekBonus, Quests.weekBonusMax))
	end
	if (profile.returnLeft or 0) - since() > 0 then
		note = Lang.t("daily.returned")
	end
	refs.dyNote.Text = note
	-- the claim corner
	refs.dyStatus.Text = message
		or (
			if login.canClaim
				then Lang.t("daily.ready")
				else Lang.t("daily.next", duration((login.untilNext or 0) - since()))
		)
	refs.dyClaim.Text = Lang.t(if login.canClaim then "daily.claim" else "daily.done")
	refs.dyClaim.AutoButtonColor = login.canClaim == true
	local skin = refs.dyClaim:FindFirstChild("ArtSkin")
	if skin then
		Art.reskin(skin :: any, if login.canClaim then "kit_btn_gold" else "kit_btn_wood")
	end
	refs.dyClaim.TextColor3 = if login.canClaim then Ui.colors.ink else Ui.colors.text
	if refs.dyChest then
		refs.dyChest.ImageTransparency = if login.canClaim then 0 else 0.45
	end
end

-- Awards page -------------------------------------------------------------------------------------
-- Achievements, mastery and collections behind three tabs, as cards in two columns on the
-- parchment: the medal in the gold ring, the name, what to do (or the set's items), a bar with
-- the count and the prize.

local awardsKind = "ach"
local AWARD_CARD_H = 128
local AWARD_MINIS = 6

local function awardCard(parent: Instance, x: number, y: number, w: number)
	local card = Page.panel(parent, "parch", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, AWARD_CARD_H - 12),
		ZIndex = 4,
	})
	local ring = Ui.make("Frame", {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.fromOffset(92, 92),
		BackgroundColor3 = Color3.fromRGB(40, 54, 92),
		ZIndex = 5,
		Parent = card,
	}, { Ui.corner(60) })
	Art.image("kit_ring", { Size = UDim2.fromScale(1, 1), ZIndex = 7, Parent = ring })
	local pic = picture(ring, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.76, 0.76),
		ZIndex = 6,
	}, 40)
	local textW = w - 116 - 140
	local title = Page.ink(card, {
		Position = UDim2.fromOffset(116, 12),
		Size = UDim2.fromOffset(textW, 32),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 5,
	}, 26)
	local desc = Page.ink(card, {
		Position = UDim2.fromOffset(116, 44),
		Size = UDim2.fromOffset(textW, 24),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 5,
	}, 19)
	local minis = {}
	for i = 1, AWARD_MINIS do
		minis[i] = picture(card, {
			Position = UDim2.fromOffset(116 + (i - 1) * 30, 42),
			Size = UDim2.fromOffset(28, 28),
			ZIndex = 5,
		}, 20)
	end
	local bar = Page.bar(card, {
		Position = UDim2.fromOffset(116, 72),
		Size = UDim2.fromOffset(textW, 34),
		ZIndex = 5,
	})
	local chip = Ui.panel("kit_plaque", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(118, 88),
		ZIndex = 5,
		Parent = card,
	}, 14)
	local prizePic = picture(chip, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(44, 44),
		ZIndex = 6,
	}, 30)
	local prize = Page.heading(chip, {
		Position = UDim2.fromOffset(8, 52),
		Size = UDim2.new(1, -16, 0, 28),
		ZIndex = 6,
	}, 22)
	local done = Art.image("icon_check", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(94, 94),
		Size = UDim2.fromOffset(42, 42),
		ZIndex = 8,
		Parent = card,
	})
	return {
		card = card,
		pic = pic,
		title = title,
		desc = desc,
		minis = minis,
		bar = bar,
		prizePic = prizePic,
		prize = prize,
		done = done,
	}
end

local function buildAwardsPage(pageFrame: Frame)
	local box = Page.panel(pageFrame, "wood", { Size = UDim2.fromOffset(CONTENT_W, CONTENT_H) })
	refs.awKinds = {}
	local kinds = { "ach", "mastery", "col" }
	local bw = math.floor((CONTENT_W - 32 - 16) / 3)
	for i, kind in kinds do
		local button = Ui.kitButton("wood", {
			Position = UDim2.fromOffset(16 + (i - 1) * (bw + 8), 14),
			Size = UDim2.fromOffset(bw, 60),
			FontFace = Page.fontHeavy,
			TextSize = 28,
			ZIndex = 3,
			Parent = box,
		}, 16)
		Page.fit(button, 28, 12)
		button.Activated:Connect(function()
			awardsKind = kind
			refs.awScroll.CanvasPosition = Vector2.zero
			dirty = true
		end)
		refs.awKinds[kind] = button
	end
	local sheet = Page.panel(box, "parch", {
		Position = UDim2.fromOffset(14, 84),
		Size = UDim2.new(1, -28, 1, -98),
		ZIndex = 2,
	})
	refs.awHead = Page.ink(sheet, {
		Position = UDim2.fromOffset(24, 12),
		Size = UDim2.new(1, -48, 0, 34),
		ZIndex = 3,
	}, 24)
	refs.awScroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(14, 52),
		Size = UDim2.new(1, -28, 1, -64),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 10,
		ScrollBarImageColor3 = Color3.fromRGB(120, 80, 40),
		CanvasSize = UDim2.new(),
		ZIndex = 3,
		Parent = sheet,
	})
	local inner = CONTENT_W - 28 - 28
	local cw = math.floor((inner - 14 - 12) / 2)
	local n = math.max(#Achievements.list, #Mastery.kinds, #Collection.sets)
	refs.awCards = {}
	for i = 1, n do
		local column, row = (i - 1) % 2, (i - 1) // 2
		refs.awCards[i] = awardCard(refs.awScroll, column * (cw + 12), row * AWARD_CARD_H, cw)
	end
end

local function masteryKindName(kind: string): string
	return if kind == "Hero" then Lang.t("mastery.hero") else Lang.t("unit." .. kind)
end

local function fillAwardsPage(profile)
	for kind, button in refs.awKinds do
		setTabOn(button, kind == awardsKind)
		button.Text = Lang.t("awards.tab." .. kind)
	end
	local items = {}
	local done = 0
	if awardsKind == "ach" then
		local rows = profile.achievements or {}
		for _, a in rows do
			done += if a.done then 1 else 0
			local royal = (a.royalKeys or 0) > 0
			table.insert(items, {
				pic = Art.achievement(a.id),
				glyph = "🏅",
				title = Lang.t("ach." .. a.id),
				desc = Lang.t("achDesc." .. a.id, a.target),
				share = a.value / math.max(1, a.target),
				count = Page.number(math.min(a.value, a.target)) .. " / " .. Page.number(a.target),
				prizeKey = if royal then "key_royal" else "res_embers",
				prizeGlyph = if royal then "👑" else "🔶",
				prize = if royal then Lang.t("awards.key") else Page.number(a.embers or 0),
				done = a.done == true,
			})
		end
		refs.awHead.Text = Lang.t("awards.title", done, #rows)
	elseif awardsKind == "mastery" then
		for _, m in profile.mastery or {} do
			local max = m.nextAt == nil
			local from = Mastery.thresholds[m.level] or 0
			local to = m.nextAt or m.points
			table.insert(items, {
				pic = "unit_" .. m.kind,
				glyph = "⚔",
				title = masteryKindName(m.kind),
				desc = Page.capital(Lang.t("mastery.level", m.level)),
				share = if max then 1 else (m.points - from) / math.max(1, to - from),
				count = if max then Page.number(m.points) else Page.number(m.points) .. " / " .. Page.number(to),
				prizeKey = "res_embers",
				prizeGlyph = "🔶",
				prize = "+" .. Page.number(Mastery.levelEmbers),
				done = max,
			})
		end
		refs.awHead.Text = Lang.t("mastery.title", Mastery.levelEmbers)
	else
		local rows = profile.collections or {}
		for _, c in rows do
			done += if c.done then 1 else 0
			local title = Lang.t("col." .. c.id)
			local collectors = (profile.collectors or {})[c.id]
			if type(collectors) == "number" and collectors > 0 then
				title ..= "  " .. Lang.t("col.collectors", collectors)
			end
			table.insert(items, {
				pic = (c.items or {})[1],
				glyph = "📖",
				title = title,
				minis = c.items or {},
				share = c.have / math.max(1, c.total),
				count = tostring(c.have) .. " / " .. tostring(c.total),
				prizeKey = if (c.embers or 0) > 0 then "res_embers" else "icon_crown",
				prizeGlyph = if (c.embers or 0) > 0 then "🔶" else "🎖",
				prize = if (c.embers or 0) > 0 then Page.number(c.embers) else Lang.t("col.frame"),
				done = c.done == true,
			})
		end
		refs.awHead.Text = Lang.t("col.title", done, #rows)
	end
	for i, card in refs.awCards do
		local it = items[i]
		card.card.Visible = it ~= nil
		if it then
			card.pic.set(it.pic, it.glyph)
			card.pic.image.ImageTransparency = if it.done or awardsKind ~= "ach" then 0 else 0.3
			card.title.Text = it.title
			card.desc.Text = it.desc or ""
			card.desc.Visible = it.minis == nil
			for m, mini in card.minis do
				local id = it.minis and it.minis[m]
				mini.image.Visible = id ~= nil
				if id then
					local item = Catalog.get(id)
					mini.set(id, if item and item.glyph then item.glyph else "◯")
				end
			end
			card.bar.set(it.share)
			setBarDone(card.bar, it.done)
			card.bar.caption.Text = it.count
			card.prizePic.set(it.prizeKey, it.prizeGlyph)
			card.prize.Text = it.prize
			if card.done then
				card.done.Visible = it.done
			end
		end
	end
	refs.awScroll.CanvasSize = UDim2.fromOffset(0, math.ceil(#items / 2) * AWARD_CARD_H)
end

-- Statistics page ---------------------------------------------------------------------------------
-- Left: the table of the modes and the treasury (Embers, keys, tokens, the next level's
-- reward); right: the last matches as cards with the place medal.

local STATS_W = 600
local STAT_COLS = {
	{ key = "career.mode", width = 182 },
	{ key = "career.matches", width = 74, icon = "icon_banner", glyph = "🏳" },
	{ key = "career.wins", width = 74, icon = "icon_trophy", glyph = "🏆" },
	{ key = "career.avgPlace", width = 74 },
	{ key = "career.kills", width = 74, icon = "icon_swords", glyph = "⚔" },
	{ key = "career.captures", width = 74, icon = "icon_castle", glyph = "🏰" },
}
local PLACE_COLORS = {
	Color3.fromRGB(240, 190, 60),
	Color3.fromRGB(190, 200, 215),
	Color3.fromRGB(200, 125, 70),
}

local function buildStatsPage(pageFrame: Frame)
	local left = Page.panel(pageFrame, "wood", {
		Name = "Modes",
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.fromOffset(STATS_W, 294),
	})
	refs.stCaption = Page.caption(left, "", 360)
	local sheet = Page.panel(left, "parch", {
		Position = UDim2.fromOffset(14, 34),
		Size = UDim2.new(1, -28, 1, -48),
		ZIndex = 2,
	})
	local band = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(10, 12),
		Size = UDim2.new(1, -20, 0, 40),
		ZIndex = 3,
		Parent = sheet,
	}, 12)
	refs.stHead = {}
	local x = 0
	for i, col in STAT_COLS do
		local cell = Page.heading(band, {
			Position = UDim2.fromOffset(x + 6, 5),
			Size = UDim2.fromOffset(col.width - 12, 30),
			TextXAlignment = if i == 1 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
			ZIndex = 4,
		}, 20, 1.5)
		refs.stHead[i] = cell
		if col.icon then
			-- the counted columns wear the same kit pictures as the career tiles
			local pic = picture(band, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(x + col.width / 2, 20),
				Size = UDim2.fromOffset(32, 32),
				ZIndex = 4,
			}, 22)
			pic.set(col.icon, col.glyph or "")
		end
		x += col.width
	end
	-- one size for the words left in the header row
	Page.oneLineRow(refs.stHead, 74 - 12, 20, 11)
	refs.stRows = {}
	for r = 1, #STAT_MODES do
		local row = Ui.make("Frame", {
			Position = UDim2.fromOffset(10, 58 + (r - 1) * 44),
			Size = UDim2.new(1, -20, 0, 40),
			BackgroundColor3 = Color3.fromRGB(196, 160, 110),
			BackgroundTransparency = if r % 2 == 1 then 0.55 else 0.8,
			ZIndex = 3,
			Parent = sheet,
		}, { Ui.corner(8) })
		local icon = picture(row, {
			Position = UDim2.fromOffset(4, 3),
			Size = UDim2.fromOffset(34, 34),
			ZIndex = 4,
		}, 24)
		local cells = {}
		local cx = 0
		for i, col in STAT_COLS do
			local offset = if i == 1 then 44 else 0
			local cell = Page.ink(row, {
				Position = UDim2.fromOffset(cx + 6 + offset, 5),
				Size = UDim2.fromOffset(col.width - 12 - offset, 30),
				TextXAlignment = if i == 1 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
				ZIndex = 4,
			}, 22)
			if i == 1 then
				Page.oneLine(cell, col.width - 12 - offset, 20, 11)
			end
			cells[i] = cell
			cx += col.width
		end
		refs.stRows[r] = { row = row, icon = icon, cells = cells }
	end
	-- the treasury
	local wallet = Page.panel(pageFrame, "wood", {
		Name = "Treasury",
		Position = UDim2.fromOffset(0, 332),
		Size = UDim2.fromOffset(STATS_W, 228),
	})
	refs.stWalletTitle = Page.heading(wallet, {
		Position = UDim2.fromOffset(30, 10),
		Size = UDim2.new(1, -60, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 3,
	}, 30)
	refs.stChips = {}
	for i, spec in
		{
			{ "res_embers", "🔶" },
			{ "key_field", "🗝" },
			{ "key_royal", "👑" },
			{ "icon_chest", "🎟" },
		}
	do
		local column, row = (i - 1) % 2, (i - 1) // 2
		local chip = Page.panel(wallet, "parch", {
			Position = UDim2.fromOffset(14 + column * 290, 48 + row * 68),
			Size = UDim2.fromOffset(282, 64),
			ZIndex = 2,
		})
		local pic = picture(chip, {
			Position = UDim2.fromOffset(12, 8),
			Size = UDim2.fromOffset(48, 48),
			ZIndex = 3,
		}, 32)
		pic.set(spec[1], spec[2])
		local value = Page.ink(chip, {
			Position = UDim2.fromOffset(70, 8),
			Size = UDim2.fromOffset(196, 28),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 3,
		}, 26)
		local label = Page.ink(chip, {
			Position = UDim2.fromOffset(70, 36),
			Size = UDim2.fromOffset(196, 20),
			TextXAlignment = Enum.TextXAlignment.Left,
			FontFace = Ui.fontBold,
			ZIndex = 3,
		}, 17)
		refs.stChips[i] = { value = value, label = label }
	end
	-- inside the frame's border (it sat on the bottom edge, 8w)
	refs.stNext = Page.heading(wallet, {
		Position = UDim2.fromOffset(30, 183),
		Size = UDim2.new(1, -60, 0, 26),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 3,
	}, 20, 1.5)
	-- the last matches
	local right = Page.panel(pageFrame, "wood", {
		Name = "History",
		Position = UDim2.fromOffset(STATS_W + 16, 24),
		Size = UDim2.fromOffset(CONTENT_W - STATS_W - 16, CONTENT_H - 24),
	})
	refs.stHistTitle = Page.caption(right, "", 420)
	refs.stMaps = Page.heading(right, {
		Position = UDim2.fromOffset(20, 38),
		Size = UDim2.new(1, -40, 0, 26),
		FontFace = Ui.fontBold,
		ZIndex = 3,
	}, 20, 1.5)
	local hsheet = Page.panel(right, "parch", {
		Position = UDim2.fromOffset(14, 70),
		Size = UDim2.new(1, -28, 1, -84),
		ZIndex = 2,
	})
	refs.stScroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.new(1, -24, 1, -24),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 10,
		ScrollBarImageColor3 = Color3.fromRGB(120, 80, 40),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ZIndex = 3,
		Parent = hsheet,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = refs.stScroll,
	})
	refs.stEmptyPic = Art.image("icon_swords", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 0),
		Size = UDim2.fromOffset(120, 120),
		ImageTransparency = 0.3,
		ZIndex = 3,
		Parent = hsheet,
	})
	refs.stEmpty = Page.ink(hsheet, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0.4, 76),
		Size = UDim2.new(1, -40, 0, 34),
		ZIndex = 3,
	}, 24)
end

local function historyCard(parent: Instance, i: number, h)
	local row = Ui.panel("kit_row", {
		Size = UDim2.new(1, -16, 0, 74),
		LayoutOrder = i,
		ZIndex = 4,
		Parent = parent,
	}, 14)
	local place = h.place or 0
	local medal = Ui.make("Frame", {
		Position = UDim2.fromOffset(10, 11),
		Size = UDim2.fromOffset(52, 52),
		BackgroundColor3 = PLACE_COLORS[place] or Color3.fromRGB(110, 96, 80),
		ZIndex = 5,
		Parent = row,
	}, { Ui.corner(30), Ui.make("UIStroke", { Color = Color3.fromRGB(60, 36, 16), Thickness = 3 }) })
	Page.heading(medal, {
		Size = UDim2.fromScale(1, 1),
		Text = if place > 0 then tostring(place) else "—",
		ZIndex = 6,
	}, 32, 2)
	local icon = picture(row, {
		Position = UDim2.fromOffset(72, 13),
		Size = UDim2.fromOffset(48, 48),
		ZIndex = 5,
	}, 30)
	icon.set(if ModeConfig.isMode(h.mode) then "mode_" .. h.mode else nil, "⚔")
	local mode = if ModeConfig.isMode(h.mode) then Lang.t(ModeConfig.get(h.mode).nameKey) else tostring(h.mode)
	if h.map and MapConfig.get(h.map).winter then
		mode ..= " ❄" -- played on the Frost Vale (stage 7v)
	end
	local name = Page.heading(row, {
		Position = UDim2.fromOffset(130, 8),
		Size = UDim2.fromOffset(240, 32),
		Text = mode,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 5,
	}, 24, 1.5)
	Page.oneLine(name, 240, 24, 12)
	Page.heading(row, {
		Position = UDim2.fromOffset(130, 42),
		Size = UDim2.fromOffset(250, 24),
		Text = formatDate(h.at or 0),
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 5,
	}, 18, 1)
	local gain = if (h.xp or 0) > 0 then Lang.t("career.xpGain", h.xp) else Lang.t("career.noXp")
	local gainColor = if (h.xp or 0) > 0 then Color3.fromRGB(150, 230, 120) else Ui.colors.textDim
	if h.rating then
		gain = Lang.t("rating.short", (if h.rating > 0 then "+" else "") .. h.rating) .. (if h.left then " ⛔" else "")
		gainColor = if h.rating >= 0 then Color3.fromRGB(150, 230, 120) else Color3.fromRGB(240, 120, 100)
	end
	local gainLabel = Page.heading(row, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 8),
		Size = UDim2.fromOffset(170, 32),
		Text = gain,
		TextColor3 = gainColor,
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 5,
	}, 24, 1.5)
	Page.oneLine(gainLabel, 170, 24, 12)
	Page.heading(row, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 42),
		Size = UDim2.fromOffset(180, 24),
		Text = Lang.t("career.place", place, h.seats or 0)
			.. (if (h.quests or 0) > 0 then "  📜" .. h.quests else ""),
		TextXAlignment = Enum.TextXAlignment.Right,
		FontFace = Ui.fontBold,
		ZIndex = 5,
	}, 18, 1)
end

local function fillStatsPage(profile)
	refs.stCaption.Text = Lang.t("career.statsTitle")
	for i, col in STAT_COLS do
		refs.stHead[i].Text = if col.icon then "" else Lang.t(col.key)
	end
	local stats = profile.stats or {}
	local shown = 0
	for _, r in refs.stRows do
		r.row.Visible = false
	end
	for _, modeId in STAT_MODES do
		local s = stats[modeId]
		-- modes not in the queue yet (ranked FFA) show up once they have a match
		if s or ModeConfig.get(modeId).queueable then
			shown += 1
			local r = refs.stRows[shown]
			r.row.Visible = true
			r.icon.set("mode_" .. modeId, "⚔")
			local matches = if s then s.matches else 0
			-- the table's short names keep the two ranked rows apart at a readable size
			r.cells[1].Text = Lang.t(STAT_NAMES[modeId] or ModeConfig.get(modeId).nameKey)
			r.cells[2].Text = Page.number(matches)
			r.cells[3].Text = if s then Page.number(s.wins) else "0"
			r.cells[4].Text = if s and matches > 0 then string.format("%.1f", s.placeSum / matches) else "—"
			r.cells[5].Text = if s then Page.number(s.kills) else "0"
			r.cells[6].Text = if s then Page.number(s.captures) else "0"
		end
	end
	-- the treasury
	refs.stWalletTitle.Text = Lang.t("career.walletTitle")
	local keys = profile.keys or {}
	local values = { profile.embers or 0, keys.field or 0, keys.royal or 0, profile.unclaimedItems or 0 }
	for i, key in { "career.embersLabel", "career.fieldKeys", "career.royalKeys", "career.tokens" } do
		refs.stChips[i].value.Text = Page.number(values[i])
		refs.stChips[i].label.Text = Lang.t(key)
	end
	local nextText = Lang.t("career.next", profile.level + 1, CareerView.levelRewardText(profile.nextReward or {}))
	local invite = profile.invite
	if invite and invite.pending then
		nextText = Lang.t("career.invitePending", invite.level)
	end
	refs.stNext.Text = nextText
	-- the last matches, rebuilt only when they change
	refs.stHistTitle.Text = Lang.t("career.history")
	local maps = {}
	for _, key in MapConfig.mapOrder do
		local m = (profile.mapStats or {})[key]
		if m and m.matches > 0 and key ~= MapConfig.defaultMap then
			table.insert(maps, Lang.t("career.mapLine", Lang.t("map." .. key), m.wins, m.matches))
		end
	end
	refs.stMaps.Text = table.concat(maps, "  •  ")
	local history = profile.history or {}
	local key = tostring(Lang.current) .. #history .. ":" .. tostring(history[1] and history[1].at)
	if refs.stHistKey ~= key then
		refs.stHistKey = key
		for _, child in refs.stScroll:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		for i, h in history do
			historyCard(refs.stScroll, i, h)
		end
	end
	refs.stEmpty.Visible = #history == 0
	refs.stEmpty.Text = Lang.t("career.noHistory")
	if refs.stEmptyPic then
		refs.stEmptyPic.Visible = #history == 0
	end
end

-- Rating tab -------------------------------------------------------------------------------------

local function requestBoard(force: boolean?)
	if board.loading or (not force and os.clock() - board.at < 60) then
		return
	end
	board.loading = true
	ClientNet.request(ClientNet.C2S.RequestLeaderboard, {}, function(reply)
		board.loading = false
		board.at = os.clock()
		board.failed = not reply.ok
		if reply.ok then
			board.rows = reply.rows or {}
			board.season = reply.season
		end
		dirty = true
	end)
end

-- A player's Roblox head shot into `image` (stage 7n; empty until it arrives).
local function headshot(image: ImageLabel, userId: number)
	image.Image = ""
	task.spawn(function()
		local ok, url = pcall(function()
			return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
		end)
		if ok and type(url) == "string" then
			image.Image = url
		end
	end)
end

-- Rating page (stage 8k, concept 04) ------------------------------------------------------------------
-- Left: the shield of the rating level, its name, the Elo, the bar to the next level and the
-- ranked button. Right: the leaderboard on parchment (medals for the top three, a head shot
-- each) and the player's own row in blue at the bottom.

local BOARD_ROW_H = 64
local MEDAL_KEYS = { "kit_btn_gold", "kit_btn_light", "kit_btn_orange" }

local function boardRow(parent: Instance, row, order: number, mine: boolean): Frame
	local frame = Ui.make("Frame", {
		Size = UDim2.new(1, -10, 0, BOARD_ROW_H - 4),
		BackgroundTransparency = 1,
		LayoutOrder = order,
		Parent = parent,
	}) :: Frame
	if mine then
		Ui.panel("kit_panel_blue", { Size = UDim2.fromScale(1, 1), ZIndex = 3, Parent = frame }, 14)
	else
		Ui.make("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(1, 0, 0, 2),
			BackgroundColor3 = Color3.fromRGB(170, 140, 100),
			BorderSizePixel = 0,
			ZIndex = 3,
			Parent = frame,
		})
	end
	local place = row.place or 0
	local placeLabel
	if place >= 1 and place <= 3 and not mine then
		local medal = Ui.panel(MEDAL_KEYS[place], {
			Position = UDim2.fromOffset(18, 8),
			Size = UDim2.fromOffset(96, BOARD_ROW_H - 20),
			ZIndex = 4,
			Parent = frame,
		}, 10)
		placeLabel = Page.ink(medal, { Size = UDim2.fromScale(1, 1), ZIndex = 5 }, 30)
	else
		local make = if mine then Page.heading else Page.ink
		placeLabel = make(frame, {
			Position = UDim2.fromOffset(18, 6),
			Size = UDim2.fromOffset(96, BOARD_ROW_H - 16),
			ZIndex = 5,
		}, 32)
	end
	placeLabel.Text = if place > 0 then tostring(place) else "—"
	local face = Page.portrait(frame, {
		Position = UDim2.fromOffset(140, 3),
		Size = UDim2.fromOffset(BOARD_ROW_H - 10, BOARD_ROW_H - 10),
		ZIndex = 4,
	}, row.userId, tostring(row.name))
	local _ = face
	local make = if mine then Page.heading else Page.ink
	local name = make(frame, {
		Position = UDim2.fromOffset(214, 8),
		Size = UDim2.new(1, -420, 0, BOARD_ROW_H - 20),
		Text = (if row.legend then "👑 " else "") .. tostring(row.name) .. (if mine
			then "  " .. Lang.t("rating.you")
			else ""),
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 5,
	}, 30)
	local _n = name
	make(frame, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 8),
		Size = UDim2.fromOffset(170, BOARD_ROW_H - 20),
		Text = if row.rating then Page.number(row.rating) else "—",
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 5,
	}, 32)
	if row.userId then
		local open = Ui.make("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			ZIndex = 6,
			Parent = frame,
		}) :: TextButton
		local userId = row.userId
		open.Activated:Connect(function()
			CareerView.openCard(userId)
		end)
	end
	return frame
end

local function buildRatingPage(pageFrame: Frame)
	local W = Page.W - 2 * Page.MARGIN
	local left = Page.panel(pageFrame, "parch", { Size = UDim2.fromOffset(420, 560) })
	refs.rpSeason = Page.ink(left, {
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -48, 0, 28),
		FontFace = Ui.fontBold,
		ZIndex = 2,
	}, 20)
	refs.rpShield = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 48),
		Size = UDim2.fromOffset(210, 210),
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = left,
	}) :: ImageLabel
	refs.rpShieldText = Page.heading(refs.rpShield, {
		Size = UDim2.fromScale(1, 1),
		ZIndex = 3,
	}, 90, 3)
	refs.rpName = Page.ink(left, {
		Position = UDim2.fromOffset(20, 262),
		Size = UDim2.new(1, -40, 0, 48),
		ZIndex = 2,
	}, 38)
	refs.rpValue = Page.ink(left, {
		Position = UDim2.fromOffset(20, 312),
		Size = UDim2.new(1, -40, 0, 64),
		ZIndex = 2,
	}, 60)
	refs.rpBar = Page.bar(left, {
		Position = UDim2.fromOffset(30, 384),
		Size = UDim2.new(1, -60, 0, 40),
		ZIndex = 2,
	}, Color3.fromRGB(245, 175, 50), "kit_bar_gold")
	refs.rpBar.caption.Visible = false
	refs.rpNext = Page.ink(left, {
		Position = UDim2.fromOffset(20, 428),
		Size = UDim2.new(1, -40, 0, 28),
		FontFace = Ui.fontBold,
		ZIndex = 2,
	}, 20)
	refs.rpPlay = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(22, 466),
		Size = UDim2.new(1, -44, 0, 76),
		FontFace = Page.fontHeavy,
		TextSize = 32,
		ZIndex = 2,
		Parent = left,
	}, 18)
	Page.fit(refs.rpPlay, 32, 12)
	refs.rpPlay.Activated:Connect(function()
		CareerView.playRanked()
	end)
	-- leaderboard
	local right = Page.panel(pageFrame, "parch", {
		Position = UDim2.fromOffset(436, 0),
		Size = UDim2.fromOffset(W - 436, 560),
	})
	refs.rpBoardTitle = Page.ink(right, {
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 46),
		ZIndex = 2,
	}, 38)
	local header = Ui.panel("kit_btn_wood", {
		Position = UDim2.fromOffset(18, 66),
		Size = UDim2.new(1, -36, 0, 44),
		ZIndex = 2,
		Parent = right,
	}, 12)
	refs.rpHead = {}
	for i, spec in
		{
			{ 18, 96, Enum.TextXAlignment.Center },
			{ 214, 300, Enum.TextXAlignment.Left },
			{ -194, 170, Enum.TextXAlignment.Right },
		}
	do
		refs.rpHead[i] = Page.heading(header, {
			AnchorPoint = if spec[1] < 0 then Vector2.new(0, 0) else Vector2.new(0, 0),
			Position = if spec[1] < 0 then UDim2.new(1, spec[1], 0, 6) else UDim2.fromOffset(spec[1], 6),
			Size = UDim2.fromOffset(spec[2], 32),
			TextXAlignment = spec[3],
			FontFace = Ui.fontBold,
			ZIndex = 3,
		}, 22, 1.5)
	end
	refs.rpBoard = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(18, 116),
		Size = UDim2.new(1, -36, 0, 330),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = Color3.fromRGB(120, 80, 40),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		ZIndex = 2,
		Parent = right,
	})
	Ui.make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Parent = refs.rpBoard })
	refs.rpBoardNote = Page.ink(right, {
		Position = UDim2.fromOffset(20, 140),
		Size = UDim2.new(1, -40, 0, 30),
		FontFace = Ui.fontBold,
		ZIndex = 3,
	}, 22)
	refs.rpMine = Ui.make("Frame", {
		Position = UDim2.fromOffset(18, 458),
		Size = UDim2.new(1, -26, 0, 84),
		BackgroundTransparency = 1,
		ZIndex = 2,
		Parent = right,
	})
end

local function fillRatingPage(profile)
	local r = profile.rating
	refs.rpPlay.Text = Lang.t("rating.play")
	refs.rpHead[1].Text = Lang.t("rating.colPlace")
	refs.rpHead[2].Text = Lang.t("rating.colPlayer")
	refs.rpHead[3].Text = Lang.t("rating.colElo")
	if not r then
		refs.rpValue.Text = "—"
		return
	end
	local level = r.level or (Elo.levelOf(r.value))
	Art.apply(refs.rpShield, Art.level(level))
	refs.rpShieldText.Text = tostring(level)
	refs.rpName.Text = Lang.t("rating.levelName", level, Lang.t("rating.name." .. tostring(r.name)))
	refs.rpValue.Text = Lang.t("rating.elo", Page.number(r.value))
	local share = if r.levelNext
		then math.clamp((r.value - r.levelMin) / math.max(1, r.levelNext - r.levelMin), 0, 1)
		else 1
	refs.rpBar.set(share)
	refs.rpNext.Text = if (r.calibrationLeft or 0) > 0
		then Lang.t("rating.calibration", r.calibrationLeft)
		elseif r.levelNext then Lang.t("rating.toNext", r.levelNext - r.value, level + 1)
		else Lang.t("rating.top")
	local season = Lang.t("rating.season", r.season, duration(math.max(0, (r.seasonLeft or 0) - since())))
	local pause = (r.pause or 0) - since()
	if pause > 0 then
		season = Lang.t("rating.pause", duration(pause))
	end
	refs.rpSeason.Text = season
	refs.rpSeason.TextColor3 = if pause > 0 then Color3.fromRGB(170, 40, 30) else Ui.colors.ink
	refs.rpBoardTitle.Text = Lang.t("rating.boardTitle")
	requestBoard(false)
	if refs.rpBoardFor == board.at then
		return
	end
	refs.rpBoardFor = board.at
	for _, child in refs.rpBoard:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	for _, child in refs.rpMine:GetChildren() do
		child:Destroy()
	end
	local rows = board.rows
	refs.rpBoardNote.Visible = rows == nil or #rows == 0
	refs.rpBoardNote.Text = if board.failed
		then Lang.t("rating.boardFailed")
		elseif rows == nil then Lang.t("profile.loading")
		else Lang.t("rating.boardEmpty")
	local me = Players.LocalPlayer.UserId
	local mine = nil
	for i, row in rows or {} do
		boardRow(refs.rpBoard, row, i, false)
		if row.userId == me then
			mine = row
		end
	end
	local player = Players.LocalPlayer
	local own = mine or { place = 0, userId = me, name = player.DisplayName, rating = r.value, level = level }
	local ownRow = boardRow(refs.rpMine, own, 0, true)
	ownRow.Size = UDim2.new(1, 0, 1, 0)
end

-- Panel --------------------------------------------------------------------------------------------

-- Battle pass tab ----------------------------------------------------------------------------------

-- Battle pass page (stage 8k, concept 03) ---------------------------------------------------------
-- Left: the season card (picture, level and bar, premium buttons, the time left). Right: the free
-- and the premium track side by side in one row that scrolls sideways, the level numbers
-- between them; the level reached wears the gold frame.

local PASS_COL = 138

local function passIcon(r): (string?, string, string)
	if r.royalKeys > 0 then
		return "key_royal", "👑", ""
	elseif r.fieldKeys > 0 then
		return "key_field", "🗝", if r.fieldKeys > 1 then "×" .. r.fieldKeys else ""
	elseif r.items > 0 then
		return "icon_chest", "🎟", if r.items > 1 then "×" .. r.items else ""
	elseif (r.boostMinutes or 0) > 0 then
		return nil, "⚡", Lang.t("pass.boostCell", r.boostMinutes)
	elseif r.embers > 0 then
		return "res_embers", "🔶", tostring(r.embers)
	elseif r.shards > 0 then
		return "res_shards", "💠", tostring(r.shards)
	end
	return nil, "", ""
end

local function passCell(parent: Instance, x: number, y: number, r, premium: boolean)
	local cell = Ui.panel("kit_slot", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(PASS_COL - 12, 136),
		ZIndex = 3,
		Parent = parent,
	}, 14)
	-- stage 8r: the pass's own look (emblem, frame, capture effect) shows itself, named in its
	-- rarity's colour; a level with Embers as well (the last one) says so in the corner
	local look = r.looks and r.looks[1]
	local item = look and Catalog.get(look)
	local amountLabel
	if item then
		local preview = Looks.preview(cell, look, 70)
		preview.AnchorPoint = Vector2.new(0.5, 0)
		preview.Position = UDim2.new(0.5, 0, 0, 10)
		preview.ZIndex = 4
		for _, child in preview:GetDescendants() do
			if child:IsA("GuiObject") then
				child.ZIndex = 5
			end
		end
		if item.slot ~= "frame" then -- a frame is its own ring
			Ui.make("UIStroke", {
				Color = Looks.rarityColors[item.rarity] or Color3.new(1, 1, 1),
				Thickness = 3,
				Parent = preview,
			})
		end
		-- above the gold frame of the level reached (ZIndex 8)
		amountLabel = Page.heading(cell, {
			Position = UDim2.fromOffset(8, 92),
			Size = UDim2.new(1, -16, 0, 30),
			Text = Looks.name(look),
			TextColor3 = Looks.rarityColors[item.rarity],
			ZIndex = 9,
		}, 17)
		if r.embers > 0 then
			Page.heading(cell, {
				Position = UDim2.fromOffset(6, 6),
				Size = UDim2.fromOffset(60, 22),
				Text = "🔶" .. r.embers,
				TextXAlignment = Enum.TextXAlignment.Left,
				ZIndex = 9,
			}, 18)
		end
	else
		local key, glyph, amount = passIcon(r)
		local icon = key
			and Art.image(key, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, 12),
				Size = UDim2.fromOffset(80, 80),
				ZIndex = 4,
				Parent = cell,
			})
		if not icon then
			Page.heading(cell, {
				Position = UDim2.fromOffset(0, 16),
				Size = UDim2.new(1, 0, 0, 70),
				Text = if glyph ~= "" then glyph else "·",
				TextTransparency = if glyph ~= "" then 0 else 0.5,
				ZIndex = 4,
			}, 54)
		end
		amountLabel = Page.heading(cell, {
			Position = UDim2.fromOffset(6, 94),
			Size = UDim2.new(1, -12, 0, 32),
			Text = amount,
			ZIndex = 5,
		}, 26)
	end
	local badge = Ui.make("ImageLabel", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(38, 38),
		BackgroundTransparency = 1,
		ZIndex = 7,
		Parent = cell,
	}) :: ImageLabel
	local frame = Art.image("kit_rar_legendary", {
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Visible = false,
		Parent = cell,
	})
	return { cell = cell, badge = badge, frame = frame, amount = amountLabel, premium = premium }
end

-- The column after the last level (stage 8r): bonus chests every 2000 pass xp to the season's
-- end, for everyone.
local function bonusColumn(parent: Instance, x: number)
	-- two plates: the chest over the free track, the progress over the premium one (the
	-- premium heading runs between them)
	local top = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(x, 4),
		Size = UDim2.fromOffset(PASS_COL * 2 - 12, 186),
		ZIndex = 3,
		Parent = parent,
	}, 16)
	Page.heading(top, {
		Position = UDim2.fromOffset(10, 8),
		Size = UDim2.new(1, -20, 0, 30),
		Text = Lang.t("pass.bonusTitle"),
		ZIndex = 4,
	}, 24)
	local icon = Art.image("icon_chest", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 42),
		Size = UDim2.fromOffset(110, 110),
		ZIndex = 4,
		Parent = top,
	})
	if not icon then
		Page.heading(top, {
			Position = UDim2.fromOffset(0, 46),
			Size = UDim2.new(1, 0, 0, 100),
			Text = "🎁",
			ZIndex = 4,
		}, 80)
	end
	local bottom = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(x, 260),
		Size = UDim2.fromOffset(PASS_COL * 2 - 12, 136),
		ZIndex = 3,
		Parent = parent,
	}, 16)
	Page.heading(bottom, {
		Position = UDim2.fromOffset(12, 10),
		Size = UDim2.new(1, -24, 0, 26),
		Text = Lang.t("pass.bonusText", Pass.bonusXp),
		ZIndex = 4,
	}, 18)
	local bar = Page.bar(bottom, {
		Position = UDim2.fromOffset(14, 46),
		Size = UDim2.new(1, -28, 0, 26),
		ZIndex = 4,
	})
	bar.caption.Visible = false
	local got = Page.heading(bottom, {
		Position = UDim2.fromOffset(10, 84),
		Size = UDim2.new(1, -20, 0, 40),
		ZIndex = 4,
	}, 24)
	return { cell = top, bar = bar, got = got }
end

local function buildPassPage(pageFrame: Frame)
	local W = Page.W - 2 * Page.MARGIN
	local left = Page.panel(pageFrame, "wood", { Size = UDim2.fromOffset(360, 560) })
	refs.ppSeason = Page.heading(left, {
		Position = UDim2.fromOffset(18, 16),
		Size = UDim2.new(1, -36, 0, 44),
		ZIndex = 2,
	}, 34)
	local picture = Ui.panel("kit_panel_blue", {
		Position = UDim2.fromOffset(18, 68),
		Size = UDim2.new(1, -36, 0, 220),
		ZIndex = 2,
		Parent = left,
	}, 18)
	Art.image("shop_pass", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(200, 200),
		ZIndex = 3,
		Parent = picture,
	})
	refs.ppLevel = Page.heading(left, {
		Position = UDim2.fromOffset(18, 296),
		Size = UDim2.new(1, -36, 0, 36),
		ZIndex = 2,
	}, 28)
	refs.ppBar = Page.bar(left, {
		Position = UDim2.fromOffset(18, 336),
		Size = UDim2.new(1, -36, 0, 36),
		ZIndex = 2,
	})
	refs.ppBar.caption.Visible = false
	refs.ppBuy = Ui.kitButton("gold", {
		Position = UDim2.fromOffset(18, 382),
		Size = UDim2.new(1, -36, 0, 70),
		FontFace = Page.fontHeavy,
		TextSize = 28,
		ZIndex = 2,
		Parent = left,
	}, 18)
	Page.fit(refs.ppBuy, 28, 10)
	refs.ppBuy.Activated:Connect(function()
		local profile = MatchStore.profile
		local pass = profile and profile.pass
		if not pass or pass.premium or busy then
			return
		end
		if (profile.embers or 0) < pass.price then
			message = Lang.t("shop.err.embers")
			dirty = true
			return
		end
		request(ClientNet.C2S.BuyPass, {})
	end)
	refs.ppRobux = Ui.kitButton("wood", {
		Position = UDim2.fromOffset(18, 458),
		Size = UDim2.new(1, -36, 0, 44),
		FontFace = Page.fontHeavy,
		TextSize = 20,
		ZIndex = 2,
		Parent = left,
	}, 14)
	Page.fit(refs.ppRobux, 20, 9)
	refs.ppRobux.Activated:Connect(function()
		local pass = MatchStore.profile and MatchStore.profile.pass
		if pass and not pass.premium and not busy and Products.idOf(Catalog.passProduct.id) then
			request(ClientNet.C2S.BuyProduct, { key = Catalog.passProduct.id })
		end
	end)
	Art.image("icon_hourglass", {
		Position = UDim2.fromOffset(22, 510),
		Size = UDim2.fromOffset(36, 36),
		ZIndex = 2,
		Parent = left,
	})
	refs.ppLeft = Page.heading(left, {
		Position = UDim2.fromOffset(62, 512),
		Size = UDim2.new(1, -80, 0, 32),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
		ZIndex = 2,
	}, 22)
	-- the two tracks
	local right = Page.panel(pageFrame, "wood", {
		Position = UDim2.fromOffset(376, 0),
		Size = UDim2.fromOffset(W - 376, 560),
	})
	local function strip(y: number, crown: boolean): TextLabel
		local plaque = Ui.panel("kit_btn_wood", {
			Position = UDim2.fromOffset(14, y),
			Size = UDim2.new(1, -28, 0, 48),
			ZIndex = 5,
			Parent = right,
		}, 12)
		if crown then
			Art.image("icon_crown", {
				Position = UDim2.fromOffset(14, 6),
				Size = UDim2.fromOffset(36, 36),
				ZIndex = 6,
				Parent = plaque,
			})
		end
		return Page.heading(plaque, {
			Position = UDim2.fromOffset(if crown then 58 else 18, 6),
			Size = UDim2.new(1, -80, 1, -12),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 6,
		}, 30)
	end
	refs.ppFreeHead = strip(12, false)
	refs.ppPremiumHead = strip(268, true)
	refs.ppMessage = Page.heading(right, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -30, 0, 20),
		Size = UDim2.fromOffset(420, 32),
		TextXAlignment = Enum.TextXAlignment.Right,
		FontFace = Ui.fontBold,
		ZIndex = 7,
	}, 20, 1.5)
	local scroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(20, 66),
		Size = UDim2.new(1, -40, 0, 480),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 12,
		ScrollBarImageColor3 = Color3.fromRGB(240, 180, 70),
		CanvasSize = UDim2.fromOffset((Pass.levels + 2) * PASS_COL, 0),
		ZIndex = 3,
		Parent = right,
	}) :: ScrollingFrame
	refs.ppScroll = scroll
	-- the line with the level numbers between the tracks
	Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 162),
		Size = UDim2.new(0, Pass.levels * PASS_COL, 0, 6),
		BackgroundColor3 = Color3.fromRGB(220, 170, 70),
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = scroll,
	})
	refs.ppCols = {}
	for level = 1, Pass.levels do
		local x = (level - 1) * PASS_COL + 6
		local free = passCell(scroll, x, 4, Pass.free(level), false)
		local plate = Ui.panel("kit_btn_wood", {
			Position = UDim2.fromOffset(x + 14, 144),
			Size = UDim2.fromOffset(PASS_COL - 40, 42),
			ZIndex = 4,
			Parent = scroll,
		}, 12)
		local num = Page.heading(plate, {
			Position = UDim2.fromOffset(6, 5),
			Size = UDim2.new(1, -12, 1, -10),
			Text = tostring(level),
			ZIndex = 5,
		}, 26)
		local premium = passCell(scroll, x, 260, Pass.premium(level), true)
		refs.ppCols[level] = { free = free, premium = premium, plate = plate, num = num }
	end
	refs.ppBonus = bonusColumn(scroll, Pass.levels * PASS_COL + 6)
end

local function fillPassPage(profile)
	local pass = profile.pass
	if not pass then
		refs.ppSeason.Text = "—"
		return
	end
	local left = math.max(0, (pass.endsIn or 0) - since())
	refs.ppSeason.Text = Lang.t("pass.season", pass.season)
	local done = pass.level >= pass.levels
	refs.ppLevel.Text = Lang.t("pass.levelOf", pass.level, pass.levels)
	refs.ppBar.set(if done then 1 else pass.into / math.max(1, pass.need))
	refs.ppLeft.Text = Lang.t("pass.ends", duration(left))
	refs.ppBuy.Text = if pass.premium then Lang.t("pass.premiumShort") else Lang.t("pass.buyEmbers", pass.price)
	local canPay = (profile.embers or 0) >= pass.price
	refs.ppBuy.AutoButtonColor = not pass.premium and canPay and not busy
	refs.ppBuy.TextTransparency = if pass.premium or canPay then 0 else 0.3
	local robuxReady = Products.idOf(Catalog.passProduct.id) ~= nil
	refs.ppRobux.Visible = not pass.premium
	refs.ppRobux.Text = if robuxReady
		then Lang.t("shop.robux", Catalog.passProduct.robux)
		else Lang.t("shop.robuxSoon", Catalog.passProduct.robux)
	refs.ppMessage.Text = message or ""
	refs.ppFreeHead.Text = Lang.t("pass.free")
	refs.ppPremiumHead.Text = Page.plain(Lang.t("pass.premium"))
	for level, col in refs.ppCols do
		local reached = level <= pass.level
		local current = level == math.max(1, pass.level)
		for _, c in { col.free, col.premium } do
			local got = reached and (not c.premium or pass.premium)
			local locked = c.premium and not pass.premium
			local key = if got then "icon_check" elseif locked then "icon_lock" else nil
			c.badge.Visible = key ~= nil
			if key then
				Art.apply(c.badge, key)
			end
			if c.frame then
				c.frame.Visible = current
			end
		end
		local skin = col.plate:FindFirstChild("ArtSkin")
		if skin then
			Art.reskin(skin :: any, if current then "kit_btn_gold" else "kit_btn_wood")
		end
		col.num.Text = if current then Lang.t("pass.levelShort", level) else tostring(level)
	end
	-- the reached level in view once per opening
	-- the bonus chests after the last level (stage 8r)
	local bonus = refs.ppBonus
	if bonus then
		bonus.bar.set(if done then (pass.bonusInto or 0) / math.max(1, pass.bonusNeed or Pass.bonusXp) else 0)
		bonus.got.Text = if done
			then Lang.t("pass.bonusGot", pass.bonus or 0)
			else Lang.t("pass.bonusLocked", pass.levels)
	end
	if refs.ppScrolledFor ~= pass.level then
		refs.ppScrolledFor = pass.level
		-- the whole pass done: the bonus chests at the end in view (stage 8r)
		-- (Roblox keeps the canvas position within the canvas)
		local column = if done then Pass.levels + 2 else pass.level - 2
		refs.ppScroll.CanvasPosition = Vector2.new(math.max(0, column * PASS_COL), 0)
	end
end

local function rebuild()
	local profile = MatchStore.profile
	page.title.Text = Lang.t(WINDOW_TITLES[tab] or "menu.career")
	page.retext()
	page.setTab(tab)
	if profile and profile.loaded then
		page.setWallet(profile.embers or 0)
	end
	for _, id in TABS do
		pages[id].Visible = id == tab
	end
	local loaded = profile ~= nil and profile.loaded
	refs.loading.Visible = not loaded
	refs.loading.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
	if not loaded then
		for _, id in TABS do
			pages[id].Visible = false
		end
		return
	end
	if tab == "career" then
		fillCareerPage(profile)
	elseif tab == "history" then
		fillStatsPage(profile)
	elseif tab == "quests" then
		fillQuestsPage(profile)
	elseif tab == "rating" then
		fillRatingPage(profile)
	elseif tab == "pass" then
		fillPassPage(profile)
	elseif tab == "awards" then
		fillAwardsPage(profile)
	else
		fillDailyPage(profile)
	end
end

-- Player cards (stage 7n) -------------------------------------------------------------------------

local cardBusy = false

local function buildCard(parent: Instance): { [string]: any }
	local shade = Ui.make("TextButton", {
		Size = UDim2.new(1, 32, 1, 32),
		Position = UDim2.fromOffset(-16, -16),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		AutoButtonColor = false,
		Text = "",
		Visible = false,
		ZIndex = 30,
		Parent = parent,
	}) :: TextButton
	local box = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(380, 300),
		BackgroundColor3 = Ui.colors.panel,
		ZIndex = 31,
		Parent = shade,
	}, { Ui.corner(14), Ui.padding(14), Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2 }) })
	local avatar = Ui.make("ImageLabel", {
		Size = UDim2.fromOffset(84, 84),
		BackgroundColor3 = Ui.colors.panelLight,
		ZIndex = 32,
		Parent = box,
	}, { Ui.corner(42) }) :: ImageLabel
	local badge, badgeText = levelBadge(box, 30, UDim2.fromOffset(60, 60))
	badge.ZIndex = 33
	badgeText.ZIndex = 34
	local function cardLine(y: number, size: number, bold: boolean?): TextLabel
		return Ui.label({
			Position = UDim2.fromOffset(96, y),
			Size = UDim2.new(1, -96, 0, size + 6),
			TextSize = size,
			FontFace = if bold then Ui.fontBold else Ui.font,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 32,
			Parent = box,
		})
	end
	local name = cardLine(2, 20, true)
	local title = cardLine(30, 14)
	title.TextColor3 = Ui.colors.accent
	local rating = cardLine(54, 16, true)
	local body = Ui.label({
		Position = UDim2.fromOffset(0, 100),
		Size = UDim2.new(1, 0, 1, -146),
		TextSize = 14,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		ZIndex = 32,
		Parent = box,
	})
	local close = Ui.button({
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(140, 36),
		TextSize = 15,
		ZIndex = 32,
		Parent = box,
	})
	shade.Activated:Connect(function()
		shade.Visible = false
	end)
	close.Activated:Connect(function()
		shade.Visible = false
	end)
	return {
		shade = shade,
		avatar = avatar,
		badge = badge,
		badgeText = badgeText,
		name = name,
		title = title,
		rating = rating,
		body = body,
		close = close,
	}
end

-- The card over other windows (stage 7p: from the party window's recent players), when the
-- career panel, which holds the usual one, is closed.
local soloCard: { [string]: any }? = nil
local function cardWindow(): { [string]: any }
	if gui.Enabled then
		return refs.card
	end
	if not soloCard then
		local screen = Ui.screen("FB_Card", 45, Players.LocalPlayer:WaitForChild("PlayerGui"))
		local holder = Ui.make("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Parent = screen,
		})
		soloCard = buildCard(holder)
	end
	return soloCard :: { [string]: any }
end

local function showCard(c: { [string]: any }, card)
	c.close.Text = Lang.t("card.close")
	c.badge.Visible = true
	headshot(c.avatar, card.userId)
	setBadge(c.badge, c.badgeText, card.level or 1)
	Looks.applyFrame(c.badge, card.looks and card.looks.frame)
	local emblem = Catalog.get(card.looks and card.looks.emblem)
	c.name.Text = (if emblem and emblem.glyph then emblem.glyph .. " " else "") .. tostring(card.name)
	c.title.Text = if card.looks and card.looks.title then "🏅 " .. CareerView.titleText(card.looks.title) else ""
	local level = card.ratingLevel or 1
	c.rating.Text = if card.calibrating
		then Lang.t("card.calibrating", card.rating)
		else Lang.t("card.rating", card.rating, level, Lang.t("rating.name." .. Elo.levelName(level)))
	c.rating.TextColor3 = CareerView.levelColor(level)
	local lines = {
		Lang.t("card.matches", card.matches or 0, card.wins or 0),
		Lang.t(
			"card.awards",
			card.achievements or 0,
			card.achievementsTotal or 0,
			card.collections or 0,
			card.collectionsTotal or 0
		),
		Lang.t("card.peak", card.peak or 0),
	}
	if card.mastery then
		table.insert(lines, Lang.t("card.mastery", masteryKindName(card.mastery.kind), card.mastery.level))
	end
	if (card.legend or 0) > 0 then
		table.insert(lines, Lang.t("card.legend", card.legend))
	end
	c.body.Text = table.concat(lines, "\n")
	c.shade.Visible = true
end

-- Opens the public card of a player (asks the server; the reply fills the card).
function CareerView.openCard(userId: number)
	if cardBusy or not refs.card then
		return
	end
	cardBusy = true
	local c = cardWindow()
	ClientNet.request(ClientNet.C2S.RequestCard, { userId = userId }, function(reply)
		cardBusy = false
		if reply.ok and reply.card then
			showCard(c, reply.card)
		else
			-- shown in the card window itself: the rating tab has no message line
			c.close.Text = Lang.t("card.close")
			c.avatar.Image = ""
			c.name.Text = ""
			c.title.Text = ""
			c.rating.Text = ""
			c.body.Text = Lang.t(if reply.err == "rate" then "card.rate" else "card.failed")
			c.badge.Visible = false
			c.shade.Visible = true
		end
	end)
end

function CareerView.start()
	page = Page.new({
		name = "FB_Career",
		order = 14,
		parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		tabs = TABS,
		tabText = function(id)
			return Page.plain(Lang.t("tab." .. id))
		end,
		onTab = function(id)
			tab = id
			message = nil
			dirty = true
		end,
		onBack = function()
			CareerView.close()
		end,
		wallet = true,
		onEmbers = function()
			CareerView.close()
			CareerView.openShop("embers")
		end,
	})
	gui = page.gui
	local panel = page.content
	for _, id in TABS do
		pages[id] = Ui.make("Frame", {
			Name = id,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = panel,
		}) :: Frame
	end
	refs.loading = Page.heading(panel, {
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 36),
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.textDim,
	}, 26, 1.5)
	buildCareerPage(pages.career)
	buildStatsPage(pages.history)
	buildQuestsPage(pages.quests)
	buildDailyPage(pages.daily)
	buildRatingPage(pages.rating)
	buildPassPage(pages.pass)
	buildAwardsPage(pages.awards)
	refs.card = buildCard(page.root)
	MatchStore.profileChanged:connect(function()
		dirty = true
	end)
	Lang.changed:connect(function()
		refs.rBoardFor = nil -- the leaderboard texts too
		dirty = true
	end)
end

-- Opens the panel on a tab ("career" | "quests" | "daily" | "rating").
function CareerView.open(which: string?)
	page.show() -- stage 8k: a full-screen page
	tab = if which and table.find(TABS, which) then which else tab
	message = nil
	dirty = true
	ClientNet.send(ClientNet.C2S.RequestProfile, {})
end

function CareerView.close()
	gui.Enabled = false
end

function CareerView.isOpen(): boolean
	return gui ~= nil and gui.Enabled
end

local lastTimer = 0
local askedAt = -math.huge
-- A new day (or week) began while the menu was open: the quests, the daily reward and the
-- boost change on the server, so ask for the profile again (at most every 20 s).
local function expired(profile): boolean
	local left = since()
	local quests = profile.quests or {}
	local login = profile.login or {}
	return (quests.untilDay and quests.untilDay - left <= 0)
		or (login.untilNext and not login.canClaim and login.untilNext - left <= 0)
		or ((profile.boostLeft or 0) > 0 and profile.boostLeft - left <= 0)
		or ((profile.returnLeft or 0) > 0 and profile.returnLeft - left <= 0)
		or ((profile.doubleLeft or 0) > 0 and profile.doubleLeft - left <= 0)
		or false
end

-- Called every frame by the menu: the panel lives only while the menu is shown.
function CareerView.update(menuVisible: boolean)
	local profile = MatchStore.profile
	if menuVisible and profile and profile.loaded and os.clock() - askedAt > 20 and expired(profile) then
		askedAt = os.clock()
		ClientNet.send(ClientNet.C2S.RequestProfile, {})
	end
	if not gui.Enabled then
		return
	end
	if not menuVisible then
		CareerView.close()
		return
	end
	-- the timers of the quests and the daily reward tick once a second
	if tab ~= "career" and os.clock() - lastTimer >= 1 then
		lastTimer = os.clock()
		dirty = true
	end
	if dirty then
		dirty = false
		rebuild()
	end
end

-- The reward line of the results screen: (text, color).
-- What a match gave besides the experience, the Embers and the rating change: the bonuses, a
-- new level, achievements, event points... (stage 8k: the results screen shows these under its
-- reward tiles; rewardText puts them on one line).
function CareerView.rewardExtras(reward): { string }
	local parts = {}
	if reward.xpBonus == "double" then
		table.insert(parts, Lang.t("reward.double"))
	elseif reward.xpBonus == "starter" then
		table.insert(parts, Lang.t("reward.starter"))
	elseif reward.xpBonus == "return" then
		table.insert(parts, Lang.t("reward.return"))
	end
	if (reward.friendXp or 0) > 0 then
		table.insert(parts, Lang.t("reward.friend", reward.friendXp))
	end
	if (reward.premiumEmbers or 0) > 0 then
		table.insert(parts, Lang.t("reward.premium", reward.premiumEmbers))
	end
	if reward.firstWin then
		table.insert(parts, Lang.t("reward.firstWin"))
	end
	if reward.quests and #reward.quests > 0 then
		table.insert(parts, Lang.t("reward.quests", #reward.quests))
	end
	local rating = reward.rating
	if rating and rating.levelTo ~= rating.levelFrom then
		table.insert(
			parts,
			Lang.t(if rating.levelTo > rating.levelFrom then "rating.up" else "rating.down", rating.levelTo)
		)
	end
	if (reward.levelTo or 0) > (reward.levelFrom or 0) then
		table.insert(parts, Lang.t("reward.levelUp", reward.levelTo))
	end
	local pass = reward.pass
	if pass and pass.to > pass.from then
		table.insert(parts, Lang.t("reward.passLevel", pass.to))
	end
	-- the pass's own looks reached and the bonus chests after the last level (stage 8r)
	for _, id in (pass and pass.reward and pass.reward.looks) or {} do
		table.insert(parts, Lang.t("reward.passLook", Lang.t("item." .. id)))
	end
	if pass and (pass.bonus or 0) > 0 then
		table.insert(parts, Lang.t("reward.passBonus", pass.bonus))
	end
	for _, id in reward.achievements or {} do
		table.insert(parts, "🏆 " .. Lang.t("ach." .. id))
	end
	for _, up in reward.mastery or {} do
		table.insert(parts, "◆" .. up.to .. " " .. masteryKindName(up.kind))
	end
	if reward.eventKey then
		table.insert(parts, Lang.t("event.key"))
	end
	local trail = reward.trail
	if trail then
		table.insert(parts, Lang.t("trail.gain", trail.points, trail.total))
		for _, step in trail.steps or {} do
			table.insert(parts, "🎁 " .. CareerView.trailRewardText(step))
		end
	end
	-- weekly event tasks done and shared goals reached (stage 7t)
	for _, id in reward.eventTasks or {} do
		table.insert(parts, "✔ " .. Lang.t("eventTask.short." .. tostring(id)))
	end
	for _, step in reward.community or {} do
		table.insert(parts, "🔥 " .. CareerView.trailRewardText(step))
	end
	return parts
end

function CareerView.rewardText(results): (string, Color3)
	local reward = MatchStore.rewardFor(results.matchId)
	if reward then
		if reward.failed then
			return Lang.t("reward.failed"), Ui.colors.textDim
		elseif reward.duplicate then
			return Lang.t("reward.saved"), Ui.colors.textDim
		elseif not reward.qualified then
			local rating = reward.rating
			if rating then
				-- idle in a ranked match: counted as a leave
				return Lang.t("rating.result", tostring(rating.change), rating.to) .. "  ·  " .. Lang.t("rating.idle"),
					Ui.colors.bad
			end
			return Lang.t("reward.notQualified"), Ui.colors.textDim
		end
		local text = Lang.t("reward.line", reward.xp, reward.embers)
			.. (if reward.boosted and not reward.xpBonus then " ⚡" else "")
		local rating = reward.rating
		if rating then
			local sign = if rating.change > 0 then "+" else ""
			text = Lang.t("rating.result", sign .. rating.change, rating.to) .. "  ·  " .. text
		end
		for _, part in CareerView.rewardExtras(reward) do
			text ..= "  ·  " .. part
		end
		return text, Ui.colors.accent
	end
	if results.rewardPending then
		return Lang.t("reward.pending"), Ui.colors.textDim
	end
	if results.mode == "custom" then
		return Lang.t("reward.custom"), Ui.colors.textDim
	end
	return "", Ui.colors.textDim
end

return CareerView
