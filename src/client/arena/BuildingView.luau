--!nonstrict
-- Buildings as chunky low-poly block models (gable roofs with courses of tiles, timber frames,
-- shuttered windows, towers, smoking chimneys) with a yard of props each, on a platform in the
-- owner's colour edged with a stone curb; roofs, flags, shutters and banners take the owner's
-- colour too. A foundation rises out of the ground while it is being built
-- (with a scaffold frame), every building has a small health bar, a damaged one smokes and
-- then burns, the selected one gets a frame on the ground, and a razed one breaks apart.
-- A finished building (palisades too) gets an invisible solid block over its footprint, so
-- the commander walks around it instead of through it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Catalog = require(Shared:WaitForChild("Catalog"))
local Armies = require(Shared:WaitForChild("Armies"))
local FactionModels = require(script.Parent.FactionModels)

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Art = require(Common:WaitForChild("Art"))

local MatchStore = require(script.Parent.MatchStore)
local GroundMarks = require(script.Parent.GroundMarks)
local GroundHeight = require(script.Parent.GroundHeight)

local BuildingView = {}

-- Yaw of a building at (x, z): its front faces the map center, snapped to a quarter turn
-- (an exact diagonal goes to the turn of the nearer axis, decided the same way everywhere).
function BuildingView.facing(x: number, z: number): number
	local quarter = math.pi / 2
	return math.floor(math.atan2(x, z) / quarter + 0.5 + 1e-6) * quarter
end

-- Set by Fx: dust and debris when a building collapses (position, footprint span).
BuildingView.onCollapse = nil :: ((Vector3, number) -> ())?
-- stage 8z: a builder's hammer on the scaffold (position), and a finished building settling
-- on its foundation (position, span).
BuildingView.onHammer = nil :: ((Vector3) -> ())?
BuildingView.onRaised = nil :: ((Vector3, number) -> ())?

local SETTLE = 0.5 -- seconds a finished building takes to settle

local STONE = Color3.fromRGB(150, 146, 138)
local DARKSTONE = Color3.fromRGB(110, 106, 100)
local WOOD = Color3.fromRGB(128, 92, 58)
local DARKWOOD = Color3.fromRGB(92, 64, 40)
local STRAW = Color3.fromRGB(206, 178, 110)

type Spec = {
	size: Vector3,
	pos: Vector3, -- center relative to the footprint center at ground level
	color: Color3?,
	tint: number?, -- owner's colour, scaled
	material: Enum.Material?,
	shape: Enum.PartType?,
	rot: CFrame?,
	wedge: boolean?, -- a WedgePart: tall at +Z, sloping down towards -Z
	roof: boolean?, -- owner's colour muted towards old slate, so roofs do not glare
	smoke: boolean?, -- chimney top: soft smoke rises from it while the camera is near
	emblem: boolean?, -- a banner: the owner's emblem (GDD section 9) is drawn on its front
}

local function v(x: number, y: number, z: number): Vector3
	return Vector3.new(x, y, z)
end

local GLASS = Color3.fromRGB(44, 40, 38) -- dark window openings
local PLASTER = Color3.fromRGB(226, 214, 190)
local BRICK = Color3.fromRGB(176, 160, 134)
local SOOT = Color3.fromRGB(80, 74, 70)
local IRON = Color3.fromRGB(70, 70, 76)
local EMBER = Color3.fromRGB(255, 140, 40)
local BLADE = Color3.fromRGB(196, 200, 208)
local ROOF_TILES = Enum.Material.ClayRoofTiles -- reads as a tiled roof, not as planks
local WATER = Color3.fromRGB(70, 130, 180)

-- Small builders, so every design reads as a list of named pieces.
local function box(
	size: Vector3,
	pos: Vector3,
	color: Color3?,
	material: Enum.Material?,
	extra: { [string]: any }?
): Spec
	local spec: Spec = { size = size, pos = pos, color = color, material = material }
	if extra then
		for key, value in extra do
			(spec :: any)[key] = value
		end
	end
	return spec
end

local function team(size: Vector3, pos: Vector3, tint: number, material: Enum.Material?, rot: CFrame?): Spec
	return { size = size, pos = pos, tint = tint, material = material, rot = rot }
end

-- A gable roof of two wedges: ridge along X, eaves at height `y`, centred on depth `z`
-- (and on `x`, 0 if not given).
local function gable(
	list: { Spec },
	width: number,
	height: number,
	depth: number,
	y: number,
	z: number,
	tint: number,
	x: number?
)
	local half = depth / 2
	local cx = x or 0
	table.insert(list, {
		size = v(width, height, half),
		pos = v(cx, y + height / 2, z - half / 2),
		tint = tint,
		material = ROOF_TILES,
		wedge = true,
		roof = true,
	})
	table.insert(list, {
		size = v(width, height, half),
		pos = v(cx, y + height / 2, z + half / 2),
		tint = tint,
		material = ROOF_TILES,
		wedge = true,
		roof = true,
		rot = CFrame.Angles(0, math.pi, 0),
	})
end

-- Courses of darker tiles across both slopes of a gable roof (same arguments as gable).
local function roofBands(
	list: { Spec },
	width: number,
	height: number,
	depth: number,
	y: number,
	z: number,
	count: number,
	x: number?
)
	local half = depth / 2
	local angle = math.atan2(height, half)
	for _, s in { -1, 1 } do
		for k = 1, count do
			local t = k / (count + 1)
			table.insert(list, {
				size = v(width + 0.15, 0.24, 0.5),
				pos = v(x or 0, y + height * t + 0.14, z + s * half * (1 - t)),
				tint = 0.5,
				material = Enum.Material.Slate,
				roof = true,
				rot = CFrame.Angles(s * angle, 0, 0),
			})
		end
	end
	-- the ridge beam
	table.insert(list, box(v(width + 0.4, 0.5, 0.5), v(x or 0, y + height + 0.05, z), DARKWOOD))
end

-- A standing barrel / post: a cylinder turned upright.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))
-- A disc (shield, target) facing -Z: a cylinder turned so its axis runs along Z.
local FACING = CFrame.Angles(0, math.rad(90), 0)
-- A log lying along Z.
local ALONG_Z = CFrame.Angles(0, math.rad(90), 0)

local function design(build: ({ Spec }) -> ()): { Spec }
	local list: { Spec } = {}
	build(list)
	return list
end

local COBBLE = Enum.Material.Cobblestone
local PLANKS = Enum.Material.WoodPlanks
local CLOTH = Enum.Material.Fabric
local METAL = Enum.Material.Metal
local GLOW = Enum.Material.Neon
local CYL = Enum.PartType.Cylinder
local BALL = Enum.PartType.Ball

local GOLD = Color3.fromRGB(214, 176, 72)
local CANVAS = Color3.fromRGB(198, 182, 146)
local SOIL = Color3.fromRGB(96, 72, 50)
local SPROUT = Color3.fromRGB(104, 150, 66)
local HORSE = Color3.fromRGB(124, 84, 54)

-- Props, each a few chunky pieces ------------------------------------------------------------

-- A window in a wall facing -Z (at depth z): dark opening, sill and two shutters in the
-- owner's colour.
local function window(list: { Spec }, x: number, y: number, z: number, w: number, h: number)
	table.insert(list, box(v(w, h, 0.2), v(x, y, z), GLASS))
	table.insert(list, box(v(w + 0.5, 0.22, 0.45), v(x, y - h / 2 - 0.1, z - 0.1), DARKWOOD))
	for _, s in { -1, 1 } do
		table.insert(list, team(v(w * 0.5, h, 0.14), v(x + s * w * 0.78, y, z - 0.08), 0.85, PLANKS))
	end
end

local function barrel(list: { Spec }, x: number, z: number, y: number?)
	local base = y or 0
	table.insert(list, box(v(1.4, 1.15, 1.15), v(x, base + 0.7, z), WOOD, PLANKS, { shape = CYL, rot = UPRIGHT }))
	table.insert(list, box(v(0.16, 1.22, 1.22), v(x, base + 0.95, z), IRON, METAL, { shape = CYL, rot = UPRIGHT }))
	table.insert(list, box(v(0.16, 1.22, 1.22), v(x, base + 0.42, z), IRON, METAL, { shape = CYL, rot = UPRIGHT }))
end

local function crate(list: { Spec }, x: number, y: number, z: number, s: number, turn: number?)
	local rot = CFrame.Angles(0, turn or 0, 0)
	table.insert(list, box(v(s, s, s), v(x, y + s / 2, z), WOOD, PLANKS, { rot = rot }))
	table.insert(list, box(v(s + 0.08, 0.2, s + 0.08), v(x, y + s * 0.85, z), DARKWOOD, nil, { rot = rot }))
end

local function sack(list: { Spec }, x: number, y: number, z: number)
	table.insert(list, box(v(1.1, 0.9, 0.9), v(x, y + 0.45, z), CANVAS, CLOTH, { shape = BALL }))
end

-- A hand cart: plank bed on two wheels with handles towards -Z.
local function cart(list: { Spec }, x: number, z: number, load: Color3?)
	table.insert(list, box(v(1.9, 0.35, 2.6), v(x, 1.05, z), WOOD, PLANKS))
	table.insert(list, box(v(1.9, 0.6, 0.2), v(x, 1.45, z + 1.2), DARKWOOD, PLANKS))
	for _, s in { -1, 1 } do
		table.insert(list, box(v(0.3, 1.5, 1.5), v(x + s * 1.1, 0.75, z + 0.3), DARKWOOD, nil, { shape = CYL }))
		table.insert(
			list,
			box(v(0.16, 0.16, 1.4), v(x + s * 0.7, 0.8, z - 1.8), DARKWOOD, nil, {
				rot = CFrame.Angles(math.rad(-14), 0, 0),
			})
		)
	end
	if load then
		table.insert(list, box(v(1.5, 0.7, 2), v(x, 1.55, z), load, CLOTH))
	end
end

-- A lamp post with a glowing lantern.
local function lantern(list: { Spec }, x: number, z: number, h: number)
	table.insert(list, box(v(0.3, h, 0.3), v(x, h / 2, z), DARKWOOD))
	table.insert(list, box(v(0.9, 0.2, 0.2), v(x + 0.35, h - 0.2, z), DARKWOOD))
	table.insert(list, box(v(0.45, 0.6, 0.45), v(x + 0.7, h - 0.65, z), EMBER, GLOW))
end

-- A tall pole with a flag in the owner's colour.
local function flagPole(list: { Spec }, x: number, z: number, h: number, y: number?)
	local base = y or 0
	table.insert(list, box(v(0.32, h, 0.32), v(x, base + h / 2, z), DARKWOOD))
	table.insert(list, team(v(0.14, h * 0.28, h * 0.4), v(x, base + h * 0.84, z + h * 0.2), 1.1, CLOTH))
	table.insert(list, box(v(0.45, 0.45, 0.45), v(x, base + h + 0.2, z), GOLD, METAL, { shape = BALL }))
end

-- A round shield in the owner's colour with an iron boss, facing -Z (turned by `turn`).
local function shield(list: { Spec }, x: number, y: number, z: number, turn: number?)
	local rot = CFrame.Angles(0, turn or 0, 0) * FACING
	local boss = CFrame.Angles(0, turn or 0, 0):VectorToWorldSpace(v(0, 0, -0.15))
	table.insert(list, team(v(0.2, 1.5, 1.5), v(x, y, z), 1.0, PLANKS, rot))
	table.insert(list, box(v(0.4, 0.4, 0.4), v(x, y, z) + boss, IRON, METAL, { shape = BALL }))
end

-- A straw training dummy.
local function dummy(list: { Spec }, x: number, z: number)
	table.insert(list, box(v(0.35, 2.8, 0.35), v(x, 1.4, z), DARKWOOD))
	table.insert(list, box(v(1, 1.4, 0.7), v(x, 2.2, z), STRAW, CLOTH))
	table.insert(list, box(v(2.1, 0.35, 0.35), v(x, 2.6, z), STRAW, CLOTH))
	table.insert(list, box(v(0.8, 0.8, 0.8), v(x, 3.3, z), STRAW, CLOTH, { shape = BALL }))
end

-- A rack of spears between two posts (front towards -Z).
local function spearRack(list: { Spec }, x: number, z: number)
	for _, s in { -1, 1 } do
		table.insert(list, box(v(0.3, 2.4, 0.3), v(x + s * 1.2, 1.2, z), DARKWOOD))
	end
	table.insert(list, box(v(2.8, 0.25, 0.35), v(x, 2.2, z), DARKWOOD))
	table.insert(list, box(v(2.8, 0.25, 0.35), v(x, 0.6, z), DARKWOOD))
	for k = 0, 3 do
		local sx = x - 0.9 + k * 0.6
		table.insert(list, box(v(0.12, 3.4, 0.12), v(sx, 1.7, z - 0.1), WOOD))
		table.insert(list, box(v(0.2, 0.5, 0.08), v(sx, 3.6, z - 0.1), BLADE, METAL))
	end
end

