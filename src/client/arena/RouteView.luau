--!nonstrict
-- Shows the planned route of squads after the server accepts an order: a row of
-- chevrons that run towards the target, then fade. The chevrons are GroundMarks (drawn over
-- the terrain's grass), and the goal gets a ring that shrinks onto it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Grid = require(Shared:WaitForChild("Sim"):WaitForChild("Grid"))

local MatchStore = require(script.Parent.MatchStore)
local GroundMarks = require(script.Parent.GroundMarks)

local RouteView = {}

local LIFETIME = 3.0
local FADE = 0.8
local SPACING = 5
local SPEED = 9 -- studs per second the chevrons run
local Y = 0.45
local ARM = 1.7
local ARM_ANGLE = math.rad(38)
local MAX_CHEVRONS = 60

type Route = {
	points: { Vector3 },
	lengths: { number }, -- cumulative
	total: number,
	arms: { BoxHandleAdornment },
	goal: CylinderHandleAdornment,
	born: number,
}

local routes: { Route } = {}
local pool: { BoxHandleAdornment } = {}
local ringPool: { CylinderHandleAdornment } = {}

local function arm(color: Color3): BoxHandleAdornment
	local a = table.remove(pool)
	if not a then
		a = GroundMarks.box(color, 0.15, 4)
		a.Size = Vector3.new(0.45, 0.1, ARM)
	end
	a.Color3 = color
	a.Transparency = 0.15
	a.Visible = true
	return a
end

local function goalRing(color: Color3): CylinderHandleAdornment
	local r = table.remove(ringPool) or GroundMarks.ring(color, 0.2, 4)
	r.Color3 = color
	return r
end

local function release(route: Route)
	for _, a in route.arms do
		a.Visible = false
		table.insert(pool, a)
	end
	route.arms = {}
	route.goal.Visible = false
	table.insert(ringPool, route.goal)
end

function RouteView.start() end

local function draw(points: { Vector3 }, color: Color3)
	local lengths = { 0 }
	local total = 0
	for i = 2, #points do
		total += (points[i] - points[i - 1]).Magnitude
		lengths[i] = total
	end
	if total < 1 then
		return
	end
	local count = math.min(MAX_CHEVRONS, math.floor(total / SPACING))
	local arms = {}
	for _ = 1, count * 2 do
		table.insert(arms, arm(color))
	end
	table.insert(
		routes,
		{ points = points, lengths = lengths, total = total, arms = arms, goal = goalRing(color), born = os.clock() }
	)
end

-- Route from a unit position to a point: the same grid path search as the server
-- (on the client's copy of the world), so the preview follows forests and walls.
function RouteView.showPath(x: number, z: number, tx: number, tz: number, color: Color3)
	local world = MatchStore.world
	if not world then
		RouteView.showLine(x, z, tx, tz, color)
		return
	end
	local path = Grid.findPath(world, x, z, tx, tz, 2500)
	local points = { Vector3.new(x, Y, z) }
	for _, p in path do
		table.insert(points, Vector3.new(p.x, Y, p.z))
	end
	if #points < 2 then
		table.insert(points, Vector3.new(tx, Y, tz))
	end
	draw(points, color)
end

function RouteView.showLine(x: number, z: number, tx: number, tz: number, color: Color3)
	draw({ Vector3.new(x, Y, z), Vector3.new(tx, Y, tz) }, color)
end

local function sample(route: Route, s: number): (Vector3, Vector3)
	local points, lengths = route.points, route.lengths
	for i = 2, #points do
		if s <= lengths[i] or i == #points then
			local segment = lengths[i] - lengths[i - 1]
			local t = if segment > 0 then math.clamp((s - lengths[i - 1]) / segment, 0, 1) else 0
			local dir = points[i] - points[i - 1]
			if dir.Magnitude < 1e-4 then
				dir = Vector3.new(0, 0, -1)
			end
			return points[i - 1]:Lerp(points[i], t), dir.Unit
		end
	end
	return points[#points], Vector3.new(0, 0, -1)
end

function RouteView.update()
	local now = os.clock()
	for i = #routes, 1, -1 do
		local route = routes[i]
		local age = now - route.born
		if age >= LIFETIME then
			release(route)
			table.remove(routes, i)
		else
			local transparency = if age > LIFETIME - FADE then 0.15 + 0.85 * (age - (LIFETIME - FADE)) / FADE else 0.15
			local offset = (age * SPEED) % SPACING
			local last = route.points[#route.points]
			local shrink = math.max(0, 1 - age / 0.6)
			GroundMarks.placeRing(route.goal, last.X, last.Z, 2.2 + shrink * 5, 0.5)
			route.goal.Transparency = transparency
			local count = #route.arms // 2
			for c = 1, count do
				local s = (c - 1) * SPACING + offset + 1
				local pos, dir = sample(route, math.min(s, route.total))
				local tip = CFrame.lookAt(pos, pos + dir)
				local left, right = route.arms[c * 2 - 1], route.arms[c * 2]
				-- A ">" pointing along the route: two arms extending backwards from the tip.
				left.CFrame = tip * CFrame.Angles(0, ARM_ANGLE, 0) * CFrame.new(0, 0, ARM / 2)
				right.CFrame = tip * CFrame.Angles(0, -ARM_ANGLE, 0) * CFrame.new(0, 0, ARM / 2)
				left.Transparency = transparency
				right.Transparency = transparency
			end
		end
	end
end

function RouteView.clear()
	for _, route in routes do
		release(route)
	end
	routes = {}
end

return RouteView
