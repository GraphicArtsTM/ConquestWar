--!strict
-- Per-match terrain generator. The same seed gives the same world on the server, on
-- every client and in the tests. It draws the active map (MapConfig.use): the valley (and
-- Frost Vale), the isthmus (see `isthmusLayout` below for the duel map) or the canyon (see
-- `canyonLayout`: a desert round an oasis lake, camps in the corners).
--
-- Valley: features are described once for the northern quarter
-- and rotated by 90/180/270 degrees, so all four camps get identical surroundings:
--   * a clearing around the Town Hall with a gold mine, ringed by forest;
--   * three exits (paths) through the ring: to the center and to both side beacons;
--   * contested expansion mines in the corners next to the side beacons;
--   * a creek between each camp and the center, crossed by bridges where roads meet it;
--   * a rich gold vein in the open field, far from home: worth a Storehouse;
--   * an old ruin, groves, forest tongues, rock outcrops and a pond placed off the roads;
--     a ring road around the center plaza; forest along the edges.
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
export type Path = { pts: { { x: number, z: number } }, width: number, kind: string? }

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
	return { pts = pts, width = p.width, kind = p.kind }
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

export type Landmark = { x: number, z: number, yaw: number, kind: string }

-- The isthmus' shape: the coasts, the river and the forest round the camps (the numbers the
-- terrain and the client's picture both need).
export type Shape = {
	riverW: number, -- half width of the river
	m1: number, -- meanders between the islands (vanish at the islands and in the middle)
	m2: number,
	m3: number, -- meander between an island and the sea
	waist: number, -- half width of the land at the river
	wide: number, -- half width of the land by the camps
	coastPhase: { number },
	coastAmp: { number },
	cliffPhase: { number },
	ringWave: { number },
}

-- The canyon's oasis lake round the center island: a four-lobed shore (the lobes point at the
-- side beacons, the bridges cross between them, on the diagonals).
export type Lake = {
	shore: number, -- radius of the shore between the lobes
	bulge: number, -- extra radius of a lobe
	w1: number, -- shore wiggles (all periodic in 90 degrees, so the four quarters agree)
	p1: number,
	w2: number,
	p2: number,
	island: number, -- radius of the center island
	p3: number,
}

