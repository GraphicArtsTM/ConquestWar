--!strict
-- Fixed geometry of the arenas: the cell grid (the same 128 x 128 cells for every map) and,
-- per map, the camps and the beacons. Terrain (forests, rocks, water, mines) is generated per
-- match by Sim/WorldGen with the map's rotational symmetry, so every camp has the same chances.
-- Plan coordinates are X/Z, north is -Z.
--
-- Maps:
--   valley  "Valley of Beacons" - 4 camps (seat 1..4 -> N, E, S, W), 90-degree symmetry,
--           four side beacons on the diagonals and the center.
--   isthmus "Isthmus" (duel)    - 2 camps (seat 1, 2 -> N, S), 180-degree symmetry, a strip of
--           land between two seas cut by a river: beacons on two river islands and on the
--           islet in the middle of the ford.
--   frost   "Frost Vale"         - the valley in deep winter (its water is ice).
--   canyon  "Sunscar Canyon"     - 4 camps in the CORNERS (seat 1..4 -> NW, NE, SE, SW), 90-degree
--           symmetry: a desert canyon round an oasis lake; the center on its island, four
--           bridges; side beacons on the axes, each at the head of a gorge between two mesas.
--
-- One map is active at a time (`MapConfig.use`): the fields below (nodes, townHalls,
-- beaconIds...) always describe the active map. The server runs one match at a time, a
-- client shows one match, and MatchSim switches to its map whenever it steps.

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

export type MapDef = {
	key: string,
	nameKey: string,
	seats: number,
	-- quarter turns between neighbouring camps: 1 (four camps) or 2 (two camps)
	turn: number,
	-- Town Hall of the northern camp (footprint min corner, cells); the others are rotations
	townHallCell: { cx: number, cz: number },
	townHalls: { { cx: number, cz: number } },
	nodes: { MapNode },
	nodeById: { [string]: MapNode },
	baseIdBySeat: { string },
	beaconIds: { string },
	-- the center opens (and can be captured) after this tick
	centerOpenTick: number,
	-- a winter map (stage 7u): its water is ice (WorldGen), the views draw snow
	winter: boolean?,
	-- a desert map (stage 9m): the views draw sand, sandstone and palms, a warm light
	desert: boolean?,
	-- side beacon -> the two camps (seats) it lies between (2v2: the "rear" beacon of a team)
	neighbours: { [string]: { number } },
}

local function newMap(
	key: string,
	seats: number,
	hallCx: number,
	hallCz: number,
	openTick: number,
	dirs: { string }?
): MapDef
	local map: MapDef = {
		key = key,
		nameKey = "map." .. key,
		seats = seats,
		turn = 4 // seats,
		townHallCell = { cx = hallCx, cz = hallCz },
		townHalls = {},
		nodes = {},
		nodeById = {},
		baseIdBySeat = {},
		beaconIds = {},
		centerOpenTick = openTick,
		neighbours = {},
	}
	local center: MapNode =
		{ id = "C", x = 0, z = 0, kind = "Center", radius = MapConfig.centerRadius, nameKey = "node.C" }
	table.insert(map.nodes, center)
	map.nodeById.C = center
	dirs = dirs or if seats == 4 then { "N", "E", "S", "W" } else { "N", "S" }
	for i = 1, seats do
		local k = (i - 1) * map.turn
		local hx, hz = MapConfig.rotateRect(hallCx, hallCz, MapConfig.townHallSize, k)
		map.townHalls[i] = { cx = hx, cz = hz }
		local bx, bz = MapConfig.rectCenter(hx, hz, MapConfig.townHallSize)
		local base: MapNode = {
			id = "B_" .. (dirs :: { string })[i],
			x = bx,
			z = bz,
			kind = "Base",
			seat = i,
			radius = 24,
			nameKey = "node.Base",
		}
		table.insert(map.nodes, base)
		map.nodeById[base.id] = base
		map.baseIdBySeat[i] = base.id
	end
	return map
end

local function addBeacon(map: MapDef, id: string, x: number, z: number)
	local node: MapNode = {
		id = id,
		x = x,
		z = z,
		kind = "Beacon",
		radius = MapConfig.sideBeaconRadius,
		nameKey = "node." .. id,
	}
	table.insert(map.nodes, node)
	map.nodeById[id] = node
	table.insert(map.beaconIds, id)
end

-- Valley of Beacons: four camps, side beacons on the diagonals, the center opens at 2:00.
local valley = newMap("valley", 4, 62, 11, 1200)
for k, diag in { "NE", "SE", "SW", "NW" } do
	local x, z = MapConfig.rotate(120, -120, k - 1)
	addBeacon(valley, "O_" .. diag, x, z)
	valley.neighbours["O_" .. diag] = { k, k % 4 + 1 }
end
table.insert(valley.beaconIds, "C")

