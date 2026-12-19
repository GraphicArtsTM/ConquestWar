--!nonstrict
-- Full-screen pages (stage 8k): the shop, career, settings and the custom game fill the screen
-- as in the concept screens 02-10. The page draws on a 1280x720 canvas that a UIScale fits to
-- the screen. The header holds the back arrow, the title on a wood plaque and the wallet. Below
-- it are the wide tabs (the open one gold) and the content area.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ArtConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ArtConfig"))

local Ui = require(script.Parent:WaitForChild("Ui"))
local Art = require(script.Parent:WaitForChild("Art"))
local Sfx = require(script.Parent:WaitForChild("Sfx"))
local Anim = require(script.Parent:WaitForChild("Anim"))

local Page = {}

Page.W, Page.H = 1280, 720
Page.HEADER = 76 -- the header row
Page.TABS_H = 56
Page.MARGIN = 20
-- Headings and buttons of the pages: a heavy sans like the lettering of the concept screens.
Page.fontHeavy = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)
Page.fontBlack = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)

local function fit(label: TextLabel | TextButton, maxSize: number, minSize: number?)
	(label :: any).TextScaled = true
	Ui.make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = minSize or 8, Parent = label })
end
Page.fit = fit

-- A label that never breaks its text over two lines (TextScaled breaks a long name like
-- "GraphicArtsTM" in the middle): the size shrinks by the text's length instead. `width` is
-- the label's width in its own units.
-- The text size at which `text` fits `width` on one line, between minSize and maxSize.
function Page.lineSize(text: string, width: number, maxSize: number, minSize: number?): number
	-- stage 8l: capitals are wider than small letters (a long nickname overflowed)
	local ems = 0
	for _, code in utf8.codes(text) do
		if code == 32 then
			ems += 0.3
		elseif (code >= 65 and code <= 90) or (code >= 0x410 and code <= 0x42F) or code == 0x401 then
			ems += 0.76
		elseif (code >= 48 and code <= 57) or (code >= 0x430 and code <= 0x44F) or code == 0x451 then
			ems += 0.66 -- digits and small Cyrillic letters are wide in the heavy font
		else
			ems += 0.6
		end
	end
	local size = math.floor(width / math.max(0.6, ems))
	return math.clamp(size, minSize or 10, maxSize)
end

local function plainLabel(label: TextLabel)
	label.TextScaled = false
	label.TextWrapped = false
	local constraint = label:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint then
		constraint:Destroy()
	end
end

function Page.oneLine(label: TextLabel, width: number, maxSize: number, minSize: number?)
	plainLabel(label)
	local function refit()
		label.TextSize = Page.lineSize(label.Text, width, maxSize, minSize)
	end
	label:GetPropertyChangedSignal("Text"):Connect(refit)
	refit()
end

-- Stage 8t: a row of labels of one width (chips, tabs) shares one text size, the one the
-- longest visible text needs, so the row does not mix big and tiny words.
function Page.oneLineRow(labels: { TextLabel }, width: number, maxSize: number, minSize: number?)
	local function refit()
		local size = maxSize
		for _, label in labels do
			if label.Visible and label.Text ~= "" then
				size = math.min(size, Page.lineSize(label.Text, width, maxSize, minSize))
			end
		end
		for _, label in labels do
			label.TextSize = size
		end
	end
	for _, label in labels do
		plainLabel(label)
		label:GetPropertyChangedSignal("Text"):Connect(refit)
		label:GetPropertyChangedSignal("Visible"):Connect(refit)
	end
	refit()
end

-- Cream heavy text with a dark outline.
function Page.heading(parent: Instance, props: { [string]: any }, maxSize: number, outline: number?): TextLabel
	local defaults = {
		FontFace = Page.fontHeavy,
		TextColor3 = Ui.colors.text,
		TextWrapped = false,
		Parent = parent,
	}
	for key, value in props do
		defaults[key] = value
	end
	local label = Ui.label(defaults)
	fit(label, maxSize, 8)
	Ui.outline(label, nil, outline or 2)
	return label
end

