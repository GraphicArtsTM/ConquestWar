--!nonstrict
-- Draws the planned road route of squads after the server accepts an order, then fades it.
-- Uses the same Shared road graph as the server, so the preview matches the real path.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Graph = require(Shared:WaitForChild("Sim"):WaitForChild("Graph"))

local RouteView = {}

local LIFETIME = 2.8
local folder: Folder
local routes: { { parts: { BasePart }, born: number } } = {}

local function segment(a: Vector3, b: Vector3, color: Color3): BasePart?
	local length = (b - a).Magnitude
	if length < 0.5 then
		return nil
	end
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Size = Vector3.new(0.7, 0.1, length)
	part.CFrame = CFrame.lookAt((a + b) / 2, b)
	part.Transparency = 0.25
	part.Parent = folder
	return part
end

function RouteView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Routes"
	folder.Parent = Workspace
end

-- points: list of Vector3 on the ground
local function draw(points: { Vector3 }, color: Color3)
	local parts = {}
	for i = 1, #points - 1 do
		local part = segment(points[i], points[i + 1], color)
		if part then
			table.insert(parts, part)
		end
	end
	table.insert(routes, { parts = parts, born = os.clock() })
end

-- Route from a squad position to a destination node (+ its parking slot).
function RouteView.showToNode(seat: number, slot: number, x: number, z: number, destId: string, color: Color3)
	local startId = Graph.nearestNode(x, z, seat)
	local path = Graph.path(startId, destId, seat)
	if not path then
		return
	end
	local y = 0.45
	local points = { Vector3.new(x, y, z) }
	for i, id in path do
		local node = MapConfig.node(id)
		-- Skip the first node when we are already past it towards the second one.
		if not (i == 1 and #path > 1) or (Vector3.new(node.x, y, node.z) - points[1]).Magnitude > 2 then
			table.insert(points, Vector3.new(node.x, y, node.z))
		end
	end
	local ox, oz = MapConfig.slotOffset(destId, seat, slot)
	local dest = MapConfig.node(destId)
	table.insert(points, Vector3.new(dest.x + ox, y, dest.z + oz))
	draw(points, color)
end

function RouteView.showLine(x: number, z: number, tx: number, tz: number, color: Color3)
	draw({ Vector3.new(x, 0.45, z), Vector3.new(tx, 0.45, tz) }, color)
end

function RouteView.update()
	local now = os.clock()
	for i = #routes, 1, -1 do
		local route = routes[i]
		local age = now - route.born
		if age >= LIFETIME then
			for _, part in route.parts do
				part:Destroy()
			end
			table.remove(routes, i)
		elseif age > LIFETIME - 0.8 then
			local t = (age - (LIFETIME - 0.8)) / 0.8
			for _, part in route.parts do
				part.Transparency = 0.25 + 0.75 * t
			end
		end
	end
end

function RouteView.clear()
	for _, route in routes do
		for _, part in route.parts do
			part:Destroy()
		end
	end
	routes = {}
end

return RouteView
