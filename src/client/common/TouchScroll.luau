--!strict
-- Swipe scrolling on phones (stage 8r). A finger dragged over a list (the battle pass tracks,
-- the shop, the quests...) scrolls it: on some devices the engine's own swipe never reached
-- our scrolling frames (they sit in a scaled window, under decorated cells). Every scrolling
-- frame made by Ui.make is registered here. A touch that starts over one (the nearest frame
-- under the finger, nothing pressable of another window above it) drags its canvas along the
-- frame's scrolling direction and glides on after the finger leaves. When the engine scrolls
-- the frame itself, the drag steps aside at once: never twice the distance.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local TouchScroll = {}

local frames: { [ScrollingFrame]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local started = false

-- the drag under way
local touch: InputObject? = nil
local target: ScrollingFrame? = nil
local last = Vector2.zero
local seen = Vector2.zero -- the canvas position this drag last set
local native = false -- the engine scrolls this frame itself
local moved = 0
local velocity = Vector2.zero -- in canvas units a second
local lastAt = 0
local glide: ScrollingFrame? = nil
local frozen: ScrollingFrame? = nil -- its buttons are off while a finger drags it

local PRESS = 12 -- a drag longer than this is a swipe, not a press of a button in the list

local DECAY = 5 -- the glide slows by e^-5 a second
local MIN_SPEED = 20

-- The scale of the frame's units on the screen (the windows sit in a UIScale).
local function scaleOf(frame: Instance): number
	local k = 1
	local node: Instance? = frame
	while node do
		local s = node:FindFirstChildOfClass("UIScale")
		if s then
			k *= s.Scale
		end
		node = node.Parent
	end
	return if k > 0 then k else 1
end

local function shown(frame: GuiObject): boolean
	local node: Instance? = frame
	while node do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("LayerCollector") then
			return (node :: any).Enabled ~= false
		end
		node = node.Parent
	end
	return false
end

local function clampTo(frame: ScrollingFrame, pos: Vector2): Vector2
	local k = scaleOf(frame)
	local maxX = math.max(0, (frame.AbsoluteCanvasSize.X - frame.AbsoluteWindowSize.X) / k)
	local maxY = math.max(0, (frame.AbsoluteCanvasSize.Y - frame.AbsoluteWindowSize.Y) / k)
	return Vector2.new(math.clamp(pos.X, 0, maxX), math.clamp(pos.Y, 0, maxY))
end

-- The drag `delta` (screen pixels) along the frame's own directions, in canvas units.
local function along(frame: ScrollingFrame, delta: Vector2): Vector2
	local k = scaleOf(frame)
	local direction = frame.ScrollingDirection
	local x = if direction == Enum.ScrollingDirection.Y then 0 else delta.X / k
	local y = if direction == Enum.ScrollingDirection.X then 0 else delta.Y / k
	return Vector2.new(x, y)
end

-- The registered frame a touch at `point` starts on: the nearest one around the topmost
-- object there, unless something pressable that is not inside it lies above.
local function frameAt(point: Vector2): ScrollingFrame?
	local player = Players.LocalPlayer
	local gui = player and player:FindFirstChildOfClass("PlayerGui")
	if not gui then
		return nil
	end
	local ok, list = pcall(function()
		return gui:GetGuiObjectsAtPosition(point.X, point.Y)
	end)
	if not ok or not list then
		return nil
	end
	for _, object in list do
		local node: Instance? = object
		while node do
			if node:IsA("ScrollingFrame") and frames[node :: ScrollingFrame] then
				local frame = node :: ScrollingFrame
				if frame.ScrollingEnabled and shown(frame) then
					return frame
				end
			end
			node = node.Parent
		end
		-- a button or an input-sinking panel of something else on top: not ours to scroll
		if object:IsA("GuiButton") or object:IsA("TextBox") or object.Active then
			return nil
		end
	end
	return nil
end

-- A swipe never presses the button it started or ended on: the list's buttons are off from
-- the first steps of a drag until just after the finger leaves.
local function freeze(frame: ScrollingFrame)
	if frozen ~= frame then
		frozen = frame
		pcall(function()
			frame.Interactable = false
		end)
	end
end

local function thaw()
	local frame = frozen
	frozen = nil
	if frame then
		task.delay(0.1, function()
			if frozen ~= frame then
				pcall(function()
					frame.Interactable = true
				end)
			end
		end)
	end
end

local function stop()
	touch, target, native = nil, nil, false
	thaw()
end

local function start()
	if started then
		return
	end
	started = true
	UserInputService.TouchStarted:Connect(function(input)
		glide = nil
		if touch then
			return -- a second finger: the first one keeps the drag
		end
		local point = Vector2.new(input.Position.X, input.Position.Y)
		local frame = frameAt(point)
		if not frame then
			return
		end
		touch, target, native = input, frame, false
		last, seen, moved, velocity, lastAt = point, frame.CanvasPosition, 0, Vector2.zero, os.clock()
	end)
	UserInputService.TouchMoved:Connect(function(input)
		local frame = target
		if input ~= touch or not frame or native then
			return
		end
		if (frame.CanvasPosition - seen).Magnitude > 0.5 then
			native = true -- the engine moved it: let it scroll on its own
			thaw()
			return
		end
		local point = Vector2.new(input.Position.X, input.Position.Y)
		local step = along(frame, point - last)
		last = point
		moved += step.Magnitude
		local now = os.clock()
		local dt = math.max(1 / 240, now - lastAt)
		lastAt = now
		velocity = velocity:Lerp(-step / dt, 0.5)
		frame.CanvasPosition = clampTo(frame, frame.CanvasPosition - step)
		seen = frame.CanvasPosition
		if moved > PRESS then
			freeze(frame)
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		if input ~= touch then
			return
		end
		local frame = target
		if frame and not native and moved > 4 and os.clock() - lastAt < 0.1 then
			glide = frame
			seen = frame.CanvasPosition
		end
		stop()
	end)
	RunService.RenderStepped:Connect(function(dt: number)
		local frame = glide
		if not frame then
			return
		end
		if (frame.CanvasPosition - seen).Magnitude > 0.5 or velocity.Magnitude < MIN_SPEED or not frame.Parent then
			glide = nil
			return
		end
		frame.CanvasPosition = clampTo(frame, frame.CanvasPosition + velocity * dt)
		seen = frame.CanvasPosition
		local fade = math.exp(-DECAY * dt)
		velocity = Vector2.new(velocity.X * fade, velocity.Y * fade)
	end)
end

-- Registers a scrolling frame for swipes.
function TouchScroll.add(frame: ScrollingFrame)
	frames[frame] = true
	if not started then
		local ok = pcall(start)
		if not ok then
			started = true -- no input service here (the headless preview): nothing to do
		end
	end
end

return TouchScroll
