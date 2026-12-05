--!nonstrict
-- Placing a building. A ghost footprint follows the mouse (PC) or jumps to the tapped
-- point (phone) and is green when the spot is valid, red with the reason when not. It
-- uses the same Shared/Sim/Placement check as the server. Build zones of my buildings
-- are drawn as faint circles while the mode is on.
--   PC: click places (walls stay in the mode for the next segment), Esc / RMB cancels.
--   Phone: tap moves the ghost, the HUD shows "Place" and "Cancel".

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

local BuildMode = {}

BuildMode.btype = nil :: string?
BuildMode.cx = 0
BuildMode.cz = 0
BuildMode.valid = false
BuildMode.reason = nil :: string?
BuildMode.hasSpot = false
BuildMode.changed = Signal.new() -- (btype?)

local HIDDEN = CFrame.new(0, -500, 0)
local FLAT = CFrame.Angles(0, 0, math.rad(90))
local GOOD = Color3.fromRGB(110, 230, 120)
local BAD = Color3.fromRGB(240, 80, 70)

local folder: Folder
local ghost: Part
local outline: SelectionBox
local zoneDiscs: { Part } = {}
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
	-- Phones: start in front of the camera focus so the ghost is visible at once.
	if touchMode() then
		local camera = Workspace.CurrentCamera
		local size = camera.ViewportSize
		local point = BuildMode.groundPoint(Vector2.new(size.X / 2, size.Y / 2))
		if point then
			BuildMode.moveTo(point.X, point.Z)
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
	BuildMode.moveTo(point.X, point.Z)
	if not touchMode() then
		BuildMode.confirm()
	end
end

local function disc(): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Shape = Enum.PartType.Cylinder
	p.Material = Enum.Material.Neon
	p.Transparency = 0.85
	p.Color = GOOD
	p.CFrame = HIDDEN
	p.Parent = folder
	return p
end

function BuildMode.update()
	local btype = BuildMode.btype
	if btype and not Controller.canCommand() then
		BuildMode.cancel()
		btype = nil
	end
	if not btype then
		ghost.CFrame = HIDDEN
		outline.Visible = false
		for _, d in zoneDiscs do
			d.CFrame = HIDDEN
		end
		return
	end
	if not touchMode() then
		local point = BuildMode.groundPoint(UserInputService:GetMouseLocation())
		if point then
			local cx, cz = cellsFor(btype, point.X, point.Z)
			if cx ~= BuildMode.cx or cz ~= BuildMode.cz or not BuildMode.hasSpot then
				BuildMode.cx, BuildMode.cz = cx, cz
				BuildMode.hasSpot = true
			end
		end
	end
	evaluate() -- resources and occupancy change while the ghost stands still
	if BuildMode.hasSpot then
		local size = RulesConfig.buildings[btype].size
		local span = size * MapConfig.cellSize
		local x, z = MapConfig.rectCenter(BuildMode.cx, BuildMode.cz, size)
		ghost.Size = Vector3.new(span, 1.2, span)
		ghost.CFrame = CFrame.new(x, 0.6, z)
		ghost.Color = if BuildMode.valid then GOOD else BAD
		outline.Color3 = ghost.Color
		outline.Visible = true
	else
		ghost.CFrame = HIDDEN
		outline.Visible = false
	end
	-- Build zones (a storehouse may also stand outside them, away from enemies).
	local n = 0
	if btype ~= "Storehouse" then
		for _, b in MatchStore.myBuildings() do
			local zone = RulesConfig.buildings[b.btype].zone
			if b.built and zone > 0 then
				n += 1
				local d = zoneDiscs[n]
				if not d then
					d = disc()
					zoneDiscs[n] = d
				end
				local x, z = MatchStore.buildingCenter(b)
				local r = zone + RulesConfig.buildings[b.btype].size * MapConfig.cellSize / 2
				d.Size = Vector3.new(0.1, r * 2, r * 2)
				d.CFrame = CFrame.new(x, 0.08, z) * FLAT
			end
		end
	end
	for i = n + 1, #zoneDiscs do
		zoneDiscs[i].CFrame = HIDDEN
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
	ghost.Transparency = 0.55
	ghost.CFrame = HIDDEN
	ghost.Parent = folder
	outline = Instance.new("SelectionBox")
	outline.Adornee = ghost
	outline.LineThickness = 0.2
	outline.SurfaceTransparency = 1
	outline.Visible = false
	outline.Parent = folder
end

return BuildMode