-- What the canyon adds to a layout (the terrain and the client's picture both need it).
export type Canyon = {
	lake: Lake,
	wadis: { Path }, -- dry riverbeds: walkable sand, slow like the ford
	mesas: { Circle }, -- tall flat-topped rocks (the client raises them high; also in `rocks`)
	ringWave: { number }, -- the acacia ring round a camp bulges and thins with the angle
}

export type Layout = {
	kind: string, -- "valley", "isthmus" or "canyon"
	shape: Shape?,
	canyon: Canyon?,
	-- decoration only (client): piers, boats, watch towers
	props: { Landmark },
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
	landmarks: { Landmark },
}

-- Chaikin corner cutting: straight polylines become smooth curves (ends stay put).
local function smooth(pts: { { x: number, z: number } }, rounds: number): { { x: number, z: number } }
	for _ = 1, rounds do
		if #pts < 3 then
			return pts
		end
		local out = { pts[1] }
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			if i > 1 then
				table.insert(out, { x = a.x * 0.75 + b.x * 0.25, z = a.z * 0.75 + b.z * 0.25 })
			end
			if i < #pts - 1 then
				table.insert(out, { x = a.x * 0.25 + b.x * 0.75, z = a.z * 0.25 + b.z * 0.75 })
			end
		end
		table.insert(out, pts[#pts])
		pts = out
	end
	return pts
end

local function distanceToPaths(paths: { Path }, x: number, z: number): number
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

local function insideCircles(list: { Circle }, x: number, z: number, margin: number): boolean
	for _, c in list do
		if (x - c.x) ^ 2 + (z - c.z) ^ 2 <= (c.r + margin) ^ 2 then
			return true
		end
	end
	return false
end

-- Global (all four rotations) feature lists for a seed.
--
-- Level design of one sector (the northern one; the others are rotations):
--   * the camp sits in a clearing ringed by forest; three roads leave it: the main road to
--     the center and two side roads to the neighbouring side beacons;
--   * a creek runs across the field between the camp and the center; the main road and the
--     flank trails cross it on bridges, elsewhere it has to be walked around;
--   * side beacons lie on the diagonals; a trail leads from each to its corner gold mine and
--     another (the flank trail) straight to the edge of the center plaza;
--   * the open field holds a rich gold vein on one side of the main road and an old ruin on
--     the other; groves and rock outcrops are placed off the roads so they frame them;
--   * dense forest along the arena edge, mountains beyond it (client terrain).
local function valleyLayout(seed: number): Layout
	local rng = Rng.new(seed * 7919 + 13)
	local function range(lo: number, hi: number): number
		return lo + rng:nextFloat() * (hi - lo)
	end
	local th = MapConfig.townHallCell
	local tx, tz = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
	local plazaEdge = MapConfig.centerRadius + 7 -- where roads end at the center plaza
	local plazaClear = MapConfig.centerRadius + 28 -- open ground around the plaza

	-- Canonical features of the northern quarter --------------------------------------
	local baseMine = { cx = 54, cz = 7, expansion = false, gold = RulesConfig.mineGold }
	local expMine = { cx = 103, cz = 22, expansion = true, gold = RulesConfig.expansionMineGold }
	local bmx, bmz = MapConfig.rectCenter(baseMine.cx, baseMine.cz, 3)
	local emx, emz = MapConfig.rectCenter(expMine.cx, expMine.cz, 3)
	local ne = MapConfig.node("O_NE")
	-- The rich vein on one side of the main road, the ruin on the other.
	local veinSide = if rng:nextFloat() < 0.5 then -1 else 1
	local vx, vz = veinSide * range(46, 58), range(-120, -110)
	local veinCx, veinCz = MapConfig.cellOf(vx, vz)
	local veinMine = { cx = veinCx - 1, cz = veinCz - 1, expansion = false, gold = RulesConfig.veinGold }
	local vmx, vmz = MapConfig.rectCenter(veinMine.cx, veinMine.cz, 3)
	local ruin = { x = -veinSide * range(58, 70), z = range(-140, -128), yaw = range(0, math.pi), kind = "Ruin" }

	local cClear: { Circle } = {
		{ x = tx, z = tz, r = 44 },
		{ x = bmx, z = bmz, r = 12 },
		{ x = emx, z = emz, r = 16 },
		{ x = ne.x, z = ne.z, r = MapConfig.sideBeaconRadius + 10 },
		{ x = vmx, z = vmz, r = 11 },
		{ x = ruin.x, z = ruin.z, r = 16 }, -- the temple and the bandit camp around it
	}
	local wiggle = range(-18, 18)
	local diag = math.sqrt(0.5) * plazaEdge
	local cPaths: { Path } = {
		-- main road: camp to the center plaza
		{
			pts = smooth({ { x = tx, z = tz + 20 }, { x = tx + wiggle, z = -112 }, { x = 0, z = -34 } }, 3),
			width = range(6, 7),
			kind = "main",
		},
		-- side roads to both neighbouring beacons
		{
			pts = smooth({
				{ x = tx + 14, z = tz + 12 },
				{ x = range(62, 80), z = range(-180, -160) },
				{ x = ne.x - 8, z = ne.z - 8 },
			}, 3),
			width = range(5, 5.8),
			kind = "main",
		},
		{
			pts = smooth({
				{ x = tx - 14, z = tz + 12 },
				{ x = -range(62, 80), z = range(-180, -160) },
				{ x = -ne.x + 8, z = ne.z - 8 },
			}, 3),
			width = range(5, 5.8),
			kind = "main",
		},
		-- trail: beacon to the corner mine
		{ pts = { { x = ne.x, z = ne.z }, { x = emx, z = emz } }, width = 3.6, kind = "trail" },
		-- flank trail: beacon to the center plaza, along the diagonal
		{
			pts = smooth({
				{ x = ne.x - 10, z = ne.z + 10 },
				{ x = range(64, 72), z = -range(64, 72) },
				{ x = diag, z = -diag },
			}, 3),
			width = 3.6,
			kind = "trail",
		},
	}
	-- The creek: from one diagonal to the other between the camp and the center; its four
	-- copies make a broken moat around the middle of the map.
	-- A crescent (its ends bend towards the center) with two meanders.
	local cz0 = -range(86, 98)
	local phase = range(-0.4, 0.4)
	local phase2 = range(0, math.pi * 2)
	local creekPts = {}
	for i = 0, 10 do
		local t = i / 10
		local u = 2 * t - 1
		local x = -cz0 * 0.9 * u
		local z = cz0 + u * u * 16 + math.sin(t * math.pi * 2 + phase) * 10 + math.sin(t * math.pi * 4 + phase2) * 5
		table.insert(creekPts, { x = x, z = z })
	end
	local cStreams: { Path } = { { pts = smooth(creekPts, 2), width = range(3.4, 4.2), kind = "creek" } }

	-- Rotations of what is fixed so far: groves and rocks keep away from roads and clearings.
	local allPaths: { Path } = {}
	local allClear: { Circle } = {}
	for k = 0, 3 do
		for _, p in cPaths do
			table.insert(allPaths, rotatePath(p, k))
		end
		for _, p in cStreams do
			table.insert(allPaths, rotatePath(p, k))
		end
		for _, c in cClear do
			table.insert(allClear, rotateCircle(c, k))
		end
	end
	local function freeSpot(r: number): (number?, number?)
		for _ = 1, 30 do
			local z = -range(45, 225)
			local x = range(z * 0.95, -z * 0.95)
			if
				distanceToPaths(allPaths, x, z) > r * 0.8 + 5
				and not insideCircles(allClear, x, z, r * 0.6 + 4)
				and (x * x + z * z) > (plazaClear + r + 2) ^ 2
			then
				return x, z
			end
		end
		return nil, nil
	end

	local cGroves: { Circle } = {}
	for _ = 1, 11 do
		local r = range(9, 22)
		local x, z = freeSpot(r)
		if x and z then
			table.insert(cGroves, { x = x, z = z, r = r })
		end
	end
	-- Forest tongues: chains of overlapping circles that cut the field into lanes.
	for _ = 1, 2 do
		local x, z = freeSpot(14)
		if x and z then
			local a = range(0, math.pi * 2)
			for j = 0, 3 do
				local px, pz = x + math.cos(a) * j * 11, z + math.sin(a) * j * 11
				if distanceToPaths(allPaths, px, pz) > 12 then
					table.insert(cGroves, { x = px, z = pz, r = range(7, 10) })
				end
			end
		end
	end
	local cRocks: { Circle } = {}
	for _ = 1, 4 do
		local r = range(4, 7.5)
		local x, z = freeSpot(r + 3)
		if x and z then
			table.insert(cRocks, { x = x, z = z, r = r })
			-- a smaller boulder beside the big one: outcrops, not lone balls
			local a = range(0, math.pi * 2)
			table.insert(cRocks, { x = x + math.cos(a) * r * 1.1, z = z + math.sin(a) * r * 1.1, r = r * 0.6 })
		end
	end
	local cPonds: { Circle } = {}
	do
		local r = range(7, 11)
		local x, z = freeSpot(r + 4)
		if x and z then
			table.insert(cPonds, { x = x, z = z, r = r })
		end
	end

	local ringInner = range(54, 62)
	local ringThickness = range(14, 22)
	local edgeBand = range(10, 16)

	-- Rotate to all camps ---------------------------------------------------------------
	local clear: { Circle } = allClear
	local paths: { Path } = {}
	local streams: { Path } = {}
	local groves: { Circle } = {}
	local rocks: { Circle } = {}
	local ponds: { Circle } = {}
	local mines = {}
	local ringCenters: { Circle } = {}
	local landmarks: { Landmark } = {}
	for k = 0, 3 do
		for _, p in cPaths do
			table.insert(paths, rotatePath(p, k))
		end
		for _, p in cStreams do
			table.insert(streams, rotatePath(p, k))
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
		table.insert(ringCenters, rotateCircle({ x = tx, z = tz, r = ringInner }, k))
		for _, m in { baseMine, expMine, veinMine } do
			local cx, cz = MapConfig.rotateRect(m.cx, m.cz, 3, k)
			table.insert(mines, { cx = cx, cz = cz, expansion = m.expansion, gold = m.gold })
		end
		local lx, lz = MapConfig.rotate(ruin.x, ruin.z, k)
		table.insert(landmarks, { x = lx, z = lz, yaw = ruin.yaw + k * math.pi / 2, kind = ruin.kind })
	end
	-- The center plaza stands in open ground: eight roads meet there, nothing else.
	table.insert(clear, { x = 0, z = 0, r = plazaClear })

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
		landmarks = landmarks,
		kind = "valley",
		shape = nil,
		props = {},
	}
end

-- Isthmus (duel) ---------------------------------------------------------------------------------
--
-- A strip of land between two seas, wide by the camps and narrow in the middle (an hourglass),
-- with a river across its waist. Two camps, north and south; the southern half is the northern
-- one turned by 180 degrees. Level design of the northern half:
--   * the camp in a clearing ringed by an uneven forest (it bulges and thins, no circle);
--     three exits: the main road to the ford, the west road to the west island, a trail east;
--   * the river: deep, crossed only on the narrow bridges of the two islands (a side beacon on
--     each) and in the wide shallow ford in the middle (slow: RulesConfig.fordSpeedFactor),
--     whose dry islet holds the center;
--   * the rich vein on the bank by the western island - each player's greedy flank is the
--     one by its own island (the south's is the east);
--   * an old ruin (bandit camp) and an expansion mine on the eastern coast;
--   * sandy beaches with coastal pines, rocky headlands, sea stacks offshore, a pier with a
--     boat on the west coast and a watch tower on an eastern headland (decoration);
--   * groves, forest tongues, rock outcrops and a pond off the roads.

local ISLAND_R = 21 -- dry island round a side beacon
local CHANNEL_R = 35 -- water round the island (bridges cross it)
local FORD_HX, FORD_HZ = 50, 26 -- half axes of the shallow ford round the center
local ISLET_R = 13 -- dry islet in the middle of the ford

local function smoothstep(a: number, b: number, t: number): number
	t = math.clamp((t - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- Center line of the river: z at x. Odd in x (a 180-degree turn maps it onto itself); passes
-- through the middle and both islands, whatever the meanders.
function WorldGen.riverZ(shape: Shape, x: number): number
	local isle = MapConfig.isthmusIsland
	local z = isle.z * math.sin(-x * math.pi / (-2 * isle.x))
	z += shape.m1 * math.sin(x * math.pi / -isle.x) + shape.m2 * math.sin(x * math.pi / (-isle.x / 2))
	local ax = math.abs(x)
	if ax > -isle.x then
		z += math.sign(x) * shape.m3 * math.sin((ax + isle.x) * math.pi / 80)
	end
	return z
end

-- Half width of the land on the west (east = false) or east coast of the NORTHERN half at z < 0.
local function coastAt(shape: Shape, z: number, east: boolean): number
	local az = math.abs(z)
	local base = shape.waist + (shape.wide - shape.waist) * smoothstep(30, 200, az)
	local k = if east then 3 else 1
	local wig = shape.coastAmp[k] * math.sin(az / 23 + shape.coastPhase[k])
		+ shape.coastAmp[k + 1] * math.sin(az / 9 + shape.coastPhase[k + 1])
	return base + wig * smoothstep(0, 50, az)
end

-- Rocky stretches of the coast: headlands, not the whole shore.
local function cliffyAt(shape: Shape, z: number, east: boolean): boolean
	return math.abs(z) > 60 and math.sin(math.abs(z) / 31 + shape.cliffPhase[if east then 2 else 1]) > 0.45
end

-- Distance from a point to the sea shore (positive on land, negative at sea) and whether the
-- nearer shore is rocky. Works on both halves.
function WorldGen.shore(shape: Shape, x: number, z: number): (number, boolean)
	if z > 0 then
		x, z = -x, -z
	end
	local west = x + coastAt(shape, z, false)
	local east = coastAt(shape, z, true) - x
	if east < west then
		return east, cliffyAt(shape, z, true)
	end
	return west, cliffyAt(shape, z, false)
end

-- Inside the shallow ford round the center (the islet included).
function WorldGen.inFord(x: number, z: number): boolean
	return (x / FORD_HX) ^ 2 + (z / FORD_HZ) ^ 2 <= 1
end

-- Deep river water before roads are cut through it (bridges stand where roads cross it).
function WorldGen.riverAt(shape: Shape, x: number, z: number): boolean
	local isle = MapConfig.isthmusIsland
	for side = -1, 1, 2 do
		local d2 = (x - isle.x * side) ^ 2 + (z - isle.z * side) ^ 2
		if d2 <= CHANNEL_R * CHANNEL_R then
			return d2 > ISLAND_R * ISLAND_R
		end
	end
	return math.abs(z - WorldGen.riverZ(shape, x)) <= shape.riverW
end

-- Distance from (x, z) to the bank of the river's line, negative in the water. The views use
-- it to show open water only along the river's line through the ford (the sim treats the
-- whole ford alike: shallow, walkable, slow).
function WorldGen.riverEdge(shape: Shape, x: number, z: number): number
	return math.abs(z - WorldGen.riverZ(shape, x)) - shape.riverW
end

local function turnCircle(c: Circle): Circle
	return { x = -c.x, z = -c.z, r = c.r }
end

local function turnPath(p: Path): Path
	return rotatePath(p, 2)
end

local function isthmusLayout(seed: number): Layout
	local rng = Rng.new(seed * 7919 + 29)
	local function range(lo: number, hi: number): number
		return lo + rng:nextFloat() * (hi - lo)
	end
	local th = MapConfig.townHallCell
	local tx, tz = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
	local isle = MapConfig.isthmusIsland
	local wx, wz = isle.x, isle.z
	local ex, ez = -wx, -wz
	local shape: Shape = {
		riverW = 0,
		m1 = range(-9, 9),
		m2 = range(-5, 5),
		m3 = range(4, 9),
		waist = range(150, 160),
		wide = range(226, 236),
		coastPhase = { range(0, math.pi * 2), range(0, math.pi * 2), range(0, math.pi * 2), range(0, math.pi * 2) },
		coastAmp = { range(6, 12), range(4, 8), range(6, 12), range(4, 8) },
		cliffPhase = { range(0, math.pi * 2), range(0, math.pi * 2) },
		ringWave = {},
	}

	local baseMine = { cx = th.cx - 8, cz = th.cz - 4, expansion = false, gold = RulesConfig.mineGold }
	local bmx, bmz = MapConfig.rectCenter(baseMine.cx, baseMine.cz, 3)
	-- the rich vein on the bank by the western island, the expansion mine on the east coast
	local vx, vz = range(-140, -124), range(-62, -52)
	local veinCx, veinCz = MapConfig.cellOf(vx, vz)
	local veinMine = { cx = veinCx - 1, cz = veinCz - 1, expansion = false, gold = RulesConfig.veinGold }
	local vmx, vmz = MapConfig.rectCenter(veinMine.cx, veinMine.cz, 3)
	local ruin = { x = range(92, 108), z = range(-122, -106), yaw = range(0, math.pi), kind = "Ruin" }
	local expZ = range(-150, -136)
	local expX = coastAt(shape, expZ, true) - range(26, 32)
	local expCx, expCz = MapConfig.cellOf(expX, expZ)
	local expMine = { cx = expCx - 1, cz = expCz - 1, expansion = true, gold = RulesConfig.expansionMineGold }
	local emx, emz = MapConfig.rectCenter(expMine.cx, expMine.cz, 3)

	local cClear: { Circle } = {
		{ x = tx, z = tz, r = 44 },
		{ x = bmx, z = bmz, r = 12 },
		{ x = vmx, z = vmz, r = 12 },
		{ x = emx, z = emz, r = 15 },
		{ x = ruin.x, z = ruin.z, r = 16 },
		{ x = wx, z = wz, r = ISLAND_R },
	}
	local wiggle = range(-14, 14)
	local junction = { x = tx + wiggle, z = -118 } -- where the east trail leaves the main road
	local cPaths: { Path } = {
		-- main road: camp to the ford
		{
			pts = smooth({
				{ x = tx, z = tz + 20 },
				junction,
				{ x = wiggle * 0.3, z = -64 },
				{ x = 0, z = -FORD_HZ - 4 },
			}, 3),
			width = range(6, 7),
			kind = "main",
		},
		-- west road: camp to the western island, over its northern bridge
		{
			pts = smooth({
				{ x = tx - 16, z = tz + 8 },
				{ x = range(-76, -64), z = range(-150, -138) },
				{ x = wx + range(-6, 6), z = range(-70, -60) },
				{ x = wx, z = wz },
			}, 3),
			width = range(4.4, 5),
			kind = "main",
		},
		-- trail: main road to the eastern island, over its northern bridge
		{
			pts = smooth(
				{ junction, { x = range(54, 66), z = range(-92, -80) }, { x = ex - 4, z = -64 }, { x = ex, z = ez } },
				3
			),
			width = 3.6,
			kind = "trail",
		},
		-- trail: camp to the ruin and on to the expansion mine by the sea
		{
			pts = smooth({
				{ x = tx + 16, z = tz + 8 },
				{ x = range(56, 70), z = range(-168, -156) },
				{ x = ruin.x - 10, z = ruin.z - 12 },
			}, 2),
			width = 3.6,
			kind = "trail",
		},
		{ pts = { { x = ruin.x, z = ruin.z }, { x = emx, z = emz } }, width = 3.4, kind = "trail" },
		-- trail: west road to the rich vein
		{ pts = smooth({ { x = wx + 8, z = -84 }, { x = vmx + 6, z = vmz - 10 } }, 1), width = 3.4, kind = "trail" },
	}
	shape.riverW = range(8.5, 10)

	local allPaths: { Path } = {}
	local allClear: { Circle } = {}
	for _, p in cPaths do
		table.insert(allPaths, p)
		table.insert(allPaths, turnPath(p))
	end
	for _, c in cClear do
		table.insert(allClear, c)
		table.insert(allClear, turnCircle(c))
	end
	table.insert(allClear, { x = 0, z = 0, r = ISLET_R })
	local function landOk(x: number, z: number, r: number): boolean
		return x > -coastAt(shape, z, false) + r + 14 and x < coastAt(shape, z, true) - r - 14
	end
	local function freeSpot(r: number): (number?, number?)
		for _ = 1, 30 do
			local z = -range(46, 232)
			local x = range(-coastAt(shape, z, false), coastAt(shape, z, true))
			if
				distanceToPaths(allPaths, x, z) > r * 0.8 + 5
				and not insideCircles(allClear, x, z, r * 0.6 + 4)
				and landOk(x, z, r)
				and math.abs(z - WorldGen.riverZ(shape, x)) > r + shape.riverW + 10
				and (x / (FORD_HX + r + 8)) ^ 2 + (z / (FORD_HZ + r + 8)) ^ 2 > 1
			then
				return x, z
			end
		end
		return nil, nil
	end

	local cGroves: { Circle } = {}
	for _ = 1, 10 do
		local r = range(9, 20)
		local x, z = freeSpot(r)
		if x and z then
			table.insert(cGroves, { x = x, z = z, r = r })
		end
	end
	for _ = 1, 2 do
		local x, z = freeSpot(13)
		if x and z then
			local a = range(0, math.pi * 2)
			for j = 0, 3 do
				local px, pz = x + math.cos(a) * j * 11, z + math.sin(a) * j * 11
				if distanceToPaths(allPaths, px, pz) > 12 then
					table.insert(cGroves, { x = px, z = pz, r = range(7, 10) })
				end
			end
		end
	end
	local cRocks: { Circle } = {}
	for _ = 1, 4 do
		local r = range(4, 7)
		local x, z = freeSpot(r + 3)
		if x and z then
			table.insert(cRocks, { x = x, z = z, r = r })
			local a = range(0, math.pi * 2)
			table.insert(cRocks, { x = x + math.cos(a) * r * 1.1, z = z + math.sin(a) * r * 1.1, r = r * 0.6 })
		end
	end
	local cPonds: { Circle } = {}
	do
		local x, z = freeSpot(10)
		if x and z then
			table.insert(cPonds, { x = x, z = z, r = range(6, 9) })
		end
	end
	local ringInner = range(54, 60)
	local ringThickness = range(14, 20)
	shape.ringWave =
		{ range(4, 8), range(0, math.pi * 2), range(3, 6), range(0, math.pi * 2), range(3, 6), range(0, math.pi * 2) }
	local edgeBand = range(10, 16)

	-- Sea stacks off the rocky headlands, a pier with a boat on the west beach, a watch tower
	-- on an eastern headland (the last two are decoration only).
	local cStacks: { Circle } = {}
	local props: { Landmark } = {}
	for i = 1, 3 do
		local east = i % 2 == 0
		local z = -range(70, 220)
		if cliffyAt(shape, z, east) then
			local off = range(8, 18)
			local x = if east then coastAt(shape, z, true) + off else -coastAt(shape, z, false) - off
			table.insert(cStacks, { x = x, z = z, r = range(3, 5.5) })
		end
	end
	-- the pier: the first stretch of sandy west coast from a random start
	local start = range(0, 60)
	for k = 0, 40 do
		local z = -50 - (start + k * 4) % 165
		if
			not cliffyAt(shape, z, false)
			and not cliffyAt(shape, z - 12, false)
			and not cliffyAt(shape, z + 12, false)
		then
			table.insert(props, { x = -coastAt(shape, z, false) + 3, z = z, yaw = 0, kind = "Pier" })
			break
		end
	end
	-- the watch tower: the first rocky stretch of the east coast (one always exists there)
	start = range(0, 60)
	local yaw = range(0, math.pi)
	for k = 0, 40 do
		local z = -70 - (start + k * 4) % 150
		if cliffyAt(shape, z, true) then
			table.insert(props, { x = coastAt(shape, z, true) - 3, z = z, yaw = yaw, kind = "Watchtower" })
			break
		end
	end

	local groves, rocks, ponds = {}, {}, {}
	for _, c in cGroves do
		table.insert(groves, c)
		table.insert(groves, turnCircle(c))
	end
	for _, c in cRocks do
		table.insert(rocks, c)
		table.insert(rocks, turnCircle(c))
	end
	for _, c in cStacks do
		table.insert(rocks, c)
		table.insert(rocks, turnCircle(c))
	end
	for _, c in cPonds do
		table.insert(ponds, c)
		table.insert(ponds, turnCircle(c))
	end
	local mines = {}
	for _, m in { baseMine, veinMine, expMine } do
		table.insert(mines, m)
		local cx, cz = MapConfig.rotateRect(m.cx, m.cz, 3, 2)
		table.insert(mines, { cx = cx, cz = cz, expansion = m.expansion, gold = m.gold })
	end
	local landmarks: { Landmark } = { ruin, { x = -ruin.x, z = -ruin.z, yaw = ruin.yaw + math.pi, kind = ruin.kind } }
	local allProps: { Landmark } = {}
	for _, p in props do
		table.insert(allProps, p)
		table.insert(allProps, { x = -p.x, z = -p.z, yaw = p.yaw + math.pi, kind = p.kind })
	end
	return {
		kind = "isthmus",
		shape = shape,
		props = allProps,
		clear = allClear,
		paths = allPaths,
		groves = groves,
		rocks = rocks,
		ponds = ponds,
		streams = {},
		ringCenters = { { x = tx, z = tz, r = ringInner }, { x = -tx, z = -tz, r = ringInner } },
		ringThickness = ringThickness,
		edgeBand = edgeBand,
		mines = mines,
		landmarks = landmarks,
	}
end

-- Sunscar Canyon (stage 9m) ---------------------------------------------------------------------
--
-- Four camps in the corners of a desert canyon round an oasis lake, 90-degree symmetry. The
-- canonical quarter is the north-western one (x < 0, z < 0) with the first camp; the side beacon
-- it describes is the northern one, on the axis between the first two camps. Level design:
--   * the camp in a corner clearing, a sandstone massif with the gold mine at its foot behind it,
--     an uneven ring of acacias round it; three exits: the main road down the diagonal to the
--     lake and a road to each neighbouring side beacon;
--   * the oasis: a four-lobed lake round the center island, ringed by date palms and a ring road;
--     the four main roads cross it on bridges - the only ways onto the island;
--   * a side beacon at the head of a gorge between two pairs of mesas; a dry riverbed (wadi:
--     walkable sand, slow like the ford) runs down the gorge into a lobe of the lake;
--   * behind every beacon, under the canyon wall, a contested expansion mine;
--   * a rich gold vein on one flank of the main road, an old ruin (bandit camp) on the other;
--   * acacia groves, tongues and boulder fields off the roads; cliffs and scrub along the edges.

-- Radius of the lake's shore at the angle a (atan2(z, x)).
function WorldGen.lakeRadius(lake: Lake, a: number): number
	return lake.shore
		+ lake.bulge * (1 + math.cos(4 * a)) / 2
		+ lake.w1 * math.sin(8 * a + lake.p1)
		+ lake.w2 * math.sin(12 * a + lake.p2)
end

-- Depth of a point in the oasis lake: the distance to the nearer shore, positive in the water and
-- negative on land (the island or the bank).
function WorldGen.lakeDepth(lake: Lake, x: number, z: number): number
	local r = math.sqrt(x * x + z * z)
	local a = math.atan2(z, x)
	local islandR = lake.island + 1.5 * math.sin(8 * a + lake.p3)
	return math.min(r - islandR, WorldGen.lakeRadius(lake, a) - r)
end

local function canyonLayout(seed: number): Layout
	local rng = Rng.new(seed * 7919 + 47)
	local function range(lo: number, hi: number): number
		return lo + rng:nextFloat() * (hi - lo)
	end
	local th = MapConfig.townHallCell
	local tx, tz = MapConfig.rectCenter(th.cx, th.cz, MapConfig.townHallSize)
	local bd = MapConfig.canyonBeacon -- the northern side beacon stands at (0, -bd)
	-- A point of the quarter by radius and angle: phi = 0 on the diagonal, +45 on the northern
	-- axis, -45 on the western one (degrees).
	local function polar(r: number, phi: number): (number, number)
		local psi = math.rad(45 + phi)
		return -r * math.cos(psi), -r * math.sin(psi)
	end

	local lake: Lake = {
		shore = range(54, 58),
		bulge = range(16, 20),
		w1 = range(2, 3.5),
		p1 = range(0, math.pi * 2),
		w2 = range(1, 2),
		p2 = range(0, math.pi * 2),
		island = range(30, 32),
		p3 = range(0, math.pi * 2),
	}
	local lakeMax = lake.shore + lake.bulge + lake.w1 + lake.w2

	-- Mines: at the foot of the massif behind the camp, under the wall behind the beacon, and the
	-- rich vein out on a flank.
	local baseMine = { cx = th.cx - 6, cz = th.cz - 6, expansion = false, gold = RulesConfig.mineGold }
	local bmx, bmz = MapConfig.rectCenter(baseMine.cx, baseMine.cz, 3)
	local expCx, expCz = MapConfig.cellOf(0, -range(214, 220))
	local expMine = { cx = expCx - 1, cz = expCz - 1, expansion = true, gold = RulesConfig.expansionMineGold }
	local emx, emz = MapConfig.rectCenter(expMine.cx, expMine.cz, 3)
	local side = if rng:nextFloat() < 0.5 then -1 else 1
	local phiVein, phiRuin = side * range(15, 19), -side * range(14, 18)
	local vx, vz = polar(range(122, 128), phiVein)
	local veinCx, veinCz = MapConfig.cellOf(vx, vz)
	local veinMine = { cx = veinCx - 1, cz = veinCz - 1, expansion = false, gold = RulesConfig.veinGold }
	local vmx, vmz = MapConfig.rectCenter(veinMine.cx, veinMine.cz, 3)
	local rx, rz = polar(range(124, 130), phiRuin)
	local ruin = { x = rx, z = rz, yaw = range(0, math.pi), kind = "Ruin" }

	local cClear: { Circle } = {
		{ x = tx, z = tz, r = 44 },
		{ x = bmx, z = bmz, r = 12 },
		{ x = emx, z = emz, r = 15 },
		{ x = 0, z = -bd, r = MapConfig.sideBeaconRadius + 10 },
		{ x = vmx, z = vmz, r = 11 },
		{ x = ruin.x, z = ruin.z, r = 16 },
	}

	-- The gorge: two pairs of mesas flank it (mirror images, so both camps see the same gorge);
	-- the massif behind the camp with a spur to each side.
	local m1 = { x = range(38, 44), z = -range(146, 154), r = range(13, 15) }
	local m2 = { x = range(28, 32), z = -range(128, 134), r = range(9, 11) }
	local cMesas: { Circle } = {
		{ x = -m1.x, z = m1.z, r = m1.r },
		{ x = m1.x, z = m1.z, r = m1.r },
		{ x = -m2.x, z = m2.z, r = m2.r },
		{ x = m2.x, z = m2.z, r = m2.r },
	}
	local off = range(70, 76)
	local mr = range(24, 28)
	local spur = range(12, 14)
	table.insert(cMesas, { x = tx - off, z = tz - off, r = mr })
	table.insert(cMesas, { x = tx - off + 24, z = tz - off - 16, r = spur })
	table.insert(cMesas, { x = tx - off - 16, z = tz - off + 24, r = spur })

	-- Roads. The two roads to the beacons are mirror images of each other (x <-> z).
	local wiggle = range(-10, 10)
	local northPts = smooth({
		{ x = tx + 16, z = tz - 4 },
		{ x = -range(86, 98), z = -range(178, 188) },
		{ x = -22, z = -bd + range(-2, 2) },
	}, 3)
	local westPts = {}
	for _, pt in northPts do
		table.insert(westPts, { x = pt.z, z = pt.x })
	end
	local ringR, ringW, ringP = range(97, 100), range(2, 3.5), range(0, math.pi * 2)
	local ringPts = {}
	for i = 0, 18 do
		local a = -math.pi + i / 18 * math.pi / 2
		local r = ringR + ringW * math.sin(8 * a + ringP)
		table.insert(ringPts, { x = r * math.cos(a), z = r * math.sin(a) })
	end
	local function ringAt(phi: number): { x: number, z: number }
		local psi = math.rad(45 + phi)
		local a = -math.pi + psi
		local r = ringR + ringW * math.sin(8 * a + ringP)
		return { x = r * math.cos(a), z = r * math.sin(a) }
	end
	local rmx, rmz = polar(ringR + 14, phiRuin + side * 4)
	local cPaths: { Path } = {
		-- main road: camp, down the diagonal, over the bridge onto the island
		{
			pts = smooth({
				{ x = tx + 12, z = tz + 12 },
				{ x = -108 + wiggle, z = -108 - wiggle },
				{ x = -64, z = -64 },
				{ x = -20, z = -20 },
			}, 3),
			width = range(6, 6.8),
			kind = "main",
		},
		{ pts = northPts, width = range(5, 5.6), kind = "main" },
		{ pts = westPts, width = range(5, 5.6), kind = "main" },
		-- the ring road round the oasis (its four quarters meet on the axes)
		{ pts = ringPts, width = 5, kind = "main" },
		-- trails: the beacon to the expansion mine, the ring road to the vein and to the ruin
		{ pts = { { x = 0, z = -bd }, { x = emx, z = emz } }, width = 3.6, kind = "trail" },
		{ pts = smooth({ ringAt(phiVein - side * 3), { x = vmx, z = vmz } }, 1), width = 3.4, kind = "trail" },
		{
			pts = smooth({ ringAt(phiRuin - side * 2), { x = rmx, z = rmz }, { x = ruin.x, z = ruin.z } }, 2),
			width = 3.4,
			kind = "trail",
		},
	}

	-- The wadi: from the beacon down the gorge into the lake, meandering between the mesas.
	local wa, wp, wf = range(5, 8), range(0, math.pi * 2), range(2, 2.6)
	local wadiPts = {}
	for i = 0, 12 do
		local t = i / 12
		local z = -(bd - 14) + t * (bd - 14 - 60)
		table.insert(wadiPts, { x = wa * math.sin(t * math.pi * wf + wp) * math.sin(t * math.pi), z = z })
	end
	local cWadis: { Path } = { { pts = smooth(wadiPts, 2), width = range(5, 6), kind = "wadi" } }

	-- Rotations of what is fixed so far: groves and boulders keep away from it.
	local allPaths: { Path } = {}
	local allClear: { Circle } = {}
	local allRocks: { Circle } = {}
	for k = 0, 3 do
		for _, p in cPaths do
			table.insert(allPaths, rotatePath(p, k))
		end
		for _, p in cWadis do
			table.insert(allPaths, rotatePath(p, k))
		end
		for _, c in cClear do
			table.insert(allClear, rotateCircle(c, k))
		end
		for _, c in cMesas do
			table.insert(allRocks, rotateCircle(c, k))
		end
	end
	local function freeSpot(r: number): (number?, number?)
		for _ = 1, 40 do
			local x, z = -range(10, 232), -range(10, 232)
			if
				distanceToPaths(allPaths, x, z) > r * 0.8 + 5
				and not insideCircles(allClear, x, z, r * 0.6 + 4)
				and not insideCircles(allRocks, x, z, r + 4)
				and math.sqrt(x * x + z * z) > lakeMax + r + 10
			then
				return x, z
			end
		end
		return nil, nil
	end

	local cGroves: { Circle } = {}
	for _ = 1, 10 do
		local r = range(8, 18)
		local x, z = freeSpot(r)
		if x and z then
			table.insert(cGroves, { x = x, z = z, r = r })
		end
	end
	for _ = 1, 2 do
		local x, z = freeSpot(13)
		if x and z then
			local a = range(0, math.pi * 2)
			for j = 0, 3 do
				local px, pz = x + math.cos(a) * j * 11, z + math.sin(a) * j * 11
				if distanceToPaths(allPaths, px, pz) > 12 and not insideCircles(allClear, px, pz, 6) then
					table.insert(cGroves, { x = px, z = pz, r = range(7, 10) })
				end
			end
		end
	end
	-- boulder fields: a big rock with two smaller ones beside it
	local cRocks: { Circle } = {}
	for _ = 1, 5 do
		local r = range(4, 7)
		local x, z = freeSpot(r + 4)
		if x and z then
			table.insert(cRocks, { x = x, z = z, r = r })
			local a = range(0, math.pi * 2)
			for j = 0, 1 do
				local b = a + j * range(1.6, 2.4)
				table.insert(
					cRocks,
					{ x = x + math.cos(b) * r * 1.15, z = z + math.sin(b) * r * 1.15, r = r * range(0.45, 0.65) }
				)
			end
		end
	end

	local ringInner = range(50, 56)
	local ringThickness = range(16, 20)
	local edgeBand = range(12, 18)
	local ringWave = {
		range(4, 7),
		range(0, math.pi * 2),
		range(3, 5),
		range(0, math.pi * 2),
		range(3, 6),
		range(0, math.pi * 2),
	}

	-- Rotate to all camps -------------------------------------------------------------------
	local paths: { Path } = {}
	local wadis: { Path } = {}
	local groves: { Circle } = {}
	local rocks: { Circle } = {}
	local mesas: { Circle } = {}
	local mines = {}
	local ringCenters: { Circle } = {}
	local landmarks: { Landmark } = {}
	local props: { Landmark } = {}
	for k = 0, 3 do
		-- decoration: the ruined gate of an old road at the inner end of the gorge
		local gx, gz = MapConfig.rotate(0, m2.z, k)
		table.insert(props, { x = gx, z = gz, yaw = -k * math.pi / 2, kind = "Gate" })
		for _, p in cPaths do
			table.insert(paths, rotatePath(p, k))
		end
		for _, p in cWadis do
			table.insert(wadis, rotatePath(p, k))
		end
		for _, c in cGroves do
			table.insert(groves, rotateCircle(c, k))
		end
		for _, c in cMesas do
			local m = rotateCircle(c, k)
			table.insert(mesas, m)
			table.insert(rocks, m)
		end
		for _, c in cRocks do
			table.insert(rocks, rotateCircle(c, k))
		end
		table.insert(ringCenters, rotateCircle({ x = tx, z = tz, r = ringInner }, k))
		for _, m in { baseMine, expMine, veinMine } do
			local cx, cz = MapConfig.rotateRect(m.cx, m.cz, 3, k)
			table.insert(mines, { cx = cx, cz = cz, expansion = m.expansion, gold = m.gold })
		end
		local lx, lz = MapConfig.rotate(ruin.x, ruin.z, k)
		table.insert(landmarks, { x = lx, z = lz, yaw = ruin.yaw + k * math.pi / 2, kind = ruin.kind })
	end
	local clear = allClear
	-- the center island: open ground round the plaza
	table.insert(clear, { x = 0, z = 0, r = MapConfig.centerRadius + 4 })

	return {
		kind = "canyon",
		shape = nil,
		canyon = { lake = lake, wadis = wadis, mesas = mesas, ringWave = ringWave },
		props = props,
		clear = clear,
		paths = paths,
		groves = groves,
		rocks = rocks,
		ponds = {},
		streams = {},
		ringCenters = ringCenters,
		ringThickness = ringThickness,
		edgeBand = edgeBand,
		mines = mines,
		landmarks = landmarks,
	}
end

-- Layout of the active map for a seed (the last one is remembered: the client asks often).
local cachedKey: string? = nil
local cachedSeed: number? = nil
local cachedLayout: Layout? = nil

function WorldGen.layout(seed: number): Layout
	if cachedLayout and cachedSeed == seed and cachedKey == MapConfig.key then
		return cachedLayout
	end
	local layout = if MapConfig.key == "isthmus"
		then isthmusLayout(seed)
		elseif MapConfig.key == "canyon" then canyonLayout(seed)
		else valleyLayout(seed)
	cachedKey, cachedSeed, cachedLayout = MapConfig.key, seed, layout
	return layout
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

export type Crossing = { x: number, z: number, dirX: number, dirZ: number, length: number, width: number }

-- Where roads cross creeks: bridges. Same list on every client.
-- Crossings closer than MERGE_DISTANCE (a trail crossing two creek ends in a row) become one
-- long bridge, so no two bridges ever overlap.
local MERGE_DISTANCE = 14

-- Isthmus and canyon: walk every road in 1-stud steps; each run over deep water is one bridge
-- (the ford needs none).
local function walkCrossings(layout: Layout, wet: (number, number) -> boolean): { Crossing }
	local out: { Crossing } = {}
	for _, p in layout.paths do
		local runStart: { x: number, z: number }? = nil
		local runEnd = { x = 0, z = 0 }
		local function close()
			local a = runStart
			if a then
				local dx, dz = runEnd.x - a.x, runEnd.z - a.z
				local len = math.sqrt(dx * dx + dz * dz)
				if len >= 1 then
					table.insert(out, {
						x = (a.x + runEnd.x) / 2,
						z = (a.z + runEnd.z) / 2,
						dirX = dx / len,
						dirZ = dz / len,
						length = len + 8,
						width = math.min(p.width * 2 + 1, 14),
					})
				end
			end
			runStart = nil
		end
		local pts = p.pts
		for i = 1, #pts - 1 do
			local a, b = pts[i], pts[i + 1]
			local dx, dz = b.x - a.x, b.z - a.z
			local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz)))
			for k = 0, steps - 1 do
				local t = k / steps
				local x, z = a.x + dx * t, a.z + dz * t
				if wet(x, z) then
					if not runStart then
						runStart = { x = x, z = z }
					end
					runEnd = { x = x, z = z }
				else
					close()
				end
			end
		end
		close()
	end
	return out
end

function WorldGen.crossings(layout: Layout): { Crossing }
	local shape, canyon = layout.shape, layout.canyon
	if shape then
		return walkCrossings(layout, function(x: number, z: number): boolean
			return WorldGen.riverAt(shape, x, z) and not WorldGen.inFord(x, z)
		end)
	elseif canyon then
		local lake = canyon.lake
		return walkCrossings(layout, function(x: number, z: number): boolean
			return WorldGen.lakeDepth(lake, x, z) > 0
		end)
	end
	local raw: { Crossing } = {}
	for _, s in layout.streams do
		for i = 1, #s.pts - 1 do
			local s1, s2 = s.pts[i], s.pts[i + 1]
			for _, p in layout.paths do
				for j = 1, #p.pts - 1 do
					local p1, p2 = p.pts[j], p.pts[j + 1]
					local d = (p2.x - p1.x) * (s2.z - s1.z) - (p2.z - p1.z) * (s2.x - s1.x)
					if math.abs(d) > 1e-6 then
						local t = ((s1.x - p1.x) * (s2.z - s1.z) - (s1.z - p1.z) * (s2.x - s1.x)) / d
						local u = ((s1.x - p1.x) * (p2.z - p1.z) - (s1.z - p1.z) * (p2.x - p1.x)) / d
						if t >= 0 and t < 1 and u >= 0 and u < 1 then
							local dx, dz = p2.x - p1.x, p2.z - p1.z
							local len = math.sqrt(dx * dx + dz * dz)
							table.insert(raw, {
								x = p1.x + dx * t,
								z = p1.z + dz * t,
								dirX = dx / len,
								dirZ = dz / len,
								length = s.width * 2 + 7,
								width = math.min(p.width * 2 + 1, 14),
							})
						end
					end
				end
			end
		end
	end
	-- Group crossings that lie close together; each group becomes one bridge spanning all of it.
	local used: { boolean } = {}
	local out: { Crossing } = {}
	for i, a in raw do
		if not used[i] then
			used[i] = true
			local group = { a }
			local grew = true
			while grew do
				grew = false
				for j, b in raw do
					if not used[j] then
						for _, g in group do
							local dx, dz = b.x - g.x, b.z - g.z
							if dx * dx + dz * dz < MERGE_DISTANCE * MERGE_DISTANCE then
								used[j] = true
								table.insert(group, b)
								grew = true
								break
							end
						end
					end
				end
			end
			if #group == 1 then
				table.insert(out, a)
			else
				local sx, sz, dirX, dirZ, width, length = 0, 0, 0, 0, 0, 0
				for _, g in group do
					sx += g.x
					sz += g.z
					-- directions of one road may point either way: align them before averaging
					local sign = if g.dirX * a.dirX + g.dirZ * a.dirZ < 0 then -1 else 1
					dirX += g.dirX * sign
					dirZ += g.dirZ * sign
					width = math.max(width, g.width)
					length = math.max(length, g.length)
				end
				local mx, mz = sx / #group, sz / #group
				local dl = math.sqrt(dirX * dirX + dirZ * dirZ)
				dirX, dirZ = dirX / dl, dirZ / dl
				-- span from the first to the last crossing along the bridge, plus the banks
				local lo, hi = 0, 0
				for _, g in group do
					local along = (g.x - mx) * dirX + (g.z - mz) * dirZ
					lo = math.min(lo, along)
					hi = math.max(hi, along)
				end
				table.insert(out, {
					x = mx + dirX * (lo + hi) / 2,
					z = mz + dirZ * (lo + hi) / 2,
					dirX = dirX,
					dirZ = dirZ,
					length = (hi - lo) + length,
					width = width,
				})
			end
		end
	end
	return out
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
	if insideAny(layout.ponds, x, z, 0.85 + 0.3 * n) or onPath(layout.streams, x, z, (n - 0.5) * 1.2) then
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
	if hash(cx, cz, seed + 77) > 0.994 then
		return 1 -- a lone tree here and there
	end
	return 0
end

-- Terrain of one cell of the northern half of the isthmus (FORD: shallow, walkable but slow;
-- SEA: water that never freezes).
local FORD = 4
local SEA = 5

local function isthmusTerrainAt(layout: Layout, seed: number, cx: number, cz: number): number
	local shape = layout.shape :: Shape
	local x, z = MapConfig.cellCenter(cx, cz)
	local n = valueNoise(cx, cz, seed)
	local shore, rocky = WorldGen.shore(shape, x, z)
	if shore < (n - 0.5) * 6 then
		-- the sea, with a stack of rock here and there off the headlands
		return if insideAny(layout.rocks, x, z, 0.85 + 0.3 * n) then 2 else SEA
	end
	if math.abs(x) > HALF - MapConfig.cellSize or math.abs(z) > HALF - MapConfig.cellSize then
		return 2 -- the arena wall where land meets the edge
	end
	if rocky and shore < 7 + n * 4 then
		return 2 -- a rocky headland
	end
	if WorldGen.inFord(x, z) and x * x + z * z > ISLET_R * ISLET_R * (0.8 + 0.4 * n) then
		return FORD
	end
	if insideAny(layout.clear, x, z, 1) or onPath(layout.paths, x, z, (n - 0.5) * 3) then
		return 0
	end
	if WorldGen.riverAt(shape, x, z) then
		return 3
	end
	if insideAny(layout.rocks, x, z, 0.85 + 0.3 * n) then
		return 2
	end
	if insideAny(layout.ponds, x, z, 0.85 + 0.3 * n) then
		return 3
	end
	if shore < 12 + n * 6 then
		return 0 -- sandy beach: no trees
	end
	if HALF - math.abs(z) < layout.edgeBand + n * 8 then
		return 1
	end
	-- The forest round the camp is no circle: it bulges and thins with the angle.
	local w = shape.ringWave
	for _, ring in layout.ringCenters do
		local dx, dz = x - ring.x, z - ring.z
		if ring.z > 0 then
			dx, dz = -dx, -dz -- the southern ring is the northern one turned
		end
		local d = math.sqrt(dx * dx + dz * dz)
		local a = math.atan2(dz, dx)
		local inner = ring.r + (n - 0.5) * 6 + w[1] * math.sin(2 * a + w[2]) + w[3] * math.sin(3 * a + w[4])
		local thick = layout.ringThickness + w[5] * math.sin(2 * a + w[6])
		if d >= inner and d <= inner + thick then
			return 1
		end
	end
	if insideAny(layout.groves, x, z, 0.8 + 0.4 * n) then
		return 1
	end
	if shore < 30 + n * 10 and hash(cx, cz, seed + 91) > 0.8 then
		return 1 -- sparse coastal pines
	end
	if hash(cx, cz, seed + 77) > 0.994 then
		return 1
	end
	return 0
end

-- Terrain of one cell of the canyon's north-western quarter (WADI: dry riverbed, walkable but
-- slow like the ford).
local WADI = 6