-- Dark heavy text for parchment.
function Page.ink(parent: Instance, props: { [string]: any }, maxSize: number): TextLabel
	local defaults = {
		FontFace = Page.fontHeavy,
		TextColor3 = Ui.colors.ink,
		TextWrapped = false,
		Parent = parent,
	}
	for key, value in props do
		defaults[key] = value
	end
	local label = Ui.label(defaults)
	fit(label, maxSize, 8)
	return label
end

-- A wallet chip: an icon and a number on dark wood (the concept's top right corner).
function Page.chip(parent: Instance, icon: string, glyph: string, props: { [string]: any }): (TextButton, TextLabel)
	local defaults = {
		BackgroundColor3 = Ui.colors.panel,
		AutoButtonColor = false,
		Text = "",
		Parent = parent,
	}
	for k, v in props do
		defaults[k] = v
	end
	local chip = Ui.make("TextButton", defaults) :: TextButton
	Ui.corner(14).Parent = chip
	Art.skin(chip, "kit_wood", 16)
	local h = chip.Size.Y.Offset
	local pic = Art.image(icon, {
		Position = UDim2.fromOffset(10, math.floor(h * 0.16)),
		Size = UDim2.fromOffset(math.floor(h * 0.68), math.floor(h * 0.68)),
		ZIndex = chip.ZIndex + 1,
		Parent = chip,
	})
	local value = Page.heading(chip, {
		Position = UDim2.fromOffset(math.floor(h * 0.68) + 16, 6),
		Size = UDim2.new(1, -(math.floor(h * 0.68) + 28), 1, -12),
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = chip.ZIndex + 1,
		Text = if pic then "" else glyph,
	}, 28)
	return chip, value
end

-- Capital letters, Cyrillic too (string.upper changes only a-z): the "FIND MATCH" button.
function Page.upper(text: string): string
	local out = {}
	for _, code in utf8.codes(text) do
		if code >= 0x430 and code <= 0x44F then
			code -= 0x20
		elseif code == 0x451 then
			code = 0x401
		elseif code >= 97 and code <= 122 then
			code -= 32
		end
		table.insert(out, utf8.char(code))
	end
	return table.concat(out)
end

-- The first letter in capitals: "уровень 3" -> "Уровень 3" (stage 8l).
function Page.capital(text: string): string
	local second = utf8.offset(text, 2)
	if not second then
		return Page.upper(text)
	end
	return Page.upper(string.sub(text, 1, second - 1)) .. string.sub(text, second)
end

-- Groups a number by thousands with a thin space: 12450 -> "12 450" (the concept's numbers).
function Page.number(n: number): string
	local s = tostring(math.floor(math.abs(n)))
	local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse()
	out = out:gsub("^ ", "")
	return (if n < 0 then "-" else "") .. out
end

-- A gold or wood tab of the wide tab row.
local function tabButton(parent: Instance, props: { [string]: any }): TextButton
	props.Parent = parent
	local button = Ui.kitButton("wood", props, 14)
	button.FontFace = Page.fontHeavy
	Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, 8),
		PaddingRight = UDim.new(0, 8),
		PaddingTop = UDim.new(0, 8),
		PaddingBottom = UDim.new(0, 8),
		Parent = button,
	})
	return button
end

export type Page = {
	gui: ScreenGui,
	root: Frame,
	canvas: Frame,
	content: Frame,
	title: TextLabel,
	back: ImageButton,
	tabs: { [string]: TextButton },
	order: { string },
	embers: TextLabel?,
	keys: TextLabel?,
	embersChip: TextButton?,
	keysChip: TextButton?,
	setTab: (string) -> (),
	setTabs: ({ string }) -> (),
	setWallet: (number?, number?) -> (),
	show: () -> (),
}