-- A low fence of two rails along a line from (x0, z0) to (x1, z1).
local function fence(list: { Spec }, x0: number, z0: number, x1: number, z1: number, posts: number)
	local dx, dz = x1 - x0, z1 - z0
	local len = math.sqrt(dx * dx + dz * dz)
	local rot = CFrame.Angles(0, math.atan2(-dz, dx), 0)
	for _, y in { 0.55, 1.1 } do
		table.insert(list, box(v(len, 0.18, 0.18), v((x0 + x1) / 2, y, (z0 + z1) / 2), WOOD, nil, { rot = rot }))
	end
	for k = 0, posts - 1 do
		local t = if posts > 1 then k / (posts - 1) else 0.5
		table.insert(list, box(v(0.3, 1.5, 0.3), v(x0 + dx * t, 0.75, z0 + dz * t), DARKWOOD))
	end
end

-- A chimney stack from `y0` to `y1`, with a cap and a smoking top.
local function chimney(list: { Spec }, x: number, z: number, y0: number, y1: number, w: number)
	table.insert(list, box(v(w, y1 - y0, w), v(x, (y0 + y1) / 2, z), SOOT, Enum.Material.Brick))
	table.insert(list, box(v(w + 0.4, 0.4, w + 0.4), v(x, y1 + 0.2, z), DARKSTONE, COBBLE))
	table.insert(list, box(v(w * 0.6, 0.12, w * 0.6), v(x, y1 + 0.46, z), SOOT, nil, { smoke = true }))
end

