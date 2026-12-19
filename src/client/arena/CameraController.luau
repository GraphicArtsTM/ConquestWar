--!nonstrict
-- Fixed-tilt diorama camera (~55 degrees) that follows the commander. The yaw puts
-- the player's own camp at the bottom of the screen. Wheel / pinch change the zoom.
-- Dragging with the right mouse button (PC) or one finger on the world (phone) pans the view to look around; Space / "To commander" returns to the avatar.
-- Free mode (the hero acts on its own): the camera does not follow the avatar; WASD / the
-- arrow keys and drags move it, Space jumps to the hero.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local MapConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("MapConfig"))

local CameraController = {}

local PITCH = math.rad(55)
local MIN_DISTANCE, MAX_DISTANCE = 50, 250
local distance = 105
local targetDistance = distance
local yaw = 0 -- radians; 0 looks towards -Z (north)
local targetYaw = 0
local focus = Vector3.new(0, 0, 0)
local pinchStart: number? = nil
local inspectTarget: Vector3? = nil -- "Inspect" mode: the camera looks at a map point
local dragLast: Vector2? = nil
local dragMoved = 0
local free = false
local PAN_KEYS = {
	[Enum.KeyCode.W] = Vector2.new(0, 1),
	[Enum.KeyCode.Up] = Vector2.new(0, 1),
	[Enum.KeyCode.S] = Vector2.new(0, -1),
	[Enum.KeyCode.Down] = Vector2.new(0, -1),
	[Enum.KeyCode.A] = Vector2.new(-1, 0),
	[Enum.KeyCode.Left] = Vector2.new(-1, 0),
	[Enum.KeyCode.D] = Vector2.new(1, 0),
	[Enum.KeyCode.Right] = Vector2.new(1, 0),
}

local player = Players.LocalPlayer

-- stage 8h: a short shake when something heavy happens near the view
local shakeStrength = 0
local shakeUntil = 0
local shakeSpan = 1

function CameraController.shake(strength: number, duration: number)
	local now = os.clock()
	local left = math.max(0, shakeUntil - now) / shakeSpan * shakeStrength
	if strength < left then
		return -- a stronger shake is already running
	end
	shakeStrength = math.min(strength, 1.5)
	shakeSpan = math.max(0.05, duration)
	shakeUntil = now + shakeSpan
end

function CameraController.setSeat(seatId: number?)
	if seatId then
		local fx, fz = MapConfig.forwardOfSeat(seatId)
		-- yaw so that the camera looks along (fx, fz)
		targetYaw = math.atan2(-fx, -fz)
	else
		targetYaw = 0
	end
end

function CameraController.zoomBy(delta: number)
	targetDistance = math.clamp(targetDistance + delta, MIN_DISTANCE, MAX_DISTANCE)
end

-- Look at a point of the arena (map "Inspect" mode). The commander stays controllable.
function CameraController.inspect(position: Vector3)
	inspectTarget = Vector3.new(position.X, 0, position.Z)
end

-- Moves the inspected point by a screen-space drag (pixels), clamped to the arena.
local function panBy(delta: Vector2)
	local camera = Workspace.CurrentCamera
	local base = inspectTarget or Vector3.new(focus.X, 0, focus.Z)
	-- Studs per pixel grow with the zoom.
	local scale = distance / math.max(camera.ViewportSize.Y, 1) * 1.1
	local right = Vector3.new(math.cos(yaw), 0, -math.sin(yaw))
	local forward = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	local move = (-right * delta.X + forward * delta.Y) * scale
	local limit = MapConfig.halfSize
	local target = base + move
	inspectTarget = Vector3.new(math.clamp(target.X, -limit, limit), 0, math.clamp(target.Z, -limit, limit))
	focus = Vector3.new(focus.X, 0, focus.Z) + move
end

