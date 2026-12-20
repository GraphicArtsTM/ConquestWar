--!nonstrict
-- Placing a building. A ghost footprint follows the mouse (PC) or jumps to the tapped
-- point (phone) and is green when the spot is valid, red with the reason when not. It
-- uses the same Shared/Sim/Placement check as the server. Build zones of my buildings
-- are drawn as faint circles while the mode is on. Footprint and zones are GroundMarks,
-- drawn over the terrain's grass.
--   PC: click places (walls stay in the mode for the next segment), Esc / RMB cancels.
--   Phone (stage 9g): the plan stands in the middle of the view. It starts on the nearest free
--   spot (the view flies there), dragging the map moves it, a tap on the ground brings the view
--   (and the plan) there; the HUD shows "Place" and "Cancel".

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Placement = require(Shared:WaitForChild("Sim"):WaitForChild("Placement"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Signal = require(Common:WaitForChild("Signal"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local GroundMarks = require(script.Parent.GroundMarks)
local GroundHeight = require(script.Parent.GroundHeight)
local CameraController = require(script.Parent.CameraController)

local BuildMode = {}

BuildMode.btype = nil :: string?
BuildMode.cx = 0
BuildMode.cz = 0
BuildMode.valid = false
BuildMode.reason = nil :: string?
BuildMode.hasSpot = false
BuildMode.changed = Signal.new() -- (btype?)

local HIDDEN = CFrame.new(0, -500, 0)
local GOOD = Color3.fromRGB(110, 230, 120)
local BAD = Color3.fromRGB(240, 80, 70)
local PLATFORM = 0.9 -- BuildingView's platform under every building

local folder: Folder
local ghost: Part
local footprint: BoxHandleAdornment -- drawn over the grass: the exact cells
local frame -- its square outline
-- Build zones: a faint fill and a bright edge per building (drawn over the grass).
local zones: { { fill: CylinderHandleAdornment, edge: CylinderHandleAdornment } } = {}
local placing = false

-- Ground point under a viewport position (GetMouseLocation coordinates).
function BuildMode.groundPoint(screenPos: Vector2): Vector3?
	local camera = Workspace.CurrentCamera
	local ray = camera:ViewportPointToRay(screenPos.X, screenPos.Y)
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local t = -ray.Origin.Y / ray.Direction.Y
	if t <= 0 then
		return nil
	end
	return ray.Origin + ray.Direction * t
end

local function touchMode(): boolean
	return UserInputService.TouchEnabled and not UserInputService.MouseEnabled
end

function BuildMode.isActive(): boolean
	return BuildMode.btype ~= nil
end

function BuildMode.usesConfirm(): boolean
	return touchMode()
end

-- Footprint min corner so that the footprint is centred on a world point.
local function cellsFor(btype: string, x: number, z: number): (number, number)
	local size = RulesConfig.buildings[btype].size
	local c = MapConfig.cellSize
	local cx = math.floor((x + MapConfig.halfSize) / c - size / 2 + 0.5)
	local cz = math.floor((z + MapConfig.halfSize) / c - size / 2 + 0.5)
	return cx, cz
end

local function evaluate()
	local btype = BuildMode.btype
	local world = MatchStore.world
	local seat = MatchStore.mySeat()
	local state = MatchStore.state
	if not btype or not world or not seat or not state or not BuildMode.hasSpot then
		BuildMode.valid = false
		BuildMode.reason = nil
		return
	end
	local ok, err = Placement.check(world, state.buildings, seat, btype, BuildMode.cx, BuildMode.cz)
	if ok then
		err = Controller.buildBlock(btype)
		ok = err == nil
	end
	BuildMode.valid = ok
	BuildMode.reason = err
end

-- The nearest spot to (cx, cz) where btype may stand, searched ring by ring up to radius cells
-- (nil when there is none). Resources are not asked: only the ground and the build zones.
function BuildMode.nearestSpot(
	world,
	buildings,
	seat: number,
	btype: any,
	cx: number,
	cz: number,
	radius: number
): (number?, number?)
	if Placement.check(world, buildings, seat, btype, cx, cz) then
		return cx, cz
	end
	for r = 1, radius do
		local bx, bz, best = nil, nil, math.huge
		for dx = -r, r do
			for dz = -r, r do
				if math.max(math.abs(dx), math.abs(dz)) == r then
					local d = dx * dx + dz * dz
					if d < best and Placement.check(world, buildings, seat, btype, cx + dx, cz + dz) then
						bx, bz, best = cx + dx, cz + dz, d
					end
				end
			end
		end
		if bx then
			return bx, bz
		end
	end
	return nil, nil
end

function BuildMode.moveTo(x: number, z: number)
	if not BuildMode.btype then
		return
	end
	BuildMode.cx, BuildMode.cz = cellsFor(BuildMode.btype, x, z)
	BuildMode.hasSpot = true
	evaluate()
end

function BuildMode.begin(btype: string)
	if not Controller.canCommand() then
		return
	end
	BuildMode.btype = btype
	BuildMode.hasSpot = false
	Controller.selectBuilding(nil)
	-- Phones: the plan starts on the nearest free spot to the middle of the view, and the view
	-- flies there (it was put where the view looked, often red on a road or a tree)
	if touchMode() then
		local aim = CameraController.aimPoint()
		local cx, cz = cellsFor(btype, aim.X, aim.Z)
		local world, state, seat = MatchStore.world, MatchStore.state, MatchStore.mySeat()
		local sx, sz = nil, nil
		if world and state and seat then
			sx, sz = BuildMode.nearestSpot(world, state.buildings, seat, btype, cx, cz, 12)
		end
		if sx and sz then
			local x, z = MapConfig.rectCenter(sx, sz, RulesConfig.buildings[btype].size)
			CameraController.inspect(Vector3.new(x, 0, z))
		end
		BuildMode.moveTo(aim.X, aim.Z)
		if sx and sz then
			BuildMode.cx, BuildMode.cz = sx, sz
			evaluate()
		end
	end
	BuildMode.changed:fire(btype)
end

function BuildMode.cancel()
	if BuildMode.btype then
		BuildMode.btype = nil
		BuildMode.hasSpot = false
		BuildMode.changed:fire(nil)
	end
end

-- Sends the build request for the current spot. Walls stay in the mode.
function BuildMode.confirm()
	local btype = BuildMode.btype
	if not btype or placing then
		return
	end
	evaluate()
	if not BuildMode.valid then
		Controller.toast:fire(Controller.errorText(BuildMode.reason or "blocked"), "error")
		return
	end
	placing = true
	Controller.build(btype, BuildMode.cx, BuildMode.cz, function(ok: boolean)
		placing = false
		if ok and btype ~= "Palisade" and BuildMode.btype == btype then
			BuildMode.cancel()
		end
	end)
end

-- A world tap or click while placing (ground point under it).
function BuildMode.tap(point: Vector3)
	if touchMode() then
		-- the view goes there, and the plan in its middle with it
		CameraController.inspect(point)
		BuildMode.moveTo(point.X, point.Z)
		return
	end
	BuildMode.moveTo(point.X, point.Z)
	BuildMode.confirm()
end

local function zoneMarks(i: number)
	local z = zones[i]
	if not z then
		z = {
			fill = GroundMarks.ring(GOOD, 0.88, 0),
			edge = GroundMarks.ring(GOOD, 0.2, 1),
		}
		zones[i] = z
	end
	return z
end

function BuildMode.update()
	local btype = BuildMode.btype
	if btype and not Controller.canCommand() then
		BuildMode.cancel()
		btype = nil
	end
	if not btype then
		ghost.CFrame = HIDDEN
		footprint.Visible = false
		GroundMarks.hide(frame)
		for _, z in zones do
			z.fill.Visible = false
			z.edge.Visible = false
		end
		return
	end
	-- the plan follows the mouse (PC) or stands in the middle of the view (phone)
	local point = if touchMode()
		then CameraController.aimPoint()
		else BuildMode.groundPoint(UserInputService:GetMouseLocation())
	if point then
		local cx, cz = cellsFor(btype, point.X, point.Z)
		if cx ~= BuildMode.cx or cz ~= BuildMode.cz or not BuildMode.hasSpot then
			BuildMode.cx, BuildMode.cz = cx, cz
			BuildMode.hasSpot = true
		end
	end
	evaluate() -- resources and occupancy change while the ghost stands still
	if BuildMode.hasSpot then
		local size = RulesConfig.buildings[btype].size
		local span = size * MapConfig.cellSize
		local x, z = MapConfig.rectCenter(BuildMode.cx, BuildMode.cz, size)
		local color = if BuildMode.valid then GOOD else BAD
		-- a translucent block standing on the ground where the building's platform will be,
		-- and the footprint painted on top: square on the grid cells, like the building itself
		local ground = GroundHeight.footprint(x, z, span) + PLATFORM
		ghost.Size = Vector3.new(span, 2.4, span)
		ghost.CFrame = CFrame.new(x, ground + 1.2, z)
		ghost.Color = color
		footprint.Size = Vector3.new(span, 0.1, span)
		footprint.CFrame = GroundMarks.at(x, z, ground)
		footprint.Color3 = color
		footprint.Visible = true
		GroundMarks.setColor(frame, color)
		GroundMarks.placeSquare(frame, x, z, span, 0.5, ground)
	else
		ghost.CFrame = HIDDEN
		footprint.Visible = false
		GroundMarks.hide(frame)
	end
	-- Build zones (a storehouse may also stand outside them, away from enemies).
	local n = 0
	if btype ~= "Storehouse" then
		for _, b in MatchStore.myBuildings() do
			local zone = RulesConfig.buildings[b.btype].zone
			if b.built and zone > 0 then
				n += 1
				local marks = zoneMarks(n)
				local x, z = MatchStore.buildingCenter(b)
				local r = zone + RulesConfig.buildings[b.btype].size * MapConfig.cellSize / 2
				GroundMarks.placeRing(marks.fill, x, z, r)
				GroundMarks.placeRing(marks.edge, x, z, r, 0.7)
			end
		end
	end
	for i = n + 1, #zones do
		zones[i].fill.Visible = false
		zones[i].edge.Visible = false
	end
end

function BuildMode.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_BuildMode"
	folder.Parent = Workspace
	ghost = Instance.new("Part")
	ghost.Name = "Ghost"
	ghost.Anchored = true
	ghost.CanCollide = false
	ghost.CanQuery = false
	ghost.CanTouch = false
	ghost.CastShadow = false
	ghost.Material = Enum.Material.Neon
	ghost.Transparency = 0.7
	ghost.CFrame = HIDDEN
	ghost.Parent = folder
	footprint = GroundMarks.box(GOOD, 0.45, 2)
	frame = GroundMarks.square(GOOD, 0.05, 3)
end

return BuildMode
