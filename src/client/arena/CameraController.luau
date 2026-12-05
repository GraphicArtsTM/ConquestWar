--!nonstrict
-- Fixed-tilt diorama camera (~55 degrees) that follows the commander. The yaw puts
-- the player's own camp at the bottom of the screen. Wheel / pinch change the zoom.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local MapConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("MapConfig"))

local CameraController = {}

local PITCH = math.rad(55)
local MIN_DISTANCE, MAX_DISTANCE = 55, 190
local distance = 105
local targetDistance = distance
local yaw = 0 -- radians; 0 looks towards -Z (north)
local targetYaw = 0
local focus = Vector3.new(0, 0, 0)
local pinchStart: number? = nil
local inspectTarget: Vector3? = nil -- "Inspect" mode: the camera looks at a map point

local player = Players.LocalPlayer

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

function CameraController.isInspecting(): boolean
	return inspectTarget ~= nil
end

function CameraController.recenter()
	inspectTarget = nil
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		focus = root.Position
	end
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

	RunService:BindToRenderStep("FourBannersCamera", Enum.RenderPriority.Camera.Value + 1, function(dt)
		camera = Workspace.CurrentCamera
		if camera.CameraType ~= Enum.CameraType.Scriptable then
			camera.CameraType = Enum.CameraType.Scriptable
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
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
		camera.Focus = CFrame.new(lookAt)
	end)
end

return CameraController
