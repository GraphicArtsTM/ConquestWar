--!strict
-- Fixed geometry of the arena: the cell grid, the four camps and the five beacons.
-- Terrain (forests, rocks, ponds, mines) is generated per match by Sim/WorldGen with
-- 90-degree rotational symmetry, so every camp has the same chances.
-- Plan coordinates are X/Z, north is -Z. Seat 1..4 -> camp N, E, S, W.

local Types = require("./Types")

type MapNode = Types.MapNode

local MapConfig = {}

MapConfig.gridSize = 128 -- cells per side
MapConfig.cellSize = 4 -- studs per cell
MapConfig.arenaSize = MapConfig.gridSize * MapConfig.cellSize -- 512
MapConfig.halfSize = MapConfig.arenaSize / 2 -- 256
MapConfig.groundY = 0
MapConfig.sideBeaconRadius = 18
MapConfig.centerRadius = 22
MapConfig.lobby = { x = 0, z = 340 } -- spawn platform outside the arena walls

-- Town Hall of the northern camp (footprint min corner, cells). Other camps are rotations.
MapConfig.townHallCell = { cx = 62, cz = 11 }
MapConfig.townHallSize = 5

local W = MapConfig.gridSize

function MapConfig.cellCenter(cx: number, cz: number): (number, number)
	local c = MapConfig.cellSize
	return -MapConfig.halfSize + (cx + 0.5) * c, -MapConfig.halfSize + (cz + 0.5) * c
end

function MapConfig.cellOf(x: number, z: number): (number, number)
	local c = MapConfig.cellSize
	local cx = math.floor((x + MapConfig.halfSize) / c)
	local cz = math.floor((z + MapConfig.halfSize) / c)
	return math.clamp(cx, 0, W - 1), math.clamp(cz, 0, W - 1)
end

function MapConfig.index(cx: number, cz: number): number
	return cz * W + cx + 1
end

function MapConfig.cellOfIndex(i: number): (number, number)
	local k = i - 1
	return k % W, k // W
end

function MapConfig.inGrid(cx: number, cz: number): boolean
	return cx >= 0 and cz >= 0 and cx < W and cz < W
end

-- Rotates a point by k * 90 degrees clockwise as seen from above (N -> E -> S -> W).
function MapConfig.rotate(x: number, z: number, k: number): (number, number)
	for _ = 1, k % 4 do
		x, z = -z, x
	end
	if math.abs(x) < 1e-9 then
		x = 0
	end
	if math.abs(z) < 1e-9 then
		z = 0
	end
	return x, z
end

function MapConfig.rotateCell(cx: number, cz: number, k: number): (number, number)
	for _ = 1, k % 4 do
		cx, cz = W - 1 - cz, cx
	end
	return cx, cz
end

-- Min corner of a size x size footprint after rotation.
function MapConfig.rotateRect(cx: number, cz: number, size: number, k: number): (number, number)
	for _ = 1, k % 4 do
		cx, cz = W - size - cz, cx
	end
	return cx, cz
end

-- World center of a footprint.
function MapConfig.rectCenter(cx: number, cz: number, size: number): (number, number)
	local c = MapConfig.cellSize
	return -MapConfig.halfSize + (cx + size / 2) * c, -MapConfig.halfSize + (cz + size / 2) * c
end

local nodes: { MapNode } = {}
local nodeById: { [string]: MapNode } = {}

local function addNode(node: MapNode)
	table.insert(nodes, node)
	nodeById[node.id] = node
end

addNode({ id = "C", x = 0, z = 0, kind = "Center", radius = MapConfig.centerRadius, nameKey = "node.C" })

local DIRS = { "N", "E", "S", "W" }
local DIAGONALS = { "NE", "SE", "SW", "NW" }
MapConfig.townHalls = {} :: { { cx: number, cz: number } }

for k = 0, 3 do
	local hx, hz = MapConfig.rotateRect(MapConfig.townHallCell.cx, MapConfig.townHallCell.cz, MapConfig.townHallSize, k)
	MapConfig.townHalls[k + 1] = { cx = hx, cz = hz }
	local bx, bz = MapConfig.rectCenter(hx, hz, MapConfig.townHallSize)
	addNode({
		id = "B_" .. DIRS[k + 1],
		x = bx,
		z = bz,
		kind = "Base",
		seat = k + 1,
		radius = 24,
		nameKey = "node.Base",
	})
	local ox, oz = MapConfig.rotate(120, -120, k)
	addNode({
		id = "O_" .. DIAGONALS[k + 1],
		x = ox,
		z = oz,
		kind = "Beacon",
		radius = MapConfig.sideBeaconRadius,
		nameKey = "node.O_" .. DIAGONALS[k + 1],
	})
end

MapConfig.nodes = nodes
MapConfig.nodeById = nodeById
MapConfig.baseIdBySeat = { "B_N", "B_E", "B_S", "B_W" }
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

-- Direction (unit vector) from a seat's camp towards the center: used for the camera.
function MapConfig.forwardOfSeat(seat: number): (number, number)
	local base = MapConfig.node(MapConfig.baseIdBySeat[seat])
	local len = math.sqrt(base.x * base.x + base.z * base.z)
	return -base.x / len, -base.z / len
end

return MapConfig
