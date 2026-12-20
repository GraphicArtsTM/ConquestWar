--!nonstrict
-- Draws the generated world of the current match. The ground, water, roads and rocks are
-- Roblox Terrain (TerrainView); this module adds what stands on it:
--   * forests, one tree per cell, in three species that grow in stands (oak, fir, birch),
--     with a few warm autumn clusters as colour accents; the desert canyon (stage 9m) grows
--     date palms by the water, flat-crowned acacias in the field and cypresses by its walls;
--   * gold mines: rocky mound, timber entrance, ore and a cart, with the gold left;
--   * a skirt of trees outside the arena wall;
--   * invisible walls where water and rock block the commander (merged into rows).
-- Inner forest trees have no trunk (it is hidden under the canopy anyway) and cast no
-- shadow; a trunk is added when a neighbour is cut and the tree becomes an edge tree.
-- Everything comes from the match seed; cut trees arrive as events and fall over here.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local DecorView = require(script.Parent.DecorView)
local TerrainView = require(script.Parent.TerrainView)
local GroundHeight = require(script.Parent.GroundHeight)

local WorldView = {}

local CELL = MapConfig.cellSize
local W = MapConfig.gridSize
local HALF = MapConfig.halfSize

local folder: Folder? = nil
local currentWorld = nil
local treeParts: { [number]: { BasePart } } = {}
local treeTrunk: { [number]: boolean } = {}
local treeFolder: Folder? = nil
type Falling = { parts: { BasePart }, t: number, base: { CFrame }, dir: Vector3, height: number, landed: boolean }
local falling: { Falling } = {}
-- stage 9b: Fx hears a tree start to fall (the creak) and land (leaves, dust, a thud)
WorldView.onTreeFall = nil :: ((position: Vector3) -> ())?
WorldView.onTreeLand = nil :: ((position: Vector3, height: number) -> ())?
local FALL = 0.8 -- seconds from upright to the ground: slow at first, fast at the end
local BOUNCE = 0.3 -- it bounces once on its crown
local GONE = 2.1 -- seconds until it has sunk away
local mineVisuals: { [number]: any } = {}
local buildToken = 0

local OAK = {
	Color3.fromRGB(70, 122, 58),
	Color3.fromRGB(80, 132, 62),
	Color3.fromRGB(62, 112, 54),
}
local FIR = {
	Color3.fromRGB(44, 92, 66),
	Color3.fromRGB(52, 100, 70),
}
local BIRCH = {
	Color3.fromRGB(132, 166, 74),
	Color3.fromRGB(146, 176, 82),
}
local AUTUMN = {
	Color3.fromRGB(204, 128, 52),
	Color3.fromRGB(214, 160, 60),
	Color3.fromRGB(184, 92, 46),
}
local BIRCH_AUTUMN = {
	Color3.fromRGB(226, 186, 72),
	Color3.fromRGB(214, 168, 58),
}
local BARK = Color3.fromRGB(96, 70, 48)
-- the desert canyon (stage 9m)
local ACACIA = {
	Color3.fromRGB(122, 140, 62),
	Color3.fromRGB(106, 128, 56),
	Color3.fromRGB(140, 148, 72),
}
local ACACIA_DRY = Color3.fromRGB(170, 156, 84)
local CYPRESS = {
	Color3.fromRGB(64, 92, 52),
	Color3.fromRGB(76, 102, 56),
}
local FROND = {
	Color3.fromRGB(84, 134, 54),
	Color3.fromRGB(98, 146, 60),
	Color3.fromRGB(110, 140, 58),
}
local PALM_BARK = Color3.fromRGB(150, 116, 80)
local ACACIA_BARK = Color3.fromRGB(88, 66, 50)

local function rand(i: number, salt: number): number
	-- Small deterministic hash -> [0, 1) for visual variety per cell.
	local x = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
end

-- Smooth noise on a coarse lattice: species and colours come in stands, not per cell.
local function noise(cx: number, cz: number, scale: number, salt: number): number
	local gx, gz = cx / scale, cz / scale
	local x0, z0 = math.floor(gx), math.floor(gz)
	local fx, fz = gx - x0, gz - z0
	fx, fz = fx * fx * (3 - 2 * fx), fz * fz * (3 - 2 * fz)
	local function at(x: number, z: number): number
		return rand(x * 157 + z * 311, salt)
	end
	local a, b = at(x0, z0), at(x0 + 1, z0)
	local c, d = at(x0, z0 + 1), at(x0 + 1, z0 + 1)
	local top = a + (b - a) * fx
	local bottom = c + (d - c) * fx
	return top + (bottom - top) * fz
