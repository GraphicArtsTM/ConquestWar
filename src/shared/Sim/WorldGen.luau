--!strict
-- Per-match terrain generator. The same seed gives the same world on the server, on
-- every client and in the tests. Features are described once for the northern quarter
-- and rotated by 90/180/270 degrees, so all four camps get identical surroundings:
--   * a clearing around the Town Hall with a gold mine, ringed by forest;
--   * three exits (paths) through the ring: to the center and to both side beacons;
--   * contested expansion mines in the corners next to the side beacons;
--   * a creek between each camp and the center, crossable only at fords (where roads
--     cross it) or after a detour;
--   * a rich gold vein in the open field, far from home: worth a Storehouse;
--   * random groves, forest tongues, rock outcrops and a pond between camps; forest along
--     the edges.
-- Cut trees open new passages during the match.

local Types = require("../Types")
local MapConfig = require("../MapConfig")
local RulesConfig = require("../RulesConfig")
local Rng = require("./Rng")

type World = Types.World

local WorldGen = {}

local W = MapConfig.gridSize
local HALF = MapConfig.halfSize

export type Circle = { x: number, z: number, r: number }
export type Path = { pts: { { x: number, z: number } }, width: number }

local function rotateCircle(c: Circle, k: number): Circle
	local x, z = MapConfig.rotate(c.x, c.z, k)
	return { x = x, z = z, r = c.r }
end

local function rotatePath(p: Path, k: number): Path
	local pts = {}
	for _, pt in p.pts do
		local x, z = MapConfig.rotate(pt.x, pt.z, k)
		table.insert(pts, { x = x, z = z })
	end
	return { pts = pts, width = p.width }
end

