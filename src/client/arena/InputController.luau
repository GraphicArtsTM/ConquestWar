--!nonstrict
-- Hotkeys and world taps/clicks. A tap or click on the ground sends an order only when it
-- lands inside a beacon ring or the player's own camp; empty ground, UI, the thumbstick
-- and pinch gestures never send orders.
--   PC: 1-3 select a squad, 4 all, F follow, R return to base, B recruit, LMB on a beacon.
--   Phone: squad cards and buttons in the HUD, tap on a beacon or its marker.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)

local InputController = {}

local TAP_SLACK = 4 -- studs around a ring that still count as a hit

local function groundPoint(screenPos: Vector2): Vector3?
	local camera = Workspace.CurrentCamera
	local ray = camera:ScreenPointToRay(screenPos.X, screenPos.Y)
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local t = -ray.Origin.Y / ray.Direction.Y
	if t <= 0 then
		return nil
	end
	return ray.Origin + ray.Direction * t
end

-- Order target under a screen point: a beacon ring or the player's own camp.
function InputController.targetAt(screenPos: Vector2): string?
	local point = groundPoint(screenPos)
	if not point then
		return nil
	end
	local best, bestD = nil, math.huge
	local candidates = table.clone(MapConfig.beaconIds)
	local mySeat = MatchStore.mySeat()
	if mySeat then
		table.insert(candidates, MapConfig.baseIdBySeat[mySeat])
	end
	for _, id in candidates do
		local node = MapConfig.node(id)
		local d = math.sqrt((node.x - point.X) ^ 2 + (node.z - point.Z) ^ 2)
		if d <= node.radius + TAP_SLACK and d < bestD then
			best, bestD = id, d
		end
	end
	return best
end

local function inMatch(): boolean
	return MatchStore.mySeat() ~= nil and MatchStore.state ~= nil and MatchStore.state.phase == "Running"
end

local KEY_SLOTS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.KeypadOne] = 1,
	[Enum.KeyCode.KeypadTwo] = 2,
	[Enum.KeyCode.KeypadThree] = 3,
}

function InputController.start()
	-- Number keys are ours: hide the backpack hotbar. Reset is disabled for the commander.
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
	task.spawn(function()
		for _ = 1, 20 do
			local ok = pcall(function()
				StarterGui:SetCore("ResetButtonCallback", false)
			end)
			if ok then
				break
			end
			task.wait(0.5)
		end
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or UserInputService:GetFocusedTextBox() then
			return
		end
		if input.UserInputType == Enum.UserInputType.Keyboard then
			if not inMatch() then
				return
			end
			local key = input.KeyCode
			local slot = KEY_SLOTS[key]
			if slot then
				Controller.select(slot)
			elseif key == Enum.KeyCode.Four or key == Enum.KeyCode.KeypadFour then
				Controller.select(nil)
			elseif key == Enum.KeyCode.F then
				Controller.order("Follow")
			elseif key == Enum.KeyCode.R then
				Controller.order("ReturnBase")
			elseif key == Enum.KeyCode.B then
				Controller.recruitPanelToggle:fire(nil)
			elseif key == Enum.KeyCode.Space then
				CameraController.recenter()
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			if not inMatch() then
				return
			end
			local target = InputController.targetAt(Vector2.new(input.Position.X, input.Position.Y))
			if target then
				Controller.orderTo(target)
			end
		end
	end)

	-- Fires only for short taps that were not consumed by UI: drags, the thumbstick and
	-- pinch gestures do not produce it.
	UserInputService.TouchTapInWorld:Connect(function(position: Vector2, processedByUI: boolean)
		if processedByUI or not inMatch() then
			return
		end
		local target = InputController.targetAt(position)
		if target then
			Controller.orderTo(target)
		end
	end)

	Players.LocalPlayer.CharacterAdded:Connect(function()
		CameraController.recenter()
	end)
end

return InputController