local DESIGNS: { [string]: { Spec } } = {
	-- 20 x 20: a hall on a stone plinth, stone below and timber frame above, two front towers
	-- with banners, steps up to the gate, a weathervane and a flag on the ridge, a yard of
	-- barrels, crates, sacks, hay and lamp posts.
	TownHall = design(function(d)
		table.insert(d, box(v(17, 1.4, 14), v(0, 0.7, 1.5), DARKSTONE, COBBLE))
		for k = 0, 2 do
			local depth = 3 - k
			table.insert(
				d,
				box(v(6.4 - k * 0.5, 0.47 * (k + 1), depth), v(0, 0.235 * (k + 1), -5.5 - depth / 2), STONE, COBBLE)
			)
		end
		-- stone ground floor, jettied timber upper floor
		table.insert(d, box(v(15, 5.2, 12), v(0, 4, 1.5), STONE, COBBLE))
		table.insert(d, box(v(15.6, 0.6, 12.6), v(0, 6.9, 1.5), DARKWOOD, PLANKS))
		table.insert(d, box(v(15.2, 4.6, 12.2), v(0, 9.5, 1.5), PLASTER, Enum.Material.Plaster))
		table.insert(d, box(v(15.6, 0.5, 12.6), v(0, 12.05, 1.5), DARKWOOD, PLANKS))
		for _, x in { -3.7, 0, 3.7 } do
			table.insert(d, box(v(0.55, 4.6, 0.3), v(x, 9.5, -4.65), DARKWOOD))
		end
		for _, x in { -7.75, 7.75 } do
			for _, z in { -1.5, 1.5, 4.5 } do
				table.insert(d, box(v(0.3, 4.6, 0.55), v(x, 9.5, z), DARKWOOD))
			end
		end
		window(d, -1.85, 9.6, -4.72, 1.4, 2)
		window(d, 1.85, 9.6, -4.72, 1.4, 2)
		for _, x in { -4.1, 4.1 } do
			table.insert(d, box(v(1, 1.8, 0.2), v(x, 4.6, -4.55), GLASS))
		end
		-- roof with courses of tiles, a ridge beam, chimney, weathervane and the big flag
		gable(d, 16.4, 5, 13.4, 12.3, 1.5, 0.85)
		roofBands(d, 16.4, 5, 13.4, 12.3, 1.5, 2)
		chimney(d, 4.6, 5.2, 14, 18.6, 1.6)
		table.insert(d, box(v(0.22, 2.6, 0.22), v(-4.5, 18.6, 1.5), IRON, METAL))
		table.insert(d, box(v(0.16, 0.16, 2.4), v(-4.5, 19.5, 1.5), IRON, METAL))
		table.insert(d, box(v(0.1, 0.8, 0.8), v(-4.5, 19.5, 2.5), IRON, METAL))
		table.insert(d, box(v(0.4, 0.4, 0.4), v(-4.5, 20, 1.5), GOLD, METAL, { shape = BALL }))
		flagPole(d, 0, 1.5, 8, 17)
		-- front towers: stone shafts, a band and battlement in the owner's colour, pointed caps
		for _, x in { -7.4, 7.4 } do
			table.insert(d, box(v(5.2, 1.6, 5.2), v(x, 0.8, -5.5), DARKSTONE, COBBLE))
			table.insert(d, box(v(4.6, 14, 4.6), v(x, 8.6, -5.5), STONE, COBBLE))
			table.insert(d, box(v(5, 0.5, 5), v(x, 10.2, -5.5), DARKSTONE, COBBLE))
			table.insert(d, team(v(5.6, 1, 5.6), v(x, 16, -5.5), 0.9, Enum.Material.Slate))
			gable(d, 5.8, 4.4, 5.8, 16.5, -5.5, 0.75, x)
			table.insert(d, box(v(0.25, 2.4, 0.25), v(x, 22, -5.5), DARKWOOD))
			table.insert(d, team(v(0.12, 1, 1.6), v(x, 22.6, -4.7), 1.1, CLOTH))
			table.insert(d, box(v(0.2, 1.8, 0.5), v(x + (if x < 0 then -2.35 else 2.35), 8, -5.5), GLASS))
			table.insert(d, box(v(0.2, 1.8, 0.5), v(x + (if x < 0 then -2.35 else 2.35), 13, -5.5), GLASS))
			-- a long banner down the tower's front, hung from a gilded bar
			local banner = team(v(2.2, 5.6, 0.15), v(x, 9.2, -7.88), 1.05, CLOTH)
			banner.emblem = true
			table.insert(d, banner)
			table.insert(d, box(v(2.7, 0.3, 0.3), v(x, 12.1, -7.9), GOLD, METAL))
			table.insert(d, team(v(1.1, 1.1, 0.15), v(x, 6, -7.88), 1.05, CLOTH, CFrame.Angles(0, 0, math.rad(45))))
		end
		-- gate in a stone frame, iron bands, torches
		table.insert(d, box(v(0.8, 4.8, 0.7), v(-2.1, 3.8, -4.75), DARKSTONE, COBBLE))
		table.insert(d, box(v(0.8, 4.8, 0.7), v(2.1, 3.8, -4.75), DARKSTONE, COBBLE))
		table.insert(d, box(v(5, 0.9, 0.75), v(0, 6.25, -4.75), DARKSTONE, COBBLE))
		table.insert(d, box(v(3.4, 4.4, 0.3), v(0, 3.6, -4.65), DARKWOOD, PLANKS))
		for _, y in { 2.6, 4.6 } do
			table.insert(d, box(v(3.4, 0.22, 0.1), v(0, y, -4.85), IRON, METAL))
		end
		for _, x in { -3.1, 3.1 } do
			table.insert(d, box(v(0.25, 0.8, 0.5), v(x, 4.6, -4.75), IRON, METAL))
			table.insert(d, box(v(0.45, 0.7, 0.45), v(x, 5.25, -4.95), EMBER, GLOW))
		end
		-- the yard: barrels, crates, a lamp post, sacks and a cart
		barrel(d, -6.2, -9.1)
		barrel(d, -7.5, -9.2)
		barrel(d, -9.3, -1.6)
		crate(d, 9.2, 0, -1.6, 1.4, 0.2)
		crate(d, 9.25, 0, 0, 1.2, -0.3)
		crate(d, 9.2, 1.4, -1.5, 1, 0.6)
		sack(d, 9.2, 0, 2)
		sack(d, 9.1, 0, 3.1)
		sack(d, 9.2, 0.8, 2.5)
		lantern(d, -3.9, -9.2, 3.6)
		lantern(d, 3.4, -9.2, 3.6)
		table.insert(d, box(v(1.4, 1, 1.8), v(-9.2, 0.5, 2.4), STRAW, CLOTH))
		table.insert(d, box(v(1.4, 1, 1.8), v(-9.2, 0.5, 4.4), STRAW, CLOTH))
		table.insert(d, box(v(1.4, 1, 1.8), v(-9.2, 1.5, 3.4), STRAW, CLOTH))
	end),

	-- 8 x 8: a timber-framed cottage with a smoking chimney, a fenced vegetable bed in front
	-- and a stack of firewood at the side.
	House = design(function(d)
		local hx, hz = -0.5, 1
		table.insert(d, box(v(5.6, 0.7, 4.8), v(hx, 0.35, hz), STONE, COBBLE))
		table.insert(d, box(v(5.2, 3.4, 4.4), v(hx, 2.4, hz), PLASTER, Enum.Material.Plaster))
		table.insert(d, box(v(5.5, 0.3, 4.7), v(hx, 4.25, hz), DARKWOOD, PLANKS))
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				table.insert(d, box(v(0.4, 3.4, 0.4), v(hx + sx * 2.6, 2.4, hz + sz * 2.2), DARKWOOD))
			end
		end
		gable(d, 6.4, 2.9, 5.8, 4.4, hz, 0.85, hx)
		roofBands(d, 6.4, 2.9, 5.8, 4.4, hz, 1, hx)
		chimney(d, hx + 1.6, hz + 1.3, 3.9, 7.6, 0.9)
		table.insert(d, box(v(1.2, 2.3, 0.2), v(hx - 1.2, 1.85, hz - 2.25), DARKWOOD, PLANKS))
		table.insert(d, box(v(1.7, 0.25, 0.8), v(hx - 1.2, 0.12, hz - 2.8), STONE, COBBLE))
		window(d, hx + 1.2, 2.6, hz - 2.25, 0.9, 1)
		table.insert(d, box(v(0.2, 1, 1), v(hx - 2.65, 2.6, hz + 0.3), GLASS))
		-- vegetable bed behind a little fence
		table.insert(d, box(v(3.4, 0.3, 1.7), v(1.9, 0.15, -2.9), SOIL, Enum.Material.Ground))
		for k = 0, 2 do
			table.insert(d, box(v(3, 0.45, 0.3), v(1.9, 0.45, -3.4 + k * 0.5), SPROUT, Enum.Material.Grass))
		end
		fence(d, 0, -3.9, 3.8, -3.9, 3)
		fence(d, 3.8, -3.9, 3.8, -1.9, 2)
		-- firewood stack and a rain barrel
		for k, c in { { 2.85, 0.32 }, { 3.5, 0.32 }, { 3.17, 0.88 } } do
			table.insert(
				d,
				box(v(2.6, 0.62, 0.62), v(c[1], c[2], 1.4 + k * 0.05), WOOD, nil, { shape = CYL, rot = ALONG_Z })
			)
		end
		barrel(d, -3.5, -1.8)
	end),

	-- 12 x 12: a plank warehouse on a raised floor, double doors under an awning, a yard of
	-- crates, barrels, sacks and a hand cart.
	Storehouse = design(function(d)
		table.insert(d, box(v(10.6, 0.8, 7.4), v(0, 0.4, 2.2), DARKWOOD, PLANKS))
		table.insert(d, box(v(9.8, 4.2, 6.6), v(0, 2.9, 2.4), WOOD, PLANKS))
		for _, x in { -4.9, 4.9 } do
			for _, z in { -0.9, 5.7 } do
				table.insert(d, box(v(0.6, 4.4, 0.6), v(x, 3, z), DARKWOOD))
			end
		end
		table.insert(d, box(v(10.2, 0.45, 7), v(0, 5.1, 2.4), DARKWOOD, PLANKS))
		gable(d, 11, 3.6, 8.2, 5.2, 2.4, 0.8)
		roofBands(d, 11, 3.6, 8.2, 5.2, 2.4, 1)
		-- double doors with cross braces, an awning in the owner's colour, a sign board
		table.insert(d, box(v(3.2, 3.4, 0.25), v(0, 2.5, -0.95), DARKWOOD, PLANKS))
		for _, s in { -1, 1 } do
			table.insert(
				d,
				box(v(0.22, 2.9, 0.12), v(s * 0.8, 2.5, -1.1), WOOD, nil, {
					rot = CFrame.Angles(0, 0, math.rad(s * 32)),
				})
			)
		end
		table.insert(d, team(v(4.2, 0.25, 1.6), v(0, 4.6, -1.6), 0.95, CLOTH, CFrame.Angles(math.rad(-18), 0, 0)))
		window(d, -3.3, 3, -0.95, 1, 1.1)
		window(d, 3.3, 3, -0.95, 1, 1.1)
		-- the yard
		crate(d, -3.7, 0, -2.8, 1.6, 0.1)
		crate(d, -3.6, 0, -4.6, 1.4, -0.25)
		crate(d, -3.6, 1.6, -2.9, 1.2, 0.5)
		barrel(d, 2.8, -2.4)
		barrel(d, 4.1, -2.9)
		barrel(d, 3.4, -2.6, 1.4)
		sack(d, -1.6, 0, -2.6)
		sack(d, -1.4, 0, -3.6)
		cart(d, 0.4, -3.4, CANVAS)
		table.insert(d, team(v(1.4, 1.9, 0.15), v(4.95, 3.2, -1.25), 1.05, CLOTH))
	end),

	-- 16 x 16: a brick barracks hall under a steep tiled roof, shields on the wall, a fenced
	-- training yard with dummies, an archery butt and a rack of spears.
	Barracks = design(function(d)
		table.insert(d, box(v(14.6, 0.8, 8.6), v(0, 0.4, 3.4), STONE, COBBLE))
		table.insert(d, box(v(14, 4.4, 8), v(0, 3, 3.4), BRICK, Enum.Material.Brick))
		table.insert(d, box(v(14.4, 0.5, 8.4), v(0, 5.35, 3.4), DARKWOOD, PLANKS))
		for _, x in { -7, 7 } do
			for _, z in { -0.6, 7.4 } do
				table.insert(d, box(v(0.7, 4.4, 0.7), v(x, 3, z), DARKWOOD))
			end
		end
		gable(d, 15.4, 4.6, 9.6, 5.6, 3.4, 0.8)
		roofBands(d, 15.4, 4.6, 9.6, 5.6, 3.4, 2)
		chimney(d, 5, 6, 6, 10.6, 1.3)
		-- door, windows, shields of the garrison
		table.insert(d, box(v(2.6, 3.6, 0.3), v(0, 2.6, -0.65), DARKWOOD, PLANKS))
		table.insert(d, box(v(3.4, 0.55, 0.45), v(0, 4.6, -0.7), DARKSTONE, COBBLE))
		window(d, -4.6, 3.3, -0.65, 1.2, 1.4)
		window(d, 4.6, 3.3, -0.65, 1.2, 1.4)
		for _, x in { -2.4, 2.4 } do
			shield(d, x, 3.4, -0.75)
		end
		-- the training yard
		fence(d, -7.4, -7.4, -1.8, -7.4, 3)
		fence(d, 1.8, -7.4, 7.4, -7.4, 3)
		fence(d, -7.4, -7.4, -7.4, -1.6, 3)
		fence(d, 7.4, -7.4, 7.4, -1.6, 3)
		dummy(d, -5, -4.6)
		dummy(d, -2.7, -3.4)
		spearRack(d, 4.3, -2.4)
		shield(d, 6.2, 0.9, -3.4, math.rad(-30))
		shield(d, 6.4, 0.9, -4.6, math.rad(-60))
		-- archery butt
		table.insert(d, box(v(0.4, 2.4, 2.4), v(4, 1.8, -5.6), STRAW, CLOTH, { shape = CYL, rot = FACING }))
		table.insert(d, team(v(0.42, 1.1, 1.1), v(4, 1.8, -5.65), 1.0, CLOTH, FACING))
		table.insert(
			d,
			box(v(0.3, 2.2, 0.3), v(4, 0.9, -5), DARKWOOD, nil, { rot = CFrame.Angles(math.rad(20), 0, 0) })
		)
		-- banners at the door
		flagPole(d, -7.4, -1.2, 7)
		flagPole(d, 7.4, -1.2, 7)
	end),

	-- 16 x 16: an open-front stable with stalls, a paddock with a horse, hay and a trough.
	Stable = design(function(d)
		table.insert(d, box(v(14, 4, 6.6), v(0, 2, 4), WOOD, PLANKS))
		for _, x in { -6.8, -2.3, 2.3, 6.8 } do
			table.insert(d, box(v(0.6, 4, 0.6), v(x, 2, -0.9), DARKWOOD))
		end
		for _, x in { -4.5, 0, 4.5 } do
			table.insert(d, box(v(0.3, 2, 3.6), v(x, 1, 1.2), DARKWOOD, PLANKS))
		end
		table.insert(d, box(v(14.4, 0.5, 0.5), v(0, 4.1, -0.9), DARKWOOD))
		gable(d, 15, 3.8, 9.4, 4.2, 2.6, 0.8)
		roofBands(d, 15, 3.8, 9.4, 4.2, 2.6, 1)
		table.insert(d, box(v(2.4, 1.6, 0.2), v(0, 1, 7.35), STRAW, CLOTH))
		-- paddock
		fence(d, -7.2, -7.2, 7.2, -7.2, 5)
		fence(d, -7.2, -7.2, -7.2, -1.4, 3)
		fence(d, 7.2, -7.2, 7.2, -1.4, 3)
		-- a horse in the paddock, with a saddle cloth in the owner's colour
		local hx, hz = 2.2, -4.4
		table.insert(d, box(v(2.8, 1.3, 1.1), v(hx, 2.15, hz), HORSE))
		for _, lx in { -1.05, 1.05 } do
			for _, lz in { -0.35, 0.35 } do
				table.insert(d, box(v(0.32, 1.5, 0.32), v(hx + lx, 0.75, hz + lz), HORSE))
			end
		end
		table.insert(
			d,
			box(v(0.7, 1.4, 0.7), v(hx + 1.55, 3, hz), HORSE, nil, { rot = CFrame.Angles(0, 0, math.rad(-30)) })
		)
		table.insert(d, box(v(1.1, 0.55, 0.55), v(hx + 2.15, 3.55, hz), HORSE))
		table.insert(
			d,
			box(v(0.25, 1.2, 0.25), v(hx - 1.5, 2, hz), DARKWOOD, nil, { rot = CFrame.Angles(0, 0, math.rad(20)) })
		)
		table.insert(d, team(v(1.3, 0.2, 1.25), v(hx, 2.86, hz), 1.05, CLOTH))
		-- hay and water
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-4.6, 0.55, -3.4), STRAW, CLOTH))
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-4.3, 1.65, -3.3), STRAW, CLOTH))
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-2.6, 0.55, -3.6), STRAW, CLOTH))
		table.insert(d, box(v(3, 0.8, 1), v(-2.6, 0.4, -6), DARKWOOD, PLANKS))
		table.insert(d, box(v(2.6, 0.1, 0.7), v(-2.6, 0.82, -6), WATER, Enum.Material.Glass))
		table.insert(d, team(v(1.6, 2, 0.15), v(0, 3, 0.65), 1.05, CLOTH))
		flagPole(d, -7.2, -1, 6.5)
	end),

	-- 12 x 12: a stone smithy with a smoking chimney, an open workshop under a lean-to roof,
	-- anvil, glowing hearth, quench barrel, grindstone, ore and a rack of blades.
	Forge = design(function(d)
		table.insert(d, box(v(10.4, 0.6, 8), v(0, 0.3, 2), DARKSTONE, COBBLE))
		table.insert(d, box(v(10, 4, 7.6), v(0, 2.6, 2), STONE, COBBLE))
		table.insert(d, box(v(10.3, 0.4, 7.9), v(0, 4.8, 2), DARKWOOD, PLANKS))
		gable(d, 10.8, 3.4, 8.6, 5, 2, 0.75)
		roofBands(d, 10.8, 3.4, 8.6, 5, 2, 1)
		chimney(d, 3.3, 3.4, 4, 11, 2.2)
		window(d, -3, 3, -1.85, 1.1, 1.2)
		-- workshop lean-to on four posts
		for _, x in { -4.6, 4.6 } do
			table.insert(d, box(v(0.5, 3.6, 0.5), v(x, 1.8, -5.2), DARKWOOD))
		end
		table.insert(d, box(v(10, 0.4, 0.4), v(0, 3.6, -5.2), DARKWOOD))
		table.insert(d, {
			size = v(10.4, 0.4, 4.2),
			pos = v(0, 4.05, -3.5),
			tint = 0.8,
			material = ROOF_TILES,
			roof = true,
			rot = CFrame.Angles(math.rad(-14), 0, 0),
		})
		-- anvil, hearth, quench barrel, grindstone, ore, a rack of blades
		table.insert(d, box(v(0.8, 1, 0.8), v(-1.6, 0.5, -3.8), DARKSTONE))
		table.insert(d, box(v(1.8, 0.45, 0.8), v(-1.6, 1.2, -3.8), IRON, METAL))
		table.insert(d, box(v(2.2, 1.4, 1.6), v(2, 0.7, -3.2), SOOT, Enum.Material.Brick))
		table.insert(d, box(v(1.6, 0.3, 1.1), v(2, 1.45, -3.2), EMBER, GLOW))
		barrel(d, -3.7, -4.4)
		table.insert(
			d,
			box(v(0.06, 1.05, 1.05), v(-3.7, 1.42, -4.4), WATER, Enum.Material.Glass, { shape = CYL, rot = UPRIGHT })
		)
		table.insert(d, box(v(0.4, 1.4, 1.4), v(3.9, 0.95, -5.6), STONE, Enum.Material.Slate, { shape = CYL }))
		table.insert(d, box(v(1.2, 0.9, 0.3), v(3.9, 0.45, -5.6), DARKWOOD))
		for k = 0, 3 do
			local a = k * 1.7
			table.insert(
				d,
				box(
					v(0.9, 0.7, 0.9),
					v(-4.2 + math.cos(a) * 0.6, 0.35, -2.7 + math.sin(a) * 0.5),
					IRON,
					Enum.Material.Slate,
					{
						rot = CFrame.Angles(a, a * 0.6, 0),
					}
				)
			)
		end
		for k = 0, 2 do
			table.insert(d, box(v(0.12, 1.6, 0.35), v(-0.4 + k * 0.5, 2.2, -1.95), BLADE, METAL))
		end
	end),

	-- 8 x 8: a stone tower on a flared base with a wooden door, arrow slits, a battlement in
	-- the owner's colour, a pointed roof and a pennant.
	Tower = design(function(d)
		table.insert(d, box(v(7.2, 2, 7.2), v(0, 1, 0), DARKSTONE, COBBLE))
		table.insert(d, box(v(6, 10.5, 6), v(0, 7.25, 0), STONE, COBBLE))
		table.insert(d, box(v(6.4, 0.5, 6.4), v(0, 6, 0), DARKSTONE, COBBLE))
		table.insert(d, box(v(7.6, 1, 7.6), v(0, 12.9, 0), DARKSTONE, COBBLE))
		for _, x in { -3.15, 0, 3.15 } do
			for _, z in { -3.15, 0, 3.15 } do
				if x ~= 0 or z ~= 0 then
					table.insert(d, team(v(1.4, 1.4, 1.4), v(x, 14.1, z), 0.85, COBBLE))
				end
			end
		end
		for _, x in { -2.4, 2.4 } do
			for _, z in { -2.4, 2.4 } do
				table.insert(d, box(v(0.4, 2.2, 0.4), v(x, 14.5, z), DARKWOOD))
			end
		end
		gable(d, 6.2, 3.6, 6.2, 15.6, 0, 0.85)
		table.insert(d, box(v(1.6, 2.6, 0.25), v(0, 3.3, -3.05), DARKWOOD, PLANKS))
		table.insert(d, box(v(2.2, 0.4, 0.4), v(0, 4.8, -3.1), DARKSTONE))
		table.insert(d, box(v(0.5, 1.6, 0.2), v(0, 8.6, -3.05), GLASS))
		table.insert(d, box(v(0.2, 1.6, 0.5), v(-3.05, 8.5, 0), GLASS))
		table.insert(d, box(v(0.2, 1.6, 0.5), v(3.05, 8.5, 0), GLASS))
		table.insert(d, team(v(2.2, 3, 0.15), v(0, 10.6, -3.12), 1.1, CLOTH))
		table.insert(d, box(v(0.25, 3, 0.25), v(0, 20.5, 0), DARKWOOD))
		table.insert(d, team(v(0.12, 1.4, 2), v(0, 21.3, 1.05), 1.1, CLOTH))
		table.insert(
			d,
			box(
				v(1.3, 1, 1.1),
				v(-3.4, 0.5, -3.3),
				DARKSTONE,
				Enum.Material.Slate,
				{ rot = CFrame.Angles(0.2, 0.5, 0) }
			)
		)
		table.insert(
			d,
			box(v(0.9, 0.7, 0.8), v(3.5, 0.35, -2.9), STONE, Enum.Material.Slate, { rot = CFrame.Angles(0, 0.9, 0.2) })
		)
	end),

	Palisade = {
		{
			size = v(5.4, 1.3, 1.3),
			pos = v(-1, 2.7, 0),
			color = WOOD,
			shape = Enum.PartType.Cylinder,
			rot = CFrame.Angles(0, 0, math.rad(90)),
		},
		{
			size = v(5.0, 1.3, 1.3),
			pos = v(1, 2.5, 0.2),
			color = DARKWOOD,
			shape = Enum.PartType.Cylinder,
			rot = CFrame.Angles(0, 0, math.rad(90)),
		},
		{
			size = v(5.6, 1.3, 1.3),
			pos = v(0, 2.8, -1),
			color = WOOD,
			shape = Enum.PartType.Cylinder,
			rot = CFrame.Angles(0, 0, math.rad(90)),
		},
		{
			size = v(4.8, 1.3, 1.3),
			pos = v(0, 2.4, 1.1),
			color = DARKWOOD,
			shape = Enum.PartType.Cylinder,
			rot = CFrame.Angles(0, 0, math.rad(90)),
		},
		{ size = v(3.8, 0.5, 0.5), pos = v(0, 3.4, 0), color = DARKWOOD, rot = CFrame.Angles(0, math.rad(45), 0) },
	},
}

