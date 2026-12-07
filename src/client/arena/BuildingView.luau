--!nonstrict
-- Buildings as block models (gable roofs, timber frames, towers, yards) with roofs, flags and
-- banners in the owner's colour. A foundation rises out of the ground while it is being built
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

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local GroundMarks = require(script.Parent.GroundMarks)

local BuildingView = {}

-- Set by Fx: dust and debris when a building collapses (position, footprint span).
BuildingView.onCollapse = nil :: ((Vector3, number) -> ())?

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
local ROOF_SLATE = Color3.fromRGB(78, 70, 66)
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

-- A gable roof of two wedges: ridge along X, eaves at height `y`, centred on depth `z`.
local function gable(list: { Spec }, width: number, height: number, depth: number, y: number, z: number, tint: number)
	local half = depth / 2
	table.insert(list, {
		size = v(width, height, half),
		pos = v(0, y + height / 2, z - half / 2),
		tint = tint,
		material = Enum.Material.Slate,
		wedge = true,
		roof = true,
	})
	table.insert(list, {
		size = v(width, height, half),
		pos = v(0, y + height / 2, z + half / 2),
		tint = tint,
		material = Enum.Material.Slate,
		wedge = true,
		roof = true,
		rot = CFrame.Angles(0, math.pi, 0),
	})
end

-- A standing barrel / post: a cylinder turned upright.
local UPRIGHT = CFrame.Angles(0, 0, math.rad(90))

local function design(build: ({ Spec }) -> ()): { Spec }
	local list: { Spec } = {}
	build(list)
	return list
end

local COBBLE = Enum.Material.Cobblestone
local PLANKS = Enum.Material.WoodPlanks
local CLOTH = Enum.Material.Fabric

