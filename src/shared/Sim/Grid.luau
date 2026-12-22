--!strict
-- Cell grid helpers shared by the simulation, the bots and the client (placement preview):
-- walkability, line of sight, weighted A* with path smoothing and a breadth-first search
-- for "the nearest cell that satisfies something" (trees, mines, dropoffs).
-- Scratch arrays are reused between calls with a generation stamp (no per-call tables
-- of grid size), which keeps the server step cheap.

local Types = require("../Types")
local MapConfig = require("../MapConfig")

type World = Types.World
type Point = Types.Point

local Grid = {}

local W = MapConfig.gridSize
local N = W * W
local CELL = MapConfig.cellSize
local SQRT2 = math.sqrt(2)

-- Terrain codes
Grid.OPEN = 0
Grid.TREE = 1
Grid.ROCK = 2
Grid.WATER = 3

local stamp: { number } = table.create(N, 0)
local gScore: { number } = table.create(N, 0)
local parent: { number } = table.create(N, 0)
local closed: { number } = table.create(N, 0)
local generation = 0

local function nextGeneration(): number
	generation += 1
	if generation > 2 ^ 30 then
		generation = 1
		for i = 1, N do
			stamp[i] = 0
			closed[i] = 0
		end
	end
	return generation
end

local function index(cx: number, cz: number): number
	return cz * W + cx + 1
end

function Grid.walkable(world: World, i: number): boolean
	return world.terrain[i] == 0 and world.occ[i] == 0
end

function Grid.walkableCell(world: World, cx: number, cz: number): boolean
	if cx < 0 or cz < 0 or cx >= W or cz >= W then
		return false
	end
	local i = index(cx, cz)
	return world.terrain[i] == 0 and world.occ[i] == 0
end

function Grid.walkableAt(world: World, x: number, z: number): boolean
	local cx = math.floor((x + MapConfig.halfSize) / CELL)
	local cz = math.floor((z + MapConfig.halfSize) / CELL)
	return Grid.walkableCell(world, cx, cz)
end

-- Nearest walkable cell to (cx, cz) by square rings, up to maxRadius cells away.
function Grid.nearestWalkable(world: World, cx: number, cz: number, maxRadius: number?): (number?, number?)
	if Grid.walkableCell(world, cx, cz) then
		return cx, cz
	end
	local limit = maxRadius or 12
	for r = 1, limit do
		local best: number? = nil
		local bx, bz = 0, 0
		for dz = -r, r do
			for dx = -r, r do
				if math.abs(dx) == r or math.abs(dz) == r then
					local x, z = cx + dx, cz + dz
					if Grid.walkableCell(world, x, z) then
						local d = dx * dx + dz * dz
						if best == nil or d < best then
							best, bx, bz = d, x, z
						end
					end
				end
			end
		end
		if best then
			return bx, bz
		end
	end
	return nil, nil
end

-- True when a point walking from (x0, z0) to (x1, z1) only crosses walkable cells.
-- Samples every stud and also a little to each side, so paths do not graze corners.
function Grid.lineClear(world: World, x0: number, z0: number, x1: number, z1: number): boolean
	local dx, dz = x1 - x0, z1 - z0
	local length = math.sqrt(dx * dx + dz * dz)
	if length < 1e-6 then
		return Grid.walkableAt(world, x0, z0)
	end
	local ux, uz = dx / length, dz / length
	local px, pz = -uz * 1.2, ux * 1.2
	local steps = math.ceil(length)
	for s = 0, steps do
		local t = math.min(s, length)
		local x, z = x0 + ux * t, z0 + uz * t
		if
			not Grid.walkableAt(world, x, z)
			or not Grid.walkableAt(world, x + px, z + pz)
			or not Grid.walkableAt(world, x - px, z - pz)
		then
			return false
		end
	end
	return true
end

-- Turns a list of cells (start first) into few world waypoints by string pulling.
local function smooth(world: World, startX: number, startZ: number, cells: { number }): { Point }
	local points: { Point } = {}
	local count = #cells
	if count == 0 then
		return points
	end
	local centers: { Point } = table.create(count)
	for i, cell in cells do
		local cx, cz = MapConfig.cellOfIndex(cell)
		local x, z = MapConfig.cellCenter(cx, cz)
		centers[i] = { x = x, z = z }
	end
	local ax, az = startX, startZ
	local i = 1
	while i <= count do
		-- Farthest visible cell center, looking at most 24 cells ahead.
		local best = i
		local limit = math.min(count, i + 24)
		for j = limit, i + 1, -1 do
			local c = centers[j]
			if Grid.lineClear(world, ax, az, c.x, c.z) then
				best = j
				break
			end
		end
		local c = centers[best]
		table.insert(points, { x = c.x, z = c.z })
		ax, az = c.x, c.z
		i = best + 1
	end
	return points