-- Themed sets (stage 8m): their own buildings on the same footprints.
local THEMED: { [string]: { [string]: { Spec } } } = FactionModels.buildings({
	gable = gable,
	GOLD = GOLD,
	EMBER = EMBER,
	WATER = WATER,
	DARKWOOD = DARKWOOD,
	SOOT = SOOT,
	BLADE = BLADE,
})

-- Yard props (stage 8n): every building gets a few small things around it in its set's manner —
-- barrels, crates and torches for the medieval sets, drums and floodlights for the modern army,
-- neon bollards for the cyber legion, lanterns and mushrooms for the elves, jars and braziers
-- for Egypt, stone lanterns and bamboo for the samurai. They go to free spots near the edge of
-- the plate (front first), clear of the building, of the props it has and of the corner
-- pillars of the higher levels.
local YARD: { [string]: { (x: number, z: number) -> { Spec } } } = {}
do
	local FLAME = Color3.fromRGB(255, 170, 70)
	local function p(sx, sy, sz, x, y, z, e: { [string]: any }?): Spec
		local out: any = { size = v(sx, sy, sz), pos = v(x, y, z) }
		if e then
			for k, val in e do
				out[k] = val
			end
		end
		return out
	end
	local UP = CFrame.Angles(0, 0, math.rad(90))
	local M = Enum.Material
	local function barrel(x, z)
		return {
			p(1.3, 1.1, 1.1, x, 0.65, z, { color = WOOD, material = M.Wood, shape = CYL, rot = UP }),
			p(0.12, 1.16, 1.16, x, 0.95, z, { color = IRON, material = M.Metal, shape = CYL, rot = UP }),
		}
	end
	local function crates(x, z)
		return {
			p(1.2, 1.2, 1.2, x, 0.6, z, { color = WOOD, material = M.WoodPlanks }),
			p(
				0.9,
				0.9,
				0.9,
				x + 0.2,
				1.65,
				z + 0.1,
				{ color = DARKWOOD, material = M.WoodPlanks, rot = CFrame.Angles(0, 0.4, 0) }
			),
		}
	end
	local function torch(x, z)
		return {
			p(0.3, 2.6, 0.3, x, 1.3, z, { color = DARKWOOD, material = M.Wood }),
			p(0.6, 0.3, 0.6, x, 2.65, z, { color = IRON, material = M.Metal }),
			p(0.42, 0.55, 0.42, x, 3.05, z, { color = FLAME, material = M.Neon }),
		}
	end
	local function hay(x, z)
		return {
			p(1.6, 1.0, 1.0, x, 0.5, z, { color = Color3.fromRGB(214, 186, 104), material = M.Grass }),
			p(1.0, 0.8, 0.9, x + 0.2, 1.3, z, { color = Color3.fromRGB(200, 172, 92), material = M.Grass }),
		}
	end
	local function banner(x, z)
		return {
			p(0.24, 4.2, 0.24, x, 2.1, z, { color = DARKWOOD, material = M.Wood }),
			p(0.12, 1.9, 1.1, x, 3.0, z - 0.6, { tint = 1.0, material = M.Fabric }),
			p(0.36, 0.36, 0.36, x, 4.3, z, { color = GOLD, material = M.Metal, shape = Enum.PartType.Ball }),
		}
	end
	local medieval = { barrel, crates, torch, hay, banner }
	local OLIVE = Color3.fromRGB(86, 96, 62)
	local function drums(x, z)
		return {
			p(1.2, 0.9, 0.9, x, 0.6, z, { color = OLIVE, material = M.Metal, shape = CYL, rot = UP }),
			p(
				1.2,
				0.9,
				0.9,
				x + 0.95,
				0.6,
				z + 0.2,
				{ color = Color3.fromRGB(150, 60, 40), material = M.Metal, shape = CYL, rot = UP }
			),
		}
	end
	local function ammo(x, z)
		return {
			p(1.5, 0.7, 0.9, x, 0.35, z, { color = OLIVE, material = M.Metal }),
			p(1.5, 0.7, 0.9, x, 1.05, z, { color = Color3.fromRGB(76, 86, 54), material = M.Metal }),
			p(0.5, 0.12, 0.92, x, 1.44, z, { color = Color3.fromRGB(230, 200, 60) }),
		}
	end
	local function floodlight(x, z)
		return {
			p(0.25, 3.4, 0.25, x, 1.7, z, { color = IRON, material = M.Metal }),
			p(0.9, 0.6, 0.4, x, 3.5, z - 0.1, { color = Color3.fromRGB(50, 52, 56), material = M.Metal }),
			p(0.7, 0.42, 0.06, x, 3.5, z - 0.32, { color = Color3.fromRGB(255, 246, 210), material = M.Neon }),
		}
	end
	local function bags(x, z)
		return {
			p(1.4, 0.55, 0.8, x, 0.3, z, { color = Color3.fromRGB(176, 158, 112), material = M.Fabric }),
			p(1.4, 0.55, 0.8, x + 0.2, 0.82, z, { color = Color3.fromRGB(166, 148, 104), material = M.Fabric }),
		}
	end
	local CYAN = Color3.fromRGB(0, 230, 255)
	local MAGENTA = Color3.fromRGB(255, 60, 220)
	local function bollard(x, z)
		return {
			p(0.5, 1.6, 0.5, x, 0.8, z, { color = Color3.fromRGB(36, 38, 50), material = M.Metal }),
			p(0.52, 0.2, 0.52, x, 1.3, z, { color = CYAN, material = M.Neon }),
			p(0.3, 0.3, 0.3, x, 1.75, z, { color = CYAN, material = M.Neon, shape = Enum.PartType.Ball }),
		}
	end
	local function holo(x, z)
		return {
			p(0.3, 1.2, 0.3, x, 0.6, z, { color = Color3.fromRGB(36, 38, 50), material = M.Metal }),
			p(1.4, 0.9, 0.06, x, 1.8, z, { color = MAGENTA, material = M.Neon }),
			p(1.2, 0.08, 0.08, x, 1.6, z - 0.05, { color = CYAN, material = M.Neon }),
		}
	end
	local function cargo(x, z)
		return {
			p(1.6, 1.1, 1.1, x, 0.55, z, { color = Color3.fromRGB(56, 60, 76), material = M.DiamondPlate }),
			p(1.62, 0.12, 0.2, x, 0.9, z - 0.5, { color = CYAN, material = M.Neon }),
		}
	end
	local LEAF = Color3.fromRGB(88, 150, 64)
	local function mushrooms(x, z)
		return {
			p(0.3, 0.9, 0.3, x, 0.45, z, { color = Color3.fromRGB(230, 224, 200) }),
			p(1.0, 0.45, 1.0, x, 0.95, z, { color = Color3.fromRGB(200, 70, 60), shape = Enum.PartType.Ball }),
			p(0.24, 0.6, 0.24, x + 0.6, 0.3, z + 0.3, { color = Color3.fromRGB(230, 224, 200) }),
			p(
				0.7,
				0.32,
				0.7,
				x + 0.6,
				0.65,
				z + 0.3,
				{ color = Color3.fromRGB(240, 200, 90), shape = Enum.PartType.Ball }
			),
		}
	end
	local function elfLamp(x, z)
		return {
			p(0.22, 2.8, 0.22, x, 1.4, z, { color = Color3.fromRGB(110, 82, 50), material = M.Wood }),
			p(0.9, 0.12, 0.12, x + 0.35, 2.75, z, { color = Color3.fromRGB(110, 82, 50), material = M.Wood }),
			p(
				0.42,
				0.55,
				0.42,
				x + 0.7,
				2.4,
				z,
				{ color = Color3.fromRGB(255, 220, 120), material = M.Neon, shape = Enum.PartType.Ball }
			),
		}
	end
	local function bush(x, z)
		return {
			p(1.5, 1.1, 1.3, x, 0.5, z, { color = LEAF, material = M.Grass, shape = Enum.PartType.Ball }),
			p(
				0.3,
				0.3,
				0.3,
				x + 0.4,
				0.9,
				z - 0.5,
				{ color = Color3.fromRGB(250, 220, 240), shape = Enum.PartType.Ball }
			),
			p(
				0.3,
				0.3,
				0.3,
				x - 0.4,
				0.8,
				z - 0.5,
				{ color = Color3.fromRGB(255, 230, 120), shape = Enum.PartType.Ball }
			),
		}
	end
	local CLAY = Color3.fromRGB(184, 110, 70)
	local function jars(x, z)
		return {
			p(0.9, 1.0, 0.9, x, 0.5, z, { color = CLAY, shape = Enum.PartType.Ball }),
			p(0.4, 0.4, 0.4, x, 1.05, z, { color = CLAY, shape = CYL, rot = UP }),
			p(
				0.7,
				0.8,
				0.7,
				x + 0.8,
				0.4,
				z + 0.2,
				{ color = Color3.fromRGB(200, 130, 80), shape = Enum.PartType.Ball }
			),
		}
	end
	local function brazier(x, z)
		return {
			p(0.3, 1.6, 0.3, x, 0.8, z, { color = GOLD, material = M.Metal }),
			p(1.0, 0.4, 1.0, x, 1.7, z, { color = GOLD, material = M.Metal, shape = CYL, rot = UP }),
			p(0.6, 0.6, 0.6, x, 2.1, z, { color = FLAME, material = M.Neon }),
		}
	end
	local function sapling(x, z)
		return {
			p(0.3, 1.8, 0.3, x, 0.9, z, { color = Color3.fromRGB(150, 112, 70), material = M.Wood }),
			p(
				2.2,
				0.2,
				0.6,
				x,
				1.9,
				z,
				{ color = Color3.fromRGB(70, 140, 60), material = M.Grass, rot = CFrame.Angles(0, 0.3, 0.2) }
			),
			p(
				2.2,
				0.2,
				0.6,
				x,
				1.9,
				z,
				{ color = Color3.fromRGB(70, 140, 60), material = M.Grass, rot = CFrame.Angles(0, -1.2, -0.2) }
			),
		}
	end
	local STONEGREY = Color3.fromRGB(150, 150, 140)
	local function stoneLantern(x, z)
		return {
			p(1.0, 0.3, 1.0, x, 0.15, z, { color = STONEGREY, material = M.Slate }),
			p(0.4, 1.1, 0.4, x, 0.85, z, { color = STONEGREY, material = M.Slate }),
			p(0.8, 0.6, 0.8, x, 1.7, z, { color = STONEGREY, material = M.Slate }),
			p(0.5, 0.4, 0.82, x, 1.7, z, { color = Color3.fromRGB(255, 200, 110), material = M.Neon }),
			p(1.3, 0.3, 1.3, x, 2.15, z, { color = STONEGREY, material = M.Slate }),
		}
	end
	local function bamboo(x, z)
		local list = {}
		for i, o in { { 0, 0, 3.2 }, { 0.45, 0.2, 2.6 }, { -0.35, 0.3, 2.2 } } do
			table.insert(
				list,
				p(0.22, o[3], 0.22, x + o[1], o[3] / 2, z + o[2], {
					color = Color3.fromRGB(120, 170, 70) :: Color3,
					material = M.Wood,
				})
			)
			table.insert(
				list,
				p(0.6, 0.12, 0.3, x + o[1] + 0.25, o[3] - 0.3 * i, z + o[2], {
					color = Color3.fromRGB(90, 150, 60) :: Color3,
					material = M.Grass,
				})
			)
		end
		return list
	end
	local function sake(x, z)
		return {
			p(
				1.0,
				1.0,
				1.0,
				x,
				0.5,
				z,
				{ color = Color3.fromRGB(222, 206, 160), material = M.Fabric, shape = CYL, rot = UP }
			),
			p(
				0.9,
				0.9,
				0.9,
				x + 0.95,
				0.45,
				z + 0.15,
				{ color = Color3.fromRGB(222, 206, 160), material = M.Fabric, shape = CYL, rot = UP }
			),
			p(0.1, 0.5, 0.5, x, 0.55, z - 0.5, { color = Color3.fromRGB(180, 40, 40) }),
		}
	end
	-- vikings (8o): firewood, a rune stone, a snowy rock, an iron fire basket
	local SNOW = Color3.fromRGB(236, 242, 248)
	local function firewood(x, z)
		local list = {}
		for r = 0, 1 do
			for k = 0, 2 - r do
				table.insert(
					list,
					p(1.6, 0.42, 0.42, x, 0.22 + r * 0.4, z - 0.45 + k * 0.45 + r * 0.22, {
						color = WOOD,
						material = M.Wood,
						shape = CYL,
					})
				)
			end
		end
		table.insert(list, p(1.4, 0.14, 0.9, x, 0.95, z, { color = SNOW, material = M.Snow }))
		return list
	end
	local function runeStone(x, z)
		return {
			p(0.9, 2.0, 0.5, x, 1.0, z, { color = Color3.fromRGB(116, 120, 124), material = M.Rock }),
			p(0.1, 1.4, 0.1, x, 1.1, z - 0.27, { color = GOLD, material = M.Metal, rot = CFrame.Angles(0, 0, 0.3) }),
			p(0.8, 0.14, 0.45, x, 2.05, z, { color = SNOW, material = M.Snow }),
		}
	end
	local function snowRock(x, z)
		return {
			p(1.6, 1.0, 1.3, x, 0.5, z, { color = Color3.fromRGB(104, 108, 114), material = M.Rock }),
			p(1.3, 0.25, 1.0, x, 1.05, z, { color = SNOW, material = M.Snow }),
		}
	end
	local function fireBasket(x, z)
		return {
			p(0.3, 1.8, 0.3, x, 0.9, z, { color = IRON, material = M.Metal }),
			p(0.4, 1.1, 1.1, x, 1.9, z, { color = IRON, material = M.Metal, shape = CYL, rot = UP }),
			p(0.65, 0.7, 0.65, x, 2.35, z, { color = FLAME, material = M.Neon }),
		}
	end
	YARD.medieval = medieval
	YARD.modern = { drums, ammo, floodlight, bags }
	YARD.cyber = { bollard, holo, cargo, bollard }
	YARD.elves = { elfLamp, mushrooms, bush, elfLamp }
	YARD.egypt = { jars, brazier, sapling, jars }
	YARD.samurai = { stoneLantern, bamboo, sake, stoneLantern }
	YARD.vikings = { fireBasket, firewood, runeStone, snowRock, barrel }
