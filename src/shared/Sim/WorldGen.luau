--!strict
-- Per-match terrain generator. The same seed gives the same world on the server, on
-- every client and in the tests. Features are described once for the northern quarter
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
function WorldGen.layout(seed: number): Layout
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

export type Crossing = { x: number, z: number, dirX: number, dirZ: number, length: number, width: number }

-- Where roads cross creeks: bridges. Same list on every client.
-- Crossings closer than MERGE_DISTANCE (a trail crossing two creek ends in a row) become one
-- long bridge, so no two bridges ever overlap.
local MERGE_DISTANCE = 14

function WorldGen.crossings(layout: Layout): { Crossing }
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