-- Builds a page. opts: name, order (DisplayOrder), parent, tabs (ids), tabText(id), onTab(id),
-- onBack(), wallet (true: embers chip; "keys": keys chip too), onEmbers(), onKeys(),
-- background ("wood" default, "dim": the screen behind shows darkened).
function Page.new(opts: { [string]: any }): Page
	local gui = Ui.screen(opts.name, opts.order or 15, opts.parent)
	gui.Enabled = false
	-- the backdrop covers the top bar inset and the phone's cut-out edges as well
	local backdrop = Ui.make("TextButton", {
		Name = "Shade",
		BackgroundColor3 = Color3.fromRGB(26, 17, 12),
		BackgroundTransparency = if opts.background == "dim" then 0.35 else 0,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Parent = gui,
	}) :: TextButton
	Ui.fill(backdrop, gui) -- stage 9g: to the screen's edges, past the safe area
	if opts.background ~= "dim" and Art.enabled and ArtConfig.backgrounds[opts.picture or "loading"] then
		-- a darkened picture behind the page, as the concepts' blurred halls and castles
		Ui.make("ImageLabel", {
			Name = "Picture",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ScaleType = Enum.ScaleType.Crop,
			Image = Art.url(ArtConfig.backgrounds[opts.picture or "loading"]),
			ImageColor3 = Color3.fromRGB(120, 104, 92),
			Parent = backdrop,
		})
		local vignette = Ui.make("Frame", {
			Name = "Vignette",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.fromRGB(20, 12, 8),
			BorderSizePixel = 0,
			Parent = backdrop,
		})
		Ui.make("UIGradient", {
			Rotation = 90,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.15),
				NumberSequenceKeypoint.new(0.25, 0.55),
				NumberSequenceKeypoint.new(0.75, 0.55),
				NumberSequenceKeypoint.new(1, 0.1),
			}),
			Parent = vignette,
		})
	end
	-- stage 8w: the canvas fills the screen; the 1280x720 window (tabs and content) stays in the
	-- middle at the top, the back arrow with the title keeps to the left edge and the wallet
	-- to the right edge, so a wide monitor shows no box in the middle of an empty screen
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(Page.W, Page.H),
		BackgroundTransparency = 1,
		Parent = gui,
	}) :: Frame
	local zone = Ui.fitCanvas(gui, canvas, Page.W, Page.H)
	local root = zone(0.5, 0, "Window")
	root.Active = true
	local headLeft = zone(0, 0, "HeaderLeft")
	local headRight = zone(1, 0, "HeaderRight")

	local m = Page.MARGIN
	-- header: back arrow, title plaque
	local backFrame = Ui.panel("kit_wood", {
		Name = "BackFrame",
		Position = UDim2.fromOffset(m, 6),
		Size = UDim2.fromOffset(74, 64),
		Parent = headLeft,
	}, 14)
	local back = Ui.make("ImageButton", {
		Name = "Back",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(58, 48),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = backFrame,
	}) :: ImageButton
	if not Art.apply(back, "kit_back") then
		back.BackgroundTransparency = 0
		back.BackgroundColor3 = Ui.colors.panelLight
		Ui.corner(12).Parent = back
		Page.heading(back, { Size = UDim2.fromScale(1, 1), Text = "←" }, 34)
	end
	back.Activated:Connect(function()
		Sfx.play("close")
		if opts.onBack then
			opts.onBack()
		end
	end)
	Anim.hover(back, 0.06)
	local plaque = Ui.panel("kit_plaque", {
		Name = "TitlePlaque",
		Position = UDim2.fromOffset(m + 84, 6),
		Size = UDim2.fromOffset(opts.titleWidth or 420, 64),
		Parent = headLeft,
	}, 20)
	local title = Page.heading(plaque, {
		Position = UDim2.fromOffset(24, 6),
		Size = UDim2.new(1, -48, 1, -12),
		Text = opts.title or "",
	}, 40, 2.5)
	-- stage 8n: one line always ("Наборы фракций" broke over two and ran out of the plaque)
	Page.oneLine(title, (opts.titleWidth or 420) - 48, 40, 16)

	local page = {
		gui = gui,
		root = root,
		canvas = root,
		title = title,
		back = back,
		tabs = {},
		order = {},
	}

	-- wallet: embers, keys
	local x = Page.W - m
	if opts.wallet then
		local chip, value = Page.chip(headRight, "res_embers", "🔶", {
			Name = "Embers",
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromOffset(x, 8),
			Size = UDim2.fromOffset(220, 60),
		})
		chip.Activated:Connect(function()
			Sfx.play("click")
			if opts.onEmbers then
				opts.onEmbers()
			end
		end)
		page.embers, page.embersChip = value, chip
		x -= 228
		if opts.wallet == "keys" then
			local kchip, kvalue = Page.chip(headRight, "icon_key", "🗝", {
				Name = "Keys",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromOffset(x, 8),
				Size = UDim2.fromOffset(130, 60),
			})
			kchip.Activated:Connect(function()
				Sfx.play("click")
				if opts.onKeys then
					opts.onKeys()
				end
			end)
			page.keys, page.keysChip = kvalue, kchip
		end
	end

	-- tabs
	local tabsBar = Ui.make("Frame", {
		Name = "Tabs",
		Position = UDim2.fromOffset(m, Page.HEADER + 6),
		Size = UDim2.fromOffset(Page.W - 2 * m, Page.TABS_H),
		BackgroundTransparency = 1,
		Parent = root,
	}) :: Frame
	local hasTabs = opts.tabs and #opts.tabs > 0
	local top = if hasTabs then Page.HEADER + Page.TABS_H + 16 else Page.HEADER + 10
	page.content = Ui.make("Frame", {
		Name = "Content",
		Position = UDim2.fromOffset(m, top),
		Size = UDim2.fromOffset(Page.W - 2 * m, Page.H - top - 12),
		BackgroundTransparency = 1,
		Parent = root,
	}) :: Frame
	page.top = top

	local current: string? = nil
	local function paint()
		for id, button in page.tabs do
			local on = id == current
			local skin = button:FindFirstChild("ArtSkin")
			if skin then
				Art.reskin(skin :: any, if on then "kit_btn_gold" else "kit_btn_wood")
			end
			button.TextColor3 = if on then Ui.colors.ink else Ui.colors.text
		end
	end
	function page.setTabs(ids: { string })
		for _, button in page.tabs do
			button:Destroy()
		end
		page.tabs = {}
		page.order = ids
		local n = #ids
		local gap = 8
		local w = (tabsBar.Size.X.Offset - gap * (n - 1)) / math.max(n, 1)
		local row = {}
		for i, id in ids do
			local button = tabButton(tabsBar, {
				Name = id,
				Position = UDim2.fromOffset(math.floor((i - 1) * (w + gap)), 0),
				Size = UDim2.fromOffset(math.floor(w), Page.TABS_H),
				Text = if opts.tabText then opts.tabText(id) else id,
			})
			button.Activated:Connect(function()
				if opts.onTab then
					opts.onTab(id)
				end
			end)
			page.tabs[id] = button
			row[i] = button
		end
		-- one line, never broken in the middle of a word ("Faction sets"); stage 8t: one size for
		-- the whole row
		Page.oneLineRow(row :: any, math.floor(w) - 20, 24, 10)
		paint()
	end
	function page.setTab(id: string)
		current = id
		paint()
	end
	function page.setWallet(embers: number?, keys: number?)
		if page.embers and embers then
			page.embers.Text = Page.number(embers)
		end
		if page.keys and keys then
			page.keys.Text = tostring(keys)
		end
	end
	function page.retext()
		for id, button in page.tabs do
			button.Text = if opts.tabText then opts.tabText(id) else id
		end
	end
	function page.show()
		if not gui.Enabled then
			Anim.windowIn(root, backdrop, if opts.background == "dim" then 0.35 else 0)
		end
		gui.Enabled = true
	end
	if hasTabs then
		page.setTabs(opts.tabs)
	end
	return page :: any
