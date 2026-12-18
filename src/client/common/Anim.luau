--!nonstrict
-- Interface motion (stage 8h): buttons that swell under the pointer and dip when pressed,
-- elements sliding in, pop-ups, pulses, a shine sweeping over the main button, spinning
-- hourglasses, rising embers and confetti. All on TweenService; nothing here changes what a
-- screen shows, only how it arrives. The size effects use their own UIScale named AnimScale,
-- so they multiply with any scale a screen already has.

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local Sfx = require(script.Parent:WaitForChild("Sfx"))

local Anim = {}

local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

function Anim.tween(
	object: Instance,
	seconds: number,
	props: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?,
	delay: number?
): Tween
	local tween = TweenService:Create(
		object,
		TweenInfo.new(
			seconds,
			style or Enum.EasingStyle.Quad,
			direction or Enum.EasingDirection.Out,
			0,
			false,
			delay or 0
		),
		props
	)
	tween:Play()
	return tween
end

-- The element's own UIScale for motion (made once).
function Anim.scaleOf(gui: GuiObject): UIScale
	local scale = gui:FindFirstChild("AnimScale")
	if scale and scale:IsA("UIScale") then
		return scale
	end
	local made = Instance.new("UIScale")
	made.Name = "AnimScale"
	made.Parent = gui
	return made
end

-- Size effects meet on one UIScale: hover x bump x pulse, worked out each frame for the
-- elements that move, so a pulse survives the pointer passing over it.
type Driven = { scale: UIScale, hover: NumberValue, bump: NumberValue, pulse: { amount: number, period: number }? }
-- Held strongly (a weak key can lose an instance that is still on screen) and let go when
-- the element is destroyed.
local driven: { [GuiObject]: Driven } = {}

local function drive(gui: GuiObject): Driven
	local d = driven[gui]
	if d then
		return d
	end
	local hover = Instance.new("NumberValue")
	hover.Value = 1
	local bump = Instance.new("NumberValue")
	bump.Value = 1
	d = { scale = Anim.scaleOf(gui), hover = hover, bump = bump, pulse = nil }
	driven[gui] = d
	gui.Destroying:Connect(function()
		driven[gui] = nil
		hover:Destroy()
		bump:Destroy()
	end)
	return d
end

RunService.RenderStepped:Connect(function()
	local t = os.clock()
	for gui, d in driven do
		if not gui.Visible then
			continue
		end
		local p = 1
		local pulse = d.pulse
		if pulse then
			p = 1 + pulse.amount * (0.5 - 0.5 * math.cos(2 * math.pi * t / pulse.period))
		end
		local v = d.hover.Value * d.bump.Value * p
		if math.abs(d.scale.Scale - v) > 1e-4 then
			d.scale.Scale = v
		end
	end
end)

-- A button swells a little under the pointer and dips when pressed.
function Anim.hover(button: GuiButton, amount: number?)
	if button:GetAttribute("AnimHover") then
		return
	end
	button:SetAttribute("AnimHover", true)
	local grow = amount or 0.04
	local d = drive(button)
	local over = false
	local function to(value: number, info: TweenInfo?)
		TweenService:Create(d.hover, info or QUICK, { Value = value }):Play()
	end
	button.MouseEnter:Connect(function()
		over = true
		to(1 + grow)
	end)
	button.MouseLeave:Connect(function()
		over = false
		to(1)
	end)
	button.MouseButton1Down:Connect(function()
		to(1 - grow)
	end)
	button.MouseButton1Up:Connect(function()
		to(if over then 1 + grow else 1)
	end)
	-- phones have no hover: a tap still dips and springs back
	button.Activated:Connect(function()
		d.hover.Value = 1 - grow
		to(if over then 1 + grow else 1, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out))
	end)
end

-- Where an element rests; slides start from here plus an offset.
local bases: { [GuiObject]: UDim2 } = setmetatable({}, { __mode = "k" }) :: any

