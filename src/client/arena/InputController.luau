--!nonstrict
-- Hotkeys and world taps/clicks. One tap means one thing, by priority:
--   placing a building -> put the ghost there;
--   enemy building     -> selected army attacks it;
--   my building        -> open its panel;
--   cargo              -> my carrier is selected, otherwise the army goes for it;
--   my squad           -> select it (a second tap selects its whole type, a quick double tap
--                         the whole army; Shift adds/removes);
--   bandit camp        -> the selected army clears it;
--   beacon ring        -> the army goes to capture it; my own beacon also opens its panel
--                         (fortify it); with nothing selected only the panel opens;
--   open ground        -> the army moves there (closes an open building panel first).
--   Shift + ground/beacon: the order is queued after the current one (waypoints).
-- UI, the thumbstick, drags and pinches never send orders.
-- With nothing selected, taps that would give an order only point at the army cards.
--   PC: 1 all, 2-5 a unit type (pressing again deselects, several types combine),
--       Ctrl+1..5 saves the selection as a group, then 1..5 selects that group, F follow,
--       X stop, R return, B build, H town hall, G to the last attack on the camp, M map,
--       Space back to the commander,
--       Esc cancel (placement, then an open panel, then the selection), LMB on the world,
--       LMB drag: a selection box (Shift adds), Shift+LMB on a squad to add it,
--       RMB click: clear the selection (or cancel the placement), RMB drag to look around.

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
local CampView = require(script.Parent.CampView)
local HeroView = require(script.Parent.HeroView)
local AttackMarks = require(script.Parent.AttackMarks)
local MapPanel = require(script.Parent.MapPanel)
local BuildMode = require(script.Parent.BuildMode)
local Hud = require(script.Parent.Hud)
local Social = require(script.Parent.SocialView)

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local InputController = {}

local BOX_MIN = 8 -- pixels the mouse must move before a click becomes a selection box
local TAP_SLACK = 2 -- studs around a ring or footprint that still count as a hit
local CARGO_TAP_RADIUS = 9
local SQUAD_TAP_RADIUS = 5

-- Stage 9u: what the ray from the camera meets first. A click on a building's wall or roof is
-- that building (its center is returned, so every check below sees the building), a click on
-- the land is the terrain's own point. Before 9u the point was where the ray crossed the height
-- 0: a roof click landed metres behind the building (a march order instead of an attack) and
-- on hills every click slid off.
local RAY_LENGTH = 2000
local buildingParams: RaycastParams? = nil
local buildingFolder: Instance? = nil
local terrainParams: RaycastParams? = nil

local function params(list: { Instance }): RaycastParams
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Include
	p.FilterDescendantsInstances = list
	return p
end

local function buildingIdOf(part: Instance): number?
	local node: Instance? = part
	while node and node.Parent and node.Parent.Name ~= "FB_Buildings" do
		node = node.Parent
	end
	if node and node.Parent and node:IsA("Model") then
		return tonumber(string.match(node.Name, "(%d+)$"))
	end
	return nil
end

-- A squad, general or worker stands right at this land point: a click there is on it, even
-- when a building rises behind it on the screen.
local UNIT_NEAR = 3.5
local function unitNear(x: number, z: number): boolean
	local state = MatchStore.state
	if not state then
		return false
	end
	local function close(px: number?, pz: number?): boolean
		return px ~= nil and pz ~= nil and (px - x) ^ 2 + (pz - z) ^ 2 < UNIT_NEAR * UNIT_NEAR
	end
	for _, squad in state.squads or {} do
		local sx, sz = MatchStore.squadPose(squad.id)
		if close(sx or squad.x, sz or squad.z) then
			return true
		end
	end
	for _, seat in state.seats or {} do
		local hero = seat.hero
		if hero and hero.alive and close(hero.x, hero.z) then
			return true
		end
	end
	return false
end

-- Ground point under a screen position (InputObject / TouchTap coordinates).
local function groundPoint(screenPos: Vector2): Vector3?
	local camera = Workspace.CurrentCamera
	local ray = camera:ScreenPointToRay(screenPos.X, screenPos.Y)
	if not terrainParams then
		terrainParams = params({ Workspace.Terrain })
	end
	local point: Vector3? = nil
	local land = Workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, terrainParams)
	if land then
		point = land.Position
	elseif math.abs(ray.Direction.Y) >= 1e-4 then
		local t = -ray.Origin.Y / ray.Direction.Y
		if t > 0 then
			point = ray.Origin + ray.Direction * t
		end
	end
	-- a building's wall or roof (not while placing one: there the land under the plan counts)
	local buildings = Workspace:FindFirstChild("FB_Buildings")
	if buildings and not BuildMode.isActive() then
		if not buildingParams or buildingFolder ~= buildings then
			buildingParams = params({ buildings })
			buildingFolder = buildings
		end
		local hit = Workspace:Raycast(ray.Origin, ray.Direction * RAY_LENGTH, buildingParams)
		local id = hit and buildingIdOf(hit.Instance)
		local b = id and MatchStore.building(id)
		if b and not (point and unitNear(point.X, point.Z)) then
			local x, z = MatchStore.buildingCenter(b)
			return Vector3.new(x, 0, z)
		end
	end
	return point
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

