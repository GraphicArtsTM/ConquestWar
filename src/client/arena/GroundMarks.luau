--!nonstrict
-- Markings painted on the ground: build zones, the building ghost, route chevrons,
-- selection rings, the rally flag's circle. The arena is Roblox Terrain with grass blades
-- that cover anything lying flat on it, so every marking is a handle adornment drawn on
-- top of the world (AlwaysOnTop), slightly transparent. They all hang on one invisible
-- anchor at the origin, so an adornment's CFrame is simply its world CFrame.

local Workspace = game:GetService("Workspace")

local GroundMarks = {}

local FLAT = CFrame.Angles(math.rad(90), 0, 0) -- cylinder adornments stand along their Z axis
local Y = 0.2

local anchor: BasePart? = nil

local function getAnchor(): BasePart
	if anchor and anchor.Parent then
		return anchor
	end
	local part = Instance.new("Part")
	part.Name = "FB_GroundMarks"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.CFrame = CFrame.new()
	part.Parent = Workspace
	anchor = part
	return part
end

local function setup(adornment, color: Color3, transparency: number, zIndex: number?)
	local a = getAnchor()
	adornment.Adornee = a
	adornment.AlwaysOnTop = true
	adornment.ZIndex = zIndex or 1
	adornment.Color3 = color
	adornment.Transparency = transparency
	adornment.Visible = false
	adornment.Parent = a
	return adornment
end

-- A ring (or a filled disc with width = radius). Place with GroundMarks.placeRing.
function GroundMarks.ring(color: Color3, transparency: number, zIndex: number?): CylinderHandleAdornment
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Height = 0.1
	ring.Radius = 1
	ring.InnerRadius = 0
	return setup(ring, color, transparency, zIndex)
end

function GroundMarks.placeRing(ring: CylinderHandleAdornment, x: number, z: number, radius: number, width: number?)
	ring.Radius = radius
	ring.InnerRadius = if width then math.max(0, radius - width) else 0
	ring.CFrame = CFrame.new(x, Y, z) * FLAT
	ring.Visible = true
end

-- A flat box (footprints, route chevrons). Place with `box.CFrame = ...; box.Visible = true`.
function GroundMarks.box(color: Color3, transparency: number, zIndex: number?): BoxHandleAdornment
	local box = Instance.new("BoxHandleAdornment")
	box.Size = Vector3.new(1, 0.1, 1)
	return setup(box, color, transparency, zIndex)
end

function GroundMarks.at(x: number, z: number, ground: number?): CFrame
	return CFrame.new(x, (ground or 0) + Y, z)
end

-- A square outline of `span` studs around (x, z): four thin boxes.
function GroundMarks.square(color: Color3, transparency: number, zIndex: number?)
	local edges = {}
	for i = 1, 4 do
		edges[i] = GroundMarks.box(color, transparency, zIndex)
	end
	return edges
end

function GroundMarks.placeSquare(edges, x: number, z: number, span: number, thickness: number, ground: number?)
	local h = span / 2
	local specs = {
		{ 0, -h, span + thickness, thickness },
		{ 0, h, span + thickness, thickness },
		{ -h, 0, thickness, span },
		{ h, 0, thickness, span },
	}
	for i, s in specs do
		local e = edges[i]
		e.Size = Vector3.new(s[3], 0.1, s[4])
		e.CFrame = CFrame.new(x + s[1], (ground or 0) + Y, z + s[2])
		e.Visible = true
	end
end

function GroundMarks.hide(list)
	for _, a in list do
		a.Visible = false
	end
end

function GroundMarks.setColor(list, color: Color3)
	for _, a in list do
		a.Color3 = color
	end
end

return GroundMarks
