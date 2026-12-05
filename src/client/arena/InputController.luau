--!nonstrict
-- Hotkeys and world taps/clicks. A tap or click on the ground sends an order only when it
-- lands inside a beacon ring, the player's own camp or next to the cargo; empty ground,
-- UI, the thumbstick and pinch gestures never send orders. When one tap hits several
-- targets (cargo inside the center ring), a chooser with big named buttons appears.
--   PC: 1-3 select a squad, 4 all, F follow, R return to base, B recruit, M map,
--       Space back to the commander, LMB on a beacon / cargo.
--   Phone: squad cards and buttons in the HUD, tap on a beacon, the cargo or a marker.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local CargoView = require(script.Parent.CargoView)
local MapPanel = require(script.Parent.MapPanel)
local Hud = require(script.Parent.Hud)

local InputController = {}

local TAP_SLACK = 4 -- studs around a ring that still count as a hit
local CARGO_TAP_RADIUS = 9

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

-- Everything a tap at this screen point could mean, best first:
-- { { kind = "cargo" | "carrier" | "node", id = string?, text = string, d = number } }
function InputController.candidatesAt(screenPos: Vector2): { any }
	local point = groundPoint(screenPos)
	local list = {}
	if not point then
		return list
	end
	local cargoPos = CargoView.position()
	if cargoPos then
		local d = math.sqrt((cargoPos.X - point.X) ^ 2 + (cargoPos.Z - point.Z) ^ 2)
		if d <= CARGO_TAP_RADIUS then
			local carrier = CargoView.myCarrier()
			if carrier then
				table.insert(
					list,
					{ kind = "carrier", id = carrier, text = "💎 " .. Lang.t("cargo.carrying"), d = -1 }
				)
			else
				table.insert(list, { kind = "cargo", text = "💎 " .. Lang.t("cargo.label"), d = -1 })
			end
		end
	end
	local ids = table.clone(MapConfig.beaconIds)
	local mySeat = MatchStore.mySeat()
	if mySeat then
		table.insert(ids, MapConfig.baseIdBySeat[mySeat])
	end
	for _, id in ids do
		local node = MapConfig.node(id)
		local d = math.sqrt((node.x - point.X) ^ 2 + (node.z - point.Z) ^ 2)
		if d <= node.radius + TAP_SLACK then
			local beacon = MatchStore.beacon(id)
			local text = Lang.t(node.nameKey)
			if beacon and beacon.status == "Contested" then
				text = "⚔ " .. text
				d -= 100 -- a contested beacon is the more likely intent
			end
			table.insert(list, { kind = "node", id = id, text = text, d = d })
		end
	end
	table.sort(list, function(a, b)
		return a.d < b.d
	end)
	return list
end

-- Order target under a screen point (best candidate), for compatibility.
function InputController.targetAt(screenPos: Vector2): string?
	for _, candidate in InputController.candidatesAt(screenPos) do
		if candidate.kind == "node" then
			return candidate.id
		end
	end
	return nil
end

local function perform(candidate)
	if candidate.kind == "carrier" then
		Controller.selectSquadId(candidate.id)
	elseif candidate.kind == "cargo" then
		Controller.orderTo(RulesConfig.cargoTargetId)
	else
		Controller.orderTo(candidate.id)
	end
end

local function tapAt(screenPos: Vector2)
	local candidates = InputController.candidatesAt(screenPos)
	if #candidates == 0 then
		Hud.hideChooser()
		return
	end
	if #candidates == 1 then
		Hud.hideChooser()
		perform(candidates[1])
		return
	end
	local options = {}
	for _, candidate in candidates do
		table.insert(options, {
			text = candidate.text,
			action = function()
				perform(candidate)
			end,
		})
	end
	Hud.showChooser(screenPos, options)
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
			elseif key == Enum.KeyCode.M then
				MapPanel.toggle()
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
			if not inMatch() or MapPanel.isOpen() then
				return
			end
			tapAt(Vector2.new(input.Position.X, input.Position.Y))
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