-- Stage 9t: the enemy (squad, general or worker) nearest to a tapped point, and how far.
-- Squads first: in a melee the click is on the army, not on a worker passing by.
local ENEMY_TAP_RADIUS = 5.5
local function enemyAt(x: number, z: number): (number?, number, number?, number?)
	local state = MatchStore.state
	local mine = MatchStore.mySeat()
	if not state or not mine then
		return nil, math.huge
	end
	local function hostile(seat: number?): boolean
		return seat ~= nil and seat ~= mine and not MatchStore.isAlly(seat, mine)
	end
	local best: number?, bestD, bx: number?, bz: number? = nil, ENEMY_TAP_RADIUS, nil, nil
	local function consider(id: number, px: number, pz: number)
		local d = math.sqrt((px - x) ^ 2 + (pz - z) ^ 2)
		if d < bestD then
			best, bestD, bx, bz = id, d, px, pz
		end
	end
	for _, squad in state.squads or {} do
		if hostile(squad.seat) then
			local sx, sz = MatchStore.squadPose(squad.id)
			consider(squad.id, sx or squad.x, sz or squad.z)
		end
	end
	for _, seat in state.seats or {} do
		local hero = seat.hero
		if hero and hero.alive and hostile(seat.seatId) then
			local pos = HeroView.position(hero.id)
			consider(hero.id, if pos then pos.X else hero.x, if pos then pos.Z else hero.z)
		end
	end
	if not best then
		for _, w in state.workers or {} do
			if hostile(w.seat) then
				local wx, wz = MatchStore.workerPose(w.id)
				consider(w.id, wx or w.x, wz or w.z)
			end
		end
	end
	return best, bestD, bx, bz
end

-- Stage 9u: the enemy target (building, squad, general, worker, camp) at a ground point as an
-- AttackMarks key, for the hover mark: what a click there would attack.
local function enemyKeyAt(x: number, z: number): string?
	local mine = MatchStore.mySeat()
	local building = buildingAt(x, z)
	if building then
		if building.seat ~= mine and not MatchStore.isAlly(building.seat, mine) then
			return "B" .. building.id
		end
		return nil
	end
	local enemy = enemyAt(x, z)
	if enemy then
		return "U" .. enemy
	end
	local campId = CampView.at(x, z)
	if campId then
		return "N" .. campId
	end
	return nil
end

local DOUBLE_TAP = 0.35 -- seconds between two taps on squads that select the whole army
local lastSquadTap: number? = nil
local lastSquadTapId: number? = nil -- the double tap counts on the same squad only

local function beaconAt(x: number, z: number): string?
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		if math.sqrt((node.x - x) ^ 2 + (node.z - z) ^ 2) <= node.radius + TAP_SLACK then
			return id
		end
	end
	return nil
end

-- The mouse over the world (stage 9u): the last position, looked at a few times a second.
local mousePos: Vector2? = nil
local hoverAt = 0
function InputController.update(_dt: number)
	local now = os.clock()
	if now - hoverAt < 0.08 then
		return
	end
	hoverAt = now
	local key: string? = nil
	local pos = mousePos
	if
		pos
		and Controller.hasSelection()
		and not BuildMode.isActive()
		and not UserInputService.TouchEnabled
		and MatchStore.state
		and MatchStore.state.phase == "Running"
	then
		local point = groundPoint(pos)
		if point then
			key = enemyKeyAt(point.X, point.Z)
		end
	end
	AttackMarks.setHover(key)
end