end

local function newPart(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	for key, value in props do
		p[key] = value
	end
	return p
end

local function isTree(world, cx: number, cz: number): boolean
	if cx < 0 or cz < 0 or cx >= W or cz >= W then
		return true
	end
	return world.terrain[MapConfig.index(cx, cz)] == 1
end

local function isEdge(world, cx: number, cz: number): boolean
	return not (
		isTree(world, cx + 1, cz)
		and isTree(world, cx - 1, cz)
		and isTree(world, cx, cz + 1)
		and isTree(world, cx, cz - 1)
	)
end

-- The isthmus in late autumn: pines along the sea, many birches, oaks mostly turned.
local autumnMap = false
local winterMap = false -- the Frost Vale (stage 7u): crowns under snow
local SNOW = Color3.fromRGB(240, 244, 250)
local coastShape = nil -- WorldGen shape of the isthmus (coasts), nil on the valley
local canyonShape = nil -- WorldGen canyon (the oasis lake, the wadis), nil elsewhere

local function species(cx: number, cz: number, edge: boolean): string
	if canyonShape then
		local x, z = MapConfig.cellCenter(cx, cz)
		if WorldGen.lakeDepth(canyonShape.lake, x, z) > -22 or WorldGen.pathDistance(canyonShape.wadis, x, z) < 8 then
			return "Palm"
		end
		local fromWall = math.min(cx, cz, W - 1 - cx, W - 1 - cz)
		if (fromWall < 5 and noise(cx, cz, 6, 7) > 0.3) or noise(cx, cz, 12, 5) < 0.14 then
			return "Cypress"
		end
		return "Acacia"
	end
	if coastShape then
		local x, z = MapConfig.cellCenter(cx, cz)
		if WorldGen.shore(coastShape, x, z) < 34 or noise(cx, cz, 12, 5) < 0.22 then
			return "Fir"
		elseif noise(cx, cz, 7, 6) > (if edge then 0.5 else 0.7) then
			return "Birch"
		end
		return "Oak"
	end
	local fromWall = math.min(cx, cz, W - 1 - cx, W - 1 - cz)
	if fromWall < 4 or noise(cx, cz, 12, 5) < 0.36 then
		return "Fir"
	elseif edge and noise(cx, cz, 7, 6) > 0.66 then
		return "Birch"
	end
	return "Oak"
end

local function pick(list: { Color3 }, r: number): Color3
	return list[1 + math.floor(r * #list) % #list]
end

local function trunk(parent: Instance, x: number, z: number, height: number, width: number, color: Color3): Part
	return newPart({
		Name = "Trunk",
		Size = Vector3.new(width, height, width),
		CFrame = CFrame.new(x, height / 2, z),
		Color = color,
		Material = Enum.Material.Wood,
		Parent = parent,
	})
end

-- A smooth ellipsoid of leaves (a block shaped by a sphere mesh, so it can be stretched).
local function blob(parent: Instance, size: Vector3, cf: CFrame, color: Color3, shadow: boolean): Part
	local p = newPart({
		Name = "Crown",
		Size = size,
		CFrame = cf,
		Color = if winterMap then color:Lerp(SNOW, 0.55) else color,
		Material = if winterMap then Enum.Material.Snow else Enum.Material.Grass,
		CanCollide = false,
		CastShadow = shadow,
		Parent = parent,
	})
	local mesh = Instance.new("SpecialMesh")
	mesh.MeshType = Enum.MeshType.Sphere
	mesh.Parent = p
	return p
end

-- One tree; `y` lifts it onto hills outside the arena.
--   fir:   three stacked, narrowing ellipsoids - a dark tapering spire;
--   oak:   a broad, slightly flattened crown (edge oaks get a second lobe);
--   birch: a pale trunk with a light, tall and narrow crown.
local function makeTree(parent: Instance, i: number, x: number, z: number, kind: string, edge: boolean, y: number)
	local r1, r2, r3 = rand(i, 1), rand(i, 2), rand(i, 3)
	x += (r1 - 0.5) * 1.2
	z += (r2 - 0.5) * 1.2
	local parts = {}
	local cx, cz = MapConfig.cellOf(x, z)
	local turn = CFrame.Angles(0, r3 * math.pi * 2, 0)
	if kind == "Palm" then
		-- a date palm: a curved trunk of three leaning segments, a crown of drooping fronds
		local yaw = rand(i, 4) * math.pi * 2
		local lean = 0.12 + rand(i, 5) * 0.22
		local foot = Vector3.new(x, 0, z)
		local seg = 2.5 + r3 * 0.6
		for k = 1, 3 do
			local a = lean * (0.35 + 0.45 * k)
			local dir = Vector3.new(math.sin(a) * math.cos(yaw), math.cos(a), math.sin(a) * math.sin(yaw))
			local width = 1.05 - k * 0.12
			table.insert(
				parts,
				newPart({
					Name = "Trunk",
					Shape = Enum.PartType.Cylinder,
					Size = Vector3.new(seg + 0.3, width, width),
					CFrame = CFrame.lookAt(foot + dir * seg / 2, foot + dir * seg) * CFrame.Angles(0, math.rad(90), 0),
					Color = PALM_BARK,
					Material = Enum.Material.Wood,
					CastShadow = true,
					Parent = parent,
				})
			)
			foot += dir * seg
		end
		local heart = newPart({
			Name = "Dates",
			Shape = Enum.PartType.Ball,
			Size = Vector3.new(1.3, 1.3, 1.3),
			CFrame = CFrame.new(foot),
			Color = Color3.fromRGB(150, 96, 44),
			Material = Enum.Material.Grass,
			CanCollide = false,
			Parent = parent,
		})
		table.insert(parts, heart)
		local fronds = 6
		local length = 5.2 + r1 * 1.4
		for k = 1, fronds do
			local fy = (k + r2) / fronds * math.pi * 2
			local droop = -0.25 - rand(i * 7 + k, 6) * 0.35
			local frond = newPart({
				Name = "Frond",
				Size = Vector3.new(1.5, 0.3, length),
				CFrame = CFrame.new(foot)
					* CFrame.Angles(0, fy, 0)
					* CFrame.Angles(droop, 0, 0)
					* CFrame.new(0, 0.2, -length * 0.45),
				Color = pick(FROND, rand(i * 7 + k, 7)),
				Material = Enum.Material.Grass,
				CanCollide = false,
				CastShadow = true,
				Parent = parent,
			})
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = frond
			table.insert(parts, frond)
		end
	elseif kind == "Acacia" then
		-- an acacia: a flat umbrella crown on a thin, leaning, forked trunk
		local h = 3.6 + r3 * 1.0
		local s = 5.8 + r1 * 1.6
		local color = if noise(cx, cz, 9, 8) > 0.74 and r3 > 0.3 then ACACIA_DRY else pick(ACACIA, r2)
		table.insert(
			parts,
			blob(parent, Vector3.new(s, s * 0.3, s * 0.9), CFrame.new(x, h + s * 0.12, z) * turn, color, edge)
		)
		if edge then
			table.insert(parts, 1, trunk(parent, x, z, h + 0.3, 0.6, ACACIA_BARK))
			local lobe = s * 0.6
			table.insert(
				parts,
				blob(
					parent,
					Vector3.new(lobe, lobe * 0.3, lobe * 0.85),
					CFrame.new(x, h + s * 0.26, z) * turn * CFrame.new(s * 0.3, 0, s * 0.12),
					color,
					true
				)
			)
		end
	elseif kind == "Fir" or kind == "Cypress" then
		local cypress = kind == "Cypress"
		local h = 1.2 + r3 * 0.8
		local color = pick(if cypress then CYPRESS else FIR, r2)
		local w = if cypress then 3.4 + r1 * 0.8 else 4.8 + r1 * 1.0
		local tall = 1 + r3 * 0.25
		-- the lowest blob comes first: addTrunk measures the tree from parts[1]
		table.insert(
			parts,
			blob(parent, Vector3.new(w, 4.4 * tall, w), CFrame.new(x, h + 2.0 * tall, z) * turn, color, edge)
		)
		table.insert(
			parts,
			blob(
				parent,
				Vector3.new(w * 0.7, 4.0 * tall, w * 0.7),
				CFrame.new(x, h + 4.4 * tall, z) * turn,
				color,
				edge
			)
		)
		table.insert(
			parts,
			blob(
				parent,
				Vector3.new(w * 0.4, 3.6 * tall, w * 0.4),
				CFrame.new(x, h + 6.6 * tall, z) * turn,
				color,
				edge
			)
		)
		if edge then
			table.insert(parts, 1, trunk(parent, x, z, h + 1.2, 0.8, BARK))
		end
	elseif kind == "Birch" then
		local h = 3.0 + r3 * 1.2
		table.insert(parts, trunk(parent, x, z, h + 1.2, 0.55, Color3.fromRGB(214, 208, 192)))
		local s = 3.2 + r1 * 1.0
		table.insert(
			parts,
			blob(
				parent,
				Vector3.new(s, s * 1.5, s),
				CFrame.new(x, h + s * 0.6, z) * turn,
				if autumnMap and r1 > 0.3 then pick(BIRCH_AUTUMN, r2) else pick(BIRCH, r2),
				true
			)
		)
	else
		local h = 2.2 + r3 * 1.0
		local s = 5.2 + r1 * 1.4
		local autumn = if autumnMap
			then noise(cx, cz, 10, 8) > 0.38 or r3 > 0.8
			else noise(cx, cz, 10, 8) > 0.8 and r3 > 0.35
		local color = if autumn then pick(AUTUMN, r2) else pick(OAK, r2)
		table.insert(
			parts,
			blob(parent, Vector3.new(s, s * 0.82, s * 0.92), CFrame.new(x, h + s * 0.38, z) * turn, color, edge)
		)
		if edge then
			table.insert(parts, 1, trunk(parent, x, z, h + 0.6, 0.9, BARK))
			-- a second, smaller lobe breaks the perfect round silhouette at the forest edge
			local lobe = s * 0.62
			table.insert(
				parts,
				blob(
					parent,
					Vector3.new(lobe, lobe * 0.8, lobe),
					CFrame.new(x, h + s * 0.58, z) * turn * CFrame.new(s * 0.3, 0, 0),
					color,
					true
				)
			)
		end
	end
	if y ~= 0 then
		for _, p in parts do
			p.CFrame += Vector3.new(0, y, 0)
		end
	end
	return parts
end

local function addTrunk(i: number)
	local parts = treeParts[i]
	if not parts or treeTrunk[i] or not treeFolder then
		return
	end
	local top = parts[1]
	local foot = top.Position
	local t = trunk(treeFolder, foot.X, foot.Z, math.max(1.5, top.Position.Y - top.Size.Y * 0.3), 0.85, BARK)
	table.insert(parts, 1, t)
	treeTrunk[i] = true
end

-- Gold mine: rocky mound (terrain), a timber entrance at its foot facing the open side,
-- ore on its top and a cart on rails outside.
local function makeMine(parent: Instance, mine)
	local model = Instance.new("Model")
	model.Name = "Mine" .. mine.id
	model.Parent = parent
	local yaw = math.atan2(mine.x, mine.z) -- the entrance (local -Z) looks towards the center
	local base = CFrame.new(mine.x, 0, mine.z) * CFrame.Angles(0, yaw, 0)
	local timber = Color3.fromRGB(110, 78, 50)
	local function part(name, size, offset, color, material, shape)
		return newPart({
			Name = name,
			Size = size,
			CFrame = base * offset,
			Color = color,
			Material = material,
			Shape = shape or Enum.PartType.Block,
			CanCollide = false,
			Parent = model,
		})
	end
	-- Everything stays on the mine's own 3x3 cells: a storehouse may be built right next
	-- to it. The timber mouth is set into the mound's face, standing on the ground in front.
	local function onGround(lx: number, lz: number): number
		local p = base * CFrame.new(lx, 0, lz)
		return GroundHeight.at(p.X, p.Z)
	end
	local half = (mine.size or 3) * MapConfig.cellSize / 2
	local gz = -(half - 0.8)
	local floor = math.min(onGround(0, -(half + 0.6)), onGround(0, gz))
	-- tunnel mouth set into the slope, a timber frame with a lintel and a little roof
	part(
		"Opening",
		Vector3.new(4.2, 4.4, 1.6),
		CFrame.new(0, floor + 2.2, gz + 0.7),
		Color3.fromRGB(24, 20, 18),
		Enum.Material.Slate
	)
	part("PostL", Vector3.new(0.8, 5.6, 0.8), CFrame.new(-2.6, floor + 2.8, gz), timber, Enum.Material.Wood)
	part("PostR", Vector3.new(0.8, 5.6, 0.8), CFrame.new(2.6, floor + 2.8, gz), timber, Enum.Material.Wood)
	part("Beam", Vector3.new(6.6, 0.8, 1), CFrame.new(0, floor + 5.8, gz), timber, Enum.Material.Wood)
	part(
		"Roof",
		Vector3.new(7.2, 0.35, 3),
		CFrame.new(0, floor + 6.5, gz + 0.7) * CFrame.Angles(-0.25, 0, 0),
		Color3.fromRGB(92, 64, 40),
		Enum.Material.WoodPlanks
	)
	for _, side in { -1, 1 } do
		part(
			"Brace",
			Vector3.new(0.4, 0.4, 2.6),
			CFrame.new(side * 2.6, floor + 4.6, gz + 0.9) * CFrame.Angles(-0.7, 0, 0),
			timber,
			Enum.Material.Wood
		)
	end
	-- a gold-painted sign on the lintel and a lantern under it: a mine reads from afar
	part(
		"Sign",
		Vector3.new(3, 1, 0.2),
		CFrame.new(0, floor + 5.8, gz - 0.6),
		Color3.fromRGB(70, 48, 30),
		Enum.Material.WoodPlanks
	)
	part(
		"SignGold",
		Vector3.new(1.6, 0.45, 0.1),
		CFrame.new(0, floor + 5.8, gz - 0.75),
		Color3.fromRGB(240, 196, 70),
		Enum.Material.Foil
	)
	part(
		"LanternHook",
		Vector3.new(0.15, 0.8, 0.15),
		CFrame.new(1.9, floor + 5.1, gz - 0.5),
		Color3.fromRGB(60, 56, 52),
		Enum.Material.Metal
	)
	local lantern = part(
		"Lantern",
		Vector3.new(0.6, 0.8, 0.6),
		CFrame.new(1.9, floor + 4.4, gz - 0.5),
		Color3.fromRGB(255, 196, 100),
		Enum.Material.Neon
	)
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 180, 90)
	glow.Range = 10
	glow.Brightness = 1.2
	glow.Parent = lantern
	-- a stub of rails out of the mouth; the cart waits beside it on the mound's corner
	part(
		"Rails",
		Vector3.new(1.8, 0.15, 1.6),
		CFrame.new(0, floor + 0.1, gz - 0.2),
		Color3.fromRGB(90, 84, 78),
		Enum.Material.Metal
	)
	for k = 0, 1 do
		part(
			"Sleeper",
			Vector3.new(2.4, 0.18, 0.4),
			CFrame.new(0, floor + 0.06, gz - 0.1 - k * 0.7),
			timber,
			Enum.Material.Wood
		)
	end
	local cartX, cartZ = half - 1.6, gz + 1.6
	local cartY = onGround(cartX, cartZ)
	part(
		"Cart",
		Vector3.new(2, 1.2, 2.4),
		CFrame.new(cartX, cartY + 0.9, cartZ) * CFrame.Angles(0, 0.3, 0),
		timber,
		Enum.Material.WoodPlanks
	)
	local nuggets = {}
	table.insert(
		nuggets,
		part(
			"CartGold",
			Vector3.new(1.6, 0.6, 2),
			CFrame.new(cartX, cartY + 1.7, cartZ) * CFrame.Angles(0, 0.3, 0),
			Color3.fromRGB(240, 196, 70),
			Enum.Material.Foil
		)
	)
	-- ore crops out of the mound's top
	for k = 1, 8 do
		local a = k * 0.78 + 0.4
		local s = 1.5 + rand(mine.id + k, 4) * 1.1
		local r = if k % 2 == 0 then 1.4 else 3.2
		local lx, lz = math.cos(a) * r, 1 + math.sin(a) * r * 0.85
		table.insert(
			nuggets,
			part(
				"Gold",
				Vector3.new(s, s * 0.7, s),
				CFrame.new(lx, onGround(lx, lz) + s * 0.2, lz) * CFrame.Angles(a, a * 0.5, 0),
				Color3.fromRGB(246, 200, 64),
				Enum.Material.Foil
			)
		)
	end
	local anchor = newPart({
		Name = "Anchor",
		Size = Vector3.new(0.2, 0.2, 0.2),
		CFrame = CFrame.new(mine.x, GroundHeight.peak(mine.x, mine.z, 4) + 8, mine.z),
		Transparency = 1,
		CanCollide = false,
		Parent = model,
	})
	local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
		Name = "MineLabel",
		Adornee = anchor,
		Size = UDim2.fromOffset(70, 20),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 260,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}))
	local label = Ui.label({
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 0.35,
		BackgroundColor3 = Color3.fromRGB(40, 34, 20),
		FontFace = Ui.fontBold,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(255, 220, 120),
		Parent = billboard,
	})
	Ui.corner(6).Parent = label
	mineVisuals[mine.id] = { nuggets = nuggets, label = label, billboard = billboard, last = -1 }
