--!nonstrict
-- Small UI kit: palette, constructors and side colours. Interactive targets are at
-- least 48x48 px on the mobile layout.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))

local Sfx = require(script.Parent:WaitForChild("Sfx"))
local Art = require(script.Parent:WaitForChild("Art"))
local Anim = require(script.Parent:WaitForChild("Anim"))
local TouchScroll = require(script.Parent:WaitForChild("TouchScroll"))

local Ui = {}

Ui.font = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)
Ui.fontBold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
-- Headings: a heavy sans like the lettering of the concept screens (stage 8k; it was the book
-- serif Merriweather, which mixed two letterings on one screen).
Ui.fontTitle = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)

-- Stage 8f: warm wood and gold (the concept screens) instead of the old slate grey; every
-- frame that used these colours follows.
Ui.colors = {
	panel = Color3.fromRGB(43, 28, 20),
	panelLight = Color3.fromRGB(78, 52, 34),
	stroke = Color3.fromRGB(240, 200, 120),
	text = Color3.fromRGB(250, 238, 214),
	textDim = Color3.fromRGB(205, 186, 158),
	accent = Color3.fromRGB(244, 190, 72),
	ink = Color3.fromRGB(58, 36, 20), -- text on parchment
	outline = Color3.fromRGB(46, 26, 12), -- outline of light text on wood and gold
	good = Color3.fromRGB(110, 200, 120),
	bad = Color3.fromRGB(230, 90, 80),
	neutral = Color3.fromRGB(200, 200, 200),
	contested = Color3.fromRGB(240, 80, 70),
	disabled = Color3.fromRGB(96, 84, 74),
}

-- Ally signal icons (RulesConfig.talk.signals).
Ui.signalIcons = { attack = "⚔", defend = "🛡", help = "🆘" }

function Ui.sideColor(side: number?): Color3
	local info = side and RulesConfig.sides[side]
	if not info then
		return Ui.colors.neutral
	end
	return Color3.fromRGB(info.color[1], info.color[2], info.color[3])
end

function Ui.sideSymbol(side: number?): string
	local info = side and RulesConfig.sides[side]
	return if info then info.symbol else "?"
end

function Ui.make(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			instance[key] = value
		end
	end
	if children then
		for _, child in children do
			child.Parent = instance
		end
	end
	if props.Parent then
		instance.Parent = props.Parent
	end
	if className == "ScrollingFrame" then
		TouchScroll.add(instance :: ScrollingFrame) -- swipes on phones (stage 8r)
	end
	return instance
end

function Ui.corner(radius: number?): UICorner
	return Ui.make("UICorner", { CornerRadius = UDim.new(0, radius or 10) }) :: UICorner
end

function Ui.stroke(color: Color3?, thickness: number?, transparency: number?): UIStroke
	return Ui.make("UIStroke", {
		Color = color or Ui.colors.stroke,
		Thickness = thickness or 1,
		Transparency = transparency or 0.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}) :: UIStroke
end

function Ui.padding(px: number): UIPadding
	return Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, px),
		PaddingRight = UDim.new(0, px),
		PaddingTop = UDim.new(0, px),
		PaddingBottom = UDim.new(0, px),
	}) :: UIPadding
end

function Ui.label(props: { [string]: any }): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		TextColor3 = Ui.colors.text,
		FontFace = Ui.font,
		TextSize = 16,
		TextScaled = false,
		TextWrapped = true,
		Text = "",
	}
	for key, value in props do
		defaults[key] = value
	end
	return Ui.make("TextLabel", defaults) :: TextLabel
end

-- The kit piece a button wears for its background colour (stage 8f): dark colours are wood,
-- gold, orange and green are the gold primary button, blue is the blue tab, purple and red
-- their frames. Code that shows a state by recolouring a button keeps working.
function Ui.kitFor(color: Color3): (string, Color3)
	local white = Color3.new(1, 1, 1)
	if color == Ui.colors.disabled then
		return "kit_btn_wood", Color3.fromRGB(150, 140, 130)
	end
	local h, sat, v = color:ToHSV()
	if v < 0.36 then
		return "kit_btn_wood", white
	end
	if sat < 0.22 then
		return "kit_btn_light", white
	end
	if h >= 0.07 and h < 0.45 then
		return "kit_btn_gold", white
	end
	if h >= 0.45 and h < 0.72 then
		return "kit_tab_on", white
	end
	if h >= 0.72 and h < 0.9 then
		return "kit_tab_on", Color3.fromRGB(200, 130, 255) -- the blue button turned purple
	end
	return "kit_btn_brown", Color3.fromRGB(255, 205, 195)