function InputController.tapPoint(point: Vector3)
	if BuildMode.isActive() then
		BuildMode.tap(point)
		return
	end
	local x, z = point.X, point.Z
	if Controller.signalPick then
		Controller.signal(Controller.signalPick, x, z)
		return
	end
	if Controller.rallyPick then
		Controller.setRally(Controller.rallyPick, x, z)
		return
	end
	local mine = MatchStore.mySeat()
	local shift = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
		or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
	local queue = shift or Controller.queueMode -- phones: the "queue" toggle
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
	-- stage 9t: the chosen squads attack the enemy clicked (RTS), unless an own squad is closer
	if Controller.hasSelection() then
		local enemy, enemyD, ex, ez = enemyAt(x, z)
		local ownD = math.huge
		if squad then
			local sx, sz = MatchStore.squadPose(squad.id)
			sx, sz = sx or squad.x, sz or squad.z
			ownD = math.sqrt((sx - x) ^ 2 + (sz - z) ^ 2)
		end
		if enemy and enemyD < ownD then
			Controller.orderAttackUnit(enemy, ex, ez)
			return
		end
	end
	if squad then
		-- A double tap on a squad selects the whole army.
		local now = os.clock()
		if not shift and lastSquadTap and lastSquadTapId == squad.id and now - lastSquadTap < DOUBLE_TAP then
			lastSquadTap = nil
			Controller.selectAll()
			return
		end
		lastSquadTap = now
		lastSquadTapId = squad.id
		Controller.selectSquad(squad.id, shift)
		return
	end
	local campId = CampView.at(x, z)
	if campId then
		Controller.orderAttackCamp(campId)
		return
	end
	local beacon = beaconAt(x, z)
	if beacon then
		local info = MatchStore.beacon(beacon)
		local own = info ~= nil and info.owner == mine
		if own then
			Controller.selectBeacon(beacon)
		end
		if not own or Controller.hasSelection() then
			Controller.orderTo(beacon, queue)
		end
		return
	end
	if Controller.selectedBuildingId or Controller.selectedBeaconId then
		Controller.selectBeacon(nil)
		return
	end
	if math.abs(x) < MapConfig.halfSize and math.abs(z) < MapConfig.halfSize then
		Controller.orderToPoint(x, z, queue) -- Shift / queue toggle: after the current order
	end
end

-- Touches on the screen now (stage 8g), by their InputObject.
type Touch = { start: Vector2, at: number, ui: boolean, moved: boolean, multi: boolean }
local TAP_MOVE = 14 -- pixels a finger may slide and still tap
local TAP_TIME = 0.45 -- seconds a tap may last
local touches: { [InputObject]: Touch } = {}
local touchCount = 0

-- Whether a finger that went up at `pos` at time `now` was a tap on the world.
function InputController.isTap(touch: Touch, pos: Vector2, now: number): boolean
	return not touch.ui
		and not touch.multi
		and not touch.moved
		and (pos - touch.start).Magnitude <= TAP_MOVE
		and now - touch.at <= TAP_TIME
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

-- Selection box (PC): LMB pressed on the world, dragged, released.
local boxStart: Vector2? = nil
local boxFrame: Frame? = nil

local function shiftDown(): boolean
	return UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
end

local function ensureBox(): Frame
	if boxFrame and boxFrame.Parent then
		return boxFrame
	end
	-- same space as mouse InputObject positions: below the top bar, no extra safe insets
	local gui = Ui.make("ScreenGui", {
		Name = "FB_SelectBox",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.None,
		DisplayOrder = 4,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}) :: ScreenGui
	local frame = Ui.make("Frame", {
		Name = "Box",
		BackgroundColor3 = Color3.fromRGB(120, 200, 255),
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
		Visible = false,
		Parent = gui,
	}) :: Frame
	Ui.stroke(Color3.fromRGB(170, 225, 255), 1.5, 0).Parent = frame
	boxFrame = frame
	return frame
end

local function boxRect(a: Vector2, b: Vector2): (Vector2, Vector2)
	return Vector2.new(math.min(a.X, b.X), math.min(a.Y, b.Y)), Vector2.new(math.max(a.X, b.X), math.max(a.Y, b.Y))
end

-- My squads whose figures stand inside the screen rectangle.
local function squadsInBox(lo: Vector2, hi: Vector2): { number }
	local camera = Workspace.CurrentCamera
	local ids = {}
	for _, squad in MatchStore.mySquads() do
		local x, z = MatchStore.squadPose(squad.id)
		x, z = x or squad.x, z or squad.z
		local p, onScreen = camera:WorldToScreenPoint(Vector3.new(x, 1.5, z))
		if onScreen and p.X >= lo.X - 6 and p.X <= hi.X + 6 and p.Y >= lo.Y - 6 and p.Y <= hi.Y + 6 then
			table.insert(ids, squad.id)
		end
	end
	return ids
end

