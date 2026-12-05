--!strict
-- "Valley of Beacons": the road graph of the first arena.
-- Plan coordinates are X/Z, north is -Z. The northern quarter is described once and
-- rotated by 90/180/270 degrees, so every camp has the same route lengths.

local Types = require("./Types")

type MapNode = Types.MapNode
type MapEdge = Types.MapEdge

local MapConfig = {}

MapConfig.arenaSize = 420
MapConfig.halfSize = 210
MapConfig.groundY = 0
MapConfig.roadWidth = 14
MapConfig.sideBeaconRadius = 18
MapConfig.centerRadius = 22
MapConfig.baseSafeRadius = 22
MapConfig.slotRadius = 3.5 -- parking slots inside a beacon ring: max spread 7 studs < melee range 8
MapConfig.baseSlotRadius = 9
MapConfig.lobby = { x = 0, z = 300 } -- spawn platform outside the arena walls

local DIRS = { "N", "E", "S", "W" }
local DIAGONALS = { "NE", "SE", "SW", "NW" }

-- Rotates a point by k * 90 degrees clockwise as seen from above (N -> E -> S -> W).
local function rotate(x: number, z: number, k: number): (number, number)
	for _ = 1, k % 4 do
		x, z = -z, x
	end
	-- Avoid "-0" noise in configs.
	if math.abs(x) < 1e-9 then
		x = 0
	end
	if math.abs(z) < 1e-9 then
		z = 0
	end
	return x, z
end
MapConfig.rotate = rotate

local nodes: { MapNode } = {}
local nodeById: { [string]: MapNode } = {}
local edges: { MapEdge } = {}
local edgeSet: { [string]: boolean } = {}

local function addNode(node: MapNode)
	if nodeById[node.id] then
		return
	end
	table.insert(nodes, node)
	nodeById[node.id] = node
end

local function addEdge(a: string, b: string)
	local key = if a < b then a .. "|" .. b else b .. "|" .. a
	if edgeSet[key] then
		return
	end
	edgeSet[key] = true
	local na, nb = nodeById[a], nodeById[b]
	assert(na and nb, "edge references unknown node " .. a .. " / " .. b)
	local length = math.sqrt((na.x - nb.x) ^ 2 + (na.z - nb.z) ^ 2)
	table.insert(edges, { a = a, b = b, length = length })
end

addNode({ id = "C", x = 0, z = 0, kind = "Center", radius = MapConfig.centerRadius, nameKey = "node.C" })

for k = 0, 3 do
	local dir = DIRS[k + 1]
	local right = DIAGONALS[k + 1] -- NE for the northern camp
	local bx, bz = rotate(0, -160, k)
	local jx, jz = rotate(0, -100, k)
	local ox, oz = rotate(70, -70, k)
	addNode({
		id = "B_" .. dir,
		x = bx,
		z = bz,
		kind = "Base",
		seat = k + 1,
		radius = MapConfig.baseSafeRadius,
		nameKey = "node.Base",
	})
	addNode({ id = "J_" .. dir, x = jx, z = jz, kind = "Junction", radius = 0, nameKey = "node.Junction" })
	addNode({
		id = "O_" .. right,
		x = ox,
		z = oz,
		kind = "Beacon",
		radius = MapConfig.sideBeaconRadius,
		nameKey = "node.O_" .. right,
	})
end

for k = 0, 3 do
	local dir = DIRS[k + 1]
	local right = "O_" .. DIAGONALS[k + 1]
	local left = "O_" .. DIAGONALS[(k + 3) % 4 + 1]
	local base = "B_" .. dir
	local junction = "J_" .. dir
	addEdge(base, junction)
	addEdge(base, right)
	addEdge(base, left)
	addEdge(junction, right)
	addEdge(junction, left)
	addEdge(junction, "C")
end

MapConfig.nodes = nodes
MapConfig.nodeById = nodeById
MapConfig.edges = edges

-- Seat 1..4 -> camp N, E, S, W.
MapConfig.baseIdBySeat = { "B_N", "B_E", "B_S", "B_W" }
-- Order targets in a stable order: four side beacons, then the center.
MapConfig.beaconIds = { "O_NE", "O_SE", "O_SW", "O_NW", "C" }

function MapConfig.node(id: string): MapNode
	local node = nodeById[id]
	assert(node, "unknown node " .. tostring(id))
	return node
end

function MapConfig.isBeacon(id: string): boolean
	local node = nodeById[id]
	return node ~= nil and (node.kind == "Beacon" or node.kind == "Center")
end

-- Parking offset of a squad at a destination node. Every seat/slot pair gets its own
-- angle so formations do not merge, while staying inside the capture ring.
function MapConfig.slotOffset(nodeId: string, seat: number, slot: number): (number, number)
	local node = MapConfig.node(nodeId)
	local radius = if node.kind == "Base" then MapConfig.baseSlotRadius else MapConfig.slotRadius
	local index = (seat - 1) * 3 + (slot - 1) -- 0..11
	local angle = index * (math.pi * 2 / 12)
	if node.kind == "Base" then
		-- Spread the three slots of the owner in front of the camp, towards the center.
		local toCenter = math.atan2(-node.z, -node.x)
		angle = toCenter + (slot - 2) * 0.9
	end
	return math.cos(angle) * radius, math.sin(angle) * radius
end

-- Direction (unit vector) from a seat's camp towards the center: used for the camera.
function MapConfig.forwardOfSeat(seat: number): (number, number)
	local base = MapConfig.node(MapConfig.baseIdBySeat[seat])
	local len = math.sqrt(base.x * base.x + base.z * base.z)
	return -base.x / len, -base.z / len
end

return MapConfig