local function segmentDistance(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local abx, abz = bx - ax, bz - az
	local len2 = abx * abx + abz * abz
	local t = if len2 > 0 then math.clamp(((px - ax) * abx + (pz - az) * abz) / len2, 0, 1) else 0
	local cx, cz = ax + abx * t, az + abz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end

-- Integer hash of a cell -> [0, 1). Used only on canonical (northern) cells.
-- Exact 32-bit multiplication (doubles would lose the low bits).
local function mul32(a: number, b: number): number
	a = a % 4294967296
	local ah, al = a // 65536, a % 65536
	return ((ah * b % 65536) * 65536 + al * b) % 4294967296
end

local function hash(cx: number, cz: number, seed: number): number
	local h = bit32.bxor(mul32(cx + 1, 374761393), mul32(cz + 1, 668265263), mul32(seed, 2246822519))
	h = bit32.bxor(h, bit32.rshift(h, 13))
	h = mul32(h, 1274126177)
	h = bit32.bxor(h, bit32.rshift(h, 16))
	return h / 4294967296
end

-- Smooth-ish value noise on a coarse lattice (4 cells), bilinear.
local function valueNoise(cx: number, cz: number, seed: number): number
	local gx, gz = cx / 4, cz / 4
	local x0, z0 = math.floor(gx), math.floor(gz)
	local fx, fz = gx - x0, gz - z0
	local a = hash(x0, z0, seed)
	local b = hash(x0 + 1, z0, seed)
	local c = hash(x0, z0 + 1, seed)
	local d = hash(x0 + 1, z0 + 1, seed)
	local top = a + (b - a) * fx
	local bottom = c + (d - c) * fx
	return top + (bottom - top) * fz
end

-- Northern sector test for a world point: z < 0 and z <= x < -z (half-open, so exactly
-- one of the four rotations of any cell center belongs to it).
local function inNorth(x: number, z: number): boolean
	return z < 0 and x >= z and x < -z
end

export type Layout = {
	clear: { Circle },
	paths: { Path },
	groves: { Circle },
	rocks: { Circle },
	ponds: { Circle },
	streams: { Path },
	ringCenters: { Circle }, -- r = inner radius
	ringThickness: number,
	edgeBand: number,
	mines: { { cx: number, cz: number, expansion: boolean, gold: number } },
}

-- Global (all four rotations) feature lists for a seed.
function WorldGen.layout(seed: number): Layout
	local rng = Rng.new(seed * 7919 + 13)
	local function range(lo: number, hi: number): number
		return lo + rng:nextFloat() * (hi - lo)
	end
	local th = MapConfig.townHallCell
	local tx, tz = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)

	local clear: { Circle } = {}
	local paths: { Path } = {}
	local groves: { Circle } = {}
	local rocks: { Circle } = {}
	local ponds: { Circle } = {}
	local streams: { Path } = {}

	-- Canonical features of the northern quarter --------------------------------------
	local baseMine = { cx = 54, cz = 7, expansion = false, gold = RulesConfig.mineGold }
	local expMine = { cx = 103, cz = 22, expansion = true, gold = RulesConfig.expansionMineGold }
	local bmx, bmz = MapConfig.rectCenter(baseMine.cx, baseMine.cz, 3)
	local emx, emz = MapConfig.rectCenter(expMine.cx, expMine.cz, 3)
	local ne = MapConfig.node("O_NE")
	-- The rich vein: left or right of the front road, just outside the forest ring.
	local veinSide = if rng:nextFloat() < 0.5 then -1 else 1
	local vx, vz = veinSide * range(46, 58), range(-120, -110)
	local veinCx, veinCz = MapConfig.cellOf(vx, vz)
	local veinMine = { cx = veinCx - 1, cz = veinCz - 1, expansion = false, gold = RulesConfig.veinGold }
	local vmx, vmz = MapConfig.rectCenter(veinMine.cx, veinMine.cz, 3)

	local cClear: { Circle } = {
		{ x = tx, z = tz, r = 44 },
		{ x = bmx, z = bmz, r = 12 },
		{ x = emx, z = emz, r = 16 },
		{ x = ne.x, z = ne.z, r = MapConfig.sideBeaconRadius + 10 },
		{ x = vmx, z = vmz, r = 11 },
	}
	local wiggle = range(-26, 26)
	local cPaths: { Path } = {
		-- front exit to the center
		{
			pts = { { x = tx, z = tz + 20 }, { x = tx + wiggle, z = -105 }, { x = 0, z = -30 } },
			width = range(7, 9),
		},
		-- right exit to the NE beacon
		{
			pts = {
				{ x = tx + 14, z = tz + 12 },
				{ x = range(55, 85), z = range(-185, -150) },
				{ x = ne.x - 8, z = ne.z - 8 },
			},
			width = range(6, 8),
		},
		-- left exit to the NW beacon
		{
			pts = {
				{ x = tx - 14, z = tz + 12 },
				{ x = range(-85, -55), z = range(-185, -150) },
				{ x = -ne.x + 8, z = ne.z - 8 },
			},
			width = range(6, 8),
		},
		-- NE beacon to the corner expansion mine
		{ pts = { { x = ne.x, z = ne.z }, { x = emx, z = emz } }, width = 7 },
		-- NE beacon towards the center (diagonal road)
		{
			pts = { { x = ne.x - 10, z = ne.z + 10 }, { x = range(45, 70), z = range(-70, -45) }, { x = 18, z = -18 } },
			width = range(5, 7),
		},
	}
	-- The creek: crosses the sector between the camp and the center, from one diagonal
	-- to the other; its four copies make a broken moat around the middle of the map.
	local cz0 = -range(78, 96)
	local creekPts = {}
	for i = 0, 6 do
		local t = i / 6
		local x = -cz0 * 0.95 * (2 * t - 1)
		local z = cz0 + math.sin(t * math.pi * 2 + range(-0.4, 0.4)) * 9 + range(-4, 4)
		table.insert(creekPts, { x = x, z = z })
	end
	local cStreams: { Path } = { { pts = creekPts, width = range(3.2, 4.4) } }

	local cGroves: { Circle } = {}
	for _ = 1, 12 do
		local z = -range(40, 235)
		local x = range(z, -z)
		table.insert(cGroves, { x = x, z = z, r = range(8, 24) })
	end
	-- Forest tongues: chains of overlapping circles that cut the field into lanes.
	for _ = 1, 2 do
		local z = -range(60, 200)
		local x = range(z * 0.8, -z * 0.8)
		local a = range(0, math.pi * 2)
		for j = 0, 3 do
			local r = range(7, 11)
			table.insert(cGroves, { x = x + math.cos(a) * j * 12, z = z + math.sin(a) * j * 12, r = r })
		end
	end
	local cRocks: { Circle } = {}
	for _ = 1, 4 do
		local z = -range(50, 210)
		local x = range(z, -z)
		local r = range(4, 8)
		table.insert(cRocks, { x = x, z = z, r = r })
		-- a smaller boulder beside the big one: outcrops, not lone balls
		table.insert(cRocks, { x = x + range(-r, r) * 1.3, z = z + range(-r, r) * 1.3, r = r * 0.6 })
	end
	local pz = -range(110, 160)
	local cPonds: { Circle } = { { x = range(pz * 0.6, -pz * 0.6), z = pz, r = range(7, 12) } }

	local ringInner = range(54, 62)
	local ringThickness = range(14, 22)
	local edgeBand = range(8, 14)

	-- Rotate to all camps ---------------------------------------------------------------
	local mines = {}
	local ringCenters: { Circle } = {}
	for k = 0, 3 do
		for _, c in cClear do
			table.insert(clear, rotateCircle(c, k))
		end
		for _, p in cPaths do
			table.insert(paths, rotatePath(p, k))
		end
		for _, c in cGroves do
			table.insert(groves, rotateCircle(c, k))
		end
		for _, c in cRocks do
			table.insert(rocks, rotateCircle(c, k))
		end
		for _, c in cPonds do
			table.insert(ponds, rotateCircle(c, k))
		end
		for _, p in cStreams do
			table.insert(streams, rotatePath(p, k))
		end
		table.insert(ringCenters, rotateCircle({ x = tx, z = tz, r = ringInner }, k))
		for _, m in { baseMine, expMine, veinMine } do
			local cx, cz = MapConfig.rotateRect(m.cx, m.cz, 3, k)
			table.insert(mines, { cx = cx, cz = cz, expansion = m.expansion, gold = m.gold })
		end
	end
	table.insert(clear, { x = 0, z = 0, r = MapConfig.centerRadius + 14 })

	return {
		clear = clear,
		paths = paths,
		groves = groves,
		rocks = rocks,
		ponds = ponds,
		streams = streams,
		ringCenters = ringCenters,
		ringThickness = ringThickness,
		edgeBand = edgeBand,
		mines = mines,
	}