-- Stage 9g: while this says so (a finger on the general's stick), a drag does not pan.
local panBlock: (() -> boolean)? = nil
function CameraController.setPanBlock(check: () -> boolean)
	panBlock = check
end

-- True while a pan drag moved far enough that its release must not count as a tap.
function CameraController.wasDragging(): boolean
	return dragMoved > 12
end

-- The ground point the view is centred on, or flying to (stage 9g: a building being placed on
-- a phone stands there, so dragging the map or tapping the ground moves it).
function CameraController.aimPoint(): Vector3
	return inspectTarget or Vector3.new(focus.X, 0, focus.Z)
end

function CameraController.isInspecting(): boolean
	return inspectTarget ~= nil
end

function CameraController.recenter()
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if free then
		-- free camera: fly to the hero and stay free
		if root then
			inspectTarget = Vector3.new(root.Position.X, 0, root.Position.Z)
		end
		return
	end
	inspectTarget = nil
	if root then
		focus = root.Position
	end
end

-- Free camera on (the hero acts on its own) or off (the camera follows the avatar again).
-- at: where the free camera starts (else where it looks now).
function CameraController.setFree(on: boolean, at: Vector3?)
	if free == on then
		return
	end
	free = on
	if on then
		local start = at or inspectTarget or Vector3.new(focus.X, 0, focus.Z)
		inspectTarget = Vector3.new(start.X, 0, start.Z)
		if (Vector3.new(focus.X, 0, focus.Z) - inspectTarget).Magnitude > 80 then
			focus = inspectTarget -- far away (still over the lobby): jump, do not fly
		end
	else
		inspectTarget = nil
	end
end

function CameraController.isFree(): boolean
	return free
end

-- WASD / arrows while the camera is free.
local function keyPan(dt: number)
	if UserInputService:GetFocusedTextBox() then
		return
	end
	local dir = Vector2.zero
	for key, v in PAN_KEYS do
		if UserInputService:IsKeyDown(key) then
			dir += v
		end
	end
	if dir.Magnitude < 0.01 then
		return
	end
	dir = dir.Unit
	local speed = 40 + distance * 0.8 -- studs per second, faster when zoomed out
	local right = Vector3.new(math.cos(yaw), 0, -math.sin(yaw))
	local forward = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	local base = inspectTarget or Vector3.new(focus.X, 0, focus.Z)
	local target = base + (right * dir.X + forward * dir.Y) * speed * dt
	local limit = MapConfig.halfSize
	inspectTarget = Vector3.new(math.clamp(target.X, -limit, limit), 0, math.clamp(target.Z, -limit, limit))
end

local function lerpAngle(a: number, b: number, t: number): number
	local diff = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + diff * t
end

function CameraController.start()
	local camera = Workspace.CurrentCamera
	camera.CameraType = Enum.CameraType.Scriptable
	camera.FieldOfView = 45
	yaw = targetYaw

	UserInputService.InputChanged:Connect(function(input, processed)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			CameraController.zoomBy(-input.Position.Z * 10)
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			dragLast = Vector2.new(input.Position.X, input.Position.Y)
			dragMoved = 0
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			dragLast = nil
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragLast and input.UserInputType == Enum.UserInputType.MouseMovement then
			local pos = Vector2.new(input.Position.X, input.Position.Y)
			local delta = pos - dragLast
			dragLast = pos
			dragMoved += delta.Magnitude
			panBy(delta)
		end
	end)
	-- One-finger drags on the world (the thumbstick and UI do not reach here).
	UserInputService.TouchPan:Connect(function(touches, translation, _velocity, state, processed)
		if processed or #touches ~= 1 or (panBlock and panBlock()) then
			dragLast = nil
			return
		end
		if state == Enum.UserInputState.Begin then
			dragLast = translation
			dragMoved = 0
		elseif state == Enum.UserInputState.Change and dragLast then
			local delta = translation - dragLast
			dragLast = translation
			dragMoved += delta.Magnitude
			panBy(delta)
		else
			dragLast = nil
		end
	end)

	UserInputService.TouchPinch:Connect(function(_positions, scale, _velocity, state, processed)
		if processed then
			return
		end
		if state == Enum.UserInputState.Begin then
			pinchStart = targetDistance
		elseif state == Enum.UserInputState.Change and pinchStart and scale > 0 then
			targetDistance = math.clamp(pinchStart / scale, MIN_DISTANCE, MAX_DISTANCE)
		elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			pinchStart = nil
		end
	end)

	RunService:BindToRenderStep("GeneralsConquestCamera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		camera = Workspace.CurrentCamera
		if camera.CameraType ~= Enum.CameraType.Scriptable then
			camera.CameraType = Enum.CameraType.Scriptable
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if free then
			keyPan(dt)
		end
		if inspectTarget then
			focus = focus:Lerp(inspectTarget, math.clamp(dt * 5, 0, 1))
		elseif root then
			local target = Vector3.new(root.Position.X, 0, root.Position.Z)
			local jump = (target - focus).Magnitude
			if jump > 80 then
				focus = target -- teleported (camp / lobby): snap instead of flying across the map
			else
				focus = focus:Lerp(target, math.clamp(dt * 8, 0, 1))
			end
		end
		local alpha = math.clamp(dt * 6, 0, 1)
		distance += (targetDistance - distance) * alpha
		yaw = lerpAngle(yaw, targetYaw, math.clamp(dt * 3, 0, 1))
		local look = Vector3.new(-math.sin(yaw) * math.cos(PITCH), -math.sin(PITCH), -math.cos(yaw) * math.cos(PITCH))
		local lookAt = focus + Vector3.new(0, 2, 0)
		camera.CFrame = CFrame.lookAt(lookAt - look * distance, lookAt)
		local now = os.clock()
		if now < shakeUntil then
			local k = (shakeUntil - now) / shakeSpan
			local amount = shakeStrength * k * k * (distance / 105)
			local t = now * 38
			camera.CFrame *= CFrame.new(math.noise(t, 0.3) * amount, math.noise(0.7, t) * amount, 0)
		end
		camera.Focus = CFrame.new(lookAt)
	end)
end

return CameraController
