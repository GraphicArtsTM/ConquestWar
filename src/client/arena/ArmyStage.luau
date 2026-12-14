--!strict
-- The stages of the faction-set window (stage 8n): a scene in the set's own land — sky, ground,
-- trees or palms or neon pylons — with the general in front, the Town Hall between two towers
-- and the troops at its side; and the small scenes of the set cards and of the three tiles
-- (general, buildings, troops). Everything is built into a ViewportFrame; the sky is a frame
-- behind it (a UIGradient on the viewport itself would tint the models too).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Armies = require(Shared:WaitForChild("Armies"))
local ArtConfig = require(Shared:WaitForChild("ArtConfig"))

local SquadView = require(script.Parent.SquadView)
local BuildingView = require(script.Parent.BuildingView)
local HeroView = require(script.Parent.HeroView)

local ArmyStage = {}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

export type Look = {
	skyTop: Color3,
	skyLow: Color3,
	ground: Color3,
	groundMat: Enum.Material,
	path: Color3,
	pathMat: Enum.Material,
	ambient: Color3,
	light: Color3,
	props: string,
}

local function look(
	skyTop: Color3,
	skyLow: Color3,
	ground: Color3,
	groundMat: Enum.Material,
	path: Color3,
	pathMat: Enum.Material,
	props: string,
	ambient: Color3?,
	light: Color3?
): Look
	return {
		skyTop = skyTop,
		skyLow = skyLow,
		ground = ground,
		groundMat = groundMat,
		path = path,
		pathMat = pathMat,
		ambient = ambient or rgb(150, 150, 160),
		light = light or rgb(255, 244, 225),
		props = props,
	}
end

local M = Enum.Material
-- the land of each set
local LOOKS: { [string]: Look } = {
	army_classic = look(
		rgb(96, 150, 214),
		rgb(226, 232, 214),
		rgb(98, 142, 70),
		M.Grass,
		rgb(150, 124, 88),
		M.Ground,
		"pines"
	),
	army_iron = look(
		rgb(92, 104, 122),
		rgb(196, 196, 190),
		rgb(96, 100, 92),
		M.Ground,
		rgb(112, 112, 116),
		M.Cobblestone,
		"rocks"
	),
	army_forest = look(
		rgb(70, 140, 120),
		rgb(232, 230, 180),
		rgb(70, 120, 52),
		M.Grass,
		rgb(128, 104, 64),
		M.Ground,
		"elfwood"
	),
	army_dune = look(
		rgb(70, 140, 214),
		rgb(250, 226, 170),
		rgb(214, 184, 126),
		M.Sand,
		rgb(200, 170, 112),
		M.Sandstone,
		"oasis"
	),
	army_north = look(
		rgb(120, 150, 190),
		rgb(232, 236, 240),
		rgb(226, 232, 238),
		M.Snow,
		rgb(150, 140, 128),
		M.Ground,
		"snowpines"
	),
	army_royal = look(
		rgb(80, 130, 220),
		rgb(236, 228, 206),
		rgb(92, 146, 72),
		M.Grass,
		rgb(196, 182, 150),
		M.Cobblestone,
		"garden"
	),
	army_ash = look(
		rgb(60, 30, 30),
		rgb(220, 120, 70),
		rgb(58, 50, 48),
		M.Basalt,
		rgb(90, 56, 40),
		M.CrackedLava,
		"lava",
		rgb(140, 110, 100),
		rgb(255, 200, 160)
	),
	army_frost = look(
		rgb(110, 170, 230),
		rgb(226, 242, 250),
		rgb(206, 226, 240),
		M.Glacier,
		rgb(170, 200, 224),
		M.Ice,
		"ice"
	),
	army_moon = look(
		rgb(24, 30, 70),
		rgb(104, 100, 160),
		rgb(52, 60, 84),
		M.Slate,
		rgb(80, 86, 120),
		M.Cobblestone,
		"moon",
		rgb(110, 116, 160),
		rgb(200, 210, 255)
	),
	army_sun = look(
		rgb(230, 150, 70),
		rgb(255, 230, 170),
		rgb(170, 150, 70),
		M.Grass,
		rgb(222, 196, 120),
		M.Sandstone,
		"sun",
		rgb(170, 150, 130),
		rgb(255, 236, 196)
	),
	army_modern = look(
		rgb(120, 140, 160),
		rgb(220, 214, 200),
		rgb(110, 104, 82),
		M.Ground,
		rgb(70, 72, 76),
		M.Asphalt,
		"base"
	),
	army_cyber = look(
		rgb(30, 14, 60),
		rgb(200, 60, 160),
		rgb(30, 32, 42),
		M.DiamondPlate,
		rgb(40, 44, 58),
		M.Metal,
		"neon",
		rgb(130, 120, 170),
		rgb(220, 220, 255)
	),
	army_samurai = look(
		rgb(140, 120, 190),
		rgb(255, 196, 170),
		rgb(110, 140, 70),
		M.Grass,
		rgb(180, 160, 120),
		M.Pebble,
		"sakura"
	),
	army_viking = look(
		rgb(96, 130, 176),
		rgb(226, 232, 238),
		rgb(222, 230, 236),
		M.Snow,
		rgb(140, 124, 104),
		M.Ground,
		"fjord",
		rgb(150, 160, 176),
		rgb(255, 236, 214)
	),
}