function Anim.slideIn(gui: GuiObject, offset: Vector2, delay: number?, seconds: number?)
	local base = bases[gui] or gui.Position
	bases[gui] = base
	gui.Position = base + UDim2.fromOffset(offset.X, offset.Y)
	Anim.tween(gui, seconds or 0.45, { Position = base }, Enum.EasingStyle.Quart, Enum.EasingDirection.Out, delay)
end

-- Grows from small with a little overshoot.
function Anim.popIn(gui: GuiObject, delay: number?, from: number?)
	local d = drive(gui)
	d.bump.Value = from or 0.6
	Anim.tween(d.bump, 0.4, { Value = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out, delay)
end

-- A short swell, for a number that just went up or a slot that just filled.
function Anim.bump(gui: GuiObject, amount: number?)
	local d = drive(gui)
	d.bump.Value = 1 + (amount or 0.18)
	Anim.tween(d.bump, 0.35, { Value = 1 }, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
end

-- Breathes in and out forever (the main button, a red dot).
function Anim.pulse(gui: GuiObject, amount: number?, period: number?)
	drive(gui).pulse = { amount = amount or 0.04, period = period or 1.6 }
end

-- A band of light that sweeps over a button now and then.
function Anim.shine(button: GuiObject, period: number?, corner: number?)
	local band = Instance.new("Frame")
	band.Name = "Shine"
	band.BackgroundColor3 = Color3.new(1, 1, 1)
	band.BackgroundTransparency = 0
	band.BorderSizePixel = 0
	band.AnchorPoint = Vector2.new(0.5, 0.5)
	band.Position = UDim2.fromScale(0.5, 0.5)
	band.Size = UDim2.new(1, -14, 1, -14)
	band.ZIndex = 2
	band.Active = false
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0, corner or 14)
	round.Parent = band
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 20
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.42, 1),
		NumberSequenceKeypoint.new(0.5, 0.55),
		NumberSequenceKeypoint.new(0.58, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	gradient.Offset = Vector2.new(-1, 0)
	gradient.Parent = band
	band.Parent = button
	local tween = TweenService:Create(
		gradient,
		TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, -1, false, period or 2.4),
		{ Offset = Vector2.new(1, 0) }
	)
	tween:Play()
	return band
end

-- Turns round and round (an hourglass), with a pause on each half turn.
function Anim.spin(gui: GuiObject, period: number?)
	gui.Rotation = 0
	local tween = TweenService:Create(
		gui,
		TweenInfo.new(
			(period or 1.4) * 0.35,
			Enum.EasingStyle.Back,
			Enum.EasingDirection.InOut,
			-1,
			false,
			(period or 1.4) * 0.65
		),
		{ Rotation = 180 }
	)
	tween:Play()
	return tween
end