end

-- Invisible walls over water and rock, merged into runs along each row.
local function buildWalls(parent: Instance, world)
	local walls = Instance.new("Folder")
	walls.Name = "Walls"
	walls.Parent = parent
	for cz = 0, W - 1 do
		local start = nil
		for cx = 0, W do
			local t = if cx < W then world.terrain[MapConfig.index(cx, cz)] else 0
			local blocked = t == 2 or t == 3
			if blocked and not start then
				start = cx
			elseif not blocked and start then
				local x0 = -HALF + start * CELL
				local x1 = -HALF + cx * CELL
				local _, z = MapConfig.cellCenter(0, cz)
				newPart({
					Name = "Wall",
					Size = Vector3.new(x1 - x0, 8, CELL),
					CFrame = CFrame.new((x0 + x1) / 2, 4, z),
					Transparency = 1,
					Parent = walls,
				})
				start = nil
			end
		end
	end
end

-- Trees on the hills outside the arena wall, standing on the terrain.
local function buildSkirt(parent: Instance)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { Workspace.Terrain }
	local lobby = MapConfig.lobby
	local made = 0
	local desert = canyonShape ~= nil
	for k = 0, if desert then 99 else 259 do
		local a = rand(k, 51) * math.pi * 2
		local dx, dz = math.cos(a), math.sin(a)
		local square = 1 / math.max(math.abs(dx), math.abs(dz))
		local dist = HALF + 8 + rand(k, 52) * 70
		local x, z = dx * square * dist, dz * square * dist
		if not (math.abs(x - lobby.x) < 80 and math.abs(z - lobby.z) < 70) then
			local hit = Workspace:Raycast(Vector3.new(x, 200, z), Vector3.new(0, -260, 0), params)
			local y = if hit then hit.Position.Y else 0
			if desert then
				-- acacias and a cypress here and there on the rim and the sand beyond it
				if not hit or hit.Material == Enum.Material.Sand then
					makeTree(parent, 100000 + k, x, z, if rand(k, 53) < 0.75 then "Acacia" else "Cypress", true, y)
					made += 1
				end
			elseif not hit or hit.Material == Enum.Material.Grass or hit.Material == Enum.Material.LeafyGrass then
				makeTree(parent, 100000 + k, x, z, if rand(k, 53) < 0.6 then "Fir" else "Oak", true, y)
				made += 1
			end
		end
	end
	return made