-- Key art (stage 8o) ---------------------------------------------------------------------------
-- The sets with a painted key art show it instead of the 3D stage: the whole picture in the big
-- scene, its upper band on the set cards, and the general, the buildings and the troops cut out of
-- it for the three tiles. The 3D stage stays a button away.
local WIDE = {
	scene = { 0, 0, 1024, 420 }, -- the window's scene, about 2.5 : 1, the heads kept in
	card = { 0, 16, 1024, 320 }, -- the set cards, about 3.2 : 1
	feature = { 40, 0, 660, 576 }, -- the showcase's tall featured set: the general and the hall
}

function ArmyStage.art(id: string): ArtConfig.FactionArt?
	return ArtConfig.factions[id]
end

-- The rectangle of a set's art for a place: scene | card | feature | hero | buildings | troops.
function ArmyStage.artRect(id: string, place: string): { number }?
	local art = ArtConfig.factions[id]
	if not art then
		return nil
	end
	return WIDE[place] or (art :: any)[place] or { 0, 0, art.w, art.h }
end

-- Shows the set's art (or the part of it for the place) on an image; false when it has none.
function ArmyStage.showArt(image: ImageLabel, id: string, place: string): boolean
	local art = ArtConfig.factions[id]
	local rect = ArmyStage.artRect(id, place)
	if not art or not rect then
		image.Visible = false
		return false
	end
	image.Image = "rbxassetid://" .. art.image
	image.ImageRectOffset = Vector2.new(rect[1], rect[2])
	image.ImageRectSize = Vector2.new(rect[3], rect[4])
	image.ScaleType = Enum.ScaleType.Crop
	image.Visible = true
	return true
end

function ArmyStage.look(id: string): Look
	return LOOKS[id] or LOOKS.army_classic
end

-- Parts -----------------------------------------------------------------------------------------