end

-- Light text gets a dark outline, dark text (on gold) a faint light one.
local function outlineText(button: TextButton, stroke: UIStroke)
	local _, _, v = button.TextColor3:ToHSV()
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	if v < 0.45 then
		stroke.Color = Color3.fromRGB(255, 236, 190)
		stroke.Thickness = 1
		stroke.Transparency = 0.55
	else
		stroke.Color = Ui.colors.outline
		stroke.Thickness = 1.5
		stroke.Transparency = 0.1
	end
end

-- Dresses a button in the kit: the piece follows its background colour.
function Ui.dress(button: TextButton, corner: number?)
	if button:FindFirstChild("ArtSkin") then
		return
	end
	local height = button.Size.Y.Offset
	local size = corner or (if height > 0 then math.clamp(math.floor(height * 0.34), 8, 24) else 12)
	local key, tint = Ui.kitFor(button.BackgroundColor3)
	local skin = Art.skin(button, key, size, { textStroke = true })
	if not skin then
		return
	end
	Art.reskin(skin, key, tint)
	local stroke = button:FindFirstChildOfClass("UIStroke")
	button:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
		local k, t = Ui.kitFor(button.BackgroundColor3)
		Art.reskin(skin, k, t)
	end)
	if stroke then
		local loaded = function()
			if skin.IsLoaded then
				outlineText(button, stroke)
			end
		end
		skin:GetPropertyChangedSignal("IsLoaded"):Connect(loaded)
		button:GetPropertyChangedSignal("TextColor3"):Connect(loaded)
		loaded()
	end
end

-- A button whose text is "×" shows the gold close icon instead (stage 8g); the cross stays
-- until the picture has loaded (stage 9k: "×", the fonts have no "✕" and drew an empty box).
local function closeIcon(button: TextButton)
	local icon: ImageLabel? = nil
	local function check()
		local isClose = button.Text == "×"
		if isClose and not icon then
			icon = Art.image("kit_close", {
				Name = "CloseIcon",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromScale(0.64, 0.64),
				SizeConstraint = Enum.SizeConstraint.RelativeYY,
				ZIndex = button.ZIndex + 1,
				Parent = button,
			})
			if icon then
				icon:GetPropertyChangedSignal("IsLoaded"):Connect(check)
			end
		end
		if icon then
			icon.Visible = isClose
			button.TextTransparency = if isClose and icon.IsLoaded then 1 else 0
		end
	end
	check()
	button:GetPropertyChangedSignal("Text"):Connect(check)
end

function Ui.button(props: { [string]: any }): TextButton
	local defaults = {
		BackgroundColor3 = Ui.colors.panelLight,
		TextColor3 = Ui.colors.text,
		FontFace = Ui.fontBold,
		TextSize = 18,
		AutoButtonColor = true,
		Text = "",
	}
	for key, value in props do
		defaults[key] = value
	end
	local button = Ui.make("TextButton", defaults) :: TextButton
	Ui.corner(10).Parent = button
	Ui.stroke(nil, 1, 0.75).Parent = button
	button.Activated:Connect(function()
		Sfx.play("click") -- stage 7m
	end)
	Ui.dress(button)
	closeIcon(button)
	Anim.hover(button) -- stage 8h
	return button
end