end

local function clear()
	buildToken += 1
	if folder then
		folder:Destroy()
	end
	for _, visual in mineVisuals do
		visual.billboard:Destroy()
	end
	mineVisuals = {}
	treeParts = {}
	treeTrunk = {}
	treeFolder = nil
	falling = {}
	folder = nil
end

function WorldView.rebuild(world)
	clear()
	currentWorld = world
	local layout = WorldGen.layout(world.seed)
	coastShape = layout.shape
	canyonShape = layout.canyon
	autumnMap = layout.kind == "isthmus"
	winterMap = MapConfig.current.winter == true
	TerrainView.build(world)
	GroundHeight.reset()
	local root = Instance.new("Folder")
	root.Name = "FB_World"
	root.Parent = Workspace
	folder = root
	local token = buildToken
	for _, mine in world.mines do
		makeMine(root, mine)
	end
	buildWalls(root, world)
	local trees = Instance.new("Folder")
	trees.Name = "Trees"
	trees.Parent = root
	treeFolder = trees
	task.spawn(function()
		local made = 0
		for i = 1, W * W do
			if token ~= buildToken then
				return
			end
			if world.terrain[i] == 1 and not treeParts[i] then
				local cx, cz = MapConfig.cellOfIndex(i)
				local x, z = MapConfig.cellCenter(cx, cz)
				local edge = isEdge(world, cx, cz)
				local kind = species(cx, cz, edge)
				treeParts[i] = makeTree(trees, i, x, z, kind, edge, 0)
				treeTrunk[i] = edge or kind == "Palm"
				made += 1
				if made % 400 == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end
		if token ~= buildToken then
			return
		end
		local skirt = Instance.new("Folder")
		skirt.Name = "Skirt"
		skirt.Parent = root
		buildSkirt(skirt)
		DecorView.build(root, world, function()
			return token == buildToken
		end)
	end)
