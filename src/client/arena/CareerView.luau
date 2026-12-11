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

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local Looks = require(script.Parent.Looks)

local CareerView = {}

local PANEL_W, PANEL_H = 560, 450
local TOP = 44 -- tabs row
local STAT_MODES = { "quick_ffa", "quick_2v2", "ranked_ffa", "ranked_duel" }
local STAT_COLUMNS = {
	{ key = "career.mode", width = 0.34 },
	{ key = "career.matches", width = 0.13 },
	{ key = "career.wins", width = 0.13 },
	{ key = "career.avgPlace", width = 0.14 },
	{ key = "career.kills", width = 0.13 },
	{ key = "career.captures", width = 0.13 },
}
local TABS = { "career", "quests", "daily", "rating", "pass", "awards" }
-- The plaque over the window names the open tab (stage 8f).
local WINDOW_TITLES = {
	career = "menu.career",
	quests = "menu.quests",
	daily = "menu.dailyTitle",
	rating = "menu.rating",
	pass = "menu.passCard",
	awards = "menu.collection",
}
local DONE_COLOR = Color3.fromRGB(110, 200, 120)

local gui: ScreenGui
local refs: { [string]: any } = {}
local pages: { [string]: Frame } = {}
local tabButtons: { [string]: TextButton } = {}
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

-- "✦ 100", "🗝 field key", ... of one level reward.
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

-- The parts of one login day ("✦ 250", "+100 XP", "⚡ +50% XP 30 min", ...).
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
			embers.Text = "✦ —"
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
		embers.Text = "✦ " .. tostring(profile.embers or 0)
		Looks.applyFrame(badge, profile.looks and profile.looks.frame)
	end
	return { frame = frame, update = update }
end

-- Panel helpers ----------------------------------------------------------------------------------

local function line(parent: Instance, y: number, color: Color3, bold: boolean?, size: number?)
	local l = Ui.label({
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 22),
		TextSize = size or 14,
		TextColor3 = color,
		FontFace = if bold then Ui.fontBold else Ui.font,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextScaled = true,
		Parent = parent,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = size or 14, MinTextSize = 9, Parent = l })
	return l
end

local function statsRow(parent: Instance, y: number)
	local frame = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.6,
		Parent = parent,
	}, { Ui.corner(6) })
	local cells = {}
	local x = 0
	for i, column in STAT_COLUMNS do
		cells[i] = Ui.label({
			Position = UDim2.new(x, 4, 0, 0),
			Size = UDim2.new(column.width, -8, 1, 0),
			TextSize = 13,
			TextXAlignment = if i == 1 then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			Parent = frame,
		})
		x += column.width
	end
	return { frame = frame, cells = cells }
end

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

-- Career tab ------------------------------------------------------------------------------------

local function buildCareer(page: Frame)
	refs.summary = line(page, 0, Ui.colors.text, true)
	refs.wallet = line(page, 22, Ui.colors.accent)
	refs.next = line(page, 44, Ui.colors.textDim)
	local stats = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 22 + #STAT_MODES * 26),
		BackgroundTransparency = 1,
		Parent = page,
	})
	refs.header = statsRow(stats, 0)
	refs.header.frame.BackgroundTransparency = 1
	for _, cell in refs.header.cells do
		cell.TextColor3 = Ui.colors.textDim
		cell.TextSize = 12
	end
	refs.statRows = {}
	for i = 1, #STAT_MODES do
		refs.statRows[i] = statsRow(stats, 22 + (i - 1) * 26)
	end
	local historyY = 72 + 22 + #STAT_MODES * 26 + 6
	refs.historyTitle = line(page, historyY, Ui.colors.text, true)
	refs.history = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, historyY + 24),
		Size = UDim2.new(1, 0, 1, -(historyY + 24)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = refs.history,
	})
	refs.empty = line(page, historyY + 28, Ui.colors.textDim)
end