local function part(
	parent: Instance,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CastShadow = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or M.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.Parent = parent
	return p
end

local function at(x: number, y: number, z: number): CFrame
	return CFrame.new(x, y, z)
end

local UP = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder standing up

-- Props: each a handful of parts, placed on the ground at (x, z) with a scale s.
local PROPS = {}

function PROPS.pine(m: Instance, x: number, z: number, s: number, snowy: boolean?)
	part(m, Vector3.new(4 * s, 1.2 * s, 1.2 * s), at(x, 2 * s, z) * UP, rgb(92, 66, 44), M.Wood, Enum.PartType.Cylinder)
	local green = rgb(46, 92, 52)
	for i, w in { 6.4, 5, 3.4 } do
		local y = (2.4 + i * 2.6) * s
		part(m, Vector3.new(w * s, 3.4 * s, w * s), at(x, y, z) * CFrame.Angles(0, i * 0.7, 0), green, M.Grass)
		if snowy then
			part(
				m,
				Vector3.new(w * 0.8 * s, 0.6 * s, w * 0.8 * s),
				at(x, y + 1.9 * s, z) * CFrame.Angles(0, i * 0.7, 0),
				rgb(240, 244, 250),
				M.Snow
			)
		end
	end
end

function PROPS.tree(m: Instance, x: number, z: number, s: number, leaf: Color3)
	part(
		m,
		Vector3.new(7 * s, 1.6 * s, 1.6 * s),
		at(x, 3.5 * s, z) * UP,
		rgb(104, 76, 50),
		M.Wood,
		Enum.PartType.Cylinder
	)
	part(m, Vector3.new(8 * s, 8 * s, 8 * s), at(x, 8.5 * s, z), leaf, M.Grass, Enum.PartType.Ball)
	part(
		m,
		Vector3.new(5 * s, 5 * s, 5 * s),
		at(x + 2.6 * s, 7 * s, z - 1 * s),
		leaf:Lerp(rgb(255, 255, 200), 0.15),
		M.Grass,
		Enum.PartType.Ball
	)
	part(
		m,
		Vector3.new(5 * s, 5 * s, 5 * s),
		at(x - 2.4 * s, 7.6 * s, z + 1 * s),
		leaf:Lerp(rgb(0, 0, 0), 0.15),
		M.Grass,
		Enum.PartType.Ball
	)
end

function PROPS.palm(m: Instance, x: number, z: number, s: number)
	for i = 0, 4 do
		part(
			m,
			Vector3.new(1.3 * s, 1.9 * s, 1.3 * s),
			at(x + i * 0.25 * s, (1 + i * 1.8) * s, z) * CFrame.Angles(0, 0, -0.06 * i),
			rgb(150, 112, 70),
			M.Wood
		)
	end
	local top = Vector3.new(x + 1.2 * s, 10 * s, z)
	for i = 0, 5 do
		local a = i * math.pi / 3
		part(
			m,
			Vector3.new(6 * s, 0.3 * s, 1.6 * s),
			CFrame.new(top) * CFrame.Angles(0, a, 0) * CFrame.new(3 * s, -0.6 * s, 0) * CFrame.Angles(0, 0, -0.35),
			rgb(70, 140, 60),
			M.Grass
		)
	end
end

function PROPS.rock(m: Instance, x: number, z: number, s: number, color: Color3)
	part(m, Vector3.new(4 * s, 2.6 * s, 3.4 * s), at(x, 1 * s, z) * CFrame.Angles(0.2, x, 0.15), color, M.Rock)
	part(
		m,
		Vector3.new(2.4 * s, 1.8 * s, 2.2 * s),
		at(x + 2 * s, 0.7 * s, z - 1 * s) * CFrame.Angles(0.3, z, 0.4),
		color:Lerp(rgb(0, 0, 0), 0.12),
		M.Rock
	)
end

function PROPS.crystal(m: Instance, x: number, z: number, s: number, color: Color3)
	for i, h in { 7, 5, 4 } do
		part(
			m,
			Vector3.new(1.4 * s, h * s, 1.4 * s),
			at(x + (i - 2) * 1.1 * s, h * 0.45 * s, z) * CFrame.Angles(0.1 * i, i, (i - 2) * 0.25),
			color,
			M.Glass
		).Transparency =
			0.15
	end
	part(m, Vector3.new(0.6 * s, 3 * s, 0.6 * s), at(x, 2 * s, z), color:Lerp(rgb(255, 255, 255), 0.5), M.Neon)
end

function PROPS.sandbags(m: Instance, x: number, z: number, s: number)
	for row = 0, 1 do
		for i = 0, 3 - row do
			part(
				m,
				Vector3.new(2 * s, 0.9 * s, 1.1 * s),
				at(x + (i - (3 - row) / 2) * 2 * s, (0.45 + row * 0.85) * s, z),
				rgb(170, 152, 108),
				M.Fabric
			)
		end
	end
end

function PROPS.barrel(m: Instance, x: number, z: number, s: number, color: Color3)
	part(m, Vector3.new(2.4 * s, 1.6 * s, 1.6 * s), at(x, 1.2 * s, z) * UP, color, M.Metal, Enum.PartType.Cylinder)
	part(
		m,
		Vector3.new(0.2 * s, 1.7 * s, 1.7 * s),
		at(x, 1.9 * s, z) * UP,
		rgb(50, 50, 52),
		M.Metal,
		Enum.PartType.Cylinder
	)
end

function PROPS.pylon(m: Instance, x: number, z: number, s: number, color: Color3)
	part(m, Vector3.new(1.4 * s, 10 * s, 1.4 * s), at(x, 5 * s, z), rgb(36, 38, 50), M.Metal)
	part(m, Vector3.new(0.4 * s, 9 * s, 1.5 * s), at(x, 5 * s, z), color, M.Neon)
	part(m, Vector3.new(3 * s, 0.4 * s, 3 * s), at(x, 10.2 * s, z), rgb(36, 38, 50), M.Metal)
	part(m, Vector3.new(1.6 * s, 1.6 * s, 1.6 * s), at(x, 11.2 * s, z), color, M.Neon, Enum.PartType.Ball)
end

function PROPS.cherry(m: Instance, x: number, z: number, s: number)
	part(
		m,
		Vector3.new(6 * s, 1.2 * s, 1.2 * s),
		at(x, 3 * s, z) * CFrame.Angles(0, 0, math.rad(80)),
		rgb(80, 52, 44),
		M.Wood,
		Enum.PartType.Cylinder
	)
	part(
		m,
		Vector3.new(4 * s, 0.8 * s, 0.8 * s),
		at(x + 1.5 * s, 6 * s, z) * CFrame.Angles(0, 0, math.rad(30)),
		rgb(80, 52, 44),
		M.Wood,
		Enum.PartType.Cylinder
	)
	for i, o in { { 0, 7.4, 0, 7 }, { 2.8, 7, -1, 5 }, { -2.4, 6.8, 1, 5 }, { 0.6, 9, 0.4, 4.4 } } do
		local pink = rgb(250, 176, 200):Lerp(rgb(255, 230, 236), (i % 2) * 0.4)
		part(
			m,
			Vector3.new(o[4] * s, o[4] * 0.8 * s, o[4] * s),
			at(x + o[1] * s, o[2] * s, z + o[3] * s),
			pink,
			M.Grass,
			Enum.PartType.Ball
		)
	end
end

function PROPS.lantern(m: Instance, x: number, z: number, s: number)
	local grey = rgb(150, 150, 140)
	part(m, Vector3.new(1.8 * s, 0.6 * s, 1.8 * s), at(x, 0.3 * s, z), grey, M.Slate)
	part(m, Vector3.new(0.7 * s, 2.4 * s, 0.7 * s), at(x, 1.8 * s, z), grey, M.Slate)
	part(m, Vector3.new(1.5 * s, 1.2 * s, 1.5 * s), at(x, 3.6 * s, z), grey, M.Slate)
	part(m, Vector3.new(1 * s, 0.8 * s, 1.56 * s), at(x, 3.6 * s, z), rgb(255, 200, 110), M.Neon)
	part(m, Vector3.new(2.4 * s, 0.6 * s, 2.4 * s), at(x, 4.5 * s, z), grey, M.Slate)
end

function PROPS.banner(m: Instance, x: number, z: number, s: number, color: Color3)
	part(m, Vector3.new(0.4 * s, 9 * s, 0.4 * s), at(x, 4.5 * s, z), rgb(90, 66, 44), M.Wood)
	part(m, Vector3.new(2.6 * s, 4.4 * s, 0.15 * s), at(x + 1.4 * s, 6.4 * s, z), color, M.Fabric)
	part(m, Vector3.new(0.7 * s, 0.7 * s, 0.7 * s), at(x, 9.2 * s, z), rgb(230, 190, 90), M.Foil, Enum.PartType.Ball)
end

function PROPS.hedge(m: Instance, x: number, z: number, s: number)
	part(m, Vector3.new(7 * s, 2.4 * s, 2 * s), at(x, 1.2 * s, z), rgb(60, 110, 54), M.Grass)
	for i = -1, 1 do
		part(
			m,
			Vector3.new(0.8 * s, 0.8 * s, 0.8 * s),
			at(x + i * 2.4 * s, 2.6 * s, z),
			rgb(240, 120, 140),
			M.SmoothPlastic,
			Enum.PartType.Ball
		)
	end
end

function PROPS.brazier(m: Instance, x: number, z: number, s: number)
	part(m, Vector3.new(0.4 * s, 3 * s, 0.4 * s), at(x, 1.5 * s, z), rgb(58, 58, 62), M.Metal)
	part(
		m,
		Vector3.new(0.5 * s, 1.6 * s, 1.6 * s),
		at(x, 3.1 * s, z) * UP,
		rgb(58, 58, 62),
		M.Metal,
		Enum.PartType.Cylinder
	)
	part(m, Vector3.new(1 * s, 1.1 * s, 1 * s), at(x, 3.8 * s, z), rgb(255, 150, 60), M.Neon)
end

-- a far mountain: two dark rock wedges back to back, a snowy top
local function wedge(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material)
	local p = Instance.new("WedgePart")
	p.Anchored = true
	p.CanCollide = false
	p.CastShadow = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Parent = parent
end

function PROPS.mountain(m: Instance, x: number, z: number, s: number)
	local w, h = 60 * s, 30 * s
	for _, turn in { 0.8, 0.8 + math.pi } do -- turned, so a ridge faces the camera
		local r = CFrame.Angles(0, turn, 0)
		wedge(m, Vector3.new(w, h, w / 2), at(x, h / 2, z) * r * CFrame.new(0, 0, -w / 4), rgb(92, 100, 112), M.Rock)
		local hs, ds = h * 0.4, w * 0.2
		wedge(
			m,
			Vector3.new(w + 0.2, hs, ds),
			at(x, h - hs / 2 + 0.3, z) * r * CFrame.new(0, 0, -ds / 2),
			rgb(236, 242, 248),
			M.Snow
		)
	end
end

function PROPS.pillar(m: Instance, x: number, z: number, s: number, color: Color3)
	part(m, Vector3.new(2.6 * s, 0.6 * s, 2.6 * s), at(x, 0.3 * s, z), color, M.Marble)
	part(m, Vector3.new(7 * s, 1.6 * s, 1.6 * s), at(x, 4 * s, z) * UP, color, M.Marble, Enum.PartType.Cylinder)
	part(m, Vector3.new(2.6 * s, 0.6 * s, 2.6 * s), at(x, 7.7 * s, z), color, M.Marble)
	part(m, Vector3.new(1.6 * s, 1.6 * s, 1.6 * s), at(x, 8.8 * s, z), rgb(255, 210, 110), M.Neon, Enum.PartType.Ball)
end

-- the props of a land, around a stage of the given width (x from -w to w, z from -d to far)
local function dress(m: Instance, kind: string, w: number, far: number)
	local function sides(f: (number, number, number) -> (), spots: { { number } })
		for _, s in spots do
			f(s[1] * w, s[2], s[3])
			f(-s[1] * w * 1.02, s[2] + 3, s[3] * 0.95)
		end
	end
	local back = { { 1.05, far, 1.3 }, { 1.3, far - 14, 1.1 }, { 0.75, far + 10, 1.5 } }
	if kind == "pines" or kind == "snowpines" then
		sides(function(x, z, s)
			PROPS.pine(m, x, z, s, kind == "snowpines")
		end, back)
		PROPS.rock(m, 0.55 * w, -14, 0.7, rgb(130, 128, 120))
	elseif kind == "rocks" then
		sides(function(x, z, s)
			PROPS.rock(m, x, z, s * 1.6, rgb(104, 104, 108))
		end, back)
		PROPS.banner(m, 0.6 * w, -6, 0.9, rgb(70, 70, 78))
	elseif kind == "elfwood" then
		sides(function(x, z, s)
			PROPS.tree(m, x, z, s * 1.2, rgb(78, 150, 62))
		end, back)
		PROPS.tree(m, 0.6 * w, 26, 1.6, rgb(200, 170, 70))
	elseif kind == "oasis" then
		-- a river in front, palms on both banks
		part(m, Vector3.new(400, 0.2, 9), at(0, 0.05, -24), rgb(60, 140, 180), M.Glass).Transparency = 0.2
		sides(function(x, z, s)
			PROPS.palm(m, x, z, s * 1.1)
		end, back)
		PROPS.palm(m, 0.75 * w, -16, 0.9)
		PROPS.palm(m, -0.8 * w, -18, 0.8)
	elseif kind == "garden" then
		sides(function(x, z, s)
			PROPS.tree(m, x, z, s, rgb(70, 130, 60))
		end, back)
		PROPS.hedge(m, 0.5 * w, -2, 0.9)
		PROPS.hedge(m, -0.5 * w, -2, 0.9)
		PROPS.banner(m, 0.32 * w, -12, 1, rgb(160, 40, 50))
		PROPS.banner(m, -0.32 * w, -12, 1, rgb(160, 40, 50))
	elseif kind == "lava" then
		sides(function(x, z, s)
			PROPS.rock(m, x, z, s * 1.7, rgb(40, 34, 34))
		end, back)
		part(m, Vector3.new(60, 0.2, 2), at(0.4 * w, 0.08, -18) * CFrame.Angles(0, 0.4, 0), rgb(255, 110, 40), M.Neon)
		part(
			m,
			Vector3.new(50, 0.2, 1.6),
			at(-0.5 * w, 0.08, -12) * CFrame.Angles(0, -0.3, 0),
			rgb(255, 90, 30),
			M.Neon
		)
	elseif kind == "ice" then
		sides(function(x, z, s)
			PROPS.crystal(m, x, z, s * 1.4, rgb(160, 210, 255))
		end, back)
		PROPS.pine(m, 0.7 * w, -16, 0.7, true)
	elseif kind == "moon" then
		sides(function(x, z, s)
			PROPS.crystal(m, x, z, s * 1.4, rgb(150, 130, 255))
		end, back)
		part(
			m,
			Vector3.new(1, 18, 18),
			at(-40, 60, 160) * CFrame.Angles(0, math.rad(90), 0),
			rgb(236, 238, 255),
			M.Neon,
			Enum.PartType.Cylinder
		)
	elseif kind == "sun" then
		sides(function(x, z, s)
			PROPS.pillar(m, x, z, s * 1.2, rgb(240, 226, 196))
		end, back)
		PROPS.tree(m, 0.75 * w, -10, 0.8, rgb(150, 170, 60))
	elseif kind == "base" then
		sides(function(x, z, s)
			PROPS.barrel(m, x, z, s, rgb(70, 90, 60))
			PROPS.barrel(m, x + 2.2, z + 1, s, rgb(80, 96, 66))
		end, back)
		PROPS.sandbags(m, 0.55 * w, -16, 1)
		PROPS.sandbags(m, -0.55 * w, -18, 1)
	elseif kind == "neon" then
		sides(function(x, z, s)
			PROPS.pylon(m, x, z, s * 1.3, rgb(0, 230, 255))
		end, back)
		PROPS.pylon(m, 0.7 * w, -14, 0.9, rgb(255, 60, 220))
		for i = -4, 4 do
			part(m, Vector3.new(0.25, 0.12, 120), at(i * 12, 0.05, 20), rgb(0, 200, 255), M.Neon)
		end
		for i = -2, 4 do
			part(m, Vector3.new(120, 0.12, 0.25), at(0, 0.05, i * 12), rgb(200, 40, 220), M.Neon)
		end
	elseif kind == "fjord" then
		-- snowy pines at the sides, the fjord's water behind the hall, mountains beyond
		sides(function(x, z, s)
			PROPS.pine(m, x, z, s * 1.1, true)
		end, back)
		part(m, Vector3.new(400, 0.2, 40), at(0, 0.08, far + 34), rgb(52, 92, 128), M.Glass).Transparency = 0.1
		PROPS.mountain(m, -70, far + 110, 1.4)
		PROPS.mountain(m, 40, far + 130, 1.8)
		PROPS.mountain(m, 120, far + 100, 1.2)
		PROPS.brazier(m, 0.35 * w, -12, 1)
		PROPS.brazier(m, -0.35 * w, -12, 1)
		PROPS.banner(m, 0.6 * w, -6, 0.9, rgb(40, 70, 130))
	elseif kind == "sakura" then
		sides(function(x, z, s)
			PROPS.cherry(m, x, z, s * 1.1)
		end, back)
		PROPS.lantern(m, 0.35 * w, -12, 1)
		PROPS.lantern(m, -0.35 * w, -12, 1)
	end
end

-- Scaling: Model:ScaleTo is not everywhere (the headless preview); scale by hand about the pivot.
local function scaleModel(model: Model, k: number)
	local pivot = model:GetPivot()
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") then
			local local_ = pivot:ToObjectSpace(p.CFrame)
			p.Size *= k
			p.CFrame = pivot * (local_ - local_.Position + local_.Position * k)
		end
	end
end

local function put(parent: Instance, model: Model, cf: CFrame, scale: number?): Model
	if scale and scale ~= 1 then
		scaleModel(model, scale)
	end
	model:PivotTo(cf)
	model.Parent = parent
	return model
end

local function ground(m: Instance, l: Look, size: number, path: boolean)
	part(m, Vector3.new(size, 1, size), at(0, -0.5, 0), l.ground, l.groundMat)
	if path then
		part(m, Vector3.new(10, 0.1, 36), at(0, 0.02, -8), l.path, l.pathMat)
	end
end

-- Paints the viewport and the sky frame behind it in the land of a set.
function ArmyStage.paint(viewport: ViewportFrame, sky: GuiObject?, id: string)
	local l = ArmyStage.look(id)
	viewport.Ambient = l.ambient
	viewport.LightColor = l.light
	viewport.LightDirection = Vector3.new(-0.5, -1, 0.35)
	viewport.BackgroundTransparency = 1
	if sky then
		sky.BackgroundColor3 = Color3.new(1, 1, 1)
		local gradient = sky:FindFirstChildOfClass("UIGradient") :: UIGradient?
		if not gradient then
			local made = Instance.new("UIGradient")
			made.Rotation = 90
			made.Parent = sky
			gradient = made
		end
		(gradient :: UIGradient).Color = ColorSequence.new(l.skyTop, l.skyLow)
	end
end

local function clear(viewport: ViewportFrame)
	for _, child in viewport:GetChildren() do
		if child:IsA("Model") or child:IsA("BasePart") then
			child:Destroy()
		end
	end
end

local function stageModel(viewport: ViewportFrame): Model
	clear(viewport)
	local m = Instance.new("Model")
	m.Name = "Stage"
	m.Parent = viewport
	return m
end

-- The big scene: the general in front, the Town Hall between two towers, the troops beside.
function ArmyStage.scene(viewport: ViewportFrame, sky: GuiObject?, id: string, color: Color3)
	ArmyStage.paint(viewport, sky, id)
	local m = stageModel(viewport)
	local l = ArmyStage.look(id)
	ground(m, l, 600, true)
	dress(m, l.props, 30, 30)
	put(m, BuildingView.preview("TownHall", id, color, 3), at(0, 0, 14))
	put(m, BuildingView.preview("Tower", id, color, 2), at(19, 0, 10))
	put(m, BuildingView.preview("Tower", id, color, 2), at(-19, 0, 10))
	put(m, BuildingView.preview("Barracks", id, color, 1), at(-30, 0, 22) * CFrame.Angles(0, math.rad(-20), 0))
	put(m, HeroView.preview(id, color), at(9, 0, -9) * CFrame.Angles(0, math.rad(-18), 0), 1.45)
	-- unit, x, z, turn in degrees
	local troops: { { any } } = {
		{ "Rider", -9, -3, -10 },
		{ "Rider", -15, 0, -16 },
		{ "Guard", -5, -10, -6 },
		{ "Guard", -9.5, -11, -8 },
		{ "Guard", -14, -9.5, -10 },
		{ "Ranger", 2, -4, 4 },
		{ "Ranger", 15, -3, 10 },
	}
	for _, t in troops do
		local unit: string, x: number, z: number, turn: number = t[1], t[2], t[3], t[4]
		put(m, SquadView.preview(unit, id, color), at(x, 0, z) * CFrame.Angles(0, math.rad(turn), 0))
	end
	return m
end

-- The card of a set: the general before the Town Hall.
function ArmyStage.portrait(viewport: ViewportFrame, sky: GuiObject?, id: string, color: Color3)
	ArmyStage.paint(viewport, sky, id)
	local m = stageModel(viewport)
	local l = ArmyStage.look(id)
	ground(m, l, 200, false)
	put(m, BuildingView.preview("TownHall", id, color, 2), at(-8, 0, 14))
	put(m, HeroView.preview(id, color), at(8, 0, -3) * CFrame.Angles(0, math.rad(-25), 0), 1.8)
	local camera = viewport.CurrentCamera
	if camera then
		-- looking a little down: the scene sits in the upper part, over the name band
		camera.FieldOfView = 32
		camera.CFrame = CFrame.lookAt(Vector3.new(2, 6, -24), Vector3.new(0, 3.2, 6))
	end
	return m
end

-- The tiles: "hero" the general alone, "buildings" the Town Hall and a tower, "troops" a
-- swordsman, an archer and a rider.
function ArmyStage.tile(viewport: ViewportFrame, sky: GuiObject?, id: string, color: Color3, kind: string)
	ArmyStage.paint(viewport, sky, id)
	local m = stageModel(viewport)
	local l = ArmyStage.look(id)
	ground(m, l, 200, false)
	local camera = viewport.CurrentCamera
	local eye, focus
	if kind == "hero" then
		put(m, HeroView.preview(id, color), at(0, 0, 0) * CFrame.Angles(0, math.rad(-20), 0))
		eye, focus = Vector3.new(2.2, 3.6, -8.6), Vector3.new(0, 3, 0)
	elseif kind == "buildings" then
		put(m, BuildingView.preview("TownHall", id, color, 2), at(-3, 0, 4))
		put(m, BuildingView.preview("Tower", id, color, 2), at(13, 0, -2))
		eye, focus = Vector3.new(4, 14, -34), Vector3.new(3, 8, 2)
	else
		put(m, SquadView.preview("Guard", id, color), at(4.5, 0, 0) * CFrame.Angles(0, math.rad(-15), 0))
		put(m, SquadView.preview("Ranger", id, color), at(-4.5, 0, 0.5) * CFrame.Angles(0, math.rad(15), 0))
		put(m, SquadView.preview("Rider", id, color), at(0, 0, 3))
		eye, focus = Vector3.new(0, 5, -13), Vector3.new(0, 3.8, 1)
	end
	if camera then
		camera.FieldOfView = 36
		camera.CFrame = CFrame.lookAt(eye, focus)
	end
	return m
end

-- The camera of the big scene at time t: a slow sway; `wide` for the window's wide stage.
function ArmyStage.camera(t: number, wide: boolean): CFrame
	local yaw = math.sin(t * 0.35) * (if wide then 0.32 else 0.5)
	local focus = if wide then Vector3.new(0, 6, 0) else Vector3.new(0, 7, 2)
	local dist = if wide then 40 else 50
	local eye = focus + Vector3.new(math.sin(yaw) * dist, if wide then 8 else 18, -math.cos(yaw) * dist)
	return CFrame.lookAt(eye, focus)
end

-- What a set wears in a word: for the tests and the window.
function ArmyStage.theme(id: string): string?
	return Armies.style(id).theme
end

return ArmyStage