end

-- Where a design is built up: boxes (x0, z0, x1, z1) of everything taller than a pad.
local function footprint(specs: { Spec }): { { number } }
	local boxes = {}
	for _, spec in specs do
		local top = spec.pos.Y + spec.size.Y / 2
		if top < 0.3 then
			continue
		end
		local half = if spec.rot then math.max(spec.size.X, spec.size.Z) / 2 else 0
		local hx = if spec.rot then half else spec.size.X / 2
		local hz = if spec.rot then half else spec.size.Z / 2
		table.insert(boxes, { spec.pos.X - hx, spec.pos.Z - hz, spec.pos.X + hx, spec.pos.Z + hz })
	end
	return boxes
end

local function yardFor(btype: string, specs: { Spec }, kit: { (x: number, z: number) -> { Spec } })
	local stats = RulesConfig.buildings[btype :: any]
	if not stats or btype == "Palisade" then
		return
	end
	local span = stats.size * MapConfig.cellSize
	local edge = span / 2 - 0.4 - 1.0 -- prop centres sit a stud inside the plate
	local boxes = footprint(specs)
	local function free(x: number, z: number): boolean
		local r = 0.95
		for _, b in boxes do
			if x + r > b[1] and x - r < b[3] and z + r > b[2] and z - r < b[4] then
				return false
			end
		end
		-- the corner pillars of levels 2 and 3
		return math.abs(math.abs(x) - (span / 2 - 0.55)) > 1.4 or math.abs(math.abs(z) - (span / 2 - 0.55)) > 1.4
	end
	local spots = {}
	local step = 1.4
	local n = math.floor(2 * edge / step)
	for i = 0, n do
		local t = -edge + i * (2 * edge / math.max(1, n))
		table.insert(spots, { t, -edge, 0 }) -- the front first
	end
	for i = 0, n do
		local t = -edge + i * (2 * edge / math.max(1, n))
		table.insert(spots, { -edge, t, 1 })
		table.insert(spots, { edge, t, 1 })
	end
	local want = math.clamp(stats.size, 1, 4)
	local placed = {}
	local k = 0
	for _, spot in spots do
		if #placed >= want then
			break
		end
		local x, z = spot[1], spot[2]
		if not free(x, z) then
			continue
		end
		local apart = true
		for _, q in placed do
			if (q[1] - x) ^ 2 + (q[2] - z) ^ 2 < 3.2 ^ 2 then
				apart = false
				break
			end
		end
		if not apart then
			continue
		end
		k += 1
		local make = kit[((k + #btype) % #kit) + 1]
		for _, spec in make(x, z) do
			table.insert(specs, spec)
		end
		table.insert(placed, { x, z })
		table.insert(boxes, { x - 1, z - 1, x + 1, z + 1 })
	end
end

-- Facades (stage 8n): the themed sets' walls were bare boxes. Each big block of a themed
-- building gets its set's dressing on the front (-Z, the side the camera sees) and both sides:
-- glazed windows in frames for the modern army, neon bands in the owner's colour and lit panes
-- for the cyber legion, warm round windows and vines for the elves, gold and lapis bands for
-- Egypt, dark beams with paper windows for the samurai, carved boards and lit shutters for the
-- vikings.
local function facadeFor(theme: string, specs: { Spec })
	local M = Enum.Material
	local add: { Spec } = {}
	local function f(size: Vector3, pos: Vector3, e: { [string]: any })
		local out: any = { size = size, pos = pos }
		for k, val in e do
			out[k] = val
		end
		table.insert(add, out)
	end
	for _, spec in specs do
		local size = spec.size
		if
			spec.rot
			or spec.shape
			or spec.wedge
			or spec.roof
			or spec.material == M.Neon
			or size.X < 3
			or size.Z < 3
			or size.Y < 2.2
		then
			continue
		end
		local x0, y0, z0 = spec.pos.X, spec.pos.Y - size.Y / 2, spec.pos.Z
		local front = z0 - size.Z / 2 - 0.06
		local h = size.Y
		local cols = math.clamp(math.floor((size.X - 1.2) / 2.6), 1, 5)
		local rows = math.clamp(math.floor((h - 0.8) / 2.6), 1, 3)
		local function each(fn: (x: number, y: number) -> ())
			for r = 1, rows do
				local y = y0 + h * r / (rows + 1)
				for c = 1, cols do
					local x = x0 - size.X / 2 + size.X * c / (cols + 1)
					fn(x, y)
				end
			end
		end
		local function band(y: number, thick: number, e: { [string]: any })
			f(v(size.X + 0.08, thick, 0.1), v(x0, y, front), e)
			f(v(0.1, thick, size.Z + 0.08), v(x0 - size.X / 2 - 0.05, y, z0), e)
			f(v(0.1, thick, size.Z + 0.08), v(x0 + size.X / 2 + 0.05, y, z0), e)
		end
		if theme == "modern" then
			each(function(x, y)
				f(v(1.3, 1.1, 0.1), v(x, y, front), { color = Color3.fromRGB(60, 64, 70), material = M.Metal })
				f(
					v(1.05, 0.85, 0.12),
					v(x, y, front - 0.02),
					{ color = Color3.fromRGB(120, 170, 210), material = M.Glass }
				)
			end)
			band(y0 + h - 0.15, 0.3, { color = Color3.fromRGB(70, 72, 76), material = M.Concrete })
		elseif theme == "cyber" then
			band(y0 + h * 0.35, 0.16, { tint = 1.35, material = M.Neon })
			band(y0 + h - 0.2, 0.12, { color = Color3.fromRGB(0, 230, 255), material = M.Neon })
			each(function(x, y)
				f(
					v(1.0, 0.7, 0.1),
					v(x, y + h * 0.12, front),
					{ color = Color3.fromRGB(150, 235, 255), material = M.Neon }
				)
			end)
			for c = 0, cols do
				local x = x0 - size.X / 2 + size.X * (c + 0.5) / (cols + 1)
				f(
					v(0.12, h - 0.2, 0.08),
					v(x, y0 + h / 2, front),
					{ color = Color3.fromRGB(26, 28, 38), material = M.Metal }
				)
			end
		elseif theme == "elves" then
			each(function(x, y)
				f(v(0.1, 1.1, 1.1), v(x, y, front), {
					color = Color3.fromRGB(255, 214, 120),
					material = M.Neon,
					shape = Enum.PartType.Cylinder,
					rot = CFrame.Angles(0, math.rad(90), 0),
				})
			end)
			for i = 1, 2 do
				local x = x0 + (if i == 1 then -1 else 1) * (size.X / 2 - 0.4)
				f(
					v(0.5, h * 0.8, 0.14),
					v(x, y0 + h * 0.45, front),
					{ color = Color3.fromRGB(70, 140, 60), material = M.Grass }
				)
			end
		elseif theme == "egypt" then
			band(y0 + h * 0.78, 0.28, { color = GOLD, material = M.Metal })
			band(y0 + h * 0.78 - 0.28, 0.22, { color = Color3.fromRGB(40, 70, 150) })
			if size.Y >= 3 then
				each(function(x, y)
					f(v(0.5, 0.7, 0.1), v(x, y - h * 0.1, front), { color = Color3.fromRGB(150, 110, 60) })
				end)
			end
		elseif theme == "vikings" then
			-- carved boards under the eaves and a dark sill; small shutters high on wide walls
			band(y0 + h - 0.3, 0.36, { color = Color3.fromRGB(76, 54, 36), material = M.Wood })
			band(y0 + 0.2, 0.3, { color = Color3.fromRGB(76, 54, 36), material = M.Wood })
			if size.X >= 9 then
				for _, sx in { -1, 1 } do
					local x = x0 + sx * (size.X / 2 - 1.4)
					f(v(0.9, 0.7, 0.1), v(x, y0 + h - 1.0, front), { color = Color3.fromRGB(56, 40, 28) })
					f(v(0.6, 0.45, 0.12), v(x, y0 + h - 1.0, front - 0.02), {
						color = Color3.fromRGB(255, 190, 110),
						material = M.Neon,
					})
				end
			end
		elseif theme == "samurai" then
			band(y0 + 0.25, 0.3, { color = Color3.fromRGB(56, 38, 30), material = M.Wood })
			band(y0 + h - 0.2, 0.3, { color = Color3.fromRGB(56, 38, 30), material = M.Wood })
			for c = 0, cols do
				local x = x0 - size.X / 2 + size.X * (c + 0.5) / (cols + 1)
				f(v(0.22, h, 0.1), v(x, y0 + h / 2, front), { color = Color3.fromRGB(56, 38, 30), material = M.Wood })
			end
			each(function(x, y)
				f(
					v(1.3, 1.0, 0.08),
					v(x, y, front + 0.01),
					{ color = Color3.fromRGB(240, 232, 210), material = M.Fabric }
				)
				f(v(0.08, 1.0, 0.1), v(x, y, front - 0.01), { color = Color3.fromRGB(80, 60, 44), material = M.Wood })
			end)
		end
	end
	for _, spec in add do
		table.insert(specs, spec)
	end
end
for theme, designs in THEMED do
	for _, specs in designs do
		facadeFor(theme, specs)
	end
end

for btype, specs in DESIGNS do
	yardFor(btype, specs, YARD.medieval)
end
for theme, designs in THEMED do
	for btype, specs in designs do
		yardFor(btype, specs, YARD[theme] or YARD.medieval)
	end
end

local function designOf(btype: string, army: string?): ({ Spec }, boolean)
	local theme = Armies.style(army).theme
	local themed = if theme then THEMED[theme] else nil
	if themed and themed[btype] then
		return themed[btype], true
	end
	return DESIGNS[btype], false
end

local folder: Folder
local visuals: { [number]: any } = {}
local selectedId: number? = nil
local selectionFrame = nil
local rallyMarks = nil -- flag + ground ring at the selected building's rally point

-- Levels: each level adds pieces to the base design, so an upgraded building is seen at once.
-- Level 2: stone corner pillars with pennants at the front, a gilded finial on the roof.
-- Level 3: pillars at all four corners with gold caps, banners, and a second gilded finial.
-- Towers also get a timber hoarding (level 2) and stone buttresses and a crown (level 3).
local ROMAN = { "", "II", "III" }

local function topOf(specs: { Spec }): number
	local top = 0
	for _, spec in specs do
		top = math.max(top, spec.pos.Y + spec.size.Y / 2)
	end
	return top
end

-- Where the gilded finial of a level stands: on the highest part over the middle line (x = 0) at
-- that part's depth. The themed buildings' tallest bits are often off it (dragon heads on the
-- gable ends, masts, pylons): over the middle the finial would float in the air (stage 8o).
local function crownOf(specs: { Spec }): Vector3
	local top, z = 0, 0
	for _, spec in specs do
		local half = if spec.rot then math.max(spec.size.X, spec.size.Z) / 2 else spec.size.X / 2
		local y = spec.pos.Y + spec.size.Y / 2
		if math.abs(spec.pos.X) <= half and y > top then
			top, z = y, spec.pos.Z
		end
	end
	return v(0, top, z)
end

local function levelExtras(
	btype: string,
	level: number,
	span: number,
	top: number,
	themed: boolean?,
	crown: Vector3?
): { Spec }
	local list: { Spec } = {}
	if level <= 1 or not RulesConfig.levels[btype] then
		return list
	end
	local half = span / 2 - 0.55
	local pillar = math.clamp(top * 0.55, 3.5, 9) + (level - 2) * 1.5
	local corners = { { -1, -1 }, { 1, -1 } } -- the front (-Z) first
	if level >= 3 then
		table.insert(corners, { -1, 1 })
		table.insert(corners, { 1, 1 })
	end
	for _, c in corners do
		local x, z = c[1] * half, c[2] * half
		table.insert(list, box(v(1, pillar, 1), v(x, pillar / 2, z), DARKSTONE, COBBLE))
		table.insert(list, box(v(1.3, 0.35, 1.3), v(x, pillar + 0.17, z), if level >= 3 then GOLD else STONE))
		table.insert(list, box(v(0.18, 2.6, 0.18), v(x, pillar + 1.6, z), DARKWOOD))
		table.insert(list, team(v(0.1, 1.1, 1.5), v(x, pillar + 2.3, z + 0.8), 1.15, CLOTH))
		if level >= 3 then
			table.insert(
				list,
				box(v(0.5, 0.5, 0.5), v(x, pillar + 3.05, z), GOLD, Enum.Material.Metal, { shape = BALL })
			)
		end
	end
	-- gilded finial on the ridge
	local at = crown or v(0, top, 0)
	table.insert(list, box(v(0.3, 1.6, 0.3), at + v(0, 0.8, 0), GOLD, Enum.Material.Metal))
	table.insert(list, box(v(0.8, 0.8, 0.8), at + v(0, 1.8, 0), GOLD, Enum.Material.Metal, { shape = BALL }))
	if level >= 3 then
		-- a banner on the front between the pillars
		table.insert(list, team(v(span * 0.32, 2.6, 0.12), v(0, math.min(pillar, top) * 0.6, -half - 0.1), 1.1, CLOTH))
		table.insert(list, box(v(span * 0.34, 0.25, 0.2), v(0, math.min(pillar, top) * 0.6 + 1.35, -half - 0.1), GOLD))
	end
	if btype == "Tower" and not themed then
		-- timber hoarding under the crenels
		table.insert(list, box(v(8.4, 1.3, 8.4), v(0, 11.6, 0), WOOD, PLANKS))
		table.insert(list, box(v(8.6, 0.25, 8.6), v(0, 12.35, 0), if level >= 3 then GOLD else DARKWOOD))
		if level >= 3 then
			for _, x in { -3.4, 3.4 } do
				for _, z in { -3.4, 3.4 } do
					table.insert(list, box(v(1.5, 7, 1.5), v(x, 3.5, z), DARKSTONE, COBBLE))
				end
			end
			table.insert(list, team(v(2.6, 4, 0.15), v(0, 9, 3.12), 1.1, CLOTH))
		end
	end
	return list
end

local function placeRally(x: number?, z: number?, color: Color3?)
	if not x or not z then
		if rallyMarks then
			rallyMarks.ring.Visible = false
			rallyMarks.pole.CFrame = CFrame.new(0, -500, 0)
			rallyMarks.flag.CFrame = CFrame.new(0, -500, 0)
		end
		return
	end
	if not rallyMarks then
		local function part(size: Vector3, partColor: Color3): Part
			local p = Instance.new("Part")
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Size = size
			p.Color = partColor
			p.Material = Enum.Material.SmoothPlastic
			p.Parent = Workspace
			return p
		end
		rallyMarks = {
			ring = GroundMarks.ring(Color3.new(1, 1, 1), 0.15, 3),
			pole = part(Vector3.new(0.3, 6, 0.3), Color3.fromRGB(90, 66, 44)),
			flag = part(Vector3.new(0.15, 1.6, 2.4), Color3.new(1, 1, 1)),
		}
	end
	GroundMarks.placeRing(rallyMarks.ring, x, z, 2.4, 0.5)
	rallyMarks.ring.Color3 = color or Color3.new(1, 1, 1)
	rallyMarks.pole.CFrame = CFrame.new(x, 3, z)
	rallyMarks.flag.Color = color or Color3.new(1, 1, 1)
	rallyMarks.flag.CFrame = CFrame.new(x, 5.1, z + 1.2)
end

local function scaleColor(color: Color3, factor: number): Color3
	return Color3.new(
		math.clamp(color.R * factor, 0, 1),
		math.clamp(color.G * factor, 0, 1),
		math.clamp(color.B * factor, 0, 1)
	)
end

local function newPart(parent: Instance, className: string?): BasePart
	local p = Instance.new(className or "Part") :: BasePart
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	p.Parent = parent
	return p
end

local function sideColorOf(seatId: number): Color3
	local seat = MatchStore.seat(seatId)
	return Ui.sideColor(seat and seat.side)
end

local function makeTag(visual, mine: boolean)
	local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
		Name = "Building" .. visual.id,
		Adornee = visual.anchor,
		Size = UDim2.fromOffset(if visual.btype == "Palisade" then 30 else 60, 22),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = if visual.btype == "Palisade" then 90 else 320,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}))
	local icon = Ui.label({
		Size = UDim2.new(1, 0, 0, 14),
		Text = RulesConfig.buildings[visual.btype].icon,
		TextSize = 12,
		Visible = visual.btype ~= "Palisade",
		Parent = billboard,
	})
	local bar = Ui.make("Frame", {
		Position = UDim2.new(0, 2, 0, 15),
		Size = UDim2.new(1, -4, 0, 5),
		BackgroundColor3 = Color3.fromRGB(25, 25, 25),
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(3) })
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = if mine then Ui.colors.good else visual.color,
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(3) })
	visual.billboard = billboard
	visual.icon = icon
	visual.hpBar = bar
	visual.hpFill = fill