end

local function insideAny(list: { Circle }, x: number, z: number, scale: number): boolean
	for _, c in list do
		local dx, dz = x - c.x, z - c.z
		local r = c.r * scale
		if dx * dx + dz * dz <= r * r then
			return true
		end
	end
	return false
end

local function onPath(paths: { Path }, x: number, z: number, jitter: number): boolean
	for _, p in paths do
		local pts = p.pts
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			if segmentDistance(x, z, a.x, a.z, b.x, b.z) <= p.width + jitter then
				return true
			end
		end
	end
	return false
end

-- Distance from a point to the nearest edge of any path (negative inside a path).
function WorldGen.pathDistance(paths: { Path }, x: number, z: number): number
	local best = math.huge
	for _, p in paths do
		local pts = p.pts
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			best = math.min(best, segmentDistance(x, z, a.x, a.z, b.x, b.z) - p.width)
		end
	end
	return best
end

-- Terrain of one canonical cell.
local function terrainAt(layout: Layout, seed: number, cx: number, cz: number): number
	local x, z = MapConfig.cellCenter(cx, cz)
	if math.abs(x) > HALF - MapConfig.cellSize or math.abs(z) > HALF - MapConfig.cellSize then
		return 2 -- the outermost ring of cells is rock (arena wall)
	end
	local n = valueNoise(cx, cz, seed)
	if insideAny(layout.clear, x, z, 1) or onPath(layout.paths, x, z, (n - 0.5) * 3) then
		return 0
	end
	if insideAny(layout.rocks, x, z, 0.85 + 0.3 * n) then
		return 2
	end
	if insideAny(layout.ponds, x, z, 0.85 + 0.3 * n) or onPath(layout.streams, x, z, (n - 0.5) * 2) then
		return 3
	end
	local edge = HALF - math.max(math.abs(x), math.abs(z))
	if edge < layout.edgeBand + n * 8 then
		return 1
	end
	for _, ring in layout.ringCenters do
		local d = math.sqrt((x - ring.x) ^ 2 + (z - ring.z) ^ 2)
		local inner = ring.r + (n - 0.5) * 6
		if d >= inner and d <= inner + layout.ringThickness then
			return 1
		end
	end
	if insideAny(layout.groves, x, z, 0.8 + 0.4 * n) then
		return 1
	end
	if hash(cx, cz, seed + 77) > 0.985 then
		return 1 -- a lone tree here and there
	end
	return 0
end

function WorldGen.generate(seed: number): World
	local layout = WorldGen.layout(seed)
	local n = W * W
	local terrain: { number } = table.create(n, 0)
	for cz = 0, W - 1 do
		for cx = 0, W - 1 do
			local x, z = MapConfig.cellCenter(cx, cz)
			if inNorth(x, z) then
				local value = terrainAt(layout, seed, cx, cz)
				for k = 0, 3 do
					local rx, rz = MapConfig.rotateCell(cx, cz, k)
					terrain[MapConfig.index(rx, rz)] = value
				end
			end
		end
	end
	local occ: { number } = table.create(n, 0)
	local mines = {}
	for i, m in layout.mines do
		local id = -i
		local x, z = MapConfig.rectCenter(m.cx, m.cz, 3)
		table.insert(mines, {
			id = id,
			cx = m.cx,
			cz = m.cz,
			size = 3,
			x = x,
			z = z,
			gold = m.gold,
			expansion = m.expansion,
		})
		for dz = 0, 2 do
			for dx = 0, 2 do
				local ci = MapConfig.index(m.cx + dx, m.cz + dz)
				terrain[ci] = 0
				occ[ci] = id
			end
		end
	end
	-- Town Hall footprints are always clear grass (the simulation places the buildings).
	for _, th in MapConfig.townHalls do
		for dz = 0, MapConfig.townHallSize - 1 do
			for dx = 0, MapConfig.townHallSize - 1 do
				terrain[MapConfig.index(th.cx + dx, th.cz + dz)] = 0
			end
		end
	end
	local wood: { [number]: number } = {}
	local trees = 0
	for i = 1, n do
		if terrain[i] == 1 then
			wood[i] = RulesConfig.treeWood
			trees += 1
		end
	end
	return {
		seed = seed,
		w = W,
		cell = MapConfig.cellSize,
		half = HALF,
		terrain = terrain,
		wood = wood,
		occ = occ,
		mines = mines,
		townHalls = MapConfig.townHalls,
		treeCount = trees,
	}
end

-- Removes cut trees listed by cell index (client side and snapshots).
function WorldGen.removeTrees(world: World, cells: { number })
	for _, i in cells do
		if world.terrain[i] == 1 then
			world.terrain[i] = 0
			world.wood[i] = nil
			world.treeCount -= 1
		end
	end
end

return WorldGen