-- A kit button of a fixed kind ("gold", "wood", "blue", "orange", "brown", "light"), for the
-- stage 8f screens.
local KINDS = {
	gold = "kit_btn_gold",
	wood = "kit_btn_wood",
	blue = "kit_tab_on",
	tab = "kit_tab_off",
	orange = "kit_btn_orange",
	brown = "kit_btn_brown",
	light = "kit_btn_light",
	build = "hud_build", -- stage 8u: the HUD kit's big gold Build button
	plate = "hud_plate",
}
function Ui.kitButton(kind: string, props: { [string]: any }, corner: number?): TextButton
	local defaults = {
		BackgroundColor3 = if kind == "gold"
				or kind == "orange"
				or kind == "build"
			then Ui.colors.accent
			elseif kind == "blue" then Color3.fromRGB(60, 100, 190)
			else Ui.colors.panelLight,
		TextColor3 = if kind == "gold" or kind == "build" then Ui.colors.ink else Ui.colors.text,
		FontFace = Ui.fontBold,
		TextSize = 18,
		AutoButtonColor = false,
		Text = "",
	}
	for key, value in props do
		defaults[key] = value
	end
	local button = Ui.make("TextButton", defaults) :: TextButton
	Ui.corner(10).Parent = button
	local stroke = Ui.stroke(nil, 1, 0.75)
	stroke.Parent = button
	button.Activated:Connect(function()
		Sfx.play("click")
	end)
	local height = button.Size.Y.Offset
	local skin = Art.skin(button, KINDS[kind] or KINDS.wood, corner or math.clamp(math.floor(height * 0.34), 8, 28), {
		textStroke = true,
	})
	if skin then
		local function loaded()
			if skin.IsLoaded then
				outlineText(button, stroke)
			end
		end
		skin:GetPropertyChangedSignal("IsLoaded"):Connect(loaded)
		button:GetPropertyChangedSignal("TextColor3"):Connect(loaded)
		loaded()
	end
	Anim.hover(button) -- stage 8h
	return button
end

-- A frame with a kit piece behind it ("kit_wood", "kit_parch", "kit_frame", ...).
function Ui.panel(key: string, props: { [string]: any }, corner: number?): Frame
	local defaults = {
		BackgroundColor3 = if key == "kit_parch"
				or key == "kit_caption"
				or key == "kit_frame"
			then Color3.fromRGB(236, 214, 170)
			else Ui.colors.panel,
		BorderSizePixel = 0,
	}
	for k, v in props do
		defaults[k] = v
	end
	local frame = Ui.make("Frame", defaults) :: Frame
	Ui.corner(10).Parent = frame
	Art.skin(frame, key, corner or 24)
	return frame
end

-- Outlined text for headings over pictures and wood (the concept's cream letters).
function Ui.outline(label: TextLabel | TextButton, color: Color3?, thickness: number?): UIStroke
	local stroke = Ui.make("UIStroke", {
		Color = color or Ui.colors.outline,
		Thickness = thickness or 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		LineJoinMode = Enum.LineJoinMode.Round,
		Parent = label,
	}) :: UIStroke
	return stroke
end

-- A window header: the back arrow and the title on a wood plaque (concept screens 02-10).
function Ui.header(parent: Instance, onBack: () -> ()): (TextLabel, ImageButton)
	local back = Ui.make("ImageButton", {
		Name = "Back",
		Size = UDim2.fromOffset(52, 48),
		BackgroundTransparency = 1,
		Parent = parent,
	}) :: ImageButton
	if not Art.apply(back, "kit_back") then
		back.BackgroundTransparency = 0
		back.BackgroundColor3 = Ui.colors.panelLight
		Ui.make("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "←",
			TextColor3 = Ui.colors.text,
			FontFace = Ui.fontBold,
			TextSize = 26,
			Parent = back,
		})
		Ui.corner(10).Parent = back
	end
	back.Activated:Connect(function()
		Sfx.play("click")
		onBack()
	end)
	local plaque = Ui.panel("kit_plaque", {
		Name = "Plaque",
		Position = UDim2.fromOffset(58, 0),
		Size = UDim2.fromOffset(300, 48),
		Parent = parent,
	}, 18)
	local title = Ui.make("TextLabel", {
		Size = UDim2.new(1, -24, 1, 0),
		Position = UDim2.fromOffset(12, 0),
		BackgroundTransparency = 1,
		FontFace = Ui.fontTitle,
		TextColor3 = Ui.colors.text,
		TextSize = 26,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextScaled = true,
		Text = "",
		Parent = plaque,
	}) :: TextLabel
	Ui.make("UITextSizeConstraint", { MaxTextSize = 26, MinTextSize = 12, Parent = title })
	Ui.outline(title, nil, 1.5)
	return title, back
end