end

local PLATFORM = 0.9 -- height of the platform every building stands on
local LOD_DETAIL_SIZE = 1.6 -- parts smaller than this (diagonal, studs) are trim
local LOD_FAR_ON = 200
local LOD_FAR_OFF = 175
local nextLodCheck = 0

-- Soft grey smoke from a chimney top, a few puffs a second (shown only near the camera).
local SMOKE_SIZE = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(1, 3.2) })
local SMOKE_FADE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.45),
	NumberSequenceKeypoint.new(0.6, 0.75),
	NumberSequenceKeypoint.new(1, 1),
})

local function chimneySmoke(part: BasePart): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/smoke_main.dds"
	e.Color = ColorSequence.new(Color3.fromRGB(206, 202, 196))
	e.Size = SMOKE_SIZE
	e.Transparency = SMOKE_FADE
	e.Lifetime = NumberRange.new(3, 4.5)
	e.Rate = 2.5
	e.Speed = NumberRange.new(2.5, 3.5)
	e.SpreadAngle = Vector2.new(12, 12)
	e.Acceleration = Vector3.new(0.8, 0.4, 0.3)
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-20, 20)
	e.EmissionDirection = Enum.NormalId.Top
	e.LightInfluence = 0.8
	e.Parent = part
	return e
end

local function setSmoking(visual, on: boolean)
	if visual.smoking ~= on then
		visual.smoking = on
		for _, e in visual.emitters do
			e.Enabled = on
		end
	end
end

-- The owner's emblem on the front of a banner (the part's -Z face): a glyph on the cloth.
local function emblemOn(part: BasePart): TextLabel
	local surface = Instance.new("SurfaceGui")
	surface.Face = Enum.NormalId.Front
	surface.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surface.CanvasSize = Vector2.new(110, 280)
	surface.LightInfluence = 0.6
	surface.MaxDistance = 260
	surface.Parent = part
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.42)
	label.Size = UDim2.fromOffset(96, 96)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = Color3.fromRGB(250, 240, 210)
	label.TextStrokeTransparency = 0.4
	label.Text = ""
	label.Parent = surface
	-- the emblem picture (stage 8b) sits over the glyph and hides it when it loads
	local picture = Instance.new("ImageLabel")
	picture.Name = "ArtEmblem"
	picture.BackgroundTransparency = 1
	picture.Size = UDim2.fromScale(1, 1)
	picture.Visible = false
	picture.Parent = label
	return label
end

local function showEmblem(visual)
	if #visual.emblems == 0 then
		return
	end
	local id = MatchStore.seatLook(visual.seat).emblem or Catalog.defaults.emblem
	if id ~= visual.shownEmblem then
		visual.shownEmblem = id
		local item = Catalog.get(id) or Catalog.get(Catalog.defaults.emblem)
		for _, label in visual.emblems do
			local picture = label:FindFirstChild("ArtEmblem") :: ImageLabel?
			local shown = picture ~= nil and item ~= nil and Art.apply(picture, Art.item(item.id))
			if picture then
				picture.Visible = shown
			end
			label.Text = if shown then "" elseif item then item.glyph or "" else ""
		end
	end
end

-- Faction sets (stage 8i) ----------------------------------------------------------------------
-- A set re-dresses a building: its fixed colours and materials swap for the set's, roofs lean
-- towards the set's roof colour, a finial crowns the highest ridge and a slow light (embers,
-- snow, leaves, arcane motes, gold sparks) hangs in the air around it.