-- Isthmus: two camps, a beacon on each river island (west and east, a 180-degree turn of
-- each other) and the center on the islet in the ford, open at 1:30. The camps sit closer
-- to the middle than in the valley: the first fight comes sooner.
local isthmus = newMap("isthmus", 2, 62, 20, 900)
MapConfig.isthmusIsland = { x = -104, z = 12 } -- the western island; the eastern is (104, -12)
addBeacon(isthmus, "O_W", MapConfig.isthmusIsland.x, MapConfig.isthmusIsland.z)
addBeacon(isthmus, "O_E", -MapConfig.isthmusIsland.x, -MapConfig.isthmusIsland.z)
table.insert(isthmus.beaconIds, "C")

-- Frost Vale (stage 7u): the valley's camps and beacons in deep winter. Its streams and ponds
-- are ice (walkable, slow like the ford), so the ways between camps are new; the rules are the
-- valley's.
local frost = newMap("frost", 4, 62, 11, 1200)
frost.winter = true
for k, diag in { "NE", "SE", "SW", "NW" } do
	local x, z = MapConfig.rotate(120, -120, k - 1)
	addBeacon(frost, "O_" .. diag, x, z)
	frost.neighbours["O_" .. diag] = { k, k % 4 + 1 }
end
table.insert(frost.beaconIds, "C")

-- Sunscar Canyon (stage 9m): a desert map unlike the valley. The camps sit in the corners
-- (the Town Hall of the first one at -150, -150), so the side beacons lie on the axes, each
-- between two camps at the head of a gorge; the center stands on the island of an oasis lake
-- and opens at 2:00. Everything else (the lake, mesas, dry riverbeds) is WorldGen's.
MapConfig.canyonBeacon = 176 -- distance of a side beacon from the center
local canyon = newMap("canyon", 4, 24, 24, 1200, { "NW", "NE", "SE", "SW" })
canyon.desert = true
for k, dir in { "N", "E", "S", "W" } do
	local x, z = MapConfig.rotate(0, -MapConfig.canyonBeacon, k - 1)
	addBeacon(canyon, "O_" .. dir, x, z)
	canyon.neighbours["O_" .. dir] = { k, k % 4 + 1 }
end
table.insert(canyon.beaconIds, "C")

MapConfig.maps = { valley = valley, isthmus = isthmus, frost = frost, canyon = canyon } :: { [string]: MapDef }
MapConfig.mapOrder = { "valley", "isthmus", "frost", "canyon" }
MapConfig.defaultMap = "valley"

-- The active map (see the header). Fields mirrored from it for the many callers.
MapConfig.current = valley
MapConfig.key = valley.key
MapConfig.seats = valley.seats
MapConfig.turn = valley.turn
MapConfig.townHallCell = valley.townHallCell
MapConfig.townHalls = valley.townHalls
MapConfig.nodes = valley.nodes
MapConfig.nodeById = valley.nodeById
MapConfig.baseIdBySeat = valley.baseIdBySeat
MapConfig.beaconIds = valley.beaconIds
MapConfig.centerOpenTick = valley.centerOpenTick

function MapConfig.isMap(key: any): boolean
	return type(key) == "string" and (MapConfig.maps :: any)[key] ~= nil
end

function MapConfig.get(key: any): MapDef
	return (MapConfig.maps :: any)[key] or MapConfig.maps[MapConfig.defaultMap]
end

-- Makes `key` the active map (unknown keys -> the default map). Cheap: a few assignments.
function MapConfig.use(key: any): MapDef
	local map = MapConfig.get(key)
	if MapConfig.current ~= map then
		MapConfig.current = map
		MapConfig.key = map.key
		MapConfig.seats = map.seats
		MapConfig.turn = map.turn
		MapConfig.townHallCell = map.townHallCell
		MapConfig.townHalls = map.townHalls
		MapConfig.nodes = map.nodes
		MapConfig.nodeById = map.nodeById
		MapConfig.baseIdBySeat = map.baseIdBySeat
		MapConfig.beaconIds = map.beaconIds
		MapConfig.centerOpenTick = map.centerOpenTick
	end
	return map
end

function MapConfig.node(id: string): MapNode
	local node = MapConfig.nodeById[id]
	assert(node, "unknown node " .. tostring(id))
	return node
end

function MapConfig.isBeacon(id: string): boolean
	local node = MapConfig.nodeById[id]
	return node ~= nil and (node.kind == "Beacon" or node.kind == "Center")
end

-- Direction (unit vector) from a seat's camp towards the center: used for the camera.
function MapConfig.forwardOfSeat(seat: number): (number, number)
	local base = MapConfig.node(MapConfig.baseIdBySeat[seat] or MapConfig.baseIdBySeat[1])
	local len = math.sqrt(base.x * base.x + base.z * base.z)
	return -base.x / len, -base.z / len
end

return MapConfig