-- A title plaque hanging over the top edge of a window (concept screens 02-12). `pad` is the
-- window's UIPadding; the plaque sticks out PLAQUE_OUT px above the window. `key` is the
-- piece ("kit_header" plaque, "kit_ribbon" blue ribbon of the results).
Ui.PLAQUE_OUT = 42
function Ui.windowPlaque(panel: GuiObject, pad: number, key: string?, width: number?): (TextLabel, Frame)
	local plaque = Ui.panel(key or "kit_header", {
		Name = "TitlePlaque",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -pad - Ui.PLAQUE_OUT),
		Size = UDim2.fromOffset(width or 320, 56),
		BackgroundColor3 = if key == "kit_ribbon" then Color3.fromRGB(50, 90, 180) else Ui.colors.panel,
		ZIndex = 3,
		Parent = panel,
	}, 22)
	local label = Ui.make("TextLabel", {
		Position = UDim2.fromOffset(30, 8),
		Size = UDim2.new(1, -60, 1, -16),
		BackgroundTransparency = 1,
		FontFace = Ui.fontTitle,
		TextColor3 = Ui.colors.text,
		TextScaled = true,
		Text = "",
		ZIndex = 4,
		Parent = plaque,
	}) :: TextLabel
	Ui.make("UITextSizeConstraint", { MaxTextSize = 28, MinTextSize = 10, Parent = label })
	Ui.outline(label, nil, 2)
	return label, plaque
end

-- Window titles in the book serif with an outline.
function Ui.titleStyle(label: TextLabel)
	label.FontFace = Ui.fontTitle
	if not label:FindFirstChildOfClass("UIStroke") then
		Ui.outline(label, nil, 1.5)
	end
end

-- The tab colours of the stage 8f windows: the open tab blue, the others wood.
Ui.tabOn = Color3.fromRGB(60, 100, 190)

function Ui.screen(name: string, order: number, parent: Instance): ScreenGui
	return Ui.make("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = order,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		-- stage 9g: the layout keeps to the safe area, but a backdrop may reach past it
		ClipToDeviceSafeArea = false,
		Parent = parent,
	}) :: ScreenGui
end

-- Stage 9g: a full-screen backdrop (a picture, a shade) covers the whole screen, not just the
-- safe area the layout keeps to: on a phone with a camera cut-out the menu's picture stopped
-- short of the left and right edges and of the top bar, and the 3D world showed there. A probe
-- screen without insets tells where the screen's edges are; the frame is stretched to them.
local probe: ScreenGui? = nil
local function screenProbe(parent: Instance): ScreenGui
	if probe and probe.Parent then
		return probe
	end
	local made = Instance.new("ScreenGui")
	made.Name = "FB_ScreenProbe"
	made.ResetOnSpawn = false
	made.IgnoreGuiInset = true
	made.ScreenInsets = Enum.ScreenInsets.None
	made.DisplayOrder = -100
	made.Parent = parent
	probe = made
	return made
end

-- The offset and size that stretch a frame in `inner` over all of `outer` (pure, for tests).
function Ui.fillRect(innerPos: Vector2, outerPos: Vector2, outerSize: Vector2): (UDim2, UDim2)
	local d = outerPos - innerPos
	return UDim2.fromOffset(d.X, d.Y), UDim2.fromOffset(outerSize.X, outerSize.Y)
end

-- `frame` must already sit in its parent (the screen or a frame of it).
function Ui.fill(frame: GuiObject, gui: ScreenGui): GuiObject
	local full = screenProbe(gui.Parent or gui)
	local inner = (frame.Parent or gui) :: GuiBase2d
	local function place()
		local size = full.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			-- not measured yet: past any inset there may be
			frame.Position = UDim2.fromOffset(-120, -120)
			frame.Size = UDim2.new(1, 240, 1, 240)
			return
		end
		frame.Position, frame.Size = Ui.fillRect(inner.AbsolutePosition, full.AbsolutePosition, size)
	end
	for _, item in { full, inner } :: { GuiBase2d } do
		item:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
		item:GetPropertyChangedSignal("AbsolutePosition"):Connect(place)
	end
	place()
	return frame
end

-- Stage 8w: a w x h design canvas that fills any screen. It is scaled by the short side (the
-- whole layout fits), then stretched to the screen's shape, so nothing sits in a box in the
-- middle of a wide or tall screen. `zone(ax, ay)` gives a w x h layer pinned to that point of
-- the canvas (0 = left / top, 0.5 = middle, 1 = right / bottom): blocks laid out on the
-- design canvas inside a zone keep to their edge. Phones get a smaller copy, big monitors a
-- bigger one (no upper cap: 2560 wide is the 1280 layout at 2x).
-- Stage 9g: Roblox applies a UITextSizeConstraint in screen pixels, after the UIScales above
-- the text, while the limits here are written in canvas units. On a phone the canvas is drawn at
-- about half size, so "at most 26" let scaled text grow to twice the size meant and run over
-- its button's edge ("Рейтинг", "Позвать друга"), and "at least 8" broke "К генералу" into two
-- lines of which one showed. The limits under a fitted canvas are multiplied by its scale.
local function textZoomOf(node: Instance?): number
	local k = 1
	while node do
		for _, child in node:GetChildren() do
			if child:IsA("UIScale") and child:GetAttribute("TextZoom") then
				k *= (child :: UIScale).Scale
			end
		end
		node = node.Parent
	end
	return k
