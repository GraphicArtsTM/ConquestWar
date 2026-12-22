--!nocheck
-- A headless stand-in for the Roblox client, enough to run the game's interface code
-- outside Roblox (stage 8k): mock Instances with properties, children, attributes and
-- signals; the services the screens use; a virtual-time task scheduler; and a layout solver
-- that gives every GuiObject its AbsolutePosition and AbsoluteSize the way Roblox does.
-- scripts/ui/preview.luau builds screens with it and dumps them for the renderer.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local Sandbox = {}

local UDim, UDim2, Vector2, Vector3, CFrame, Color3 =
	roblox.UDim, roblox.UDim2, roblox.Vector2, roblox.Vector3, roblox.CFrame, roblox.Color3
local Enum, Font, Rect = roblox.Enum, roblox.Font, roblox.Rect
local ColorSequence, NumberSequence = roblox.ColorSequence, roblox.NumberSequence

Sandbox.viewport = Vector2.new(1672, 941)
Sandbox.unknownReads = if require("@lune/process").env.UI_STRICT_READ == "1" then {} else nil
-- UI_VIEW=844x390 draws the screen the size of a phone in landscape (stage 8u)
do
	local view = require("@lune/process").env.UI_VIEW
	local w, h = string.match(view or "", "^(%d+)x(%d+)$")
	if w and h then
		Sandbox.viewport = Vector2.new(tonumber(w), tonumber(h))
	end
end

-- Signals ------------------------------------------------------------------------------------

local Signal = {}
Signal.__index = Signal
function Signal.new()
	return setmetatable({ handlers = {} }, Signal)
end
function Signal:Connect(fn)
	local handler = { fn = fn, connected = true }
	table.insert(self.handlers, handler)
	local connection = { Connected = true }
	function connection.Disconnect()
		handler.connected = false
		connection.Connected = false
	end
	connection.disconnect = connection.Disconnect
	return connection
end
Signal.connect = Signal.Connect
function Signal:Once(fn)
	local c
	c = self:Connect(function(...)
		c:Disconnect()
		fn(...)
	end)
	return c
end
function Signal:Wait()
	local thread = coroutine.running()
	self:Once(function(...)
		Sandbox.resume(thread, ...)
	end)
	return coroutine.yield()
end
function Signal:Fire(...)
	for _, handler in table.clone(self.handlers) do
		if handler.connected then
			local ok, err = pcall(handler.fn, ...)
			if not ok then
				Sandbox.warn("signal handler: " .. tostring(err))
			end
		end
	end
end
Sandbox.Signal = Signal

Sandbox.warnings = {}
local seenWarnings = {}
function Sandbox.warn(text: string)
	if seenWarnings[text] then
		return
	end
	seenWarnings[text] = true
	table.insert(Sandbox.warnings, text)
end

-- Scheduler (virtual time) -------------------------------------------------------------------

local now = 0
local queue = {} -- { at, thread, args }
local playingSounds: { [any]: boolean } = {} -- Sounds whose TimePosition runs (stage 9d)
function Sandbox.clock(): number
	return now
end
function Sandbox.resume(thread, ...)
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		Sandbox.warn("thread: " .. tostring(err) .. "\n" .. debug.traceback(thread))
	end
end
local function schedule(at: number, thread, ...)
	table.insert(queue, { at = at, thread = thread, args = table.pack(...) })