end

-- A frame drawn k times larger (a UIScale): the tabs built for the old 600 px windows fill the
-- page this way, text and all.
function Page.zoom(parent: Instance, k: number): Frame
	local frame = Ui.make("Frame", {
		Name = "Zoom",
		Size = UDim2.fromScale(1 / k, 1 / k),
		BackgroundTransparency = 1,
		Parent = parent,
	}) :: Frame
	Ui.zoomText(frame, Ui.make("UIScale", { Scale = k, Parent = frame }) :: UIScale)
	return frame
end

-- The words of a tab without the emoji in front ("🛒 Витрина" -> "Витрина").
function Page.plain(text: string): string
	local first = string.byte(text, 1) or 0
	local space = string.find(text, " ", 1, true)
	if first >= 0xE2 and space and space <= 12 then
		return (string.gsub(string.sub(text, space + 1), "^%s+", ""))
	end
	return text
end

-- A progress bar: the kit track, a fill (blue by default) and a caption over them.
function Page.bar(parent: Instance, props: { [string]: any }, fillColor: Color3?, fillKey: string?)
	local defaults = {
		BackgroundColor3 = Color3.fromRGB(30, 20, 14),
		ClipsDescendants = false,
		Parent = parent,
	}
	for k, v in props do
		defaults[k] = v
	end
	local track = Ui.panel("kit_bar_track", defaults, 12)
	local inner = Ui.make("Frame", {
		Position = UDim2.new(0, 5, 0.18, 0),
		Size = UDim2.new(1, -10, 0.64, 0),
		BackgroundTransparency = 1,
		ZIndex = track.ZIndex + 1,
		Parent = track,
	})
	local fill = Ui.panel(fillKey or "kit_bar_fill", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = fillColor or Color3.fromRGB(70, 130, 230),
		ZIndex = track.ZIndex + 1,
		Parent = inner,
	}, 10)
	local caption = Page.heading(track, {
		Size = UDim2.fromScale(1, 1),
		FontFace = Ui.fontBold,
		ZIndex = track.ZIndex + 3,
	}, 24, 1.5)
	return {
		track = track,
		fill = fill,
		caption = caption,
		set = function(share: number)
			share = math.clamp(share, 0, 1)
			fill.Visible = share > 0.005
			fill.Size = UDim2.fromScale(math.max(share, 0.06), 1)
		end,
	}