end
Grid.smooth = smooth

-- Binary heap on parallel arrays (node index, priority).
type Heap = { nodes: { number }, keys: { number }, size: number }

local function heapPush(heap: Heap, node: number, key: number)
	heap.size += 1
	local i = heap.size
	local nodes, keys = heap.nodes, heap.keys
	nodes[i], keys[i] = node, key
	while i > 1 do
		local p = i // 2
		if keys[p] <= key then
			break
		end
		nodes[i], keys[i] = nodes[p], keys[p]
		i = p
	end
	nodes[i], keys[i] = node, key
end

local function heapPop(heap: Heap): number
	local nodes, keys = heap.nodes, heap.keys
	local top = nodes[1]
	local lastNode, lastKey = nodes[heap.size], keys[heap.size]
	heap.size -= 1
	local size = heap.size
	if size > 0 then
		local i = 1
		while true do
			local l = i * 2
			if l > size then
				break
			end
			local r = l + 1
			local c = if r <= size and keys[r] < keys[l] then r else l
			if keys[c] >= lastKey then
				break
			end
			nodes[i], keys[i] = nodes[c], keys[c]
			i = c
		end
		nodes[i], keys[i] = lastNode, lastKey
	end
	return top
end

local NEIGHBORS = {
	{ 1, 0, 1 },
	{ -1, 0, 1 },
	{ 0, 1, 1 },
	{ 0, -1, 1 },
	{ 1, 1, SQRT2 },
	{ 1, -1, SQRT2 },
	{ -1, 1, SQRT2 },
	{ -1, -1, SQRT2 },
}

local function canStep(world: World, cx: number, cz: number, dx: number, dz: number): boolean
	local nx, nz = cx + dx, cz + dz
	if not Grid.walkableCell(world, nx, nz) then
		return false
	end
	if dx ~= 0 and dz ~= 0 then
		-- No corner cutting through trees, rocks or walls.
		return Grid.walkableCell(world, cx + dx, cz) and Grid.walkableCell(world, cx, cz + dz)
	end
	return true
end

local function cellsTo(goal: number, start: number): { number }
	local cells: { number } = {}
	local node = goal
	local guard = 0
	while node ~= start and guard < N do
		table.insert(cells, node)
		node = parent[node]
		guard += 1
	end
	-- reverse
	local n = #cells
	for i = 1, n // 2 do
		cells[i], cells[n - i + 1] = cells[n - i + 1], cells[i]
	end
	return cells
end

