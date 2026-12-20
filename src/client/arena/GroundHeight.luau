--!nonstrict
-- Height of the terrain surface at a point, so figures, workers, flags and props stand
-- on the ground instead of in it (rock mounds, river banks and slopes are not flat).
-- Samples are raycasts against Terrain only, taken lazily on a 2-stud grid, cached, and
-- blended between the four nearest samples so a walking figure rises smoothly.
-- Water counts as the plain ground level (0): units wade, bridges stay level.
-- WorldView calls reset() after it repaints the terrain of a new match.

local Workspace = game:GetService("Workspace")

local GroundHeight = {}

local STEP = 2
local TOP = 40
local MIN_Y, MAX_Y = -1.5, 8

local cache: { [number]: number } = {}
local params: RaycastParams? = nil

local function rayParams(): RaycastParams
	if not params then
		local p = RaycastParams.new()
		p.FilterType = Enum.RaycastFilterType.Include
		p.FilterDescendantsInstances = { Workspace.Terrain }
		p.IgnoreWater = false
		params = p
	end
	return params :: RaycastParams
end

local function sample(gx: number, gz: number): number
	local key = gx * 65536 + gz
	local y = cache[key]
	if y then
		return y
	end
	y = 0
	local ok, hit = pcall(function()
		return Workspace:Raycast(Vector3.new(gx * STEP, TOP, gz * STEP), Vector3.new(0, -TOP * 2, 0), rayParams())
	end)
	if ok and hit then
		if hit.Material == Enum.Material.Water then
			y = 0
		else
			y = math.clamp(hit.Position.Y, MIN_Y, MAX_Y)
		end
	end
	cache[key] = y
	return y
end

-- Surface height at (x, z), smooth between samples.
function GroundHeight.at(x: number, z: number): number
	local fx, fz = x / STEP, z / STEP
	local gx, gz = math.floor(fx), math.floor(fz)
	local tx, tz = fx - gx, fz - gz
	local a, b = sample(gx, gz), sample(gx + 1, gz)
	local c, d = sample(gx, gz + 1), sample(gx + 1, gz + 1)
	local top = a + (b - a) * tx
	local bottom = c + (d - c) * tx
	return top + (bottom - top) * tz
end

-- Highest surface over a small area (a prop that must not sink anywhere under it).
function GroundHeight.peak(x: number, z: number, radius: number): number
	local best = GroundHeight.at(x, z)
	for k = 0, 7 do
		local a = k * math.pi / 4
		best = math.max(best, GroundHeight.at(x + math.cos(a) * radius, z + math.sin(a) * radius))
	end
	return best
end

-- Ground a building's platform stands on: the mean of five samples over a footprint of
-- `span` studs around (x, z), kept in a small band. BuildMode draws its plan at this height.
function GroundHeight.footprint(x: number, z: number, span: number): number
	local ground = 0
	for _, o in { { 0, 0 }, { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		ground += GroundHeight.at(x + o[1] * span * 0.3, z + o[2] * span * 0.3) / 5
	end
	return math.clamp(ground, -0.5, 3)
end

-- Forget samples near a point (the terrain there was repainted).
function GroundHeight.invalidate(x: number, z: number, radius: number)
	local g0x, g1x = math.floor((x - radius) / STEP) - 1, math.ceil((x + radius) / STEP) + 1
	local g0z, g1z = math.floor((z - radius) / STEP) - 1, math.ceil((z + radius) / STEP) + 1
	for gx = g0x, g1x do
		for gz = g0z, g1z do
			cache[gx * 65536 + gz] = nil
		end
	end
end

function GroundHeight.reset()
	table.clear(cache)
end

return GroundHeight