end

-- A round portrait in the gold ring: the head shot of a player (a letter until it comes).
local shots: { [number]: string } = {}
function Page.portrait(parent: Instance, props: { [string]: any }, userId: number?, name: string?)
	local holder = Ui.make("Frame", props)
	holder.BackgroundTransparency = 1
	holder.Parent = parent
	-- stage 8l: the face sits two steps up, so a frame of the shop (Looks.ring) can draw its
	-- coloured band under it and its gem and sparks over it
	local face = Ui.make("ImageLabel", {
		Name = "Face",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.86, 0.86),
		BackgroundColor3 = Color3.fromRGB(64, 92, 150),
		Image = "",
		ZIndex = holder.ZIndex + 2,
		Parent = holder,
	}, { Ui.corner(400) }) :: ImageLabel
	local letter = Page.heading(face, {
		Size = UDim2.fromScale(1, 1),
		Text = Page.upper(utf8.char(utf8.codepoint(if name and name ~= "" then name else "?", 1))),
		ZIndex = holder.ZIndex + 3,
	}, 80, 2)
	local ring = Art.image("kit_ring", {
		Name = "PlainRing",
		Size = UDim2.fromScale(1, 1),
		ZIndex = holder.ZIndex + 4,
		Parent = holder,
	})
	if not ring then
		Ui.stroke(Ui.colors.accent, 4, 0).Parent = face
	end
	local function show(id: number)
		face.Image = ""
		letter.Visible = true
		if shots[id] then
			face.Image = shots[id]
			letter.Visible = false
			return
		end
		task.spawn(function()
			local ok, url = pcall(function()
				return game:GetService("Players")
					:GetUserThumbnailAsync(id, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
			end)
			if ok and type(url) == "string" then
				shots[id] = url
				face.Image = url
				letter.Visible = false
			end
		end)
	end
	if userId then
		show(userId)
	end
	return { holder = holder, face = face, letter = letter, show = show }
end

-- A big framed panel of the page: "parch" (parchment in a wood frame) or "wood".
function Page.panel(parent: Instance, kind: string, props: { [string]: any }): Frame
	props.Parent = parent
	return Ui.panel(if kind == "parch" then "kit_parch" else "kit_wood", props, if kind == "parch" then 30 else 26)
end

-- A plaque caption hanging over the top edge of a panel (concept 07 "Commander's path").
function Page.caption(panel: GuiObject, text: string, width: number): TextLabel
	local plaque = Ui.panel("kit_plaque", {
		Name = "Caption",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 4),
		Size = UDim2.fromOffset(width, 56),
		ZIndex = panel.ZIndex + 3,
		Parent = panel,
	}, 20)
	return Page.heading(plaque, {
		Position = UDim2.fromOffset(20, 6),
		Size = UDim2.new(1, -40, 1, -12),
		Text = text,
		ZIndex = panel.ZIndex + 4,
	}, 32)
end

return Page