-- Weighted A* from a world point to a world point. Returns smoothed waypoints and whether
-- the goal itself was reached (false: the path ends at the closest reachable cell).
function Grid.findPath(
	world: World,
	sx: number,
	sz: number,
	gx: number,
	gz: number,
	maxExpand: number?
): ({ Point }, boolean)
	local scx, scz = MapConfig.cellOf(sx, sz)
	local startOk = Grid.walkableCell(world, scx, scz)
	if not startOk then
		local nx, nz = Grid.nearestWalkable(world, scx, scz, 6)
		if not nx or not nz then
			return {}, false
		end
		scx, scz = nx, nz
	end
	local gcx, gcz = MapConfig.cellOf(gx, gz)
	local goalWalkable = Grid.walkableCell(world, gcx, gcz)
	if not goalWalkable then
		local nx, nz = Grid.nearestWalkable(world, gcx, gcz, 8)
		if nx and nz then
			gcx, gcz = nx, nz
		end
	end
	local start = index(scx, scz)
	local goal = index(gcx, gcz)
	local prefix: { Point } = {}
	if not startOk then
		local x, z = MapConfig.cellCenter(scx, scz)
		table.insert(prefix, { x = x, z = z })
		sx, sz = x, z
	end
	-- Straight line first: most orders in open fields need no search at all.
	if start == goal or (goalWalkable and Grid.lineClear(world, sx, sz, gx, gz)) then
		table.insert(prefix, { x = gx, z = gz })
		return prefix, goalWalkable
	end

	local gen = nextGeneration()
	local heap: Heap = { nodes = {}, keys = {}, size = 0 }
	stamp[start] = gen
	gScore[start] = 0
	parent[start] = start
	local function heuristic(cx: number, cz: number): number
		local dx, dz = math.abs(cx - gcx), math.abs(cz - gcz)
		local lo, hi = math.min(dx, dz), math.max(dx, dz)
		return (hi + (SQRT2 - 1) * lo) * 1.25
	end
	heapPush(heap, start, heuristic(scx, scz))
	local bestNode, bestH = start, heuristic(scx, scz)
	local budget = maxExpand or 12000
	local found = false
	while heap.size > 0 and budget > 0 do
		local node = heapPop(heap)
		if closed[node] ~= gen then
			closed[node] = gen
			budget -= 1
			if node == goal then
				found = true
				break
			end
			local cx, cz = MapConfig.cellOfIndex(node)
			local h = heuristic(cx, cz)
			if h < bestH then
				bestNode, bestH = node, h
			end
			local g = gScore[node]
			for _, n in NEIGHBORS do
				local dx, dz = n[1], n[2]
				if canStep(world, cx, cz, dx, dz) then
					local nx, nz = cx + dx, cz + dz
					local ni = index(nx, nz)
					if closed[ni] ~= gen then
						local ng = g + n[3]
						if stamp[ni] ~= gen or ng < gScore[ni] then
							stamp[ni] = gen
							gScore[ni] = ng
							parent[ni] = node
							heapPush(heap, ni, ng + heuristic(nx, nz))
						end
					end
				end
			end
		end
	end
	local target = if found then goal else bestNode
	local cells = cellsTo(target, start)
	local points = smooth(world, sx, sz, cells)
	if found and goalWalkable and #points > 0 then
		-- End on the exact requested point when it is visible from the last cell.
		local last = points[#points]
		if Grid.lineClear(world, last.x, last.z, gx, gz) then
			points[#points] = { x = gx, z = gz }
		end
	end
	for i = #prefix, 1, -1 do
		table.insert(points, 1, prefix[i])
	end
	return points, found
end

-- Breadth-first search over walkable cells from a world point until `isGoal(cellIndex)`
-- is true for a cell. Returns smoothed waypoints and the goal cell, or nil.
function Grid.searchFrom(
	world: World,
	sx: number,
	sz: number,
	isGoal: (number) -> boolean,
	maxNodes: number
): ({ Point }?, number?)
	local scx, scz = MapConfig.cellOf(sx, sz)
	if not Grid.walkableCell(world, scx, scz) then
		local nx, nz = Grid.nearestWalkable(world, scx, scz, 6)
		if not nx or not nz then
			return nil, nil
		end
		scx, scz = nx, nz
	end
	local start = index(scx, scz)
	local gen = nextGeneration()
	stamp[start] = gen
	parent[start] = start
	local queue = { start }
	local head = 1
	local goal: number? = nil
	while head <= #queue and head <= maxNodes do
		local node = queue[head]
		head += 1
		if isGoal(node) then
			goal = node
			break
		end
		local cx, cz = MapConfig.cellOfIndex(node)
		for _, n in NEIGHBORS do
			local dx, dz = n[1], n[2]
			if canStep(world, cx, cz, dx, dz) then
				local ni = index(cx + dx, cz + dz)
				if stamp[ni] ~= gen then
					stamp[ni] = gen
					parent[ni] = node
					table.insert(queue, ni)
				end
			end
		end
	end
	if not goal then
		return nil, nil
	end
	local cells = cellsTo(goal, start)
	return smooth(world, sx, sz, cells), goal
end

-- Cells (indices) of a footprint.
function Grid.rectCells(cx: number, cz: number, size: number): { number }
	local cells: { number } = {}
	for z = cz, cz + size - 1 do
		for x = cx, cx + size - 1 do
			table.insert(cells, index(x, z))
		end
	end
	return cells
end

-- Distance from a point to the border of a footprint (0 inside).
-- The point of a building's footprint nearest to (x, z) (the point itself when inside).
function Grid.nearestOnRect(x: number, z: number, cx: number, cz: number, size: number): (number, number)
	local minX, minZ = MapConfig.cellCenter(cx, cz)
	minX -= CELL / 2
	minZ -= CELL / 2
	local maxX, maxZ = minX + size * CELL, minZ + size * CELL
	return math.clamp(x, minX, maxX), math.clamp(z, minZ, maxZ)
end

function Grid.distanceToRect(x: number, z: number, cx: number, cz: number, size: number): number
	local minX, minZ = MapConfig.cellCenter(cx, cz)
	minX -= CELL / 2
	minZ -= CELL / 2
	local maxX, maxZ = minX + size * CELL, minZ + size * CELL
	local dx = math.max(minX - x, 0, x - maxX)
	local dz = math.max(minZ - z, 0, z - maxZ)
	return math.sqrt(dx * dx + dz * dz)
end

-- Is cell i next to (8-neighbour) a cell whose occupancy equals `occValue`?
function Grid.touchesOcc(world: World, i: number, occValue: number): boolean
	local cx, cz = MapConfig.cellOfIndex(i)
	for dz = -1, 1 do
		for dx = -1, 1 do
			local x, z = cx + dx, cz + dz
			if (dx ~= 0 or dz ~= 0) and x >= 0 and z >= 0 and x < W and z < W then
				if world.occ[index(x, z)] == occValue then
					return true
				end
			end
		end
	end
	return false
end

return Grid