local function fillCareer(profile)
	local summary = Lang.t("career.summary", stepName(profile), profile.level, profile.xp)
	if profile.titles and #profile.titles > 0 then
		local names = {}
		for _, t in profile.titles do
			table.insert(names, CareerView.titleText(t))
		end
		summary ..= "  ·  " .. table.concat(names, ", ")
	end
	refs.summary.Text = summary
	local keys = profile.keys or {}
	refs.wallet.Text = Lang.t(
		"career.wallet",
		profile.embers or 0,
		keys.field or 0,
		keys.royal or 0,
		profile.unclaimedItems or 0
	) .. (if (keys.event or 0) > 0 then "  ·  " .. Lang.t("box.keys.event", keys.event) else "")
	refs.next.Text = Lang.t("career.next", profile.level + 1, CareerView.levelRewardText(profile.nextReward or {}))
	local invite = profile.invite
	if invite and invite.pending then
		refs.next.Text ..= "  ·  " .. Lang.t("career.invitePending", invite.level)
	end
	for i, column in STAT_COLUMNS do
		refs.header.cells[i].Text = Lang.t(column.key)
	end
	local stats = profile.stats or {}
	local shown = 0
	for _, r in refs.statRows do
		r.frame.Visible = false
	end
	for _, modeId in STAT_MODES do
		local s = stats[modeId]
		-- modes not in the queue yet (ranked FFA) show up once they have a match
		if s or ModeConfig.get(modeId).queueable then
			shown += 1
			local r = refs.statRows[shown]
			r.frame.Visible = true
			local matches = if s then s.matches else 0
			r.cells[1].Text = Lang.t(ModeConfig.get(modeId).nameKey)
			r.cells[2].Text = tostring(matches)
			r.cells[3].Text = if s then tostring(s.wins) else "0"
			r.cells[4].Text = if s and matches > 0 then string.format("%.1f", s.placeSum / matches) else "—"
			r.cells[5].Text = if s then tostring(s.kills) else "0"
			r.cells[6].Text = if s then tostring(s.captures) else "0"
		end
	end
	-- the title, then wins per map (stage 7v): "Frost Vale: 3 wins of 10"
	local title = Lang.t("career.history")
	for _, key in MapConfig.mapOrder do
		local m = (profile.mapStats or {})[key]
		if m and m.matches > 0 and key ~= MapConfig.defaultMap then
			title ..= "  ·  " .. Lang.t("career.mapLine", Lang.t("map." .. key), m.wins, m.matches)
		end
	end
	refs.historyTitle.Text = title
	for _, child in refs.history:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local history = profile.history or {}
	refs.empty.Visible = #history == 0
	refs.empty.Text = Lang.t("career.noHistory")
	for i, h in history do
		local frame = Ui.make("Frame", {
			Size = UDim2.new(1, -8, 0, 24),
			LayoutOrder = i,
			BackgroundColor3 = Ui.colors.panelLight,
			BackgroundTransparency = if h.place == 1 then 0.3 else 0.7,
			Parent = refs.history,
		}, { Ui.corner(6) })
		local mode = if ModeConfig.isMode(h.mode) then Lang.t(ModeConfig.get(h.mode).nameKey) else tostring(h.mode)
		if h.map and MapConfig.get(h.map).winter then
			mode ..= " ❄" -- played on the Frost Vale (stage 7v)
		end
		local gain = if (h.xp or 0) > 0 then Lang.t("career.xpGain", h.xp) else Lang.t("career.noXp")
		if (h.quests or 0) > 0 then
			gain ..= "  📜" .. h.quests
		end
		if h.rating then
			gain = Lang.t("rating.short", (if h.rating > 0 then "+" else "") .. h.rating)
				.. (if h.left then " ⛔" else "")
		end
		local cells = {
			{ formatDate(h.at or 0), 0.26, Ui.colors.textDim },
			{ mode, 0.32, Ui.colors.text },
			{
				Lang.t("career.place", h.place, h.seats),
				0.17,
				if h.place == 1 then Ui.colors.accent else Ui.colors.text,
			},
			{ gain, 0.25, if (h.xp or 0) > 0 then Ui.colors.good else Ui.colors.textDim },
		}
		local x = 0
		for _, c in cells do
			Ui.label({
				Position = UDim2.new(x, 6, 0, 0),
				Size = UDim2.new(c[2], -12, 1, 0),
				Text = c[1],
				TextSize = 13,
				TextColor3 = c[3],
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextWrapped = false,
				Parent = frame,
			})
			x += c[2]
		end
	end
end

-- Quests tab -------------------------------------------------------------------------------------

local function questRow(page: Frame, y: number, index: number?)
	local frame = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.5,
		Parent = page,
	}, { Ui.corner(8) })
	local text = Ui.label({
		Position = UDim2.fromOffset(10, 2),
		Size = UDim2.new(1, -200, 0, 20),
		TextSize = 14,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = text })
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(10, 25),
		Size = UDim2.new(1, -200, 0, 10),
		BackgroundColor3 = Ui.colors.panel,
		ClipsDescendants = true,
		Parent = frame,
	}, { Ui.corner(5) })
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Ui.colors.accent,
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(5) })
	local count = Ui.label({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -96, 0, 0),
		Size = UDim2.fromOffset(86, 42),
		TextSize = 13,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = frame,
	})
	local swap = nil
	if index then
		swap = Ui.button({
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -6, 0.5, 0),
			Size = UDim2.fromOffset(84, 30),
			TextSize = 12,
			TextScaled = true,
			Parent = frame,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 12, MinTextSize = 8, Parent = swap })
		swap.Activated:Connect(function()
			request(ClientNet.C2S.ReplaceQuest, { index = index })
		end)
	end
	return { frame = frame, text = text, fill = fill, count = count, swap = swap }
end

local function buildQuests(page: Frame)
	refs.dailyTitle = line(page, 0, Ui.colors.text, true, 15)
	refs.dailyRows = {}
	for i = 1, 3 do
		refs.dailyRows[i] = questRow(page, 26 + (i - 1) * 46, i)
	end
	refs.weeklyTitle = line(page, 172, Ui.colors.text, true, 15)
	refs.weeklyRows = {}
	for i = 1, 3 do
		refs.weeklyRows[i] = questRow(page, 198 + (i - 1) * 46, nil)
	end
	refs.questNote = line(page, 340, Ui.colors.textDim, false, 13)
end

local function fillQuestRows(rows, list, weekly: boolean, canReplace: boolean)
	for i, row in rows do
		local q = list[i]
		row.frame.Visible = q ~= nil
		if q then
			local reward = if weekly then Quests.weeklyReward else Quests.dailyReward
			local prize = Lang.t("reward.embers", reward.embers)
			if weekly and i == 1 then
				prize ..= " + " .. Lang.t("reward.fieldKey")
			end
			row.text.Text = (if q.done then "✔ " else "") .. CareerView.questText(q.id, q.goal) .. "   " .. prize
			row.text.TextColor3 = if q.done then DONE_COLOR else Ui.colors.text
			row.fill.Size = UDim2.fromScale(math.clamp(q.progress / math.max(1, q.goal), 0, 1), 1)
			row.fill.BackgroundColor3 = if q.done then DONE_COLOR else Ui.colors.accent
			row.count.Text = tostring(q.progress) .. " / " .. tostring(q.goal)
			if row.swap then
				row.swap.Visible = canReplace and not q.done
				row.swap.Text = "🔄 " .. Lang.t("quests.replace")
			end
		end
	end
