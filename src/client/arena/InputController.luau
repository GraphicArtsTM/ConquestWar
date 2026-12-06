--!nonstrict
-- Hotkeys and world taps/clicks. One tap means one thing, by priority:
--   placing a building -> put the ghost there;
--   enemy building     -> selected army attacks it;
--   my building        -> open its panel;
--   cargo              -> my carrier is selected, otherwise the army goes for it;
--   my squad           -> select it (a second tap selects its whole type; Shift adds/removes);
--   beacon ring        -> the army goes to capture it;
--   open ground        -> the army moves there (closes an open building panel first).
-- UI, the thumbstick, drags and pinches never send orders.
-- With nothing selected, taps that would give an order only point at the army cards.
--   PC: 1 all, 2-5 a unit type (pressing again deselects, several types combine), F follow,
--       X stop, R return, B build, H town hall, M map, Space back to the commander,
--       Esc cancel (placement, then an open panel, then the selection), LMB on the world,
--       Shift+LMB on a squad to add it, RMB drag to look around.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local CargoView = require(script.Parent.CargoView)
local MapPanel = require(script.Parent.MapPanel)
local BuildMode = require(script.Parent.BuildMode)
local Hud = require(script.Parent.Hud)

local InputController = {}

local TAP_SLACK = 2 -- studs around a ring or footprint that still count as a hit
local CARGO_TAP_RADIUS = 9
local SQUAD_TAP_RADIUS = 5

-- Ground point under a screen position (InputObject / TouchTap coordinates).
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

local function buildingAt(x: number, z: number)
	local state = MatchStore.state
	if not state then
		return nil
	end
	local c = MapConfig.cellSize
	for _, b in state.buildings do
		local size = RulesConfig.buildings[b.btype].size
		local x0 = -MapConfig.halfSize + b.cx * c - TAP_SLACK
		local z0 = -MapConfig.halfSize + b.cz * c - TAP_SLACK
		local span = size * c + TAP_SLACK * 2
		if x >= x0 and x <= x0 + span and z >= z0 and z <= z0 + span then
			return b
		end
	end
	return nil
end

local function mySquadAt(x: number, z: number)
	local best, bestD = nil, SQUAD_TAP_RADIUS
	for _, squad in MatchStore.mySquads() do
		local sx, sz = MatchStore.squadPose(squad.id)
		sx, sz = sx or squad.x, sz or squad.z
		local d = math.sqrt((sx - x) ^ 2 + (sz - z) ^ 2)
		if d < bestD then
			best, bestD = squad, d
		end
	end
	return best
end

local function beaconAt(x: number, z: number): string?
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		if math.sqrt((node.x - x) ^ 2 + (node.z - z) ^ 2) <= node.radius + TAP_SLACK then
			return id
		end
	end
	return nil
end

function InputController.tapPoint(point: Vector3)
	if BuildMode.isActive() then
		BuildMode.tap(point)
		return
	end
	local x, z = point.X, point.Z
	local mine = MatchStore.mySeat()
	local building = buildingAt(x, z)
	if building then
		if building.seat ~= mine then
			Controller.orderAttack(building.id)
		else
			Controller.selectBuilding(if Controller.selectedBuildingId == building.id then nil else building.id)
		end
		return
	end
	local cargoPos = CargoView.position()
	if cargoPos and math.sqrt((cargoPos.X - x) ^ 2 + (cargoPos.Z - z) ^ 2) <= CARGO_TAP_RADIUS then
		local carrier = CargoView.myCarrier()
		if carrier then
			Controller.selectSquad(carrier)
		else
			Controller.orderTo(RulesConfig.cargoTargetId)
		end
		return
	end
	local squad = mySquadAt(x, z)
	if squad then
		local shift = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
		Controller.selectSquad(squad.id, shift)
		return
	end
	local beacon = beaconAt(x, z)
	if beacon then
		Controller.orderTo(beacon)
		return
	end
	if Controller.selectedBuildingId then
		Controller.selectBuilding(nil)
		return
	end
	if math.abs(x) < MapConfig.halfSize and math.abs(z) < MapConfig.halfSize then
		Controller.orderToPoint(x, z)
	end
end

local function tapAt(screenPos: Vector2)
	local point = groundPoint(screenPos)
	if point then
		InputController.tapPoint(point)
	end
end

local function inMatch(): boolean
	return Controller.canCommand()
end

local TYPE_KEYS = {
	[Enum.KeyCode.Two] = "Guard",
	[Enum.KeyCode.Three] = "Ranger",
	[Enum.KeyCode.Four] = "Rider",
	[Enum.KeyCode.Five] = "Ram",
	[Enum.KeyCode.KeypadTwo] = "Guard",
	[Enum.KeyCode.KeypadThree] = "Ranger",
	[Enum.KeyCode.KeypadFour] = "Rider",
	[Enum.KeyCode.KeypadFive] = "Ram",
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
			local key = input.KeyCode
			if key == Enum.KeyCode.M then
				MapPanel.toggle()
				return
			elseif key == Enum.KeyCode.Space then
				CameraController.recenter()
				return
			end
			if not inMatch() then
				return
			end
			local unitType = TYPE_KEYS[key]
			if unitType then
				Controller.toggleCard(unitType)
			elseif key == Enum.KeyCode.One or key == Enum.KeyCode.KeypadOne then
				Controller.toggleCard("All")
			elseif key == Enum.KeyCode.F then
				Controller.order("Follow")
			elseif key == Enum.KeyCode.X then
				Controller.order("Hold")
			elseif key == Enum.KeyCode.R then
				Controller.order("ReturnBase")
			elseif key == Enum.KeyCode.B then
				Hud.toggleBuildMenu()
			elseif key == Enum.KeyCode.H then
				local th = MatchStore.myTownHall()
				if th then
					Controller.selectBuilding(th.id)
					local x, z = MatchStore.buildingCenter(th)
					CameraController.inspect(Vector3.new(x, 0, z))
				end
			elseif key == Enum.KeyCode.Escape then
				if BuildMode.isActive() then
					BuildMode.cancel()
				elseif Controller.selectedBuildingId or Hud.panelsOpen() then
					Controller.selectBuilding(nil)
					Hud.closePanels()
				else
					Controller.clearSelection()
				end
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			if not inMatch() or MapPanel.isOpen() then
				return
			end
			tapAt(Vector2.new(input.Position.X, input.Position.Y))
		end
	end)

	UserInputService.InputEnded:Connect(function(input, processed)
		-- A right click without a drag cancels the placement.
		if
			not processed
			and input.UserInputType == Enum.UserInputType.MouseButton2
			and BuildMode.isActive()
			and not CameraController.wasDragging()
		then
			BuildMode.cancel()
		end
	end)

	-- Fires only for short taps that were not consumed by UI: drags, the thumbstick and
	-- pinch gestures do not produce it.
	UserInputService.TouchTapInWorld:Connect(function(position: Vector2, processedByUI: boolean)
		if processedByUI or not inMatch() or MapPanel.isOpen() then
			return
		end
		tapAt(position)
	end)

	Players.LocalPlayer.CharacterAdded:Connect(function()
		CameraController.recenter()
	end)
end

return InputController