end

function WorldView.cutTrees(cells: { number })
	for _, i in cells do
		local parts = treeParts[i]
		if parts then
			treeParts[i] = nil
			local base = {}
			for k, part in parts do
				base[k] = part.CFrame
			end
			local dir = Vector3.new(rand(i, 9) - 0.5, 0, rand(i, 10) - 0.5)
			if dir.Magnitude < 0.05 then
				dir = Vector3.new(1, 0, 0)
			end
			local low, high = math.huge, 0
			for _, cf in base do
				low = math.min(low, cf.Position.Y)
				high = math.max(high, cf.Position.Y) -- it turns about its foot at height 0
			end
			table.insert(
				falling,
				{ parts = parts, t = 0, base = base, dir = dir.Unit, height = math.max(high, 4), landed = false }
			)
			if WorldView.onTreeFall then
				WorldView.onTreeFall(Vector3.new(base[1].Position.X, low, base[1].Position.Z))
			end
		end
		-- Neighbours become edge trees: give them a trunk.
		if currentWorld then
			local cx, cz = MapConfig.cellOfIndex(i)
			for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
				local nx, nz = cx + d[1], cz + d[2]
				if MapConfig.inGrid(nx, nz) then
					addTrunk(MapConfig.index(nx, nz))
				end
			end
		end
	end