end

local function fillQuests(profile)
	local quests = profile.quests or {}
	local left = since()
	refs.dailyTitle.Text = Lang.t("quests.daily", duration((quests.untilDay or 0) - left))
	refs.weeklyTitle.Text = Lang.t("quests.weekly", duration((quests.untilWeek or 0) - left))
	fillQuestRows(refs.dailyRows, quests.daily or {}, false, quests.canReplace == true)
	fillQuestRows(refs.weeklyRows, quests.weekly or {}, true, false)
	refs.questNote.Text = message or Lang.t("quests.note")
end

-- Daily reward tab ---------------------------------------------------------------------------------

local function buildDaily(page: Frame)
	refs.dailyHead = line(page, 0, Ui.colors.text, true, 15)
	refs.cells = {}
	local gap = 6
	local width = (PANEL_W - 32 - gap * 6) / 7
	for d = 1, 7 do
		local cell = Ui.make("Frame", {
			Position = UDim2.fromOffset((d - 1) * (width + gap), 30),
			Size = UDim2.fromOffset(width, 170),
			BackgroundColor3 = Ui.colors.panelLight,
			Parent = page,
		}, { Ui.corner(10) })
		local title = Ui.label({
			Size = UDim2.new(1, 0, 0, 26),
			TextSize = 14,
			FontFace = Ui.fontBold,
			Parent = cell,
		})
		local body = Ui.label({
			Position = UDim2.fromOffset(4, 28),
			Size = UDim2.new(1, -8, 1, -32),
			TextSize = 12,
			TextScaled = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Parent = cell,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 7, Parent = body })
		refs.cells[d] = { frame = cell, title = title, body = body }
	end
	refs.claim = Ui.button({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 214),
		Size = UDim2.fromOffset(240, 56),
		BackgroundColor3 = Color3.fromRGB(70, 150, 80),
		TextSize = 22,
		Parent = page,
	})
	refs.claim.Activated:Connect(function()
		request(ClientNet.C2S.ClaimDaily, {})
	end)
	refs.dailyNote = Ui.label({
		Position = UDim2.fromOffset(0, 280),
		Size = UDim2.new(1, 0, 0, 86),
		TextSize = 13,
		TextScaled = true,
		TextColor3 = Ui.colors.textDim,
		Parent = page,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 9, Parent = refs.dailyNote })
end

local function fillDaily(profile)
	local login = profile.login
	if not login then
		refs.dailyHead.Text = Lang.t("profile.loading")
		return
	end
	refs.dailyHead.Text = Lang.t("daily.title")
	if (profile.returnLeft or 0) - since() > 0 then
		refs.dailyHead.Text ..= "  ·  " .. Lang.t("daily.returned")
	end
	for d, cell in refs.cells do
		local claimed = d < login.day or (d == login.day and not login.canClaim)
		local current = d == login.day and login.canClaim
		cell.title.Text = Lang.t("daily.day", d)
		cell.body.Text = loginRewardText(login.row[d] or {})
		cell.frame.BackgroundColor3 = if current
			then Ui.colors.accent
			elseif claimed then Color3.fromRGB(52, 80, 58)
			else Ui.colors.panelLight
		cell.title.TextColor3 = if current then Ui.colors.panel else Ui.colors.text
		cell.body.TextColor3 = if current then Ui.colors.panel else Ui.colors.text
		cell.title.Text = (if claimed then "✔ " else "") .. cell.title.Text
	end
	refs.claim.Visible = login.canClaim == true
	refs.claim.Text = "🎁 " .. Lang.t("daily.claim")
	local note = Lang.t("daily.rule")
	local month = profile.month
	if month then
		note = (
			if month.rewarded
				then Lang.t("month.rewarded")
				else Lang.t("month.progress", math.min(month.days, month.need), month.need, month.embers)
		)
			.. (if month.item then "\n" .. Lang.t("month.item", Lang.t("item." .. tostring(month.item))) else "")
			.. "\n"
			.. note
	end
	if (login.weeks or 0) > 0 then
		note = Lang.t("daily.weeks", login.weeks, math.min(login.weeks * Quests.weekBonus, Quests.weekBonusMax))
			.. "\n"
			.. note
	end
	if not login.canClaim then
		note = Lang.t("daily.next", duration((login.untilNext or 0) - since())) .. "\n" .. note
	end
	if message then
		note = message .. "\n" .. note
	end
	refs.dailyNote.Text = note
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

-- Achievements tab (stage 7g) --------------------------------------------------------------------