end
local task = {}
function task.spawn(f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	Sandbox.resume(thread, ...)
	return thread
end
function task.defer(f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	schedule(now, thread, ...)
	return thread
end
function task.delay(t, f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	schedule(now + (t or 0), thread, ...)
	return thread
end
function task.wait(t)
	local thread = coroutine.running()
	local start = now
	schedule(now + math.max(t or 0, 1 / 60), thread)
	coroutine.yield()
	return now - start
end
function task.cancel(thread)
	for i = #queue, 1, -1 do
		if queue[i].thread == thread then
			table.remove(queue, i)
		end
	end
end
function task.synchronize() end
function task.desynchronize() end
Sandbox.task = task

-- Runs every task due up to `untilTime` (virtual seconds), firing the frame signals each
-- 1/60 s so RenderStepped loops (animations, views) run too.
function Sandbox.advance(seconds: number)
	local target = now + seconds
	local step = 1 / 30
	while now < target - 1e-9 do
		now = math.min(target, now + step)
		local guard = 0
		while true do
			table.sort(queue, function(a, b)
				return a.at < b.at
			end)
			local first = queue[1]
			if not first or first.at > now then
				break
			end
			table.remove(queue, 1)
			if coroutine.status(first.thread) == "suspended" then
				Sandbox.resume(first.thread, table.unpack(first.args, 1, first.args.n))
			end
			guard += 1
			if guard > 20000 then
				break
			end
		end
		-- a playing Sound moves on (and wraps when looped), as in Roblox
		for sound in playingSounds do
			local props = Sandbox.propsOf(sound)
			local length = props.TimeLength or 1
			local position = (props.TimePosition or 0) + step * (props.PlaybackSpeed or 1)
			if position >= length then
				if props.Looped then
					position %= length
				else
					position = length
					props.Playing = false
					playingSounds[sound] = nil
				end
			end
			props.TimePosition = position
		end
		Sandbox.services.RunService.RenderStepped:Fire(step)
		Sandbox.services.RunService.Heartbeat:Fire(step)
		Sandbox.services.RunService.Stepped:Fire(now, step)
	end
end

-- Classes ------------------------------------------------------------------------------------

local SUPER = {
	Instance = nil,
	GuiBase2d = "Instance",
	GuiObject = "GuiBase2d",
	LayerCollector = "GuiBase2d",
	ScreenGui = "LayerCollector",
	BillboardGui = "LayerCollector",
	SurfaceGui = "LayerCollector",
	Frame = "GuiObject",
	ScrollingFrame = "GuiObject",
	ViewportFrame = "GuiObject",
	CanvasGroup = "GuiObject",
	TextLabel = "GuiObject",
	ImageLabel = "GuiObject",
	GuiButton = "GuiObject",
	TextButton = "GuiButton",
	ImageButton = "GuiButton",
	TextBox = "GuiObject",
	VideoFrame = "GuiObject",
	UIBase = "Instance",
	UIComponent = "UIBase",
	UIConstraint = "UIComponent",
	UILayout = "UIComponent",
	UIGridStyleLayout = "UILayout",
	UIListLayout = "UIGridStyleLayout",
	UIGridLayout = "UIGridStyleLayout",
	UIPageLayout = "UIGridStyleLayout",
	UITableLayout = "UIGridStyleLayout",
	UICorner = "UIComponent",
	UIStroke = "UIComponent",
	UIPadding = "UIComponent",
	UIScale = "UIComponent",
	UIGradient = "UIComponent",
	UIFlexItem = "UIComponent",
	UIAspectRatioConstraint = "UIConstraint",
	UISizeConstraint = "UIConstraint",
	UITextSizeConstraint = "UIConstraint",
	PVInstance = "Instance",
	Model = "PVInstance",
	BasePart = "PVInstance",
	FormFactorPart = "BasePart",
	Part = "FormFactorPart",
	WedgePart = "FormFactorPart",
	CornerWedgePart = "BasePart",
	MeshPart = "BasePart",
	TrussPart = "BasePart",
	Camera = "Instance",
	Folder = "Instance",
	Configuration = "Instance",
	ModuleScript = "LuaSourceContainer",
	LocalScript = "LuaSourceContainer",
	Script = "LuaSourceContainer",
	LuaSourceContainer = "Instance",
	ValueBase = "Instance",
	NumberValue = "ValueBase",
	IntValue = "ValueBase",
	StringValue = "ValueBase",
	BoolValue = "ValueBase",
	ObjectValue = "ValueBase",
	Vector3Value = "ValueBase",
	CFrameValue = "ValueBase",
	Color3Value = "ValueBase",
	Sound = "Instance",
	SoundGroup = "Instance",
	Light = "Instance",
	PointLight = "Light",
	SpotLight = "Light",
	SurfaceLight = "Light",
	Attachment = "Instance",
	Beam = "Instance",
	Trail = "Instance",
	ParticleEmitter = "Instance",
	Decal = "Instance",
	Texture = "Decal",
	SpecialMesh = "Instance",
	Highlight = "Instance",
	Weld = "Instance",
	WeldConstraint = "Instance",
	Motor6D = "Instance",
	Humanoid = "Instance",
	Animator = "Instance",
	Animation = "Instance",
	RemoteEvent = "Instance",
	RemoteFunction = "Instance",
	UnreliableRemoteEvent = "Instance",
	BindableEvent = "Instance",
	Atmosphere = "Instance",
	Sky = "Instance",
	BloomEffect = "Instance",
	ColorCorrectionEffect = "Instance",
	SunRaysEffect = "Instance",
	DepthOfFieldEffect = "Instance",
	BlurEffect = "Instance",
	Clouds = "Instance",
	Fire = "Instance",
	Smoke = "Instance",
	Sparkles = "Instance",
	ProximityPrompt = "Instance",
	ClickDetector = "Instance",
	SelectionBox = "Instance",
	BoxHandleAdornment = "Instance",
	CylinderHandleAdornment = "Instance",
	WorldModel = "Model",
}

local function isA(className: string, other: string): boolean
	local c = className
	while c do
		if c == other then
			return true
		end
		c = SUPER[c]
	end
	return false
end

local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)
local GUI_DEFAULTS = {
	Position = UDim2.new(),
	Size = UDim2.fromOffset(100, 100),
	AnchorPoint = Vector2.new(0, 0),
	Visible = true,
	ZIndex = 1,
	LayoutOrder = 0,
	Rotation = 0,
	BackgroundColor3 = Color3.fromRGB(163, 162, 165),
	BackgroundTransparency = 0,
	BorderSizePixel = 1,
	BorderColor3 = Color3.fromRGB(27, 42, 53),
	ClipsDescendants = false,
	Active = false,
	AutomaticSize = Enum.AutomaticSize.None,
	SizeConstraint = Enum.SizeConstraint.RelativeXY,
	Selectable = false,
	Interactable = true,
}
local TEXT_DEFAULTS = {
	Text = "Label",
	TextColor3 = BLACK,
	TextSize = 14,
	TextScaled = false,
	TextWrapped = false,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextYAlignment = Enum.TextYAlignment.Center,
	TextTransparency = 0,
	TextStrokeTransparency = 1,
	TextStrokeColor3 = BLACK,
	RichText = false,
	LineHeight = 1,
	TextTruncate = Enum.TextTruncate.None,
	MaxVisibleGraphemes = -1,
	FontFace = Font.new("rbxasset://fonts/families/LegacyArial.json"),
	Font = Enum.Font.Legacy,
	AutoLocalize = true,
	TextFits = true,
}
local IMAGE_DEFAULTS = {
	Image = "",
	ImageColor3 = WHITE,
	ImageTransparency = 0,
	ScaleType = Enum.ScaleType.Stretch,
	SliceCenter = Rect.new(0, 0, 0, 0),
	SliceScale = 1,
	ImageRectOffset = Vector2.new(0, 0),
	ImageRectSize = Vector2.new(0, 0),
	TileSize = UDim2.fromScale(1, 1),
	ResampleMode = Enum.ResamplerMode.Default,
	IsLoaded = true,
}
local BUTTON_DEFAULTS = { AutoButtonColor = true, Modal = false, Selected = false }

local DEFAULTS: { [string]: { [string]: any } } = {
	ScreenGui = {
		Enabled = true,
		DisplayOrder = 0,
		IgnoreGuiInset = false,
		ResetOnSpawn = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ClipToDeviceSafeArea = true,
	},
	BillboardGui = { Enabled = true, Size = UDim2.new(), AlwaysOnTop = false, MaxDistance = math.huge },
	SurfaceGui = { Enabled = true },
	Frame = {},
	ScrollingFrame = {
		CanvasSize = UDim2.fromScale(0, 2),
		CanvasPosition = Vector2.new(0, 0),
		ScrollBarThickness = 12,
		ScrollingDirection = Enum.ScrollingDirection.XY,
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ClipsDescendants = true,
		ScrollingEnabled = true,
		ScrollBarImageColor3 = WHITE,
		ScrollBarImageTransparency = 0,
	},
	ViewportFrame = {
		Ambient = Color3.fromRGB(200, 200, 200),
		LightColor = Color3.fromRGB(140, 140, 140),
		LightDirection = Vector3.new(-1, -1, -1),
		ImageColor3 = WHITE,
		ImageTransparency = 0,
	},
	CanvasGroup = { GroupTransparency = 0, GroupColor3 = WHITE },
	TextLabel = TEXT_DEFAULTS,
	TextButton = TEXT_DEFAULTS,
	TextBox = TEXT_DEFAULTS,
	ImageLabel = IMAGE_DEFAULTS,
	ImageButton = IMAGE_DEFAULTS,
	UICorner = { CornerRadius = UDim.new(0, 8) },
	UIStroke = {
		Color = BLACK,
		Thickness = 1,
		Transparency = 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		LineJoinMode = Enum.LineJoinMode.Round,
		Enabled = true,
	},
	UIPadding = {
		PaddingLeft = UDim.new(),
		PaddingRight = UDim.new(),
		PaddingTop = UDim.new(),
		PaddingBottom = UDim.new(),
	},
	UIScale = { Scale = 1 },
	UIGradient = {
		Color = ColorSequence.new(WHITE),
		Transparency = NumberSequence.new(0),
		Rotation = 0,
		Offset = Vector2.new(0, 0),
		Enabled = true,
	},
	UIListLayout = {
		FillDirection = Enum.FillDirection.Vertical,
		Padding = UDim.new(),
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		VerticalAlignment = Enum.VerticalAlignment.Top,
		Wraps = false,
		HorizontalFlex = Enum.UIFlexAlignment.None,
		VerticalFlex = Enum.UIFlexAlignment.None,
	},
	UIGridLayout = {
		CellSize = UDim2.fromOffset(100, 100),
		CellPadding = UDim2.fromOffset(5, 5),
		FillDirection = Enum.FillDirection.Horizontal,
		FillDirectionMaxCells = 0,
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		VerticalAlignment = Enum.VerticalAlignment.Top,
		StartCorner = Enum.StartCorner.TopLeft,
	},
	UIAspectRatioConstraint = {
		AspectRatio = 1,
		AspectType = Enum.AspectType.FitWithinMaxSize,
		DominantAxis = Enum.DominantAxis.Width,
	},
	UISizeConstraint = { MinSize = Vector2.new(0, 0), MaxSize = Vector2.new(math.huge, math.huge) },
	UITextSizeConstraint = { MinTextSize = 1, MaxTextSize = 100 },
	Camera = {
		FieldOfView = 70,
		CFrame = CFrame.new(0, 90, 60),
		Focus = CFrame.new(),
		CameraType = Enum.CameraType.Custom,
	},
	NumberValue = { Value = 0 },
	IntValue = { Value = 0 },
	StringValue = { Value = "" },
	BoolValue = { Value = false },
	Part = {
		Size = Vector3.new(4, 1, 2),
		CFrame = CFrame.new(),
		Color = Color3.fromRGB(163, 162, 165),
		Transparency = 0,
		Anchored = false,
		CanCollide = true,
	},
	Sound = { Volume = 0.5, Playing = false, IsLoaded = true, TimeLength = 1, TimePosition = 0 },
}
for _, name in { "TextButton", "ImageButton" } do
	local merged = table.clone(DEFAULTS[name])
	for k, v in BUTTON_DEFAULTS do
		merged[k] = v
	end
	DEFAULTS[name] = merged
end
DEFAULTS.TextButton = table.clone(DEFAULTS.TextButton)
DEFAULTS.TextButton.Text = "Button"
DEFAULTS.TextBox = table.clone(DEFAULTS.TextBox)
DEFAULTS.TextBox.Text = ""
DEFAULTS.TextBox.PlaceholderText = ""
DEFAULTS.TextBox.ClearTextOnFocus = true
DEFAULTS.TextLabel = table.clone(DEFAULTS.TextLabel)
DEFAULTS.TextLabel.Size = UDim2.fromOffset(200, 50)
DEFAULTS.TextButton.Size = UDim2.fromOffset(200, 50)
DEFAULTS.TextBox.Size = UDim2.fromOffset(200, 50)
DEFAULTS.ImageLabel = table.clone(DEFAULTS.ImageLabel)
DEFAULTS.ImageButton = table.clone(DEFAULTS.ImageButton)
DEFAULTS.Frame = { BackgroundColor3 = WHITE }
for _, name in
	{
		"TextLabel",
		"TextButton",
		"TextBox",
		"ImageLabel",
		"ImageButton",
		"ScrollingFrame",
		"ViewportFrame",
		"CanvasGroup",
	}
do
	DEFAULTS[name].BackgroundColor3 = WHITE
end

local function defaultOf(className: string, key: string): any
	local own = DEFAULTS[className]
	if own and own[key] ~= nil then
		return own[key]
	end
	if isA(className, "GuiObject") then
		return GUI_DEFAULTS[key]
	end
	if isA(className, "BasePart") then
		local part = DEFAULTS.Part
		return part[key]
	end
	return nil
end

-- Instances ----------------------------------------------------------------------------------

local EVENTS = {
	Activated = true,
	MouseButton1Click = true,
	MouseButton1Down = true,
	MouseButton1Up = true,
	MouseButton2Click = true,
	MouseButton2Down = true,
	MouseButton2Up = true,
	MouseEnter = true,
	MouseLeave = true,
	MouseMoved = true,
	MouseWheelForward = true,
	MouseWheelBackward = true,
	InputBegan = true,
	InputChanged = true,
	InputEnded = true,
	TouchTap = true,
	TouchLongPress = true,
	TouchPan = true,
	TouchPinch = true,
	SelectionGained = true,
	SelectionLost = true,
	ChildAdded = true,
	ChildRemoved = true,
	DescendantAdded = true,
	DescendantRemoving = true,
	AncestryChanged = true,
	Destroying = true,
	Changed = true,
	AttributeChanged = true,
	FocusLost = true,
	Focused = true,
	ReturnPressedFromOnScreenKeyboard = true,
	Touched = true,
	TouchEnded = true,
	Ended = true,
	Completed = true,
	Played = true,
	Stopped = true,
	Loaded = true,
	DidLoop = true,
	Event = true,
	OnClientEvent = true,
	OnServerEvent = true,
	Triggered = true,
	PromptShown = true,
	MouseClick = true,
}

local Inst = {}
local instanceMeta = {}
local methods = {}
Sandbox.instanceMeta = instanceMeta

local function isInstance(value): boolean
	return type(value) == "table" and getmetatable(value) == instanceMeta
end
Sandbox.isInstance = isInstance

local function raw(self)
	return rawget(self, "__")
end

local changeHooks: { (any, string) -> () } = {}
local function markDirty()
	Sandbox.layoutDirty = true
end

local function fireChanged(self, key: string)
	local r = raw(self)
	local signals = r.propSignals[key]
	if signals then
		signals:Fire()
	end
	local changed = r.events.Changed
	if changed then
		changed:Fire(key)
	end
end

function Inst.new(className: string, parent: any?)
	local self = setmetatable({
		__ = {
			className = className,
			props = { Name = className },
			children = {},
			parent = nil,
			events = {},
			propSignals = {},
			attrs = {},
			attrSignals = {},
			destroyed = false,
		},
	}, instanceMeta)
	if parent then
		self.Parent = parent
	end
	return self
end
Sandbox.Instance = Inst

local function setParent(self, parent)
	local r = raw(self)
	if r.destroyed and parent ~= nil then
		error("The Parent property of " .. tostring(r.props.Name) .. " is locked")
	end
	local old = r.parent
	if old == parent then
		return
	end
	if old then
		local list = raw(old).children
		local i = table.find(list, self)
		if i then
			table.remove(list, i)
		end
		local ev = raw(old).events.ChildRemoved
		if ev then
			ev:Fire(self)
		end
	end
	r.parent = parent
	if parent then
		table.insert(raw(parent).children, self)
		local ev = raw(parent).events.ChildAdded
		if ev then
			ev:Fire(self)
		end
		-- DescendantAdded up the chain
		local p = parent
		while p do
			local d = raw(p).events.DescendantAdded
			if d then
				d:Fire(self)
			end
			p = raw(p).parent
		end
	end
	local anc = r.events.AncestryChanged
	if anc then
		anc:Fire(self, parent)
	end
	fireChanged(self, "Parent")
	markDirty()
end

instanceMeta.__index = function(self, key)
	local r = raw(self)
	if key == "Parent" then
		return r.parent
	elseif key == "IsPlaying" and r.className == "Sound" then
		return r.props.Playing == true
	elseif key == "ClassName" then
		return r.className
	end
	local value = r.props[key]
	if value ~= nil then
		return value
	end
	if key == "Character" and r.className == "Player" then
		return nil -- no avatar in the preview
	end
	local method = methods[key]
	if method then
		return method
	end
	if EVENTS[key] then
		local s = r.events[key]
		if not s then
			s = Signal.new()
			r.events[key] = s
		end
		return s
	end
	if key == "AbsoluteSize" or key == "AbsolutePosition" or key == "AbsoluteRotation" or key == "TextBounds" then
		Sandbox.layout()
		local rect = r.rect
		if key == "AbsoluteSize" then
			return if rect then Vector2.new(rect.w, rect.h) else Vector2.new(0, 0)
		elseif key == "AbsolutePosition" then
			return if rect then Vector2.new(rect.x, rect.y) else Vector2.new(0, 0)
		elseif key == "TextBounds" then
			local size = r.props.TextSize or 14
			local text = tostring(r.props.Text or "")
			return Vector2.new(#text * size * 0.55, size)
		end
		return 0
	end
	-- a part's Position is where its CFrame puts it (and its CFrame follows a set Position)
	if key == "Position" and r.props.Position == nil and isA(r.className, "BasePart") then
		local cf = r.props.CFrame
		return if cf then cf.Position else Vector3.new(0, 0, 0)
	end
	if key == "AbsoluteCanvasSize" or key == "AbsoluteWindowSize" then
		Sandbox.layout()
		local rect = r.rect
		if not rect then
			return Vector2.new(0, 0)
		end
		local canvas = r.props.CanvasSize
		if key == "AbsoluteCanvasSize" and canvas then
			-- the canvas in screen pixels (never smaller than the window)
			local k = rect.k or 1
			return Vector2.new(
				math.max(rect.w, canvas.X.Scale * rect.w + canvas.X.Offset * k),
				math.max(rect.h, canvas.Y.Scale * rect.h + canvas.Y.Offset * k)
			)
		end
		return Vector2.new(rect.w, rect.h)
	end
	-- a child by name
	for _, child in r.children do
		if raw(child).props.Name == key then
			return child
		end
	end
	local default = defaultOf(r.className, key)
	if default ~= nil then
		return default
	end
	if r.magic then
		return r.magic(self, key)
	end
	-- UI_STRICT_READ=1 (stage 9e): Roblox throws on a member an instance does not have; the
	-- preview notes where game code read one (a missing child or a misspelt property)
	if Sandbox.unknownReads then
		local trace = debug.traceback("", 2)
		local at = string.match(trace, '(src/[%w/_%.]+%.luau?"?%]?:%d+)') or string.match(trace, "src/[^\n]*")
		if at then
			local note = r.className .. "." .. tostring(key) .. " @ " .. at
			Sandbox.unknownReads[note] = (Sandbox.unknownReads[note] or 0) + 1
		end
	end
	return nil
end

local LAYOUT_PROPS = {
	Size = true,
	Position = true,
	AnchorPoint = true,
	Visible = true,
	Text = true,
	TextSize = true,
	AutomaticSize = true,
	Padding = true,
	PaddingLeft = true,
	PaddingRight = true,
	PaddingTop = true,
	PaddingBottom = true,
	Scale = true,
	CellSize = true,
	CellPadding = true,
	FillDirection = true,
	HorizontalAlignment = true,
	VerticalAlignment = true,
	SortOrder = true,
	LayoutOrder = true,
	AspectRatio = true,
	MaxSize = true,
	MinSize = true,
	SizeConstraint = true,
	CanvasSize = true,
	AutomaticCanvasSize = true,
	FillDirectionMaxCells = true,
	Enabled = true,
}

-- Real Roblox refuses a text property on a Frame or an image on a TextLabel ("Text is not a
-- valid member of Frame") and the whole caller stops there; the preview must fail the same way,
-- or a screen that is blank in the game renders fine here (stage 9c: the results window).
local TEXT_ONLY: { [string]: boolean } = {}
for key in TEXT_DEFAULTS do
	TEXT_ONLY[key] = key ~= "AutoLocalize"
end
local IMAGE_ONLY: { [string]: boolean } = {}
for key in IMAGE_DEFAULTS do
	IMAGE_ONLY[key] = key ~= "IsLoaded"
end
local TEXT_CLASSES = { TextLabel = true, TextButton = true, TextBox = true }
local IMAGE_CLASSES = { ImageLabel = true, ImageButton = true }

local function checkMember(className: string, key: string)
	if
		(TEXT_ONLY[key] and isA(className, "GuiObject") and not TEXT_CLASSES[className])
		or (IMAGE_ONLY[key] and isA(className, "GuiObject") and not IMAGE_CLASSES[className])
	then
		error(`{key} is not a valid member of {className}`, 3)
	end
end

instanceMeta.__newindex = function(self, key, value)
	local r = raw(self)
	if key == "Parent" then
		setParent(self, value)
		return
	end
	checkMember(r.className, key)
	if r.props[key] == value then
		return
	end
	r.props[key] = value
	if key == "Font" and typeof(value) == "EnumItem" then
		r.props.FontFace = Font.fromEnum(value)
	end
	if LAYOUT_PROPS[key] then
		markDirty()
	end
	fireChanged(self, key)
end

instanceMeta.__tostring = function(self)
	return raw(self).props.Name
end

-- Methods
function methods.IsA(self, className: string): boolean
	return isA(raw(self).className, className)
end
function methods.GetChildren(self)
	return table.clone(raw(self).children)
end
function methods.GetDescendants(self)
	local out = {}
	local function walk(node)
		for _, child in raw(node).children do
			table.insert(out, child)
			walk(child)
		end
	end
	walk(self)
	return out
end
function methods.FindFirstChild(self, name: string, recursive: boolean?)
	for _, child in raw(self).children do
		if raw(child).props.Name == name then
			return child
		end
	end
	if recursive then
		for _, child in raw(self).children do
			local found = methods.FindFirstChild(child, name, true)
			if found then
				return found
			end
		end
	end
	return nil
end
function methods.FindFirstChildOfClass(self, className: string)
	for _, child in raw(self).children do
		if raw(child).className == className then
			return child
		end
	end
	return nil
end
function methods.FindFirstChildWhichIsA(self, className: string, recursive: boolean?)
	for _, child in raw(self).children do
		if isA(raw(child).className, className) then
			return child
		end
	end
	if recursive then
		for _, child in raw(self).children do
			local found = methods.FindFirstChildWhichIsA(child, className, true)
			if found then
				return found
			end
		end
	end
	return nil
end
function methods.FindFirstAncestor(self, name: string)
	local p = raw(self).parent
	while p do
		if raw(p).props.Name == name then
			return p
		end
		p = raw(p).parent
	end
	return nil
end
function methods.FindFirstAncestorOfClass(self, className: string)
	local p = raw(self).parent
	while p do
		if raw(p).className == className then
			return p
		end
		p = raw(p).parent
	end
	return nil
end
function methods.FindFirstAncestorWhichIsA(self, className: string)
	local p = raw(self).parent
	while p do
		if isA(raw(p).className, className) then
			return p
		end
		p = raw(p).parent
	end
	return nil
end
function methods.WaitForChild(self, name: string, _timeout: number?)
	local found = methods.FindFirstChild(self, name)
	if found then
		return found
	end
	local r = raw(self)
	if r.onMissing then
		local made = r.onMissing(self, name)
		if made then
			return made
		end
	end
	-- a remote, a folder the server makes: a permissive stand-in
	local stand = Sandbox.magicInstance(name)
	stand.Parent = self
	return stand
end
function methods.IsDescendantOf(self, other)
	local p = raw(self).parent
	while p do
		if p == other then
			return true
		end
		p = raw(p).parent
	end
	return false
end
function methods.IsAncestorOf(self, other)
	return methods.IsDescendantOf(other, self)
end
function methods.GetFullName(self)
	local names = {}
	local node = self
	while node do
		table.insert(names, 1, raw(node).props.Name)
		node = raw(node).parent
	end
	return table.concat(names, ".")
end
function methods.Destroy(self)
	local r = raw(self)
	if r.destroyed then
		return
	end
	local ev = r.events.Destroying
	if ev then
		ev:Fire()
	end
	for _, child in table.clone(r.children) do
		methods.Destroy(child)
	end
	setParent(self, nil)
	r.destroyed = true
end
function methods.Remove(self)
	setParent(self, nil)
end
function methods.ClearAllChildren(self)
	for _, child in table.clone(raw(self).children) do
		methods.Destroy(child)
	end
end
function methods.Clone(self)
	local r = raw(self)
	local copy = Inst.new(r.className)
	local cr = raw(copy)
	for k, v in r.props do
		cr.props[k] = v
	end
	for k, v in r.attrs do
		cr.attrs[k] = v
	end
	cr.magic = r.magic
	for _, child in r.children do
		local c = methods.Clone(child)
		c.Parent = copy
	end
	return copy
end
function methods.SetAttribute(self, name: string, value: any)
	local r = raw(self)
	if r.attrs[name] == value then
		return
	end
	r.attrs[name] = value
	local s = r.attrSignals[name]
	if s then
		s:Fire()
	end
	local ev = r.events.AttributeChanged
	if ev then
		ev:Fire(name)
	end
end
function methods.GetAttribute(self, name: string)
	return raw(self).attrs[name]
end
function methods.GetAttributes(self)
	return table.clone(raw(self).attrs)
end
function methods.GetAttributeChangedSignal(self, name: string)
	local r = raw(self)
	local s = r.attrSignals[name]
	if not s then
		s = Signal.new()
		r.attrSignals[name] = s
	end
	return s
end
function methods.GetPropertyChangedSignal(self, name: string)
	local r = raw(self)
	local s = r.propSignals[name]
	if not s then
		s = Signal.new()
		r.propSignals[name] = s
	end
	return s
end
function methods.GetTags(self)
	return raw(self).tags or {}
end
function methods.AddTag(self, tag)
	local r = raw(self)
	r.tags = r.tags or {}
	table.insert(r.tags, tag)
end
function methods.HasTag(self, tag)
	return table.find(raw(self).tags or {}, tag) ~= nil
end
function methods.RemoveTag() end
-- 3D bits the views touch on models and parts
function methods.PivotTo(self, cf)
	local r = raw(self)
	if isA(r.className, "BasePart") then
		r.props.WorldPivot = cf
		r.props.CFrame = cf
		return
	end
	-- a model: its parts move with the pivot, as in Roblox (stage 8n)
	local old = r.props.WorldPivot or CFrame.new()
	r.props.WorldPivot = cf
	local delta = cf * old:Inverse()
	for _, d in methods.GetDescendants(self) do
		local dr = raw(d)
		if isA(dr.className, "BasePart") and dr.props.CFrame then
			dr.props.CFrame = delta * dr.props.CFrame
		end
	end
end
function methods.GetPivot(self)
	local r = raw(self)
	return r.props.WorldPivot or r.props.CFrame or CFrame.new()
end
function methods.GetBoundingBox(self)
	local minV, maxV = Vector3.new(math.huge, math.huge, math.huge), Vector3.new(-math.huge, -math.huge, -math.huge)
	local any = false
	for _, d in methods.GetDescendants(self) do
		local dr = raw(d)
		if isA(dr.className, "BasePart") then
			any = true
			local cf = dr.props.CFrame or CFrame.new()
			local size = dr.props.Size or Vector3.new(4, 1, 2)
			local p = cf.Position
			minV = minV:Min(p - size / 2)
			maxV = maxV:Max(p + size / 2)
		end
	end
	if not any then
		return CFrame.new(), Vector3.new(1, 1, 1)
	end
	return CFrame.new((minV + maxV) / 2), maxV - minV
end
function methods.GetExtentsSize(self)
	local _, size = methods.GetBoundingBox(self)
	return size
end
function methods.SetPrimaryPartCFrame(self, cf)
	methods.PivotTo(self, cf)
end
function methods.Play(self)
	raw(self).props.Playing = true
	playingSounds[self] = true
end
function methods.Stop(self)
	raw(self).props.Playing = false
	raw(self).props.TimePosition = 0 -- Stop rewinds, Pause does not
	playingSounds[self] = nil
end
function Sandbox.propsOf(instance)
	return raw(instance).props
end
function methods.Pause() end
function methods.Resume() end
function methods.Emit() end
function methods.Clear() end
function methods.LoadAnimation(_self, _anim)
	return Sandbox.magic("AnimationTrack")
end
function methods.FireServer() end
function methods.FireClient() end
function methods.FireAllClients() end
function methods.InvokeServer()
	return nil
end
function methods.Fire(self, ...)
	local ev = raw(self).events.Event
	if ev then
		ev:Fire(...)
	end
end
function methods.CaptureFocus() end
function methods.ReleaseFocus() end
function methods.IsFocused()
	return false
end
function methods.ScrollToTop() end
function methods.GetNetworkOwner() end
function methods.SetNetworkOwner() end
function methods.BreakJoints() end
function methods.ApplyDescription() end
function methods.MoveTo() end
function methods.Move() end
function methods.GetMass()
	return 1
end
function methods.GetPlayingAnimationTracks()
	return {}
end
function methods.GetChildrenOfClass(self, className)
	local out = {}
	for _, c in raw(self).children do
		if raw(c).className == className then
			table.insert(out, c)
		end
	end
	return out
end

-- Permissive stand-ins -----------------------------------------------------------------------

-- A value that answers anything: methods return another stand-in, events can be connected.
local magicMeta = {}
function Sandbox.magic(name: string?)
	local events = {}
	return setmetatable({ __name = name or "Magic", __events = events }, magicMeta)
end
magicMeta.__index = function(self, key)
	if EVENTS[key] or string.find(key, "Changed$") or string.find(key, "^On") then
		local s = rawget(self, "__events")[key]
		if not s then
			s = Signal.new()
			rawget(self, "__events")[key] = s
		end
		return s
	end
	return function(...)
		return nil
	end
end
magicMeta.__call = function()
	return nil
end
magicMeta.__tostring = function(self)
	return rawget(self, "__name")
end

function Sandbox.magicInstance(name: string)
	local inst = Inst.new("Folder")
	inst.Name = name
	raw(inst).magic = function(_self, key)
		if key == "Value" then
			return nil
		end
		return nil
	end
	raw(inst).onMissing = function(self, child)
		local stand = Sandbox.magicInstance(child)
		stand.Parent = self
		return stand
	end
	return inst
end

-- Services -----------------------------------------------------------------------------------

local services = {}
Sandbox.services = services

local game = Inst.new("DataModel")
Sandbox.game = game
raw(game).props.Name = "Game"
raw(game).props.PlaceId = 119583480821852
raw(game).props.GameId = 10783162404
raw(game).props.JobId = "preview"
raw(game).props.PlaceVersion = 1
raw(game).props.CreatorId = 1

local function service(name: string, className: string?)
	local s = Inst.new(className or name)
	raw(s).props.Name = name
	s.Parent = game
	services[name] = s
	return s
end

local Workspace = service("Workspace")
local camera = Inst.new("Camera")
raw(camera).props.ViewportSize = Sandbox.viewport
camera.Parent = Workspace
raw(Workspace).props.CurrentCamera = camera
raw(Workspace).props.Gravity = 196.2
raw(Workspace).props.DistributedGameTime = 0
local ReplicatedStorage = service("ReplicatedStorage")
local ReplicatedFirst = service("ReplicatedFirst")
local StarterPlayer = service("StarterPlayer")
local Lighting = service("Lighting")
raw(Lighting).props.ClockTime = 14
raw(Lighting).props.Brightness = 2
raw(Lighting).props.Ambient = Color3.new(0.5, 0.5, 0.5)
raw(Lighting).props.OutdoorAmbient = Color3.new(0.5, 0.5, 0.5)
local SoundService = service("SoundService")
local Players = service("Players")
local localPlayer = Inst.new("Player")
raw(localPlayer).props.Name = "GraphicArtsTM"
raw(localPlayer).props.DisplayName = "GraphicArtsTM"
raw(localPlayer).props.UserId = 1309714966
raw(localPlayer).props.AccountAge = 400
raw(localPlayer).props.LocaleId = "ru-ru"
localPlayer.Parent = Players
local playerGui = Inst.new("PlayerGui")
raw(playerGui).props.Name = "PlayerGui"
playerGui.Parent = localPlayer
local playerScripts = Inst.new("Folder")
raw(playerScripts).props.Name = "PlayerScripts"
playerScripts.Parent = localPlayer
raw(Players).props.LocalPlayer = localPlayer
raw(Players).props.MaxPlayers = 30
raw(localPlayer).magic = function(_self, key)
	return function()
		return nil
	end
end
methods.GetPlayers = function(self)
	if self == Players then
		return { localPlayer }
	end
	return {}
end
methods.GetPlayerByUserId = function(_self, id)
	if id == localPlayer.UserId then
		return localPlayer
	end
	return nil
end
methods.GetUserThumbnailAsync = function(_self, userId)
	return "rbxthumb://type=AvatarHeadShot&id=" .. tostring(userId) .. "&w=150&h=150", true
end
methods.GetFriendsOnline = function()
	return {}
end
methods.GetNameFromUserIdAsync = function()
	return "Friend"
end
methods.IsFriendsWith = function()
	return false
end
methods.GetRankInGroup = function()
	return 0
end
methods.Kick = function() end
methods.GetMouse = function()
	return Sandbox.magic("Mouse")
end
Sandbox.playerGui = playerGui
Sandbox.localPlayer = localPlayer

local RunService = service("RunService")
raw(RunService).events.RenderStepped = Signal.new()
raw(RunService).events.Heartbeat = Signal.new()
raw(RunService).events.Stepped = Signal.new()
raw(RunService).events.PreRender = raw(RunService).events.RenderStepped
raw(RunService).events.PostSimulation = raw(RunService).events.Heartbeat
EVENTS.RenderStepped = true
EVENTS.Heartbeat = true
EVENTS.Stepped = true
EVENTS.PreRender = true
EVENTS.PostSimulation = true
methods.IsClient = function()
	return true
end
methods.IsServer = function()
	return false
end
methods.IsStudio = function()
	return false
end
methods.IsRunning = function()
	return true
end
methods.BindToRenderStep = function(_self, _name, _priority, fn)
	RunService.RenderStepped:Connect(fn)
end
methods.UnbindFromRenderStep = function() end

-- TweenService: a tween jumps to its goal when it finishes (after its delay and time, in
-- virtual time); preview screenshots are taken after the intro, so they show the rest state.
local TweenService = service("TweenService")
local tweenMeta = {}
tweenMeta.__index = tweenMeta
function tweenMeta:Play()
	local info = self.info
	local delay = (info and info.DelayTime) or 0
	local time = (info and info.Time) or 1
	local repeats = (info and info.RepeatCount) or 0
	local reverses = info and info.Reverses
	self.PlaybackState = Enum.PlaybackState.Playing
	local id = {}
	self.playId = id
	if repeats ~= 0 then
		-- looping tweens (pulses, bobbing): stay at the start state, like a still frame
		return
	end
	task.delay(delay + time, function()
		if self.playId ~= id then
			return
		end
		if not reverses then
			for k, v in self.goal do
				self.instance[k] = v
			end
		end
		self.PlaybackState = Enum.PlaybackState.Completed
		self.Completed:Fire(Enum.PlaybackState.Completed)
	end)
end
function tweenMeta:Cancel()
	self.playId = nil
	self.PlaybackState = Enum.PlaybackState.Cancelled
end
function tweenMeta:Pause()
	self.playId = nil
end
function tweenMeta:Destroy()
	self.playId = nil
end
methods.Create = function(self, instance, info, goal)
	if self == TweenService then
		return setmetatable({ instance = instance, info = info, goal = goal, Completed = Signal.new() }, tweenMeta)
	end
	return nil
end
methods.GetValue = function(_self, alpha)
	return alpha
end

local UserInputService = service("UserInputService")
raw(UserInputService).props.TouchEnabled = false
raw(UserInputService).props.KeyboardEnabled = true
raw(UserInputService).props.MouseEnabled = true
raw(UserInputService).props.GamepadEnabled = false
raw(UserInputService).props.MouseBehavior = Enum.MouseBehavior.Default
raw(UserInputService).props.MouseIconEnabled = true
for _, ev in
	{
		"InputBegan",
		"InputChanged",
		"InputEnded",
		"TouchStarted",
		"TouchMoved",
		"TouchEnded",
		"TouchTap",
		"TouchPinch",
		"LastInputTypeChanged",
		"JumpRequest",
		"WindowFocused",
		"WindowFocusReleased",
		"TouchTapInWorld",
		"TouchLongPress",
		"TouchPan",
		"TouchRotate",
		"TouchSwipe",
		"PointerAction",
		"TextBoxFocused",
		"TextBoxFocusReleased",
		"GamepadConnected",
		"GamepadDisconnected",
	}
do
	EVENTS[ev] = true
end
methods.GetMouseLocation = function()
	return Vector2.new(0, 0)
end
methods.IsKeyDown = function()
	return false
end
methods.IsMouseButtonPressed = function()
	return false
end
methods.GetLastInputType = function()
	return Enum.UserInputType.MouseMovement
end
methods.GetMouseDelta = function()
	return Vector2.new(0, 0)
end
methods.GetKeysPressed = function()
	return {}
end
methods.GetFocusedTextBox = function()
	return nil
end
methods.GetConnectedGamepads = function()
	return {}
end

local GuiService = service("GuiService")
raw(GuiService).props.MenuIsOpen = false
raw(GuiService).props.TopbarInset = Rect.new(0, 0, Sandbox.viewport.X, 58)
methods.GetGuiInset = function()
	return Vector2.new(0, 58), Vector2.new(0, 0)
end
methods.IsTenFootInterface = function()
	return false
end
EVENTS.MenuOpened = true
EVENTS.MenuClosed = true

local ContentProvider = service("ContentProvider")
methods.PreloadAsync = function(_self, list, callback)
	if callback then
		for _, item in list do
			callback(if type(item) == "string" then item else "rbxassetid://0", Enum.AssetFetchStatus.Success)
		end
	end
end

local TextService = service("TextService")
methods.GetTextSize = function(_self, text, size)
	return Vector2.new(#tostring(text) * size * 0.55, size)
end
methods.GetTextBoundsAsync = function(_self, params)
	return Vector2.new(#tostring(params.Text) * (params.Size or 14) * 0.55, params.Size or 14)
end

for _, name in
	{
		"MarketplaceService",
		"SocialService",
		"GroupService",
		"StarterGui",
		"Debris",
		"HttpService",
		"CollectionService",
		"LocalizationService",
		"PolicyService",
		"AdService",
		"TeleportService",
		"ScriptContext",
		"AnalyticsService",
		"VRService",
		"HapticService",
		"PathfindingService",
		"ProximityPromptService",
		"Chat",
		"TextChatService",
		"VoiceChatService",
		"Teams",
		"MessagingService",
		"BadgeService",
		"AvatarEditorService",
		"ExperienceService",
		"KeyframeSequenceProvider",
		"SoundService2",
		"StarterPack",
		"ContextActionService",
		"GamePassService",
		"AssetService",
		"PhysicsService",
		"MemoryStoreService",
		"DataStoreService",
		"Stats",
		"LogService",
	}
do
	local s = service(name)
	raw(s).magic = function(_self, key)
		if EVENTS[key] or string.find(key, "Changed$") or string.find(key, "^Prompt") or string.find(key, "^On") then
			local r = raw(s)
			local sig = r.events[key]
			if not sig then
				sig = Signal.new()
				r.events[key] = sig
			end
			return sig
		end
		return function()
			return nil
		end
	end
end
methods.JSONEncode = function(_self, value)
	return require("@lune/serde").encode("json", value)
end
methods.JSONDecode = function(_self, text)
	return require("@lune/serde").decode("json", text)
end
methods.GenerateGUID = function()
	return "00000000-0000-0000-0000-000000000000"
end
methods.AddItem = function(_self, item, life)
	task.delay(life or 10, function()
		item:Destroy()
	end)
end
methods.GetPolicyInfoForPlayerAsync = function()
	return { AreAdsAllowed = false, ArePaidRandomItemsRestricted = false, AllowedExternalLinkReferences = {} }
end
methods.GetTranslatorForPlayerAsync = function()
	return nil
end
methods.SetCoreGuiEnabled = function() end
methods.SetCore = function() end
methods.GetCore = function()
	return nil
end
methods.GetProductInfo = function()
	return { PriceInRobux = 99, Name = "Product" }
end
methods.GetTagged = function()
	return {}
end
methods.GetInstanceAddedSignal = function()
	return Signal.new()
end
methods.GetInstanceRemovedSignal = function()
	return Signal.new()
end
methods.CanSendGameInviteAsync = function()
	return false
end
methods.GetServerTimeNow = function()
	return 1797000000 + now
end
methods.GetService = function(self, name)
	if self == game then
		return services[name] or service(name)
	end
	return nil
end
methods.FindService = methods.GetService
methods.BulkMoveTo = function(_self, parts, cframes)
	for i, part in parts do
		part.CFrame = cframes[i]
	end
end
methods.BindToClose = function() end

-- Source tree (the Rojo project) ---------------------------------------------------------------

local moduleSource: { [any]: string } = {}
local moduleCache: { [any]: any } = {}
local loading: { [any]: boolean } = {}

local function makeScript(path: string, className: string, name: string)
	local s = Inst.new(className)
	raw(s).props.Name = name
	moduleSource[s] = path
	return s
end

-- Mirrors a folder into Instances the way Rojo does (init files, .client/.server suffixes).
local function mount(dir: string, parent, name: string)
	local folder
	if fs.isFile(dir .. "/init.luau") then
		folder = makeScript(dir .. "/init.luau", "ModuleScript", name)
	else
		folder = Inst.new("Folder")
		raw(folder).props.Name = name
	end
	folder.Parent = parent
	for _, entry in fs.readDir(dir) do
		local path = dir .. "/" .. entry
		if fs.isDir(path) then
			mount(path, folder, entry)
		elseif string.sub(entry, -5) == ".luau" and entry ~= "init.luau" then
			local base = string.sub(entry, 1, -6)
			local className = "ModuleScript"
			if string.sub(base, -7) == ".client" then
				base = string.sub(base, 1, -8)
				className = "LocalScript"
			elseif string.sub(base, -7) == ".server" then
				base = string.sub(base, 1, -8)
				className = "Script"
			end
			local s = makeScript(path, className, base)
			s.Parent = folder
		end
	end
	return folder
end

function Sandbox.mountProject(root: string)
	mount(root .. "/src/shared", ReplicatedStorage, "Shared")
	local sps = Inst.new("Folder")
	raw(sps).props.Name = "StarterPlayerScripts"
	sps.Parent = StarterPlayer
	-- the client runs from PlayerScripts
	mount(root .. "/src/client/common", playerScripts, "Common")
	mount(root .. "/src/client/arena", playerScripts, "Arena")
end

-- The server's modules too (stage 8p: the matchmaker's tests), under ServerScriptService.Arena.
function Sandbox.mountServer(root: string)
	local sss = services.ServerScriptService or service("ServerScriptService")
	mount(root .. "/src/server/arena", sss, "Arena")
end

-- Environment --------------------------------------------------------------------------------

local env = {}
Sandbox.env = env

local realTypeof = typeof
local function sandboxTypeof(value)
	if isInstance(value) then
		return "Instance"
	end
	if type(value) == "table" and getmetatable(value) == magicMeta then
		return "Instance"
	end
	if type(value) == "table" and getmetatable(value) == tweenMeta then
		return "Instance"
	end
	return realTypeof(value)
end

local function sandboxRequire(target)
	if type(target) == "string" then
		return require(target)
	end
	if not isInstance(target) then
		error("require of " .. tostring(target))
	end
	local cached = moduleCache[target]
	if cached ~= nil then
		return cached
	end
	local path = moduleSource[target]
	if not path then
		error("no source for " .. methods.GetFullName(target))
	end
	if loading[target] then
		error("circular require " .. path)
	end
	loading[target] = true
	local result = Sandbox.run(target, path)
	loading[target] = nil
	moduleCache[target] = result
	return result
end

local TweenInfo = {}
function TweenInfo.new(time, style, direction, repeatCount, reverses, delayTime)
	return {
		Time = time or 1,
		EasingStyle = style or Enum.EasingStyle.Quad,
		EasingDirection = direction or Enum.EasingDirection.Out,
		RepeatCount = repeatCount or 0,
		Reverses = reverses or false,
		DelayTime = delayTime or 0,
	}
end

local InstanceLib = {
	new = function(className, parent)
		return Inst.new(className, parent)
	end,
	fromExisting = function(other)
		return methods.Clone(other)
	end,
}

local osLib = table.clone(os)
osLib.clock = function()
	return now
end
osLib.time = function()
	return 1797000000 + math.floor(now) -- a fixed date (mid December 2026) for stable previews
end

for k, v in
	{
		game = game,
		workspace = Workspace,
		Workspace = Workspace,
		Instance = InstanceLib,
		UDim = UDim,
		UDim2 = UDim2,
		Vector2 = Vector2,
		Vector3 = Vector3,
		Vector2int16 = roblox.Vector2int16,
		Vector3int16 = roblox.Vector3int16,
		CFrame = CFrame,
		Color3 = Color3,
		ColorSequence = ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Rect = Rect,
		Font = Font,
		Enum = Enum,
		BrickColor = roblox.BrickColor,
		PhysicalProperties = roblox.PhysicalProperties,
		Region3 = roblox.Region3,
		Ray = roblox.Ray,
		Axes = roblox.Axes,
		Faces = roblox.Faces,
		TweenInfo = TweenInfo,
		Random = {
			new = function(seed)
				local state = seed or 12345
				local function nextFloat()
					state = (state * 1103515245 + 12345) % 2147483648
					return state / 2147483648
				end
				return {
					NextNumber = function(_self, a, b)
						a = a or 0
						b = b or 1
						return a + (b - a) * nextFloat()
					end,
					NextInteger = function(_self, a, b)
						return a + math.floor((b - a + 1) * nextFloat())
					end,
					NextUnitVector = function()
						return Vector3.new(0, 1, 0)
					end,
					Shuffle = function() end,
				}
			end,
		},
		RaycastParams = {
			new = function()
				return {}
			end,
		},
		OverlapParams = {
			new = function()
				return {}
			end,
		},
		DateTime = {
			now = function()
				return { UnixTimestamp = osLib.time(), UnixTimestampMillis = osLib.time() * 1000 }
			end,
			fromUnixTimestamp = function(t)
				return { UnixTimestamp = t }
			end,
		},
		task = task,
		wait = task.wait,
		delay = task.delay,
		spawn = task.spawn,
		tick = function()
			return osLib.time() + now % 1
		end,
		time = function()
			return now
		end,
		elapsedTime = function()
			return now
		end,
		os = osLib,
		typeof = sandboxTypeof,
		require = sandboxRequire,
		__srequire = sandboxRequire,
		warn = function(...)
			local parts = {}
			for i = 1, select("#", ...) do
				table.insert(parts, tostring((select(i, ...))))
			end
			Sandbox.warn(table.concat(parts, " "))
		end,
		print = function() end,
		settings = function()
			return Sandbox.magic("settings")
		end,
		UserSettings = function()
			return Sandbox.magic("UserSettings")
		end,
		shared = {},
		_G = {},
		utf8 = utf8,
		bit32 = bit32,
		buffer = buffer,
		vector = vector,
		debug = debug,
		math = math,
		string = string,
		table = table,
		coroutine = coroutine,
		pcall = pcall,
		xpcall = xpcall,
		error = error,
		assert = assert,
		select = select,
		type = type,
		tostring = tostring,
		tonumber = tonumber,
		pairs = pairs,
		ipairs = ipairs,
		next = next,
		rawget = rawget,
		rawset = rawset,
		rawequal = rawequal,
		rawlen = rawlen,
		setmetatable = setmetatable,
		getmetatable = getmetatable,
		unpack = table.unpack,
		gcinfo = function()
			return 0
		end,
		newproxy = newproxy,
	}
do
	env[k] = v
end

-- Runs a script's source with `script` bound to its Instance.
function Sandbox.run(scriptInstance, path: string)
	local source = fs.readFile(path)
	-- lune answers `require` itself in loaded chunks: route it to the sandbox's
	source = string.gsub(source, "%f[%w_]require%(", "__srequire(")
	local dir = string.match(path, "^(.*)/[^/]+$") or "."
	local function scriptRequire(target)
		if type(target) == "string" and (string.sub(target, 1, 2) == "./" or string.sub(target, 1, 3) == "../") then
			return Sandbox.requirePath(dir .. "/" .. target)
		end
		return sandboxRequire(target)
	end
	local scriptEnv = setmetatable({ script = scriptInstance, __srequire = scriptRequire }, { __index = env })
	local chunk =
		luau.load(source, { debugName = path, environment = scriptEnv, injectGlobals = false, codegenEnabled = false })
	return chunk()
end

-- A string require ("./Achievements"): the same module as its Instance, if mounted.
local byPath: { [string]: any } = {}
local function normalize(path: string): string
	local parts = {}
	for part in string.gmatch(path, "[^/]+") do
		if part == ".." then
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return (if string.sub(path, 1, 1) == "/" then "/" else "") .. table.concat(parts, "/")
end
function Sandbox.requirePath(path: string)
	path = normalize(path)
	if not string.find(path, "%.luau$") then
		if fs.isFile(path .. ".luau") then
			path ..= ".luau"
		elseif fs.isFile(path .. "/init.luau") then
			path ..= "/init.luau"
		end
	end
	for inst, p in moduleSource do
		if normalize(p) == path then
			return sandboxRequire(inst)
		end
	end
	if byPath[path] == nil then
		byPath[path] = Sandbox.run(nil, path)
	end
	return byPath[path]
end

function Sandbox.find(path: string)
	-- "Arena.MenuScreen" under PlayerScripts, "Shared.Catalog" under ReplicatedStorage,
	-- "Server.Arena.Matchmaker" under ServerScriptService
	local node = if string.sub(path, 1, 7) == "Shared." then ReplicatedStorage else playerScripts
	if string.sub(path, 1, 7) == "Server." then
		node = services.ServerScriptService
		path = string.sub(path, 8)
	end
	for part in string.gmatch(path, "[^%.]+") do
		node = methods.FindFirstChild(node, part)
		if not node then
			error("no " .. path)
		end
	end
	return node
end

function Sandbox.require(path: string)
	return sandboxRequire(Sandbox.find(path))
end

-- Layout -------------------------------------------------------------------------------------

Sandbox.layoutDirty = true

local function udim(u, size: number, k: number): number
	return u.Scale * size + u.Offset * k
end

local function childrenOf(node)
	return raw(node).children
end

local function findClass(node, className: string)
	for _, c in raw(node).children do
		if raw(c).className == className then
			return c
		end
	end
	return nil
end

local function prop(node, key)
	return node[key]
end

local function guiChildren(node)
	local out = {}
	for _, c in raw(node).children do
		if isA(raw(c).className, "GuiObject") then
			table.insert(out, c)
		end
	end
	return out
end

local function sortedForLayout(list, sortOrder)
	local items = {}
	for i, c in list do
		if prop(c, "Visible") then
			table.insert(items, { node = c, i = i })
		end
	end
	table.sort(items, function(a, b)
		if sortOrder == Enum.SortOrder.Name then
			local an, bn = raw(a.node).props.Name, raw(b.node).props.Name
			if an ~= bn then
				return an < bn
			end
			return a.i < b.i
		end
		local ao, bo = prop(a.node, "LayoutOrder"), prop(b.node, "LayoutOrder")
		if ao ~= bo then
			return ao < bo
		end
		return a.i < b.i
	end)
	local out = {}
	for _, item in items do
		table.insert(out, item.node)
	end
	return out
end

-- Size of a GuiObject inside a parent box of `pw` x `ph`, before AutomaticSize.
local function baseSize(node, pw: number, ph: number, k: number): (number, number)
	local size = prop(node, "Size")
	local sc = prop(node, "SizeConstraint")
	local rw, rh = pw, ph
	if sc == Enum.SizeConstraint.RelativeXX then
		rh = pw
	elseif sc == Enum.SizeConstraint.RelativeYY then
		rw = ph
	end
	local w = udim(size.X, rw, k)
	local h = udim(size.Y, rh, k)
	local aspect = findClass(node, "UIAspectRatioConstraint")
	if aspect then
		local ratio = prop(aspect, "AspectRatio")
		if ratio > 0 then
			local atype = prop(aspect, "AspectType")
			local dom = prop(aspect, "DominantAxis")
			if atype == Enum.AspectType.ScaleWithParentSize then
				if dom == Enum.DominantAxis.Width then
					h = w / ratio
				else
					w = h * ratio
				end
			else
				-- fit within the box
				if w / math.max(h, 1e-6) > ratio then
					w = h * ratio
				else
					h = w / ratio
				end
			end
		end
	end
	local limit = findClass(node, "UISizeConstraint")
	if limit then
		local minS, maxS = prop(limit, "MinSize"), prop(limit, "MaxSize")
		w = math.clamp(w, minS.X * k, math.max(minS.X * k, maxS.X * k))
		h = math.clamp(h, minS.Y * k, math.max(minS.Y * k, maxS.Y * k))
	end
	return w, h
end

local function textAuto(node, w: number, h: number, k: number): (number, number)
	local auto = prop(node, "AutomaticSize")
	if auto == Enum.AutomaticSize.None then
		return w, h
	end
	local className = raw(node).className
	if className == "TextLabel" or className == "TextButton" or className == "TextBox" then
		local size = prop(node, "TextSize") * k
		local text = tostring(prop(node, "Text") or "")
		local tw = utf8.len(text) or #text
		local width = tw * size * 0.56
		local lines = 1
		if auto ~= Enum.AutomaticSize.X and prop(node, "TextWrapped") and w > 0 then
			lines = math.max(1, math.ceil(width / w))
			width = math.min(width, w)
		end
		if auto == Enum.AutomaticSize.X or auto == Enum.AutomaticSize.XY then
			w = math.max(w, width)
		end
		if auto == Enum.AutomaticSize.Y or auto == Enum.AutomaticSize.XY then
			h = math.max(h, lines * size * 1.15)
		end
	end
	return w, h
end

local layoutSolve

local function placeChild(child, cx: number, cy: number, cw: number, ch: number, k: number, x: number?, y: number?)
	local w, h = baseSize(child, cw, ch, k)
	w, h = textAuto(child, w, h, k)
	local px, py
	if x then
		px, py = x, y
	else
		local pos = prop(child, "Position")
		local anchor = prop(child, "AnchorPoint")
		px = cx + udim(pos.X, cw, k) - anchor.X * w
		py = cy + udim(pos.Y, ch, k) - anchor.Y * h
	end
	layoutSolve(child, px, py, w, h, k)
end

layoutSolve = function(node, x: number, y: number, w: number, h: number, k: number)
	local r = raw(node)
	-- UIScale grows the element around its anchor point, and all inside it
	local scale = findClass(node, "UIScale")
	if scale and isA(r.className, "GuiObject") then
		local s = prop(scale, "Scale")
		local anchor = prop(node, "AnchorPoint")
		local ax, ay = x + anchor.X * w, y + anchor.Y * h
		w, h = w * s, h * s
		x, y = ax - anchor.X * w, ay - anchor.Y * h
		k = k * s
	end
	r.rect = { x = x, y = y, w = w, h = h, k = k }
	-- the content box: padding applies to children
	local pad = findClass(node, "UIPadding")
	local cx, cy, cw, ch = x, y, w, h
	if pad then
		local l = udim(prop(pad, "PaddingLeft"), w, k)
		local rr = udim(prop(pad, "PaddingRight"), w, k)
		local t = udim(prop(pad, "PaddingTop"), h, k)
		local b = udim(prop(pad, "PaddingBottom"), h, k)
		cx, cy, cw, ch = x + l, y + t, math.max(0, w - l - rr), math.max(0, h - t - b)
	end
	-- a scrolling frame lays its children out on its canvas
	if r.className == "ScrollingFrame" then
		local canvas = prop(node, "CanvasSize")
		local canvasW = udim(canvas.X, w, k)
		local canvasH = udim(canvas.Y, h, k)
		local pos = prop(node, "CanvasPosition")
		-- Roblox keeps the position within the canvas, in the scaled units of the screen
		local px = math.clamp(pos.X * k, 0, math.max(0, canvasW - cw))
		local py = math.clamp(pos.Y * k, 0, math.max(0, canvasH - ch))
		cx, cy = cx - px, cy - py
		local auto = prop(node, "AutomaticCanvasSize")
		cw = math.max(cw, canvasW)
		ch = math.max(ch, canvasH)
		if auto ~= Enum.AutomaticSize.None then
			-- first pass to learn the content extent
			r.canvasAuto = true
		end
	end
	local kids = guiChildren(node)
	local list = findClass(node, "UIListLayout")
	local grid = findClass(node, "UIGridLayout")
	if list then
		local items = sortedForLayout(kids, prop(list, "SortOrder"))
		local horizontal = prop(list, "FillDirection") == Enum.FillDirection.Horizontal
		local gap = udim(prop(list, "Padding"), if horizontal then cw else ch, k)
		local sizes = {}
		local total = 0
		for i, c in items do
			local cw2, ch2 = baseSize(c, cw, ch, k)
			cw2, ch2 = textAuto(c, cw2, ch2, k)
			sizes[i] = { cw2, ch2 }
			total += if horizontal then cw2 else ch2
		end
		total += math.max(0, #items - 1) * gap
		local ha, va = prop(list, "HorizontalAlignment"), prop(list, "VerticalAlignment")
		local cursor
		if horizontal then
			cursor = cx
			if ha == Enum.HorizontalAlignment.Center then
				cursor = cx + (cw - total) / 2
			elseif ha == Enum.HorizontalAlignment.Right then
				cursor = cx + cw - total
			end
		else
			cursor = cy
			if va == Enum.VerticalAlignment.Center then
				cursor = cy + (ch - total) / 2
			elseif va == Enum.VerticalAlignment.Bottom then
				cursor = cy + ch - total
			end
		end
		for i, c in items do
			local sw, sh = sizes[i][1], sizes[i][2]
			local px, py
			if horizontal then
				px = cursor
				py = cy
				if va == Enum.VerticalAlignment.Center then
					py = cy + (ch - sh) / 2
				elseif va == Enum.VerticalAlignment.Bottom then
					py = cy + ch - sh
				end
				cursor += sw + gap
			else
				py = cursor
				px = cx
				if ha == Enum.HorizontalAlignment.Center then
					px = cx + (cw - sw) / 2
				elseif ha == Enum.HorizontalAlignment.Right then
					px = cx + cw - sw
				end
				cursor += sh + gap
			end
			layoutSolve(c, px, py, sw, sh, k)
		end
		r.contentExtent = if horizontal then { total, ch } else { cw, total }
	elseif grid then
		local items = sortedForLayout(kids, prop(grid, "SortOrder"))
		local cell = prop(grid, "CellSize")
		local cpad = prop(grid, "CellPadding")
		local cellW, cellH = udim(cell.X, cw, k), udim(cell.Y, ch, k)
		local padW, padH = udim(cpad.X, cw, k), udim(cpad.Y, ch, k)
		local horizontal = prop(grid, "FillDirection") == Enum.FillDirection.Horizontal
		local perLine
		if horizontal then
			perLine = math.max(1, math.floor((cw + padW) / math.max(1, cellW + padW)))
		else
			perLine = math.max(1, math.floor((ch + padH) / math.max(1, cellH + padH)))
		end
		local maxCells = prop(grid, "FillDirectionMaxCells")
		if maxCells > 0 then
			perLine = math.min(perLine, maxCells)
		end
		local lines = math.ceil(#items / perLine)
		local usedW = if horizontal
			then math.min(#items, perLine) * (cellW + padW) - padW
			else lines * (cellW + padW) - padW
		local usedH = if horizontal
			then lines * (cellH + padH) - padH
			else math.min(#items, perLine) * (cellH + padH) - padH
		local ox, oy = cx, cy
		local ha, va = prop(grid, "HorizontalAlignment"), prop(grid, "VerticalAlignment")
		if ha == Enum.HorizontalAlignment.Center then
			ox = cx + (cw - usedW) / 2
		elseif ha == Enum.HorizontalAlignment.Right then
			ox = cx + cw - usedW
		end
		if va == Enum.VerticalAlignment.Center then
			oy = cy + (ch - usedH) / 2
		elseif va == Enum.VerticalAlignment.Bottom then
			oy = cy + ch - usedH
		end
		for i, c in items do
			local idx = i - 1
			local col, row
			if horizontal then
				col, row = idx % perLine, idx // perLine
			else
				row, col = idx % perLine, idx // perLine
			end
			layoutSolve(c, ox + col * (cellW + padW), oy + row * (cellH + padH), cellW, cellH, k)
		end
		r.contentExtent = { usedW, usedH }
		for _, c in kids do
			if not prop(c, "Visible") then
				raw(c).rect = nil
			end
		end
	else
		for _, c in kids do
			placeChild(c, cx, cy, cw, ch, k)
		end
	end
	-- automatic size from children (frames)
	local auto = if isA(r.className, "GuiObject") then prop(node, "AutomaticSize") else nil
	if auto and auto ~= Enum.AutomaticSize.None and not string.find(r.className, "^Text") then
		local maxX, maxY = 0, 0
		for _, c in kids do
			local cr = raw(c).rect
			if cr and prop(c, "Visible") then
				maxX = math.max(maxX, cr.x + cr.w - cx)
				maxY = math.max(maxY, cr.y + cr.h - cy)
			end
		end
		local nw, nh = w, h
		local padW, padH = w - cw, h - ch
		if auto == Enum.AutomaticSize.X or auto == Enum.AutomaticSize.XY then
			nw = math.max(w, maxX + padW)
		end
		if auto == Enum.AutomaticSize.Y or auto == Enum.AutomaticSize.XY then
			nh = math.max(h, maxY + padH)
		end
		if nw ~= w or nh ~= h then
			r.rect.w, r.rect.h = nw, nh
		end
	end
	if r.className == "ScrollingFrame" and r.canvasAuto then
		local maxY, maxX = 0, 0
		for _, c in kids do
			local cr = raw(c).rect
			if cr and prop(c, "Visible") then
				maxX = math.max(maxX, cr.x + cr.w - x)
				maxY = math.max(maxY, cr.y + cr.h - y)
			end
		end
		r.canvasExtent = { maxX, maxY }
	end
	-- 3D children and non-gui children have no rect; nested ScreenGuis are not laid out
end

function Sandbox.layout()
	if not Sandbox.layoutDirty or Sandbox.inLayout then
		return
	end
	Sandbox.inLayout = true
	Sandbox.layoutDirty = false
	local vw, vh = Sandbox.viewport.X, Sandbox.viewport.Y
	for _, gui in raw(playerGui).children do
		if isA(raw(gui).className, "LayerCollector") and raw(gui).className == "ScreenGui" then
			local inset = if prop(gui, "IgnoreGuiInset") then 0 else Sandbox.topInset
			local r = raw(gui)
			r.rect = { x = 0, y = inset, w = vw, h = vh - inset, k = 1 }
			for _, c in guiChildren(gui) do
				placeChild(c, 0, inset, vw, vh - inset, 1)
			end
		end
	end
	Sandbox.inLayout = false
end
Sandbox.topInset = if Sandbox.viewport.Y < 600 then 36 else 58

-- PlayerGui:GetGuiObjectsAtPosition: the shown objects whose box holds the point, the topmost
-- first (screens by DisplayOrder, siblings by ZIndex then order, children over parents).
methods.GetGuiObjectsAtPosition = function(self, x: number, y: number)
	Sandbox.layout()
	local drawn = {}
	local function walk(node)
		if not prop(node, "Visible") then
			return
		end
		local rect = raw(node).rect
		if rect and x >= rect.x and x < rect.x + rect.w and y >= rect.y and y < rect.y + rect.h then
			table.insert(drawn, node)
		end
		local kids = {}
		for i, c in guiChildren(node) do
			table.insert(kids, { node = c, i = i })
		end
		table.sort(kids, function(a, b)
			local za, zb = prop(a.node, "ZIndex") or 1, prop(b.node, "ZIndex") or 1
			if za ~= zb then
				return za < zb
			end
			return a.i < b.i
		end)
		for _, item in kids do
			walk(item.node)
		end
	end
	local guis = {}
	for _, gui in raw(self).children do
		if raw(gui).className == "ScreenGui" and prop(gui, "Enabled") ~= false then
			table.insert(guis, gui)
		end
	end
	table.sort(guis, function(a, b)
		return (prop(a, "DisplayOrder") or 0) < (prop(b, "DisplayOrder") or 0)
	end)
	for _, gui in guis do
		for _, c in guiChildren(gui) do
			walk(c)
		end
	end
	local out = {}
	for i = #drawn, 1, -1 do
		table.insert(out, drawn[i])
	end
	return out
end

return Sandbox