local function c3(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end

local function enumMaterial(name: string, fallback: Enum.Material): Enum.Material
	local ok, value = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	return if ok and value then value else fallback
end

local FIXED = {
	[STONE:ToHex()] = "stone",
	[DARKSTONE:ToHex()] = "darkstone",
	[WOOD:ToHex()] = "wood",
	[DARKWOOD:ToHex()] = "darkwood",
	[PLASTER:ToHex()] = "plaster",
	[BRICK:ToHex()] = "brick",
	[STRAW:ToHex()] = "straw",
	[GOLD:ToHex()] = "trim",
	[EMBER:ToHex()] = "glow",
	[IRON:ToHex()] = "iron",
}

type Dress = {
	classic: boolean,
	colors: { [string]: Color3 }, -- fixed colour (hex) -> the set's colour
	stoneMat: Enum.Material,
	darkstoneMat: Enum.Material,
	plasterMat: Enum.Material,
	woodMat: Enum.Material,
	roofMat: Enum.Material,
	trimMat: Enum.Material,
	plateMat: Enum.Material,
	roof: Color3,
	roofMix: number,
	style: any,
}

local dresses: { [string]: Dress } = {}
local function dressOf(army: string?): Dress
	local style = Armies.style(army)
	local cached = dresses[style.id]
	if cached then
		return cached
	end
	local b = style.buildings
	local colors = {}
	for hex, field in FIXED do
		colors[hex] = c3((b :: any)[field])
	end
	local dress: Dress = {
		classic = style.id == "army_classic",
		colors = colors,
		stoneMat = enumMaterial(b.stoneMat, COBBLE),
		darkstoneMat = enumMaterial(b.darkstoneMat, COBBLE),
		plasterMat = enumMaterial(b.plasterMat, Enum.Material.Plaster),
		woodMat = enumMaterial(b.woodMat, PLANKS),
		roofMat = enumMaterial(b.roofMat, ROOF_TILES),
		trimMat = enumMaterial(b.trimMat, METAL),
		plateMat = enumMaterial(b.plateMat, Enum.Material.Slate),
		roof = c3(b.roof),
		roofMix = b.roofMix,
		style = style,
	}
	dresses[style.id] = dress
	return dress
end

-- The colour and material a spec takes under a set.
local function dressed(dress: Dress, spec: Spec): (Color3?, Enum.Material?)
	local color, material = spec.color, spec.material
	if dress.classic then
		return color, material
	end
	local hex = if color then color:ToHex() else nil
	local field = if hex then FIXED[hex] else nil
	if hex and field then
		color = dress.colors[hex]
	end
	if material == COBBLE then
		material = if field == "darkstone" then dress.darkstoneMat else dress.stoneMat
	elseif material == Enum.Material.Plaster then
		material = dress.plasterMat
	elseif material == PLANKS then
		material = if spec.roof then dress.roofMat else dress.woodMat
	elseif material == ROOF_TILES then
		material = dress.roofMat
	elseif material == METAL and field == "trim" then
		material = dress.trimMat
	end
	return color, material
end

-- Where the finial goes: the top of the highest roof (the middle of its ridge).
local function ridgeOf(specs: { Spec }): (Vector3?, number)
	local best = -math.huge
	for _, spec in specs do
		if spec.roof then
			best = math.max(best, spec.pos.Y + spec.size.Y / 2)
		end
	end
	if best == -math.huge then
		return nil, 0
	end
	local sum, n, width = Vector3.zero, 0, 0
	for _, spec in specs do
		if spec.roof and spec.pos.Y + spec.size.Y / 2 > best - 0.05 then
			sum += spec.pos
			n += 1
			width = math.max(width, spec.size.X)
		end
	end
	local at = sum / n
	return Vector3.new(at.X, best, at.Z), width
end

local function finialSpecs(dress: Dress, specs: { Spec }, span: number): { Spec }
	local kind = dress.style.buildings.finial
	local out: { Spec } = {}
	if kind == "none" then
		return out
	end
	local at, width = ridgeOf(specs)
	if not at then
		return out
	end
	local k = math.clamp(span / 18, 0.55, 1.15)
	local trim = dress.colors[GOLD:ToHex()]
	local glow = dress.colors[EMBER:ToHex()]
	local function add(
		size: Vector3,
		offset: Vector3,
		color: Color3,
		material: Enum.Material,
		extra: { [string]: any }?
	)
		table.insert(out, box(size * k, at + offset * k, color, material, extra))
	end
	if kind == "spire" then
		add(v(0.9, 0.5, 0.9), v(0, 0.25, 0), trim, dress.trimMat)
		add(v(0.45, 2.6, 0.45), v(0, 1.8, 0), trim, dress.trimMat)
		add(v(0.6, 0.6, 0.6), v(0, 3.2, 0), trim, dress.trimMat, { shape = BALL })
	elseif kind == "dome" then
		add(v(2.6, 2.6, 2.6), v(0, 0.7, 0), trim, dress.trimMat, { shape = BALL })
		add(v(0.25, 1.4, 0.25), v(0, 2.4, 0), trim, dress.trimMat)
		add(v(0.45, 0.45, 0.45), v(0, 3.2, 0), trim, dress.trimMat, { shape = BALL })
	elseif kind == "crown" then
		add(v(1.9, 0.5, 1.9), v(0, 0.3, 0), trim, dress.trimMat)
		for _, c in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
			add(v(0.4, 1.0, 0.4), v(c[1] * 0.75, 1.0, c[2] * 0.75), trim, dress.trimMat)
			add(v(0.34, 0.34, 0.34), v(c[1] * 0.75, 1.6, c[2] * 0.75), trim, dress.trimMat, { shape = BALL })
		end
		add(v(0.7, 0.7, 0.7), v(0, 0.95, 0), glow, GLOW, { shape = BALL })
	elseif kind == "flame" then
		add(v(1.4, 0.7, 1.4), v(0, 0.35, 0), dress.colors[IRON:ToHex()], METAL)
		add(v(1.1, 1.3, 1.1), v(0, 1.25, 0), glow, GLOW, { shape = BALL })
		add(v(0.6, 1.1, 0.6), v(0, 2.1, 0), Color3.fromRGB(255, 220, 120), GLOW, { shape = BALL })
	elseif kind == "crystal" then
		add(v(0.7, 2.6, 0.7), v(0, 1.3, 0), glow, GLOW)
		add(v(0.5, 1.8, 0.5), v(0.55, 0.8, 0.2), glow, Enum.Material.Glass, { rot = CFrame.Angles(0, 0, -0.45) })
		add(v(0.5, 1.6, 0.5), v(-0.5, 0.7, -0.2), glow, Enum.Material.Glass, { rot = CFrame.Angles(0.2, 0, 0.5) })
	elseif kind == "moon" then
		add(v(0.3, 1.6, 0.3), v(0, 0.8, 0), trim, dress.trimMat)
		add(v(1.3, 1.3, 1.3), v(0, 2.1, 0), glow, GLOW, { shape = BALL })
		add(v(0.12, 2.1, 2.1), v(0, 2.1, 0), trim, dress.trimMat, { shape = CYL, rot = FACING })
	elseif kind == "sun" then
		add(v(0.3, 1.2, 0.3), v(0, 0.6, 0), trim, dress.trimMat)
		add(v(0.25, 1.7, 1.7), v(0, 2.1, 0), glow, GLOW, { shape = CYL, rot = FACING })
		for r = 0, 7 do
			local a = r * math.pi / 4
			table.insert(
				out,
				box(
					v(0.22, 0.9, 0.14) * k,
					at + v(math.cos(a) * 1.2, 2.1 + math.sin(a) * 1.2, 0) * k,
					trim,
					dress.trimMat,
					{
						rot = CFrame.Angles(0, 0, a - math.pi / 2),
					}
				)
			)
		end
	elseif kind == "tree" then
		add(v(0.4, 0.8, 0.4), v(0, 0.4, 0), dress.colors[DARKWOOD:ToHex()], Enum.Material.Wood)
		add(v(2.0, 1.0, 2.0), v(0, 1.2, 0), Color3.fromRGB(70, 120, 50), Enum.Material.Grass)
		add(v(1.4, 0.9, 1.4), v(0, 2.0, 0), Color3.fromRGB(84, 140, 58), Enum.Material.Grass)
		add(v(0.8, 0.8, 0.8), v(0, 2.7, 0), Color3.fromRGB(100, 160, 66), Enum.Material.Grass)
	elseif kind == "horns" then
		local bone = Color3.fromRGB(238, 228, 204)
		for _, sx in { -1, 1 } do
			local x = sx * (width / 2) / k
			add(v(0.4, 1.6, 0.4), v(x, 0.6, 0), bone, Enum.Material.SmoothPlastic, {
				rot = CFrame.Angles(0, 0, -sx * 0.5),
			})
			add(v(0.28, 0.9, 0.28), v(x + sx * 0.55, 1.5, 0), bone, Enum.Material.SmoothPlastic, {
				rot = CFrame.Angles(0, 0, -sx * 0.1),
			})
		end
	end
	return out
end

local AURAS = {
	embers = {
		color = ColorSequence.new(Color3.fromRGB(255, 210, 110), Color3.fromRGB(255, 80, 20)),
		size = 0.35,
		speed = NumberRange.new(2, 4),
		accel = Vector3.new(0, 2, 0),
		dir = Enum.NormalId.Top,
		light = 1,
	},
	snow = {
		color = ColorSequence.new(Color3.fromRGB(255, 255, 255)),
		size = 0.4,
		speed = NumberRange.new(1, 2),
		accel = Vector3.new(0.3, -1.2, 0),
		dir = Enum.NormalId.Bottom,
		light = 0.3,
	},
	leaves = {
		color = ColorSequence.new(Color3.fromRGB(150, 200, 80), Color3.fromRGB(230, 170, 60)),
		size = 0.45,
		speed = NumberRange.new(0.8, 1.6),
		accel = Vector3.new(0.6, -1.0, 0.2),
		dir = Enum.NormalId.Bottom,
		light = 0,
	},
	arcane = {
		color = ColorSequence.new(Color3.fromRGB(220, 190, 255), Color3.fromRGB(140, 80, 255)),
		size = 0.35,
		speed = NumberRange.new(0.5, 1.4),
		accel = Vector3.new(0, 1, 0),
		dir = Enum.NormalId.Top,
		light = 1,
	},
	gold = {
		color = ColorSequence.new(Color3.fromRGB(255, 240, 170), Color3.fromRGB(255, 200, 80)),
		size = 0.3,
		speed = NumberRange.new(0.4, 1.0),
		accel = Vector3.new(0, 0.8, 0),
		dir = Enum.NormalId.Top,
		light = 1,
	},
}

local function auraOn(part: BasePart, kind: string?): ParticleEmitter?
	local def = if kind then AURAS[kind] else nil
	if not def then
		return nil
	end
	local e = Instance.new("ParticleEmitter")
	e.Name = "Aura"
	e.Color = def.color
	e.LightEmission = def.light
	e.LightInfluence = 1 - def.light
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.2, def.size),
		NumberSequenceKeypoint.new(0.8, def.size),
		NumberSequenceKeypoint.new(1, 0),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Lifetime = NumberRange.new(2.5, 4)
	e.Rate = 2
	e.Speed = def.speed
	e.SpreadAngle = Vector2.new(30, 30)
	e.Acceleration = def.accel
	e.EmissionDirection = def.dir
	e.RotSpeed = NumberRange.new(-60, 60)
	e.Rotation = NumberRange.new(0, 360)
	e.Shape = Enum.ParticleEmitterShape.Box
	e.Parent = part
	return e
end