local DESIGNS: { [string]: { Spec } } = {
	-- 20 x 20: a stone keep with a timbered hall, two front towers, a gate and banners.
	TownHall = design(function(d)
		table.insert(d, box(v(19, 1.2, 19), v(0, 0.6, 0), STONE, COBBLE))
		table.insert(d, box(v(15, 6, 12), v(0, 4.2, 1.5), STONE, COBBLE))
		table.insert(d, box(v(14, 5, 11), v(0, 9.7, 1.5), PLASTER, Enum.Material.Plaster))
		table.insert(d, box(v(14.4, 0.5, 11.4), v(0, 7.3, 1.5), DARKWOOD, PLANKS))
		table.insert(d, box(v(14.4, 0.5, 11.4), v(0, 12.2, 1.5), DARKWOOD, PLANKS))
		for _, x in { -7, -2.4, 2.4, 7 } do
			table.insert(d, box(v(0.6, 5, 0.6), v(x, 9.7, -4.05), DARKWOOD))
		end
		gable(d, 15.6, 3.8, 12.6, 12.45, 1.5, 0.8)
		table.insert(d, box(v(15.8, 0.5, 0.5), v(0, 16.3, 1.5), DARKWOOD))
		-- front towers with crenels and pointed caps
		for _, x in { -7.8, 7.8 } do
			table.insert(d, box(v(4.4, 14, 4.4), v(x, 8.2, -5.8), DARKSTONE, COBBLE))
			table.insert(d, team(v(5.2, 1, 5.2), v(x, 15.7, -5.8), 0.9))
			d[#d + 1] = {
				size = v(5.2, 3, 2.6),
				pos = v(x, 17.7, -7.1),
				tint = 0.75,
				material = Enum.Material.Slate,
				wedge = true,
				roof = true,
			}
			d[#d + 1] = {
				size = v(5.2, 3, 2.6),
				pos = v(x, 17.7, -4.5),
				tint = 0.75,
				material = Enum.Material.Slate,
				wedge = true,
				roof = true,
				rot = CFrame.Angles(0, math.pi, 0),
			}
			table.insert(d, box(v(1, 1.6, 0.2), v(x, 11, -8.05), GLASS))
		end
		-- gate, steps, torches, windows, banners
		table.insert(d, box(v(4.8, 5.6, 0.4), v(0, 4, -4.4), DARKSTONE, COBBLE))
		table.insert(d, box(v(3.6, 4.6, 0.3), v(0, 3.5, -4.7), DARKWOOD, PLANKS))
		table.insert(d, box(v(6, 0.6, 1.8), v(0, 1.5, -5.6), STONE, COBBLE))
		for _, x in { -2.8, 2.8 } do
			table.insert(d, box(v(0.4, 0.7, 0.4), v(x, 5, -4.85), EMBER, Enum.Material.Neon))
		end
		for _, x in { -4.6, 0, 4.6 } do
			table.insert(d, box(v(1.4, 1.8, 0.2), v(x, 10, -4.05), GLASS))
		end
		for _, x in { -4.2, 4.2 } do
			table.insert(d, team(v(1.8, 3.6, 0.15), v(x, 4.6, -4.75), 1.05, CLOTH))
		end
		-- flag on the roof
		table.insert(d, box(v(0.35, 8, 0.35), v(0, 20, 1.5), DARKWOOD))
		table.insert(d, team(v(0.15, 2.4, 3.6), v(0, 22.6, 3.3), 1.1, CLOTH))
	end),

	-- 8 x 8: a timber-framed cottage with a chimney.
	House = design(function(d)
		-- tall walls under a low roof, so the house reads as a house from the camera above
		table.insert(d, box(v(6.2, 0.7, 5.4), v(0, 0.35, 0.3), STONE, COBBLE))
		table.insert(d, box(v(5.8, 3.7, 5), v(0, 2.55, 0.3), PLASTER, Enum.Material.Plaster))
		table.insert(d, box(v(6, 0.3, 5.2), v(0, 4.4, 0.3), DARKWOOD, PLANKS))
		for _, x in { -2.9, 2.9 } do
			for _, z in { -2.2, 2.8 } do
				table.insert(d, box(v(0.35, 3.7, 0.35), v(x, 2.55, z), DARKWOOD))
			end
		end
		for _, x in { -2.1, 2.3 } do
			table.insert(
				d,
				box(v(0.25, 2.6, 0.15), v(x, 3, -2.32), DARKWOOD, nil, {
					rot = CFrame.Angles(0, 0, math.rad(if x < 0 then 35 else -35)),
				})
			)
		end
		gable(d, 6.6, 2.2, 5.8, 4.55, 0.3, 0.85)
		table.insert(d, box(v(6.8, 0.3, 0.3), v(0, 6.8, 0.3), DARKWOOD))
		table.insert(d, box(v(0.9, 3.2, 0.9), v(1.9, 6, 1.5), SOOT, Enum.Material.Brick))
		table.insert(d, box(v(1.3, 2.6, 0.2), v(-0.7, 2, -2.3), DARKWOOD, PLANKS))
		table.insert(d, box(v(1, 1, 0.2), v(1.3, 2.6, -2.3), GLASS))
		table.insert(d, box(v(1.4, 0.25, 0.35), v(1.3, 2, -2.45), DARKWOOD))
		table.insert(d, box(v(0.2, 1, 1), v(-2.95, 2.6, 0.3), GLASS))
		table.insert(d, box(v(0.2, 1, 1), v(2.95, 2.6, 0.3), GLASS))
		table.insert(d, box(v(1.6, 0.8, 0.8), v(-2.4, 0.4, -3.3), WOOD, PLANKS, { shape = Enum.PartType.Cylinder }))
	end),

	-- 12 x 12: a plank warehouse with an open front shed full of crates, barrels and sacks.
	Storehouse = design(function(d)
		table.insert(d, box(v(10.5, 0.6, 9.5), v(0, 0.3, 0.8), DARKWOOD, PLANKS))
		table.insert(d, box(v(9.6, 3.8, 6), v(0, 2.5, 2.4), WOOD, PLANKS))
		for _, x in { -4.6, 4.6 } do
			table.insert(d, box(v(0.5, 3.8, 0.5), v(x, 2.5, -3), DARKWOOD))
		end
		table.insert(d, box(v(10, 0.4, 0.5), v(0, 4.2, -3), DARKWOOD))
		gable(d, 10.6, 2.6, 9.4, 4.4, 1.2, 0.8)
		table.insert(d, box(v(2.6, 3, 0.2), v(0, 2.1, -0.65), DARKWOOD, PLANKS))
		for _, c in { { -3.2, 1.4, -1.6 }, { -1.5, 1.4, -2 }, { -2.4, 3, -1.8 } } do
			table.insert(d, box(v(1.6, 1.6, 1.6), v(c[1], c[2], c[3]), WOOD, PLANKS))
		end
		for _, c in { { 2.4, -1.8 }, { 3.7, -1 } } do
			table.insert(
				d,
				box(v(1.5, 1.3, 1.3), v(c[1], 1.35, c[2]), Color3.fromRGB(150, 110, 72), PLANKS, {
					shape = Enum.PartType.Cylinder,
					rot = UPRIGHT,
				})
			)
		end
		table.insert(d, box(v(1.1, 1.1, 1.1), v(1.1, 1.15, -2.6), STRAW, CLOTH, { shape = Enum.PartType.Ball }))
		table.insert(d, team(v(1.6, 2.2, 0.15), v(3.4, 3, -3.3), 1.05, CLOTH))
	end),

	-- 16 x 16: a long brick hall with a fenced training yard and straw dummies.
	Barracks = design(function(d)
		table.insert(d, box(v(15, 0.6, 9.8), v(0, 0.3, 2.6), STONE, COBBLE))
		table.insert(d, box(v(14, 4.6, 9), v(0, 2.9, 2.6), BRICK, Enum.Material.Brick))
		table.insert(d, box(v(14.4, 0.4, 9.4), v(0, 5.2, 2.6), DARKWOOD, PLANKS))
		gable(d, 15, 3, 10, 5.4, 2.6, 0.75)
		table.insert(d, box(v(15.2, 0.4, 0.4), v(0, 8.5, 2.6), DARKWOOD))
		table.insert(d, box(v(2.4, 3.4, 0.3), v(0, 2.3, -2), DARKWOOD, PLANKS))
		for _, x in { -4.4, 4.4 } do
			table.insert(d, box(v(1.2, 1.2, 0.2), v(x, 3.4, -1.95), GLASS))
		end
		-- yard fence
		table.insert(d, box(v(14.6, 0.3, 0.3), v(0, 1.2, -7.4), WOOD))
		for _, x in { -7.2, -3.6, 3.6, 7.2 } do
			table.insert(d, box(v(0.4, 1.8, 0.4), v(x, 0.9, -7.4), DARKWOOD))
		end
		-- training dummies
		for _, x in { -4.2, 4.2 } do
			table.insert(d, box(v(0.4, 2.6, 0.4), v(x, 1.3, -4.8), DARKWOOD))
			table.insert(d, box(v(1.9, 0.35, 0.35), v(x, 2.2, -4.8), STRAW, CLOTH))
			table.insert(d, box(v(0.9, 1.3, 0.6), v(x, 2.3, -4.8), STRAW, CLOTH))
			table.insert(d, box(v(0.75, 0.75, 0.75), v(x, 3.3, -4.8), STRAW, CLOTH, { shape = Enum.PartType.Ball }))
		end
		-- banners at the door
		for _, x in { -7.3, 7.3 } do
			table.insert(d, box(v(0.3, 6.6, 0.3), v(x, 3.3, -2.4), DARKWOOD))
			table.insert(d, team(v(0.15, 2.4, 1.8), v(x, 5.3, -1.45), 1.1, CLOTH))
		end
		-- a rack of spears
		table.insert(d, box(v(2.4, 0.25, 0.3), v(2.5, 2.4, -2.35), DARKWOOD))
		for k = 0, 3 do
			table.insert(d, box(v(0.12, 3.2, 0.12), v(1.6 + k * 0.6, 1.6, -2.4), DARKWOOD))
		end
	end),

	-- 16 x 16: an open-front stable with stalls, a paddock, hay and a water trough.
	Stable = design(function(d)
		table.insert(d, box(v(14, 4, 6.6), v(0, 2, 4), WOOD, PLANKS))
		for _, x in { -6.8, -2.3, 2.3, 6.8 } do
			table.insert(d, box(v(0.5, 4, 0.5), v(x, 2, -0.9), DARKWOOD))
		end
		for _, x in { -4.5, 0, 4.5 } do
			table.insert(d, box(v(0.3, 2, 3.6), v(x, 1, 1.2), DARKWOOD, PLANKS))
		end
		table.insert(d, box(v(14.2, 0.4, 0.4), v(0, 4, -0.9), DARKWOOD))
		gable(d, 15, 2.8, 9.4, 4.2, 2.6, 0.8)
		-- paddock
		for _, y in { 0.9, 1.7 } do
			table.insert(d, box(v(14.4, 0.25, 0.25), v(0, y, -7.2), WOOD))
			for _, x in { -7.1, 7.1 } do
				table.insert(d, box(v(0.25, 0.25, 6), v(x, y, -4.2), WOOD))
			end
		end
		for _, x in { -7.1, -3.5, 3.5, 7.1 } do
			table.insert(d, box(v(0.4, 2.2, 0.4), v(x, 1.1, -7.2), DARKWOOD))
		end
		-- hay and water
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-4.6, 0.55, -3.4), STRAW, CLOTH))
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-4.3, 1.65, -3.3), STRAW, CLOTH))
		table.insert(d, box(v(1.8, 1.1, 1.1), v(-2.6, 0.55, -3.6), STRAW, CLOTH))
		table.insert(d, box(v(3, 0.8, 1), v(2.4, 0.4, -3.8), DARKWOOD, PLANKS))
		table.insert(d, box(v(2.6, 0.1, 0.7), v(2.4, 0.82, -3.8), WATER, Enum.Material.Glass))
		table.insert(d, team(v(1.6, 2, 0.15), v(0, 3, 0.65), 1.05, CLOTH))
	end),

	-- 12 x 12: a stone smithy with a tall chimney, an open workshop, anvil and glowing hearth.
	Forge = design(function(d)
		table.insert(d, box(v(10, 4, 7.6), v(0, 2, 2), DARKSTONE, COBBLE))
		gable(d, 10.6, 2.2, 8.4, 4, 2, 0.7)
		table.insert(d, box(v(2.4, 8, 2.4), v(3.3, 6, 3.2), SOOT, Enum.Material.Brick))
		table.insert(d, box(v(3, 0.5, 3), v(3.3, 10.25, 3.2), DARKSTONE, COBBLE))
		table.insert(d, box(v(1.6, 0.2, 1.6), v(3.3, 10.55, 3.2), EMBER, Enum.Material.Neon))
		-- workshop lean-to
		for _, x in { -4.6, 4.6 } do
			table.insert(d, box(v(0.4, 3.4, 0.4), v(x, 1.7, -5.2), DARKWOOD))
		end
		table.insert(d, team(v(10, 0.35, 3.8), v(0, 3.6, -3.6), 0.6, PLANKS, CFrame.Angles(math.rad(-10), 0, 0)))
		-- anvil, hearth, quench barrel, a rack of blades
		table.insert(d, box(v(0.8, 1, 0.8), v(-1.6, 0.5, -3.8), DARKSTONE))
		table.insert(d, box(v(1.8, 0.45, 0.8), v(-1.6, 1.2, -3.8), IRON, Enum.Material.Metal))
		table.insert(d, box(v(2.2, 1.4, 1.6), v(2, 0.7, -3.4), SOOT, Enum.Material.Brick))
		table.insert(d, box(v(1.6, 0.3, 1.1), v(2, 1.45, -3.4), EMBER, Enum.Material.Neon))
		table.insert(
			d,
			box(v(1.3, 1.2, 1.2), v(-3.7, 0.65, -4.4), DARKWOOD, PLANKS, {
				shape = Enum.PartType.Cylinder,
				rot = UPRIGHT,
			})
		)
		table.insert(
			d,
			box(v(0.06, 1.05, 1.05), v(-3.7, 1.28, -4.4), WATER, Enum.Material.Glass, {
				shape = Enum.PartType.Cylinder,
				rot = UPRIGHT,
			})
		)
		for k = 0, 2 do
			table.insert(d, box(v(0.12, 1.6, 0.35), v(-2.6 + k * 0.5, 2.2, -1.95), BLADE, Enum.Material.Metal))
		end
	end),

	-- 8 x 8: a round-cornered stone tower with merlons, arrow slits and a pointed roof.
	Tower = design(function(d)
		table.insert(d, box(v(7, 2, 7), v(0, 1, 0), DARKSTONE, COBBLE))
		table.insert(d, box(v(6, 10.5, 6), v(0, 7.25, 0), STONE, COBBLE))
		table.insert(d, box(v(7.6, 1, 7.6), v(0, 12.9, 0), DARKSTONE, COBBLE))
		for _, x in { -3.15, 0, 3.15 } do
			for _, z in { -3.15, 0, 3.15 } do
				if x ~= 0 or z ~= 0 then
					table.insert(d, box(v(1.3, 1.4, 1.3), v(x, 14.1, z), STONE, COBBLE))
				end
			end
		end
		for _, x in { -2.4, 2.4 } do
			for _, z in { -2.4, 2.4 } do
				table.insert(d, box(v(0.4, 2.2, 0.4), v(x, 14.5, z), DARKWOOD))
			end
		end
		gable(d, 6, 3.2, 6, 15.6, 0, 0.85)
		table.insert(d, box(v(0.5, 1.6, 0.2), v(0, 5.5, -3.05), GLASS))
		table.insert(d, box(v(0.2, 1.6, 0.5), v(-3.05, 8.5, 0), GLASS))
		table.insert(d, box(v(0.2, 1.6, 0.5), v(3.05, 8.5, 0), GLASS))
		table.insert(d, team(v(2.2, 3, 0.15), v(0, 9.6, -3.12), 1.1, CLOTH))
		table.insert(d, box(v(0.25, 3, 0.25), v(0, 20, 0), DARKWOOD))
		table.insert(d, team(v(0.12, 1.4, 2), v(0, 20.8, 1.05), 1.1, CLOTH))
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

local folder: Folder
local visuals: { [number]: any } = {}
local selectedId: number? = nil
local selectionFrame = nil
local rallyMarks = nil -- flag + ground ring at the selected building's rally point

-- Levels: each level adds pieces to the base design, so an upgraded building is seen at once.
-- Level 2: stone corner pillars with pennants at the front, a gilded finial on the roof.
-- Level 3: pillars at all four corners with gold caps, banners, and a second gilded finial.
-- Towers also get a timber hoarding (level 2) and stone buttresses and a crown (level 3).
local GOLD = Color3.fromRGB(214, 176, 72)
local BALL = Enum.PartType.Ball
local ROMAN = { "", "II", "III" }

local function topOf(specs: { Spec }): number
	local top = 0
	for _, spec in specs do
		top = math.max(top, spec.pos.Y + spec.size.Y / 2)
	end
	return top
end

local function levelExtras(btype: string, level: number, span: number, top: number): { Spec }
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
	table.insert(list, box(v(0.3, 1.6, 0.3), v(0, top + 0.8, 0), GOLD, Enum.Material.Metal))
	table.insert(list, box(v(0.8, 0.8, 0.8), v(0, top + 1.8, 0), GOLD, Enum.Material.Metal, { shape = BALL }))
	if level >= 3 then
		-- a banner on the front between the pillars
		table.insert(list, team(v(span * 0.32, 2.6, 0.12), v(0, math.min(pillar, top) * 0.6, -half - 0.1), 1.1, CLOTH))
		table.insert(list, box(v(span * 0.34, 0.25, 0.2), v(0, math.min(pillar, top) * 0.6 + 1.35, -half - 0.1), GOLD))
	end
	if btype == "Tower" then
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
	local billboard = Ui.make("BillboardGui", {
		Name = "Building" .. visual.id,
		Adornee = visual.anchor,
		Size = UDim2.fromOffset(if visual.btype == "Palisade" then 30 else 60, 22),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = if visual.btype == "Palisade" then 90 else 320,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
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

local LOD_DETAIL_SIZE = 1.6 -- parts smaller than this (diagonal, studs) are trim
local LOD_FAR_ON = 200
local LOD_FAR_OFF = 175
local nextLodCheck = 0

local function createVisual(b)
	local stats = RulesConfig.buildings[b.btype]
	local x, z = MapConfig.rectCenter(b.cx, b.cz, stats.size)
	local level = b.level or 1
	local specs = table.clone(DESIGNS[b.btype])
	for _, spec in levelExtras(b.btype, level, stats.size * MapConfig.cellSize, topOf(specs)) do
		table.insert(specs, spec)
	end
	local color = sideColorOf(b.seat)
	local model = Instance.new("Model")
	model.Name = b.btype .. b.id
	model.Parent = folder
	local parts, bases = {}, {}
	-- Rotate the front (-Z of the design) towards the map center for variety and readability.
	local yaw = math.atan2(x, z)
	if b.btype == "Palisade" then
		yaw = 0
	end
	local origin = CFrame.new(x, 0, z) * CFrame.Angles(0, yaw, 0)
	local details = {}
	for _, spec in specs do
		local p = newPart(model, if spec.wedge then "WedgePart" else "Part")
		p.Size = spec.size
		if spec.shape then
			(p :: Part).Shape = spec.shape
		end
		if spec.material == Enum.Material.Neon or spec.size.Magnitude < 1.2 then
			p.CastShadow = false
		end
		p.Material = spec.material or Enum.Material.SmoothPlastic
		p.Color = if spec.tint then scaleColor(color, spec.tint) else spec.color or STONE
		if spec.roof then
			p.Color = p.Color:Lerp(ROOF_SLATE, 0.4)
		end
		local cf = origin * CFrame.new(spec.pos) * (spec.rot or CFrame.identity)
		p.CFrame = cf
		if spec.size.Magnitude < LOD_DETAIL_SIZE then
			table.insert(details, p) -- small trim: hidden when the camera is far
		end
		table.insert(parts, p)
		table.insert(bases, cf)
	end
	-- Foundation plate in the owner's colour: shows the footprint clearly.
	local span = stats.size * MapConfig.cellSize
	local plate = newPart(model)
	plate.Size = Vector3.new(span - 0.4, 0.3, span - 0.4)
	plate.CFrame = CFrame.new(x, 0.15, z)
	plate.Color = scaleColor(color, 0.6)
	plate.Material = Enum.Material.Slate
	-- Scaffold (only while building): four posts.
	local scaffold = {}
	for k = 0, 3 do
		local sx = if k % 2 == 0 then -1 else 1
		local sz = if k < 2 then -1 else 1
		local post = newPart(model)
		post.Size = Vector3.new(0.35, 6, 0.35)
		post.Color = DARKWOOD
		post.CFrame = CFrame.new(x + sx * (span / 2 - 0.6), 3, z + sz * (span / 2 - 0.6))
		table.insert(scaffold, post)
	end
	local anchor = newPart(model)
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Transparency = 1
	local top = topOf(specs)
	anchor.CFrame = CFrame.new(x, top + 3, z)
	-- Fire and smoke of a badly damaged building rise from here (made when first needed).
	local burn = newPart(model)
	burn.Size = Vector3.new(span * 0.5, 0.2, span * 0.5)
	burn.Transparency = 1
	burn.CFrame = CFrame.new(x, top * 0.55, z)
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
		x = x,
		z = z,
		top = top,
		color = color,
		model = model,
		parts = parts,
		bases = bases,
		details = details,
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
	block.CFrame = CFrame.new(visual.x, 4, visual.z)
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
		return Vector3.new(visual.x, math.max(3, visual.top * 0.7), visual.z)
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
		if visual and visual.level ~= (b.level or 1) then
			-- A new level: rebuild the model with its extra pieces.
			destroyVisual(visual)
			visual = nil
		end
		visual = visual or createVisual(b)
		visual.hit = math.max(0, visual.hit - dt)
		if b.built and not visual.collider then
			ensureCollider(visual)
		end
		local progress = if b.built then 1 else b.progress
		local shake = if visual.hit > 0 then math.sin(now * 70) * 0.12 else 0
		if math.abs(progress - visual.shownProgress) > 0.004 or visual.hit > 0 or visual.wasHit then
			visual.shownProgress = progress
			-- A foundation rises out of the ground; at least a stub is always visible.
			local sink = (1 - progress) * (visual.top * 0.85)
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

return BuildingView