end

function WorldView.update(dt: number)
	if folder then
		DecorView.update()
	end
	for k = #falling, 1, -1 do
		local f = falling[k]
		f.t += dt
		if f.t > GONE then
			for _, part in f.parts do
				part:Destroy()
			end
			table.remove(falling, k)
		else
			-- stage 9b: it leans slowly, then falls faster and faster (as a real trunk does),
			-- bounces once on its crown, lies a moment and sinks away
			local angle
			if f.t < FALL then
				local u = f.t / FALL
				angle = math.rad(86) * u * u
			else
				local u = math.min(1, (f.t - FALL) / BOUNCE)
				angle = math.rad(86) - math.rad(7) * math.sin(u * math.pi) * (1 - u * 0.4)
				if not f.landed then
					f.landed = true
					if WorldView.onTreeLand then
						local foot = f.base[1].Position
						local at = Vector3.new(foot.X, 0, foot.Z) + f.dir * f.height * 0.65
						WorldView.onTreeLand(at, f.height)
					end
				end
			end
			local sink = math.max(0, f.t - (GONE - 0.7)) * 8
			local axis = Vector3.new(f.dir.Z, 0, -f.dir.X)
			local rot = CFrame.fromAxisAngle(axis, angle)
			local foot = Vector3.new(f.base[1].Position.X, 0, f.base[1].Position.Z)
			for i, part in f.parts do
				local rel = f.base[i].Position - foot
				part.CFrame = CFrame.new(foot + rot * rel - Vector3.new(0, sink, 0)) * rot * f.base[i].Rotation
			end
		end
	end
	for id, visual in mineVisuals do
		local gold = MatchStore.mineGold(id)
		if gold and gold ~= visual.last then
			visual.last = gold
			visual.label.Text = "⛏ " .. math.max(0, gold)
			for _, nugget in visual.nuggets do
				nugget.Transparency = if gold > 0 then 0 else 1
			end
		end
		visual.billboard.Enabled = MatchStore.state ~= nil
	end
end

function WorldView.start()
	task.defer(TerrainView.prepare)
	MatchStore.worldChanged:connect(WorldView.rebuild)
	MatchStore.treesCut:connect(WorldView.cutTrees)
end

return WorldView