local function buildAwards(page: Frame)
	refs.aTitle = line(page, 0, Ui.colors.text, true, 15)
	local scroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 1, -26),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		CanvasSize = UDim2.fromOffset(0, (#Achievements.list + #Mastery.kinds + #Collection.sets) * 46 + 60),
		Parent = page,
	})
	refs.aRows = {}
	for i = 1, #Achievements.list do
		local row = questRow(scroll :: any, (i - 1) * 46, nil)
		row.frame.Size = UDim2.new(1, -10, 0, 42)
		-- the medal of the achievement on the left (stage 8b)
		row.picture = Art.image(Art.achievement(Achievements.list[i].id), {
			Position = UDim2.fromOffset(4, 2),
			Size = UDim2.fromOffset(38, 38),
			Parent = row.frame,
		})
		if row.picture then
			for _, child in row.frame:GetChildren() do
				if child:IsA("GuiObject") and child ~= row.picture and child.Position.X.Offset == 10 then
					child.Position += UDim2.fromOffset(38, 0)
					child.Size -= UDim2.fromOffset(38, 0)
				end
			end
		end
		refs.aRows[i] = row
	end
	-- mastery of the troops and the hero (stage 7i)
	local top = #Achievements.list * 46 + 4
	refs.mTitle = line(scroll :: any, top, Ui.colors.text, true, 15)
	refs.mRows = {}
	for i = 1, #Mastery.kinds do
		local row = questRow(scroll :: any, top + 26 + (i - 1) * 46, nil)
		row.frame.Size = UDim2.new(1, -10, 0, 42)
		refs.mRows[i] = row
	end
	-- the collection book (stage 7j)
	top += 26 + #Mastery.kinds * 46 + 4
	refs.cTitle = line(scroll :: any, top, Ui.colors.text, true, 15)
	refs.cRows = {}
	for i = 1, #Collection.sets do
		local row = questRow(scroll :: any, top + 26 + (i - 1) * 46, nil)
		row.frame.Size = UDim2.new(1, -10, 0, 42)
		refs.cRows[i] = row
	end
end

local function fillCollection(profile)
	local rows = profile.collections or {}
	local done = 0
	for i, row in refs.cRows do
		local c = rows[i]
		row.frame.Visible = c ~= nil
		if c then
			done += if c.done then 1 else 0
			local glyphs = {}
			for _, id in c.items or {} do
				local item = Catalog.get(id)
				table.insert(glyphs, if item and item.glyph then item.glyph else "◯")
			end
			local prize = Lang.t("col.titleOnly") .. " + " .. Lang.t("col.frame")
			if (c.embers or 0) > 0 then
				prize = Lang.t("reward.embers", c.embers) .. " + " .. prize
			end
			row.text.Text = (if c.done then "✔ " else "")
				.. Lang.t("col." .. c.id)
				.. "  "
				.. table.concat(glyphs, "")
				.. "   "
				.. prize
			row.text.TextColor3 = if c.done then DONE_COLOR else Ui.colors.text
			row.fill.Size = UDim2.fromScale(math.clamp(c.have / math.max(1, c.total), 0, 1), 1)
			row.fill.BackgroundColor3 = if c.done then DONE_COLOR else Ui.colors.accent
			row.count.Text = tostring(c.have) .. " / " .. tostring(c.total)
			-- how many players completed the set (stage 7l)
			local collectors = (profile.collectors or {})[c.id]
			if type(collectors) == "number" and collectors > 0 then
				row.text.Text ..= "   " .. Lang.t("col.collectors", collectors)
			end
		end
	end
	refs.cTitle.Text = Lang.t("col.title", done, #rows)
end

local function masteryKindName(kind: string): string
	return if kind == "Hero" then Lang.t("mastery.hero") else Lang.t("unit." .. kind)
end

local function fillMastery(profile)
	refs.mTitle.Text = Lang.t("mastery.title", Mastery.levelEmbers)
	local rows = profile.mastery or {}
	for i, row in refs.mRows do
		local m = rows[i]
		row.frame.Visible = m ~= nil
		if m then
			local max = m.nextAt == nil
			row.text.Text = (if max then "✔ " else "")
				.. masteryKindName(m.kind)
				.. " — "
				.. Lang.t("mastery.level", m.level)
				.. (if m.level > 0 then "  ◆" .. m.level else "")
			row.text.TextColor3 = if max then DONE_COLOR else Ui.colors.text
			local from = Mastery.thresholds[m.level] or 0
			local to = m.nextAt or m.points
			row.fill.Size = if max
				then UDim2.fromScale(1, 1)
				else UDim2.fromScale(math.clamp((m.points - from) / math.max(1, to - from), 0, 1), 1)
			row.fill.BackgroundColor3 = if max then DONE_COLOR else Ui.colors.accent
			row.count.Text = if max then tostring(m.points) else tostring(m.points) .. " / " .. tostring(to)
		end
	end
end

local function fillAwards(profile)
	local rows = profile.achievements or {}
	local done = 0
	for i, row in refs.aRows do
		local a = rows[i]
		row.frame.Visible = a ~= nil
		if a then
			done += if a.done then 1 else 0
			local prize = if (a.royalKeys or 0) > 0
				then Lang.t("reward.royalKey")
				else Lang.t("reward.embers", a.embers or 0)
			row.text.Text = (if a.done then "✔ " else "")
				.. Lang.t("ach." .. a.id)
				.. " — "
				.. Lang.t("achDesc." .. a.id, a.target)
				.. "   "
				.. prize
			row.text.TextColor3 = if a.done then DONE_COLOR else Ui.colors.text
			if row.picture then
				Art.apply(row.picture, Art.achievement(a.id))
				row.picture.ImageTransparency = if a.done then 0 else 0.35
			end
			row.fill.Size = UDim2.fromScale(math.clamp(a.value / math.max(1, a.target), 0, 1), 1)
			row.fill.BackgroundColor3 = if a.done then DONE_COLOR else Ui.colors.accent
			row.count.Text = tostring(a.value) .. " / " .. tostring(a.target)
		end
	end
	refs.aTitle.Text = Lang.t("awards.title", done, #rows)
	fillMastery(profile)
	fillCollection(profile)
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

local function buildRating(page: Frame)
	local card = Ui.make("Frame", {
		Size = UDim2.new(1, 0, 0, 132),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.3,
		Parent = page,
	}, { Ui.corner(12) })
	refs.rBadge, refs.rBadgeText = levelBadge(card, 76, UDim2.fromOffset(14, 14))
	refs.rValue = Ui.label({
		Position = UDim2.fromOffset(104, 8),
		Size = UDim2.fromOffset(180, 50),
		FontFace = Ui.fontBold,
		TextSize = 44,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = card,
	})
	refs.rName = Ui.label({
		Position = UDim2.fromOffset(104, 56),
		Size = UDim2.new(1, -116, 0, 22),
		FontFace = Ui.fontBold,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextScaled = true,
		Parent = card,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 9, Parent = refs.rName })
	-- the ten level segments, the current one filled up to the number
	refs.rSegments = {}
	local segW = (PANEL_W - 32 - 104 - 14 - 9 * 3) / 10
	for i = 1, 10 do
		local seg = Ui.make("Frame", {
			Position = UDim2.fromOffset(104 + (i - 1) * (segW + 3), 84),
			Size = UDim2.fromOffset(segW, 10),
			BackgroundColor3 = Ui.colors.panel,
			ClipsDescendants = true,
			Parent = card,
		}, { Ui.corner(3) })
		local fill = Ui.make("Frame", {
			Size = UDim2.fromScale(0, 1),
			BorderSizePixel = 0,
			BackgroundColor3 = LEVEL_COLORS[i],
			Parent = seg,
		}, { Ui.corner(3) })
		refs.rSegments[i] = fill
	end
	refs.rNext = Ui.label({
		Position = UDim2.fromOffset(104, 100),
		Size = UDim2.new(1, -116, 0, 24),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = false,
		TextScaled = true,
		Parent = card,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 8, Parent = refs.rNext })
	refs.rSeason = line(page, 138, Ui.colors.text, false, 13)
	refs.rLast = line(page, 160, Ui.colors.accent, false, 13)
	refs.rBoardTitle = line(page, 184, Ui.colors.text, true, 14)
	refs.rBoard = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 208),
		Size = UDim2.new(1, 0, 1, -208),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 3),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = refs.rBoard,
	})
	refs.rBoardNote = line(page, 212, Ui.colors.textDim, false, 13)