end

-- The limit in screen pixels for its canvas-unit value (pure, for tests).
function Ui.zoomedLimit(base: number, k: number): number
	return math.max(1, math.floor(base * k + 0.5))
end

local function zoomLimit(item: Instance)
	if not item:IsA("UITextSizeConstraint") or item:GetAttribute("ZoomSkip") then
		return
	end
	local limit = item :: UITextSizeConstraint
	-- first seen, or set again by its owner: the value there is in canvas units
	if limit:GetAttribute("ZoomMax") ~= limit.MaxTextSize then
		limit:SetAttribute("BaseMax", limit.MaxTextSize)
	end
	if limit:GetAttribute("ZoomMin") ~= limit.MinTextSize then
		limit:SetAttribute("BaseMin", limit.MinTextSize)
	end
	local k = textZoomOf(limit.Parent)
	local min = Ui.zoomedLimit(limit:GetAttribute("BaseMin") :: number, k)
	local max = math.max(min, Ui.zoomedLimit(limit:GetAttribute("BaseMax") :: number, k))
	limit:SetAttribute("ZoomMin", min)
	limit:SetAttribute("ZoomMax", max)
	if min <= limit.MaxTextSize then
		limit.MinTextSize = min
		limit.MaxTextSize = max
	else
		limit.MaxTextSize = max
		limit.MinTextSize = min
	end
end

-- Keeps the text limits under root in step with this scale (and any marked scale above).
function Ui.zoomText(root: Instance, scale: UIScale)
	scale:SetAttribute("TextZoom", true)
	local function all()
		for _, item in root:GetDescendants() do
			zoomLimit(item)
		end
	end
	scale:GetPropertyChangedSignal("Scale"):Connect(all)
	root.DescendantAdded:Connect(function(item)
		zoomLimit(item)
		for _, inner in item:GetDescendants() do
			zoomLimit(inner)
		end
	end)
	all()
end

-- Stage 9g: labels over the world (camps, beacons, mines, squads) are drawn in screen pixels;
-- on a phone in landscape (about 400 px tall) they were a quarter of the screen's height and
-- covered the HUD. They are drawn smaller on a short screen: 1 from 640 px up, 0.62 at least.
function Ui.worldScaleFor(height: number): number
	return math.clamp(height / 640, 0.62, 1)
end

function Ui.worldScale(): number
	local camera = workspace.CurrentCamera
	return Ui.worldScaleFor(if camera then camera.ViewportSize.Y else 720)
end

-- Shrinks a billboard and what it holds by worldScale (once, when it is made).
function Ui.worldLabel(made: Instance): BillboardGui
	local billboard = made :: BillboardGui
	local k = Ui.worldScale()
	if k < 1 then
		local size = billboard.Size
		billboard.Size = UDim2.new(size.X.Scale, size.X.Offset * k, size.Y.Scale, size.Y.Offset * k)
		local scale = Instance.new("UIScale")
		scale.Name = "WorldScale"
		scale.Scale = k
		scale.Parent = billboard
		Ui.zoomText(billboard, scale)
	end
	return billboard
end

function Ui.fitCanvas(gui: GuiBase2d, canvas: Frame, w: number, h: number): (number, number, string?) -> Frame
	local scale = Ui.make("UIScale", { Parent = canvas }) :: UIScale
	Ui.zoomText(canvas, scale)
	local function fit()
		local size = gui.AbsoluteSize
		if size.X <= 0 or size.Y <= 0 then
			return
		end
		local k = math.max(math.min(size.X / w, size.Y / h), 0.3)
		scale.Scale = k
		canvas.Size = UDim2.fromOffset(math.max(w, size.X / k), math.max(h, size.Y / k))
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return function(ax: number, ay: number, name: string?): Frame
		return Ui.make("Frame", {
			Name = name or "Zone",
			AnchorPoint = Vector2.new(ax, ay),
			Position = UDim2.fromScale(ax, ay),
			Size = UDim2.fromOffset(w, h),
			BackgroundTransparency = 1,
			Parent = canvas,
		}) :: Frame
	end
end

return Ui
