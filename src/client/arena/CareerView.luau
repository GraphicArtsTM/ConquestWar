--!nonstrict
-- Career: the profile strip on top of the main menu (level badge, step name, experience bar,
-- Embers, "Career" button), the Career panel (wallet, next level reward, stats by mode, the
-- last 20 matches) and the reward line of the results screen. All numbers come from the
-- server (S2C.Profile, S2C.Reward); the client only shows them.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ModeConfig = require(Shared:WaitForChild("ModeConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)

local CareerView = {}

local PANEL_W, PANEL_H = 560, 450
local STAT_MODES = { "quick_ffa", "quick_2v2", "ranked_ffa", "ranked_duel" }
local STAT_COLUMNS = {
	{ key = "career.mode", width = 0.34 },
	{ key = "career.matches", width = 0.13 },
	{ key = "career.wins", width = 0.13 },
	{ key = "career.avgPlace", width = 0.14 },
	{ key = "career.kills", width = 0.13 },
	{ key = "career.captures", width = 0.13 },
}

local gui: ScreenGui
local refs: { [string]: any } = {}
local dirty = true

local function stepName(profile): string
	return Lang.t("progress.step." .. tostring(profile.step or "recruit"))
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

-- The profile strip: a 48 px row inside `parent`. Returns { update = (profile) -> () }.
function CareerView.strip(parent: Instance, onCareer: () -> ())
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
		Size = UDim2.fromOffset(206, 22),
		TextSize = 15,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextWrapped = false,
		Parent = frame,
	})
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(58, 28),
		Size = UDim2.fromOffset(206, 16),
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
	local embers = Ui.label({
		Position = UDim2.fromOffset(270, 0),
		Size = UDim2.fromOffset(56, 48),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
		TextWrapped = false,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 9, Parent = embers })
	local career = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 4),
		Size = UDim2.fromOffset(74, 40),
		TextSize = 14,
		TextScaled = true,
		Parent = frame,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 8, Parent = career })
	career.Activated:Connect(onCareer)

	local function update(profile)
		career.Text = Lang.t("profile.career")
		if not profile or not profile.loaded then
			levelText.Text = "…"
			name.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
			fill.Size = UDim2.fromScale(0, 1)
			xpText.Text = ""
			embers.Text = "✦ —"
			career.Visible = false
			return
		end
		career.Visible = true
		levelText.Text = tostring(profile.level)
		name.Text = Lang.t("profile.stepLevel", stepName(profile), profile.level)
		local need = math.max(1, profile.xpNeed or 1)
		fill.Size = UDim2.fromScale(math.clamp((profile.xpInto or 0) / need, 0, 1), 1)
		xpText.Text = Lang.t("profile.xp", profile.xpInto or 0, need)
		embers.Text = "✦ " .. tostring(profile.embers or 0)
	end
	return { frame = frame, update = update }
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

local function rebuild()
	local profile = MatchStore.profile
	refs.title.Text = Lang.t("career.title")
	if not profile or not profile.loaded then
		refs.summary.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
		refs.wallet.Text = ""
		refs.next.Text = ""
		return
	end
	local summary = Lang.t("career.summary", stepName(profile), profile.level, profile.xp)
	if profile.titles and #profile.titles > 0 then
		local names = {}
		for _, t in profile.titles do
			table.insert(names, Lang.t("title." .. t))
		end
		summary ..= "  ·  " .. table.concat(names, ", ")
	end
	refs.summary.Text = summary
	local keys = profile.keys or {}
	refs.wallet.Text =
		Lang.t("career.wallet", profile.embers or 0, keys.field or 0, keys.royal or 0, profile.unclaimedItems or 0)
	refs.next.Text = Lang.t("career.next", profile.level + 1, CareerView.levelRewardText(profile.nextReward or {}))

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

	refs.historyTitle.Text = Lang.t("career.history")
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
		local cells = {
			{ formatDate(h.at or 0), 0.26, Ui.colors.textDim },
			{ mode, 0.34, Ui.colors.text },
			{
				Lang.t("career.place", h.place, h.seats),
				0.18,
				if h.place == 1 then Ui.colors.accent else Ui.colors.text,
			},
			{
				if (h.xp or 0) > 0 then Lang.t("career.xpGain", h.xp) else Lang.t("career.noXp"),
				0.22,
				if (h.xp or 0) > 0 then Ui.colors.good else Ui.colors.textDim,
			},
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

function CareerView.start()
	gui = Ui.screen("FB_Career", 14, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	local shade = Ui.make("TextButton", {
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
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(PANEL_W, PANEL_H),
		BackgroundColor3 = Ui.colors.panel,
		Active = true,
		Parent = gui,
	}, { Ui.corner(18), Ui.padding(16) })
	local scale = Ui.make("UIScale", { Parent = panel }) :: UIScale
	local function fit()
		local size = gui.AbsoluteSize
		if size.X > 0 and size.Y > 0 then
			scale.Scale = math.clamp(math.min((size.X - 16) / PANEL_W, (size.Y - 16) / PANEL_H), 0.5, 1)
		end
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()

	refs.title = Ui.label({
		Size = UDim2.new(1, -44, 0, 32),
		FontFace = Ui.fontBold,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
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
	local function line(y: number, color: Color3, bold: boolean?)
		local l = Ui.label({
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, 22),
			TextSize = 14,
			TextColor3 = color,
			FontFace = if bold then Ui.fontBold else Ui.font,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextWrapped = false,
			TextScaled = true,
			Parent = panel,
		})
		Ui.make("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9, Parent = l })
		return l
	end
	refs.summary = line(40, Ui.colors.text, true)
	refs.wallet = line(62, Ui.colors.accent)
	refs.next = line(84, Ui.colors.textDim)

	local stats = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 114),
		Size = UDim2.new(1, 0, 0, 22 + #STAT_MODES * 26),
		BackgroundTransparency = 1,
		Parent = panel,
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

	local historyY = 114 + 22 + #STAT_MODES * 26 + 8
	refs.historyTitle = line(historyY, Ui.colors.text, true)
	refs.history = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, historyY + 26),
		Size = UDim2.new(1, 0, 1, -(historyY + 26)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = panel,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = refs.history,
	})
	refs.empty = line(historyY + 30, Ui.colors.textDim)

	MatchStore.profileChanged:connect(function()
		dirty = true
	end)
	Lang.changed:connect(function()
		dirty = true
	end)
end

function CareerView.open()
	gui.Enabled = true
	dirty = true
	ClientNet.send(ClientNet.C2S.RequestProfile, {})
end

function CareerView.close()
	gui.Enabled = false
end

function CareerView.isOpen(): boolean
	return gui ~= nil and gui.Enabled
end

-- Called every frame by the menu: the panel lives only while the menu is shown.
function CareerView.update(menuVisible: boolean)
	if not gui.Enabled then
		return
	end
	if not menuVisible then
		CareerView.close()
		return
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
			return Lang.t("reward.notQualified"), Ui.colors.textDim
		end
		local text = Lang.t("reward.line", reward.xp, reward.embers)
		if reward.firstWin then
			text ..= "  ·  " .. Lang.t("reward.firstWin")
		end
		if (reward.levelTo or 0) > (reward.levelFrom or 0) then
			text ..= "  ·  " .. Lang.t("reward.levelUp", reward.levelTo)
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