end

local function fillRating(profile)
	local r = profile.rating
	if not r then
		refs.rValue.Text = "—"
		return
	end
	local level = r.level or (Elo.levelOf(r.value))
	setBadge(refs.rBadge, refs.rBadgeText, level)
	-- the shield of the rating level with its number on it (stage 8b)
	local shield = refs.rBadge:FindFirstChild("ArtLevel") :: ImageLabel?
	if not shield then
		shield = Art.image(Art.level(level), {
			Name = "ArtLevel",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.92, 0.92),
			ZIndex = 0,
			Parent = refs.rBadge,
		})
	end
	if shield and Art.apply(shield, Art.level(level)) then
		refs.rBadge.BackgroundTransparency = 1
		refs.rBadgeText.TextColor3 = Color3.new(1, 1, 1)
		refs.rBadgeText.TextStrokeTransparency = 0.2
	end
	Looks.applyFrame(refs.rBadge, profile.looks and profile.looks.frame)
	refs.rValue.Text = tostring(r.value)
	refs.rValue.TextColor3 = CareerView.levelColor(level)
	refs.rName.Text = Lang.t("rating.levelName", level, Lang.t("rating.name." .. tostring(r.name)))
	for i, fill in refs.rSegments do
		local part = 0
		if i < level then
			part = 1
		elseif i == level then
			part = if r.levelNext
				then math.clamp((r.value - r.levelMin) / math.max(1, r.levelNext - r.levelMin), 0.05, 1)
				else 1
		end
		fill.Size = UDim2.fromScale(part, 1)
	end
	local note
	if (r.calibrationLeft or 0) > 0 then
		note = Lang.t("rating.calibration", r.calibrationLeft)
	elseif r.levelNext then
		note = Lang.t("rating.toNext", r.levelNext - r.value, level + 1)
	else
		note = Lang.t("rating.top")
	end
	refs.rNext.Text = note
	local season = Lang.t("rating.season", r.season, duration(math.max(0, (r.seasonLeft or 0) - since())))
	season ..= "  ·  " .. Lang.t("rating.peak", r.peak) .. "  ·  " .. Lang.t("rating.played", r.played)
	local pause = (r.pause or 0) - since()
	if pause > 0 then
		season = Lang.t("rating.pause", duration(pause)) .. "  ·  " .. season
	end
	refs.rSeason.Text = season
	refs.rSeason.TextColor3 = if pause > 0 then Ui.colors.bad else Ui.colors.text
	-- the last finished season and its reward
	local past = r.seasons and r.seasons[#r.seasons]
	if past then
		local text = Lang.t("rating.lastSeason", past.season, past.value, past.peak)
		if past.title then
			text ..= "  ·  🏅 " .. CareerView.titleText(past.title)
		else
			text ..= "  ·  " .. Lang.t("rating.noSeasonReward")
		end
		refs.rLast.Text = text
	else
		refs.rLast.Text = Lang.t("rating.seasonReward")
	end

	refs.rBoardTitle.Text = Lang.t("rating.board", board.season or r.season)
	requestBoard(false)
	if refs.rBoardFor == board.at then
		return -- the list is already drawn
	end
	refs.rBoardFor = board.at
	for _, child in refs.rBoard:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local rows = board.rows
	refs.rBoardNote.Visible = rows == nil or #rows == 0
	refs.rBoardNote.Text = if board.failed
		then Lang.t("rating.boardFailed")
		elseif rows == nil then Lang.t("profile.loading")
		else Lang.t("rating.boardEmpty")
	local me = Players.LocalPlayer.UserId
	-- the Hall of Fame (stage 7n): the season's top 3 with their avatars
	if rows and #rows > 0 then
		local hall = Ui.make("Frame", {
			Size = UDim2.new(1, -8, 0, 108),
			LayoutOrder = 0,
			BackgroundTransparency = 1,
			Parent = refs.rBoard,
		})
		local medals = { "🥇", "🥈", "🥉" }
		for i = 1, math.min(3, #rows) do
			local row = rows[i]
			local cell = Ui.make("TextButton", {
				Position = UDim2.new((i - 1) / 3, if i > 1 then 3 else 0, 0, 0),
				Size = UDim2.new(1 / 3, -4, 1, 0),
				BackgroundColor3 = Ui.colors.panelLight,
				BackgroundTransparency = 0.3,
				AutoButtonColor = true,
				Text = "",
				Parent = hall,
			}, { Ui.corner(10) }) :: TextButton
			local avatar = Ui.make("ImageLabel", {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 0, 4),
				Size = UDim2.fromOffset(54, 54),
				BackgroundColor3 = Ui.colors.panel,
				Parent = cell,
			}, { Ui.corner(27) }) :: ImageLabel
			headshot(avatar, row.userId)
			Ui.label({
				Position = UDim2.fromOffset(4, 2),
				Size = UDim2.fromOffset(28, 24),
				Text = medals[i],
				TextSize = 20,
				Parent = cell,
			})
			Ui.label({
				Position = UDim2.new(0, 4, 0, 60),
				Size = UDim2.new(1, -8, 0, 20),
				Text = tostring(row.name),
				TextSize = 13,
				FontFace = Ui.fontBold,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = cell,
			})
			Ui.label({
				Position = UDim2.new(0, 4, 0, 80),
				Size = UDim2.new(1, -8, 0, 20),
				Text = tostring(row.rating),
				TextSize = 14,
				FontFace = Ui.fontBold,
				TextColor3 = CareerView.levelColor(row.level or 1),
				Parent = cell,
			})
			cell.Activated:Connect(function()
				CareerView.openCard(row.userId)
			end)
		end
	end
	for i, row in rows or {} do
		local mine = row.userId == me
		local frame = Ui.make("Frame", {
			Size = UDim2.new(1, -8, 0, 26),
			LayoutOrder = i,
			BackgroundColor3 = if mine then Ui.colors.accent else Ui.colors.panelLight,
			BackgroundTransparency = if mine then 0.55 else 0.65,
			Parent = refs.rBoard,
		}, { Ui.corner(6) })
		Ui.label({
			Position = UDim2.fromOffset(6, 0),
			Size = UDim2.fromOffset(40, 26),
			Text = "#" .. tostring(row.place),
			TextSize = 13,
			FontFace = Ui.fontBold,
			TextColor3 = if row.place <= 3 then Ui.colors.accent else Ui.colors.textDim,
			TextXAlignment = Enum.TextXAlignment.Left,
			Parent = frame,
		})
		local badge, label = levelBadge(frame, 20, UDim2.fromOffset(48, 3))
		setBadge(badge, label, row.level or 1)
		Ui.label({
			Position = UDim2.fromOffset(76, 0),
			Size = UDim2.new(1, -170, 1, 0),
			Text = (if row.legend then "👑 " else "") .. tostring(row.name),
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextWrapped = false,
			Parent = frame,
		})
		Ui.label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 0),
			Size = UDim2.fromOffset(84, 26),
			Text = tostring(row.rating),
			TextSize = 15,
			FontFace = Ui.fontBold,
			TextColor3 = CareerView.levelColor(row.level or 1),
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = frame,
		})
		-- the whole row opens the player's card (stage 7n)
		local open = Ui.make("TextButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "",
			ZIndex = 2,
			Parent = frame,
		}) :: TextButton
		local userId = row.userId
		open.Activated:Connect(function()
			CareerView.openCard(userId)
		end)
	end