local function canyonTerrainAt(layout: Layout, seed: number, cx: number, cz: number): number
	local canyon = layout.canyon :: Canyon
	local x, z = MapConfig.cellCenter(cx, cz)
	if math.abs(x) > HALF - MapConfig.cellSize or math.abs(z) > HALF - MapConfig.cellSize then
		return 2 -- the arena wall
	end
	local n = valueNoise(cx, cz, seed)
	if insideAny(layout.clear, x, z, 1) or onPath(layout.paths, x, z, (n - 0.5) * 3) then
		return 0
	end
	if insideAny(layout.rocks, x, z, 0.85 + 0.3 * n) then
		return 2
	end
	local depth = WorldGen.lakeDepth(canyon.lake, x, z)
	if depth > (n - 0.5) * 4 then
		return 3
	end
	if onPath(canyon.wadis, x, z, (n - 0.5) * 1.5) then
		return WADI
	end
	local edge = HALF - math.max(math.abs(x), math.abs(z))
	if edge < layout.edgeBand + n * 8 then
		-- the canyon wall: sandstone cliffs with scrub between them
		return if valueNoise(cx, cz, seed + 5) > 0.55 then 2 else 1
	end
	-- The acacias round a camp are no circle: they bulge and thin with the angle (measured in
	-- the canonical quarter's frame, so all four rings agree).
	local w = canyon.ringWave
	for i, ring in layout.ringCenters do
		local dx, dz = MapConfig.rotate(x - ring.x, z - ring.z, 5 - i)
		local d = math.sqrt(dx * dx + dz * dz)
		local a = math.atan2(dz, dx)
		local inner = ring.r + (n - 0.5) * 6 + w[1] * math.sin(2 * a + w[2]) + w[3] * math.sin(3 * a + w[4])
		local thick = layout.ringThickness + w[5] * math.sin(2 * a + w[6])
		if d >= inner and d <= inner + thick then
			return 1
		end
	end
	if insideAny(layout.groves, x, z, 0.8 + 0.4 * n) then
		return 1
	end
	-- date palms round the oasis (not on the island) and along the wadis
	if depth > -(12 + n * 6) and x * x + z * z > (canyon.lake.island + 6) ^ 2 and hash(cx, cz, seed + 91) > 0.5 then
		return 1
	end
	if WorldGen.pathDistance(canyon.wadis, x, z) < 3 + n * 3 and hash(cx, cz, seed + 93) > 0.72 then
		return 1
	end
	if hash(cx, cz, seed + 77) > 0.993 then
		return 1
	end
	return 0
end

-- On a winter map (MapConfig `winter`, stage 7u) rivers, streams, ponds and the ford are ice:
-- open ground that slows everyone like the ford; the sea stays open water, bridges still stand.
function WorldGen.generate(seed: number): World
	local frozen = MapConfig.current.winter == true
	local layout = WorldGen.layout(seed)
	local n = W * W
	local terrain: { number } = table.create(n, 0)
	local slow: { [number]: boolean } = {}
	local ice: { [number]: boolean } = {}
	if layout.kind == "isthmus" then
		-- the northern half, turned by 180 degrees for the southern one
		for cz = 0, W // 2 - 1 do
			for cx = 0, W - 1 do
				local value = isthmusTerrainAt(layout, seed, cx, cz)
				local i, j = MapConfig.index(cx, cz), MapConfig.index(W - 1 - cx, W - 1 - cz)
				if value == SEA then
					value = 3
				elseif value == FORD or (frozen and value == 3) then
					slow[i], slow[j] = true, true
					if frozen then
						ice[i], ice[j] = true, true
					end
					value = 0
				end
				terrain[i], terrain[j] = value, value
			end
		end
	elseif layout.kind == "canyon" then
		-- the north-western quarter, turned by 90, 180 and 270 degrees for the others
		for cz = 0, W // 2 - 1 do
			for cx = 0, W // 2 - 1 do
				local value = canyonTerrainAt(layout, seed, cx, cz)
				for k = 0, 3 do
					local rx, rz = MapConfig.rotateCell(cx, cz, k)
					local i = MapConfig.index(rx, rz)
					if value == WADI then
						terrain[i], slow[i] = 0, true
					else
						terrain[i] = value
					end
				end
			end
		end
	else
		for cz = 0, W - 1 do
			for cx = 0, W - 1 do
				local x, z = MapConfig.cellCenter(cx, cz)
				if inNorth(x, z) then
					local value = terrainAt(layout, seed, cx, cz)
					local frost = frozen and value == 3
					for k = 0, 3 do
						local rx, rz = MapConfig.rotateCell(cx, cz, k)
						local i = MapConfig.index(rx, rz)
						if frost then
							terrain[i], slow[i], ice[i] = 0, true, true
						else
							terrain[i] = value
						end
					end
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
				slow[ci], ice[ci] = nil, nil
			end
		end
	end
	-- Town Hall footprints are always clear grass (the simulation places the buildings).
	for _, th in MapConfig.townHalls do
		for dz = 0, MapConfig.townHallSize - 1 do
			for dx = 0, MapConfig.townHallSize - 1 do
				local ci = MapConfig.index(th.cx + dx, th.cz + dz)
				terrain[ci], slow[ci], ice[ci] = 0, nil, nil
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
		map = MapConfig.key,
		slow = slow,
		ice = ice,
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