local function createVisual(b)
	local stats = RulesConfig.buildings[b.btype]
	local x, z = MapConfig.rectCenter(b.cx, b.cz, stats.size)
	local level = b.level or 1
	local color = sideColorOf(b.seat)
	local army = MatchStore.seatLook(b.seat).army or "army_classic"
	local design, themed = designOf(b.btype, army)
	local specs = table.clone(design)
	local crown = if themed then crownOf(specs) else nil
	for _, spec in levelExtras(b.btype, level, stats.size * MapConfig.cellSize, topOf(specs), themed, crown) do
		table.insert(specs, spec)
	end
	local dress = dressOf(army)
	if b.btype ~= "Palisade" then
		for _, spec in finialSpecs(dress, specs, stats.size * MapConfig.cellSize) do
			table.insert(specs, spec)
		end
	end
	local model = Instance.new("Model")
	model.Name = b.btype .. b.id
	model.Parent = folder
	local parts, bases = {}, {}
	-- Turn the front (-Z of the design) towards the map center, in quarter turns only, so the
	-- model stays square on its grid cells and matches the build plan (stage 9o: on the canyon
	-- the camps are diagonal and a 45-degree model stood across the plan's square).
	local yaw = BuildingView.facing(x, z)
	if b.btype == "Palisade" then
		yaw = 0
	end
	-- Stand on the real terrain surface (sampled over the footprint), raised on a platform.
	local span = stats.size * MapConfig.cellSize
	local ground = GroundHeight.footprint(x, z, span)
	local lift = if b.btype == "Palisade" then 0 else PLATFORM
	local base = ground + lift
	local origin = CFrame.new(x, base, z) * CFrame.Angles(0, yaw, 0)
	local details = {}
	local emitters = {}
	local emblems = {}
	for _, spec in specs do
		local p = newPart(model, if spec.wedge then "WedgePart" else "Part")
		p.Size = spec.size
		if spec.shape then
			(p :: Part).Shape = spec.shape
		end
		if spec.material == Enum.Material.Neon or spec.size.Magnitude < 1.2 then
			p.CastShadow = false
		end
		local fixedColor, material = dressed(dress, spec)
		p.Material = material or Enum.Material.SmoothPlastic
		p.Color = if spec.tint then scaleColor(color, spec.tint) else fixedColor or STONE
		if spec.roof then
			p.Color = p.Color:Lerp(dress.roof, dress.roofMix)
		end
		local cf = origin * CFrame.new(spec.pos) * (spec.rot or CFrame.identity)
		p.CFrame = cf
		if spec.size.Magnitude < LOD_DETAIL_SIZE then
			table.insert(details, p) -- small trim: hidden when the camera is far
		end
		if spec.smoke then
			table.insert(emitters, chimneySmoke(p))
		end
		if spec.emblem then
			table.insert(emblems, emblemOn(p))
		end
		table.insert(parts, p)
		table.insert(bases, cf)
	end
	-- A raised stone platform with an inlay in the owner's colour: shows the footprint and the
	-- owner at a glance, even from far away, and lifts the yard above the grass.
	local plate = newPart(model)
	plate.Size = Vector3.new(span - 0.8, 0.12, span - 0.8)
	plate.CFrame = origin * CFrame.new(0, 0.04, 0)
	plate.Color = scaleColor(color, 0.75)
	plate.Material = dress.plateMat
	if b.btype ~= "Palisade" then
		local slab = newPart(model)
		slab.Size = Vector3.new(span - 0.1, lift + 0.6, span - 0.1)
		slab.CFrame = origin * CFrame.new(0, -(lift + 0.6) / 2, 0)
		slab.Color = dress.colors[DARKSTONE:ToHex()]
		slab.Material = dress.darkstoneMat
		slab.CastShadow = false
	end
	-- Scaffold (only while building): four posts.
	local scaffold = {}
	for k = 0, 3 do
		local sx = if k % 2 == 0 then -1 else 1
		local sz = if k < 2 then -1 else 1
		local post = newPart(model)
		post.Size = Vector3.new(0.35, 6, 0.35)
		post.Color = DARKWOOD
		post.CFrame = CFrame.new(x + sx * (span / 2 - 0.6), base + 3, z + sz * (span / 2 - 0.6))
		table.insert(scaffold, post)
	end
	local anchor = newPart(model)
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Transparency = 1
	local top = topOf(specs)
	anchor.CFrame = CFrame.new(x, base + top + 3, z)
	-- Fire and smoke of a badly damaged building rise from here (made when first needed).
	local burn = newPart(model)
	burn.Size = Vector3.new(span * 0.5, 0.2, span * 0.5)
	burn.Transparency = 1
	burn.CFrame = CFrame.new(x, base + top * 0.55, z)
	-- the set's light in the air (stage 8i): around the upper half, off when the camera is far
	if b.btype ~= "Palisade" then
		local airy = newPart(model)
		airy.Name = "Aura"
		airy.Transparency = 1
		airy.Size = Vector3.new(span * 0.8, top * 0.6, span * 0.8)
		airy.CFrame = CFrame.new(x, base + top * 0.7, z)
		local aura = auraOn(airy, dress.style.buildings.aura)
		if aura then
			table.insert(emitters, aura)
		end
	end
	-- How each piece flies when the building collapses: outwards, spinning, top pieces first.
	local debris = {}
	for i, base in bases do
		local rel = base.Position - Vector3.new(x, 0, z)
		local flat = Vector3.new(rel.X, 0, rel.Z)
		local out = if flat.Magnitude > 0.1 then flat.Unit else Vector3.new(math.random() - 0.5, 0, math.random() - 0.5)
		debris[i] = {
			out = out * (0.6 + math.random() * 1.6),
			spinX = (math.random() - 0.5) * 2.4,
			spinZ = (math.random() - 0.5) * 2.4,
			delay = (1 - math.clamp(rel.Y / math.max(1, top), 0, 1)) * 0.35,
		}
	end
	local visual = {
		id = b.id,
		seat = b.seat,
		btype = b.btype,
		army = army, -- the faction set it is dressed in (stage 8i)
		x = x,
		z = z,
		top = top,
		base = base,
		color = color,
		model = model,
		parts = parts,
		bases = bases,
		details = details,
		emitters = emitters,
		emblems = emblems,
		shownEmblem = nil,
		smoking = true,
		far = false,
		scaffold = scaffold,
		anchor = anchor,
		burn = burn,
		debris = debris,
		fire = nil,
		smoke = nil,
		span = span,
		level = level,
		scaffoldShown = true,
		shownRatio = -1,
		shownIcon = "",
		shownProgress = -1,
		hit = 0,
		dyingSince = nil,
	}
	makeTag(visual, b.seat == MatchStore.mySeat())
	visuals[b.id] = visual
	return visual
end

-- Invisible solid block over the footprint of a finished building. Not made while the
-- local commander stands on the footprint (it would be thrown on the roof); retried later.
local function ensureCollider(visual)
	if visual.collider then
		return
	end
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local reach = visual.span / 2 + 1.5
		local pos = root.Position
		if math.abs(pos.X - visual.x) < reach and math.abs(pos.Z - visual.z) < reach then
			return
		end
	end
	local block = newPart(visual.model)
	block.Name = "Collider"
	-- a little smaller than the footprint, so an avatar walking a path past a corner does
	-- not catch on it
	block.Size = Vector3.new(visual.span - 1, 8, visual.span - 1)
	block.CFrame = CFrame.new(visual.x, visual.base + 4, visual.z)
	block.Transparency = 1
	block.CastShadow = false
	block.CanCollide = true
	visual.collider = block
end

local function destroyVisual(visual)
	visual.model:Destroy()
	if visual.billboard then
		visual.billboard:Destroy()
	end
	visuals[visual.id] = nil
end

-- A building under attack smokes, a badly damaged one burns.
local function setDamage(visual, ratio: number)
	if visual.btype == "Palisade" then
		return
	end
	local smoking = ratio < 0.7
	local burning = ratio < 0.4
	if smoking and not visual.smoke then
		local smoke = Instance.new("Smoke")
		smoke.Color = Color3.fromRGB(60, 56, 52)
		smoke.Opacity = 0.35
		smoke.RiseVelocity = 5
		smoke.Size = math.clamp(visual.span * 0.35, 2, 6)
		smoke.Parent = visual.burn
		visual.smoke = smoke
	end
	if burning and not visual.fire then
		local fire = Instance.new("Fire")
		fire.Heat = 7
		fire.Size = math.clamp(visual.span * 0.4, 3, 8)
		fire.Parent = visual.burn
		visual.fire = fire
	end
	if visual.smoke then
		visual.smoke.Enabled = smoking
	end
	if visual.fire then
		visual.fire.Enabled = burning
	end
end

-- The collapse of a razed building: pieces tip, fly a little outwards and drop into the dust.
local function collapse(visual, t: number)
	local list, cframes = {}, {}
	local k = t / 1.4
	for i, part in visual.parts do
		local d = visual.debris[i]
		local tt = math.max(0, k - d.delay)
		local drop = tt * tt * (visual.top + 4)
		local base = visual.bases[i]
		local cf = CFrame.new(base.Position + d.out * tt * 3 - Vector3.new(0, drop, 0))
			* CFrame.Angles(d.spinX * tt, 0, d.spinZ * tt)
			* base.Rotation
		table.insert(list, part)
		table.insert(cframes, cf)
	end
	Workspace:BulkMoveTo(list, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

local function placeParts(visual, sink: number, shake: number)
	local list, cframes = {}, {}
	local offset = CFrame.new(shake, -sink, 0)
	for i, part in visual.parts do
		table.insert(list, part)
		table.insert(cframes, offset * visual.bases[i])
	end
	Workspace:BulkMoveTo(list, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

function BuildingView.setSelected(id: number?)
	selectedId = id
end

function BuildingView.position(id: number): Vector3?
	local visual = visuals[id]
	if visual then
		return Vector3.new(visual.x, visual.base + math.max(3, visual.top * 0.7), visual.z)
	end
	return nil
end

function BuildingView.onEvents(events)
	for _, event in events do
		if event.kind == "hitBuilding" and event.b then
			local visual = visuals[event.b]
			if visual then
				visual.hit = 0.2
			end
		end
	end
end

function BuildingView.clear()
	for _, visual in visuals do
		destroyVisual(visual)
	end
	visuals = {}
	selectedId = nil
	if selectionFrame then
		GroundMarks.hide(selectionFrame)
	end
	placeRally(nil, nil)
end

-- Level of detail: a few times a second, buildings far from the camera hide their small trim
-- (window frames, posts, banners): many fewer parts to draw at a wide zoom, same silhouette.
local function updateLod(now: number)
	if now < nextLodCheck then
		return
	end
	nextLodCheck = now + 0.25
	local camPos = Workspace.CurrentCamera.CFrame.Position
	for _, visual in visuals do
		local dist = math.sqrt((camPos.X - visual.x) ^ 2 + camPos.Y ^ 2 + (camPos.Z - visual.z) ^ 2)
		local far = if visual.far then dist > LOD_FAR_OFF else dist > LOD_FAR_ON
		if far ~= visual.far then
			visual.far = far
			for _, part in visual.details do
				part.LocalTransparencyModifier = if far then 1 else 0
			end
		end
		setSmoking(visual, not far and not visual.scaffoldShown and not visual.dyingSince)
	end
end

function BuildingView.update(dt: number)
	local state = MatchStore.state
	if not state then
		return
	end
	local now = os.clock()
	updateLod(now)
	local seen = {}
	local framed = false
	local rallied = false
	for _, b in state.buildings do
		seen[b.id] = true
		local visual = visuals[b.id]
		if
			visual
			and (visual.level ~= (b.level or 1) or visual.army ~= (MatchStore.seatLook(b.seat).army or "army_classic"))
		then
			-- A new level (or a new faction set): rebuild the model with its extra pieces.
			destroyVisual(visual)
			visual = nil
		end
		visual = visual or createVisual(b)
		showEmblem(visual)
		visual.hit = math.max(0, visual.hit - dt)
		if b.built and not visual.collider then
			ensureCollider(visual)
		end
		local progress = if b.built then 1 else b.progress
		local shake = if visual.hit > 0 then math.sin(now * 70) * 0.12 else 0
		-- stage 8z: finished: a little hop and a thump onto the foundation, and a ring of dust
		if b.built and visual.wasBuilt == false then
			visual.settleAt = now
			if BuildingView.onRaised then
				BuildingView.onRaised(Vector3.new(visual.x, visual.base + 0.5, visual.z), visual.span)
			end
		end
		visual.wasBuilt = b.built
		-- stage 8z: someone is at work on it: now and then a hammer rings on the scaffold
		local work = if b.built then b.upgradeProgress or 0 else progress
		if work ~= (visual.shownWork or work) and now >= (visual.nextHammer or 0) and BuildingView.onHammer then
			visual.nextHammer = now + 0.45 + math.random() * 0.5
			local a = math.random() * math.pi * 2
			local r = visual.span * 0.45
			BuildingView.onHammer(
				Vector3.new(
					visual.x + math.cos(a) * r,
					visual.base + 1 + math.random() * math.max(2, visual.top * progress * 0.7),
					visual.z + math.sin(a) * r
				)
			)
		end
		visual.shownWork = work
		local settling = visual.settleAt ~= nil and now - visual.settleAt < SETTLE
		if math.abs(progress - visual.shownProgress) > 0.004 or visual.hit > 0 or visual.wasHit or visual.settleAt then
			-- A foundation rises out of the ground; at least a stub is always visible.
			local sink = (1 - progress) * (visual.top * 0.85)
			if settling then
				local t = (now - visual.settleAt) / SETTLE
				sink -= math.sin(t * math.pi) * (1 - t) * 0.9
			elseif visual.settleAt then
				visual.settleAt = nil -- back to rest exactly
			end
			visual.shownProgress = progress
			placeParts(visual, sink, shake)
		end
		-- Scaffold while building and while upgrading.
		local upgrading = (b.upgradeProgress or 0) > 0
		local scaffold = not b.built or upgrading
		if scaffold ~= visual.scaffoldShown then
			visual.scaffoldShown = scaffold
			for _, post in visual.scaffold do
				post.Transparency = if scaffold then 0 else 1
			end
		end
		visual.wasHit = visual.hit > 0
		local ratio = math.clamp(b.hp / math.max(1, b.maxHp), 0, 1)
		-- The tag is touched only when something on it changed (dozens of buildings, every frame).
		local ratioKey = if b.built then ratio else ratio + 10
		if ratioKey ~= visual.shownRatio then
			visual.shownRatio = ratioKey
			setDamage(visual, if b.built then ratio else 1)
			visual.hpFill.Size = UDim2.fromScale(ratio, 1)
			if b.seat == MatchStore.mySeat() then
				visual.hpFill.BackgroundColor3 = if ratio > 0.5
					then Ui.colors.good
					elseif ratio > 0.25 then Ui.colors.accent
					else Ui.colors.bad
			end
			-- Palisades show their bar only when damaged, to keep walls readable.
			visual.billboard.Enabled = visual.btype ~= "Palisade" or ratio < 0.999
		end
		local iconText = if not b.built
			then "🔨" .. math.floor(progress * 100) .. "%"
			elseif upgrading then "⬆" .. math.floor(b.upgradeProgress * 100) .. "%"
			else RulesConfig.buildings[b.btype].icon .. (if visual.level > 1
				then " " .. ROMAN[visual.level]
				else "") .. (if b.repair then " 🔧" else "")
		if iconText ~= visual.shownIcon then
			visual.shownIcon = iconText
			visual.icon.Text = iconText
		end
		if selectedId == b.id then
			-- the selection frame is painted over the grass, a little outside the footprint
			selectionFrame = selectionFrame or GroundMarks.square(Color3.new(1, 1, 1), 0.1, 2)
			GroundMarks.setColor(
				selectionFrame,
				if b.seat == MatchStore.mySeat() then Color3.new(1, 1, 1) else Ui.colors.bad
			)
			GroundMarks.placeSquare(selectionFrame, visual.x, visual.z, visual.span + 1.6, 0.45)
			framed = true
			local trains = RulesConfig.buildings[b.btype].trains
			if b.seat == MatchStore.mySeat() and #trains > 0 and b.btype ~= "TownHall" and b.built then
				rallied = true
				placeRally(b.rallyX, b.rallyZ, visual.color)
			end
		end
	end
	if selectionFrame and not framed then
		GroundMarks.hide(selectionFrame)
	end
	if not rallied then
		placeRally(nil, nil)
	end
	for id, visual in visuals do
		if not seen[id] then
			visual.dyingSince = visual.dyingSince or now
			local t = now - visual.dyingSince
			if t > 1.4 then
				destroyVisual(visual)
			else
				visual.billboard.Enabled = false
				for _, part in visual.parts do
					part.Color = part.Color:Lerp(Color3.fromRGB(50, 44, 40), math.clamp(dt * 3, 0, 1))
				end
				if not visual.collapsing then
					visual.collapsing = true
					if visual.collider then
						visual.collider:Destroy()
						visual.collider = nil
					end
					for _, post in visual.scaffold do
						post.Transparency = 1
					end
					if visual.fire then
						visual.fire.Size *= 1.5
					end
					if BuildingView.onCollapse then
						BuildingView.onCollapse(Vector3.new(visual.x, 1, visual.z), visual.span)
					end
				end
				collapse(visual, t)
			end
		end
	end
end

function BuildingView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Buildings"
	folder.Parent = Workspace
end

-- A building for a picture (the shop's preview of a faction set, stage 8i): a Model of the
-- design dressed in the set, in `color`, its footprint centred on the origin, front to -Z.
function BuildingView.preview(btype: string, army: string, color: Color3, level: number?): Model
	local stats = RulesConfig.buildings[btype :: any]
	local span = stats.size * MapConfig.cellSize
	local design, themed = designOf(btype, army)
	local specs = table.clone(design)
	local crown = if themed then crownOf(specs) else nil
	for _, spec in levelExtras(btype :: any, level or 1, span, topOf(specs), themed, crown) do
		table.insert(specs, spec)
	end
	local dress = dressOf(army)
	for _, spec in finialSpecs(dress, specs, span) do
		table.insert(specs, spec)
	end
	local model = Instance.new("Model")
	model.Name = btype
	for _, spec in specs do
		local p = newPart(model, if spec.wedge then "WedgePart" else "Part")
		p.Size = spec.size
		if spec.shape then
			(p :: Part).Shape = spec.shape
		end
		local fixedColor, material = dressed(dress, spec)
		p.Material = material or Enum.Material.SmoothPlastic
		p.Color = if spec.tint then scaleColor(color, spec.tint) else fixedColor or STONE
		if spec.roof then
			p.Color = p.Color:Lerp(dress.roof, dress.roofMix)
		end
		p.CFrame = CFrame.new(spec.pos) * (spec.rot or CFrame.identity)
	end
	local plate = newPart(model)
	plate.Size = Vector3.new(span - 0.8, 0.3, span - 0.8)
	plate.CFrame = CFrame.new(0, -0.1, 0)
	plate.Color = scaleColor(color, 0.75)
	plate.Material = dress.plateMat
	local slab = newPart(model)
	slab.Size = Vector3.new(span - 0.1, 1, span - 0.1)
	slab.CFrame = CFrame.new(0, -0.7, 0)
	slab.Color = dress.colors[DARKSTONE:ToHex()]
	slab.Material = dress.darkstoneMat
	model.WorldPivot = CFrame.identity -- PivotTo then places the footprint's centre
	return model
end

return BuildingView
