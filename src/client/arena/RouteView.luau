--!nonstrict
-- Shows the planned road route of squads after the server accepts an order: a row of
-- chevrons that run towards the target, then fade. Uses the same Shared road graph as
-- the server, so the preview matches the real path.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Graph = require(Shared:WaitForChild("Sim"):WaitForChild("Graph"))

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
	arms: { BasePart },
	born: number,
}

local folder: Folder
local routes: { Route } = {}
local pool: { BasePart } = {}

local function arm(color: Color3): BasePart
	local part = table.remove(pool)
	if not part then
		part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Size = Vector3.new(0.38, 0.12, ARM)
		part.Parent = folder
	end
	part.Color = color
	part.Transparency = 0.15
	return part
end

local function release(route: Route)
	for _, part in route.arms do
		part.CFrame = CFrame.new(0, -500, 0)
		table.insert(pool, part)
	end
	route.arms = {}
end

function RouteView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Routes"
	folder.Parent = Workspace
end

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
	table.insert(routes, { points = points, lengths = lengths, total = total, arms = arms, born = os.clock() })
end

-- Route from a squad position to a destination node (+ its parking slot).
function RouteView.showToNode(seat: number, slot: number, x: number, z: number, destId: string, color: Color3)
	local startId = Graph.nearestNode(x, z, seat)
	local path = Graph.path(startId, destId, seat)
	if not path then
		return
	end
	local points = { Vector3.new(x, Y, z) }
	for i, id in path do
		local node = MapConfig.node(id)
		local p = Vector3.new(node.x, Y, node.z)
		-- Skip the first node if we are already next to it.
		if i > 1 or #path == 1 or (p - points[1]).Magnitude > 2 then
			table.insert(points, p)
		end
	end
	local ox, oz = MapConfig.slotOffset(destId, seat, slot)
	local dest = MapConfig.node(destId)
	table.insert(points, Vector3.new(dest.x + ox, Y, dest.z + oz))
	draw(points, color)
end

-- Route to a point on the road network (the cargo marker).
function RouteView.showToPoint(seat: number, x: number, z: number, px: number, pz: number, color: Color3)
	local a, b, qx, qz = Graph.nearestEdgePoint(px, pz, seat)
	local startId = Graph.nearestNode(x, z, seat)
	local na, nb = MapConfig.node(a), MapConfig.node(b)
	local viaA = Graph.distance(startId, a, seat) + math.sqrt((na.x - qx) ^ 2 + (na.z - qz) ^ 2)
	local viaB = Graph.distance(startId, b, seat) + math.sqrt((nb.x - qx) ^ 2 + (nb.z - qz) ^ 2)
	local endId = if viaA <= viaB then a else b
	local path = Graph.path(startId, endId, seat) or { startId }
	local points = { Vector3.new(x, Y, z) }
	for _, id in path do
		local node = MapConfig.node(id)
		table.insert(points, Vector3.new(node.x, Y, node.z))
	end
	table.insert(points, Vector3.new(qx, Y, qz))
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
	local parts, cframes = {}, {}
	for i = #routes, 1, -1 do
		local route = routes[i]
		local age = now - route.born
		if age >= LIFETIME then
			release(route)
			table.remove(routes, i)
		else
			local transparency = if age > LIFETIME - FADE then 0.15 + 0.85 * (age - (LIFETIME - FADE)) / FADE else 0.15
			local offset = (age * SPEED) % SPACING
			local count = #route.arms // 2
			for c = 1, count do
				local s = (c - 1) * SPACING + offset + 1
				local pos, dir = sample(route, math.min(s, route.total))
				local tip = CFrame.lookAt(pos, pos + dir)
				local left, right = route.arms[c * 2 - 1], route.arms[c * 2]
				-- A ">" pointing along the route: two arms extending backwards from the tip.
				table.insert(parts, left)
				table.insert(cframes, tip * CFrame.Angles(0, ARM_ANGLE, 0) * CFrame.new(0, 0, ARM / 2))
				table.insert(parts, right)
				table.insert(cframes, tip * CFrame.Angles(0, -ARM_ANGLE, 0) * CFrame.new(0, 0, ARM / 2))
				left.Transparency = transparency
				right.Transparency = transparency
			end
		end
	end
	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function RouteView.clear()
	for _, route in routes do
		release(route)
	end
	routes = {}
end

return RouteView