-- A field of embers rising from the bottom of `parent` while `alive()` says so.
function Anim.embers(parent: GuiObject, alive: () -> boolean, maxCount: number?)
	local count = 0
	local limit = maxCount or 36
	local random = Random.new()
	local colors = {
		Color3.fromRGB(255, 196, 92),
		Color3.fromRGB(255, 150, 60),
		Color3.fromRGB(255, 228, 160),
	}
	task.spawn(function()
		while parent.Parent do
			task.wait(random:NextNumber(0.12, 0.3))
			if alive() and count < limit then
				count += 1
				local size = random:NextInteger(3, 8)
				local ember = Instance.new("Frame")
				ember.Name = "Ember"
				ember.AnchorPoint = Vector2.new(0.5, 0.5)
				ember.BorderSizePixel = 0
				ember.BackgroundColor3 = colors[random:NextInteger(1, #colors)]
				ember.BackgroundTransparency = 0.15
				ember.Size = UDim2.fromOffset(size, size)
				local x = random:NextNumber(0.02, 0.98)
				ember.Position = UDim2.fromScale(x, 1.03)
				local round = Instance.new("UICorner")
				round.CornerRadius = UDim.new(1, 0)
				round.Parent = ember
				ember.Parent = parent
				local life = random:NextNumber(4, 8)
				local drift = random:NextNumber(-0.08, 0.08)
				Anim.tween(ember, life, {
					Position = UDim2.fromScale(x + drift, random:NextNumber(0.15, 0.6)),
				}, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
				Anim.tween(ember, life, { BackgroundTransparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				task.delay(life, function()
					count -= 1
					ember:Destroy()
				end)
			end
		end
	end)
end

-- Confetti falling over `parent` for `seconds` (a win).
function Anim.confetti(parent: GuiObject, seconds: number?, pieces: number?)
	local random = Random.new()
	local colors = {
		Color3.fromRGB(244, 190, 72),
		Color3.fromRGB(70, 120, 230),
		Color3.fromRGB(230, 70, 60),
		Color3.fromRGB(110, 200, 120),
		Color3.fromRGB(250, 238, 214),
	}
	local total = pieces or 70
	local span = seconds or 2.2
	for i = 1, total do
		task.delay(span * (i - 1) / total, function()
			if not parent.Parent then
				return
			end
			local piece = Instance.new("Frame")
			piece.Name = "Confetti"
			piece.BorderSizePixel = 0
			piece.AnchorPoint = Vector2.new(0.5, 0.5)
			piece.BackgroundColor3 = colors[random:NextInteger(1, #colors)]
			piece.Size = UDim2.fromOffset(random:NextInteger(6, 11), random:NextInteger(10, 16))
			local x = random:NextNumber(0.05, 0.95)
			piece.Position = UDim2.fromScale(x, -0.05)
			piece.Rotation = random:NextNumber(0, 360)
			piece.ZIndex = 20
			piece.Parent = parent
			local life = random:NextNumber(1.8, 3)
			Anim.tween(piece, life, {
				Position = UDim2.fromScale(x + random:NextNumber(-0.12, 0.12), 1.05),
				Rotation = piece.Rotation + random:NextNumber(-540, 540),
			}, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
			task.delay(life, function()
				piece:Destroy()
			end)
		end)
	end
end

-- A window arrives: it rises a little into place while the shade behind it darkens.
function Anim.windowIn(panel: GuiObject, shade: GuiObject?, shadeTo: number?)
	Sfx.play("open") -- stage 8z: a soft whoosh as a window arrives
	Anim.slideIn(panel, Vector2.new(0, 36), 0, 0.3)
	if shade then
		local final = shadeTo or 0.5
		shade.BackgroundTransparency = 1
		Anim.tween(shade, 0.25, { BackgroundTransparency = final })
	end
end

-- A number that runs towards its target instead of jumping (Embers, gold).
export type Counter = { set: (target: number) -> string, value: () -> number }
function Anim.counter(): Counter
	local shown: number? = nil
	local last = os.clock()
	local function set(target: number): string
		local now = os.clock()
		local dt = math.min(0.1, now - last)
		last = now
		if shown == nil or math.abs(target - shown) > 1e6 then
			shown = target
		else
			local s = shown :: number
			s += (target - s) * math.clamp(dt * 7, 0, 1)
			if math.abs(target - s) < 0.5 then
				s = target
			end
			shown = s
		end
		return tostring(math.floor((shown :: number) + 0.5))
	end
	return {
		set = set,
		value = function()
			return shown or 0
		end,
	}
end

-- A bar share that glides to its target (experience, pass).
function Anim.glide(): (target: number) -> number
	local shown: number? = nil
	local last = os.clock()
	return function(target: number): number
		local now = os.clock()
		local dt = math.min(0.1, now - last)
		last = now
		if shown == nil then
			shown = target
		else
			shown = (shown :: number) + (target - (shown :: number)) * math.clamp(dt * 5, 0, 1)
		end
		return shown :: number
	end
end

return Anim