end

-- Panel --------------------------------------------------------------------------------------------

-- Battle pass tab ----------------------------------------------------------------------------------

-- "✦ 50  🗝  🎟  💠 20" of one pass reward ("—" for none).
local function passRewardText(r): string
	local parts = {}
	if r.embers > 0 then
		table.insert(parts, "✦ " .. r.embers)
	end
	for _ = 1, r.fieldKeys do
		table.insert(parts, "🗝")
	end
	for _ = 1, r.royalKeys do
		table.insert(parts, "👑")
	end
	for _ = 1, r.items do
		table.insert(parts, "🎟")
	end
	if r.shards > 0 then
		table.insert(parts, "💠 " .. r.shards)
	end
	return if #parts > 0 then table.concat(parts, "  ") else "—"
end

local function buildPass(page: Frame)
	refs.pTitle = line(page, 0, Ui.colors.text, true, 16)
	refs.pLevel = line(page, 24, Ui.colors.accent, true, 15)
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 50),
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Ui.colors.panelLight,
		ClipsDescendants = true,
		Parent = page,
	}, { Ui.corner(7) })
	refs.pFill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.fromRGB(180, 130, 240),
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(7) })
	refs.pPremium = line(page, 70, Ui.colors.textDim, false, 14)
	refs.pBuy = Ui.button({
		Position = UDim2.fromOffset(0, 94),
		Size = UDim2.fromOffset(200, 32),
		TextSize = 14,
		Parent = page,
	})
	refs.pBuy.Activated:Connect(function()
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
	refs.pRobux = Ui.button({
		Position = UDim2.fromOffset(208, 94),
		Size = UDim2.fromOffset(150, 32),
		TextSize = 14,
		Parent = page,
	})
	refs.pRobux.Activated:Connect(function()
		local pass = MatchStore.profile and MatchStore.profile.pass
		if pass and not pass.premium and not busy and Products.idOf(Catalog.passProduct.id) then
			request(ClientNet.C2S.BuyProduct, { key = Catalog.passProduct.id })
		end
	end)
	refs.pMessage = line(page, 130, Ui.colors.textDim, false, 13)
	local header = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 152),
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		Parent = page,
	})
	refs.pHeadFree = Ui.label({
		Position = UDim2.new(0.16, 0, 0, 0),
		Size = UDim2.new(0.42, 0, 1, 0),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
		Parent = header,
	})
	refs.pHeadPremium = Ui.label({
		Position = UDim2.new(0.58, 0, 0, 0),
		Size = UDim2.new(0.42, 0, 1, 0),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
		Parent = header,
	})
	refs.pList = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 172),
		Size = UDim2.new(1, 0, 1, -172),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	})
	Ui.make("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = refs.pList })
	refs.pRows = {}
	for level = 1, Pass.levels do
		local row = Ui.make("Frame", {
			Size = UDim2.new(1, -8, 0, 24),
			BackgroundColor3 = Ui.colors.panelLight,
			LayoutOrder = level,
			Parent = refs.pList,
		}, { Ui.corner(5) })
		local cells = {}
		for i, spec in { { 0, 0.16 }, { 0.16, 0.42 }, { 0.58, 0.42 } } do
			cells[i] = Ui.label({
				Position = UDim2.new(spec[1], 4, 0, 0),
				Size = UDim2.new(spec[2], -8, 1, 0),
				TextSize = 13,
				TextWrapped = false,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Parent = row,
			})
		end
		cells[2].Text = passRewardText(Pass.free(level))
		cells[3].Text = passRewardText(Pass.premium(level))
		refs.pRows[level] = { frame = row, cells = cells }
	end
end

local function fillPass(profile)
	local pass = profile.pass
	if not pass then
		refs.pTitle.Text = "—"
		return
	end
	local left = math.max(0, (pass.endsIn or 0) - since())
	refs.pTitle.Text = Lang.t("pass.title", pass.season, duration(left))
	refs.pLevel.Text = if pass.level >= pass.levels
		then Lang.t("pass.max", pass.levels)
		else Lang.t("pass.level", pass.level, pass.levels, pass.into, pass.need)
	refs.pFill.Size = UDim2.fromScale(if pass.level >= pass.levels then 1 else pass.into / pass.need, 1)
	refs.pPremium.Text = if pass.premium then Lang.t("pass.premiumActive") else Lang.t("pass.premiumOffer")
	refs.pPremium.TextColor3 = if pass.premium then Color3.fromRGB(200, 160, 250) else Ui.colors.textDim
	refs.pBuy.Visible = not pass.premium
	refs.pBuy.Text = Lang.t("pass.buyEmbers", pass.price)
	local canPay = (profile.embers or 0) >= pass.price
	refs.pBuy.BackgroundColor3 = if canPay and not busy then Ui.colors.accent else Ui.colors.disabled
	refs.pBuy.TextColor3 = if canPay then Ui.colors.panel else Ui.colors.textDim
	local robuxReady = Products.idOf(Catalog.passProduct.id) ~= nil
	refs.pRobux.Visible = not pass.premium
	refs.pRobux.Text = if robuxReady
		then Lang.t("shop.robux", Catalog.passProduct.robux)
		else Lang.t("shop.robuxSoon", Catalog.passProduct.robux)
	refs.pRobux.BackgroundColor3 = if robuxReady and not busy then Ui.colors.good else Ui.colors.disabled
	refs.pMessage.Text = message or ""
	refs.pHeadFree.Text = Lang.t("pass.free")
	refs.pHeadPremium.Text = Lang.t("pass.premium")
	for level, row in refs.pRows do
		local reached = level <= pass.level
		row.frame.BackgroundTransparency = if reached then 0.1 else 0.6
		row.cells[1].Text = (if reached then "✓ " else "") .. Lang.t("pass.levelShort", level)
		row.cells[1].TextColor3 = if reached then Ui.colors.good else Ui.colors.text
		row.cells[3].TextTransparency = if pass.premium then 0 else 0.5
	end
end

local function rebuild()
	local profile = MatchStore.profile
	refs.windowTitle.Text = Lang.t(WINDOW_TITLES[tab] or "menu.career")
	for _, id in TABS do
		pages[id].Visible = id == tab
		tabButtons[id].Text = Lang.t("tab." .. id)
		tabButtons[id].BackgroundColor3 = if id == tab then Ui.tabOn else Ui.colors.panelLight
		tabButtons[id].TextColor3 = Ui.colors.text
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
		fillCareer(profile)
	elseif tab == "quests" then
		fillQuests(profile)
	elseif tab == "rating" then
		fillRating(profile)
	elseif tab == "pass" then
		fillPass(profile)
	elseif tab == "awards" then
		fillAwards(profile)
	else
		fillDaily(profile)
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
	gui = Ui.screen("FB_Career", 14, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	local shade = Ui.make("TextButton", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Parent = gui,
	})
	shade.Activated:Connect(function()
		CareerView.close()
	end)
	local panel = Ui.make("Frame", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, Ui.PLAQUE_OUT // 2),
		Size = UDim2.fromOffset(PANEL_W, PANEL_H),
		BackgroundColor3 = Ui.colors.panel,
		Active = true,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(16) })
	Art.skin(panel, "kit_wood", 24)
	refs.windowTitle = Ui.windowPlaque(panel, 16)
	local scale = Ui.make("UIScale", { Parent = panel }) :: UIScale
	local function fit()
		local size = gui.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			scale.Scale =
				math.clamp(math.min((size.X - 16) / PANEL_W, (size.Y - 16) / (PANEL_H + Ui.PLAQUE_OUT)), 0.5, 1)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()

	for i, id in TABS do
		local button = Ui.button({
			Position = UDim2.fromOffset((i - 1) * 81, 0),
			Size = UDim2.fromOffset(77, 36),
			TextSize = 15,
			TextScaled = true,
			Parent = panel,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9, Parent = button })
		button.Activated:Connect(function()
			tab = id
			message = nil
			dirty = true
		end)
		tabButtons[id] = button
		pages[id] = Ui.make("Frame", {
			Name = id,
			Position = UDim2.fromOffset(0, TOP),
			Size = UDim2.new(1, 0, 1, -TOP),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = panel,
		}) :: Frame
	end
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(36, 36),
		Text = "✕",
		TextSize = 18,
		Parent = panel,
	})
	close.Activated:Connect(function()
		CareerView.close()
	end)
	refs.loading = line(panel, TOP + 10, Ui.colors.textDim)
	buildCareer(pages.career)
	buildQuests(pages.quests)
	buildDaily(pages.daily)
	buildRating(pages.rating)
	buildPass(pages.pass)
	buildAwards(pages.awards)
	refs.card = buildCard(panel)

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
	if not gui.Enabled then
		local window, shade = gui:FindFirstChild("Window"), gui:FindFirstChild("Shade")
		if window and shade then
			Anim.windowIn(window :: GuiObject, shade :: GuiObject, 0.5) -- stage 8h
		end
	end
	gui.Enabled = true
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
function CareerView.rewardText(results): (string, Color3)
	local reward = MatchStore.rewardFor(results.matchId)
	if reward then
		if reward.failed then
			return Lang.t("reward.failed"), Ui.colors.bad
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
		if reward.xpBonus == "double" then
			text ..= "  ·  " .. Lang.t("reward.double")
		elseif reward.xpBonus == "starter" then
			text ..= "  ·  " .. Lang.t("reward.starter")
		elseif reward.xpBonus == "return" then
			text ..= "  ·  " .. Lang.t("reward.return")
		elseif reward.boosted then
			text ..= " ⚡"
		end
		if (reward.friendXp or 0) > 0 then
			text ..= "  ·  " .. Lang.t("reward.friend", reward.friendXp)
		end
		if (reward.premiumEmbers or 0) > 0 then
			text ..= "  ·  " .. Lang.t("reward.premium", reward.premiumEmbers)
		end
		if reward.firstWin then
			text ..= "  ·  " .. Lang.t("reward.firstWin")
		end
		if reward.quests and #reward.quests > 0 then
			text ..= "  ·  " .. Lang.t("reward.quests", #reward.quests)
		end
		local rating = reward.rating
		if rating then
			local sign = if rating.change > 0 then "+" else ""
			text = Lang.t("rating.result", sign .. rating.change, rating.to) .. "  ·  " .. text
			if rating.levelTo ~= rating.levelFrom then
				text ..= "  ·  " .. Lang.t(
					if rating.levelTo > rating.levelFrom then "rating.up" else "rating.down",
					rating.levelTo
				)
			end
		end
		if (reward.levelTo or 0) > (reward.levelFrom or 0) then
			text ..= "  ·  " .. Lang.t("reward.levelUp", reward.levelTo)
		end
		local pass = reward.pass
		if pass and pass.to > pass.from then
			text ..= "  ·  " .. Lang.t("reward.passLevel", pass.to)
		end
		for _, id in reward.achievements or {} do
			text ..= "  ·  🏆 " .. Lang.t("ach." .. id)
		end
		for _, up in reward.mastery or {} do
			text ..= "  ·  ◆" .. up.to .. " " .. masteryKindName(up.kind)
		end
		if reward.eventKey then
			text ..= "  ·  " .. Lang.t("event.key")
		end
		local trail = reward.trail
		if trail then
			text ..= "  ·  " .. Lang.t("trail.gain", trail.points, trail.total)
			for _, step in trail.steps or {} do
				text ..= "  ·  🎁 " .. CareerView.trailRewardText(step)
			end
		end
		-- weekly event tasks done and shared goals reached (stage 7t)
		for _, id in reward.eventTasks or {} do
			text ..= "  ·  ✔ " .. Lang.t("eventTask.short." .. tostring(id))
		end
		for _, step in reward.community or {} do
			text ..= "  ·  🔥 " .. CareerView.trailRewardText(step)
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