local function endBox(pos: Vector2)
	local start = boxStart
	boxStart = nil
	if boxFrame then
		boxFrame.Visible = false
	end
	if not start or not inMatch() then
		return
	end
	if (pos - start).Magnitude < BOX_MIN then
		tapAt(start) -- a plain click
		return
	end
	local lo, hi = boxRect(start, pos)
	Controller.selectIds(squadsInBox(lo, hi), shiftDown())
end

local GROUP_KEYS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.KeypadOne] = 1,
	[Enum.KeyCode.KeypadTwo] = 2,
	[Enum.KeyCode.KeypadThree] = 3,
	[Enum.KeyCode.KeypadFour] = 4,
	[Enum.KeyCode.KeypadFive] = 5,
}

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
			elseif key == Enum.KeyCode.Tab then
				Social.toggleBoard()
				return
			end
			if not inMatch() then
				return
			end
			-- Control groups: Ctrl+1..5 saves, the key alone selects a saved group (else as before).
			local group = GROUP_KEYS[key]
			local ctrl = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
				or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
			if group and ctrl then
				Controller.saveGroup(group)
				return
			end
			if group and Controller.recallGroup(group) then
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
			elseif key == Enum.KeyCode.G then
				Hud.goToAlert()
			elseif key == Enum.KeyCode.Q then
				Hud.toggleHero()
			elseif key == Enum.KeyCode.T then
				Social.togglePhrases()
			elseif key == Enum.KeyCode.V then
				Social.toggleSignals()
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
				elseif Controller.signalPick then
					Controller.pickSignal(nil)
				elseif Social.closeAll() then
					return
				elseif Controller.rallyPick then
					Controller.cancelRally()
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
			local pos = Vector2.new(input.Position.X, input.Position.Y)
			if BuildMode.isActive() then
				tapAt(pos) -- placing: click at once
			else
				boxStart = pos -- a click or the start of a selection box: decided on release
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			mousePos = Vector2.new(input.Position.X, input.Position.Y)
		end
		local start = boxStart
		if not start or input.UserInputType ~= Enum.UserInputType.MouseMovement then
			return
		end
		local pos = Vector2.new(input.Position.X, input.Position.Y)
		if (pos - start).Magnitude >= BOX_MIN then
			local frame = ensureBox()
			local lo, hi = boxRect(start, pos)
			frame.Position = UDim2.fromOffset(lo.X, lo.Y)
			frame.Size = UDim2.fromOffset(hi.X - lo.X, hi.Y - lo.Y)
			frame.Visible = true
		end
	end)

	UserInputService.InputEnded:Connect(function(input, processed)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			if boxStart then
				endBox(Vector2.new(input.Position.X, input.Position.Y))
			end
			return
		end
		-- A right click without a drag cancels the placement, otherwise clears the selection.
		if
			not processed
			and input.UserInputType == Enum.UserInputType.MouseButton2
			and not CameraController.wasDragging()
			and inMatch()
		then
			if BuildMode.isActive() then
				BuildMode.cancel()
			elseif Controller.signalPick then
				Controller.pickSignal(nil)
			elseif Controller.rallyPick then
				Controller.cancelRally()
			else
				Controller.clearSelection()
			end
		end
	end)

	-- Taps on a phone (stage 8g): our own detection on the touch InputObject. Its Position
	-- is in the same space as ScreenPointToRay and the interface; TouchTapInWorld reports the
	-- tap counting the top bar, so the order landed 36-58 px away from the finger. A tap is
	-- short, barely moves, starts outside the interface and has no second finger with it
	-- (that is a pinch); drags move the camera instead.
	UserInputService.InputBegan:Connect(function(input, processed)
		if input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		touchCount += 1
		if touchCount > 1 then
			for _, other in touches do
				other.multi = true
			end
		end
		touches[input] = {
			start = Vector2.new(input.Position.X, input.Position.Y),
			at = os.clock(),
			ui = processed,
			moved = false,
			multi = touchCount > 1,
		}
	end)
	UserInputService.InputChanged:Connect(function(input)
		local touch = touches[input]
		if touch and not touch.moved then
			local pos = Vector2.new(input.Position.X, input.Position.Y)
			touch.moved = (pos - touch.start).Magnitude > TAP_MOVE
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local touch = touches[input]
		touches[input] = nil
		touchCount = math.max(0, touchCount - 1)
		if touch and InputController.isTap(touch, Vector2.new(input.Position.X, input.Position.Y), os.clock()) then
			if inMatch() and not MapPanel.isOpen() then
				tapAt(Vector2.new(input.Position.X, input.Position.Y))
			end
		end
	end)

	Players.LocalPlayer.CharacterAdded:Connect(function()
		CameraController.recenter()
	end)
end

return InputController
