--!nonstrict
-- Draws the generated terrain of the current match: forests (one tree per cell), rocks,
-- ponds and gold mines with their remaining gold. The world comes from the match seed
-- (Shared/Sim/WorldGen), so nothing of it travels over the network; cut trees arrive as
-- events and fall over here. Trees are created over several frames to avoid a hitch.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local DecorView = require(script.Parent.DecorView)

local WorldView = {}

local CELL = MapConfig.cellSize
local folder: Folder? = nil
local treeParts: { [number]: { BasePart } } = {}
local falling: { { parts: { BasePart }, t: number, base: { CFrame }, dir: Vector3 } } = {}
local mineVisuals: { [number]: any } = {}
local buildToken = 0

local LEAVES = {
	Color3.fromRGB(62, 124, 64),
	Color3.fromRGB(74, 140, 70),
	Color3.fromRGB(52, 110, 58),
	Color3.fromRGB(88, 150, 78),
}

local function rand(i: number, salt: number): number
	-- Small deterministic hash -> [0, 1) for visual variety per cell.
	local x = math.sin(i * 12.9898 + salt * 78.233) * 43758.5453
	return x - math.floor(x)
end

local function newPart(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanQuery = false
	p.CanTouch = false
	for key, value in props do
		p[key] = value
	end
	return p
end

local BIRCH_LEAVES = {
	Color3.fromRGB(132, 176, 78),
	Color3.fromRGB(150, 186, 88),
}
local PINE = {
	Color3.fromRGB(42, 94, 62),
	Color3.fromRGB(50, 104, 70),
	Color3.fromRGB(36, 84, 56),
}
local AUTUMN = {
	Color3.fromRGB(210, 132, 54),
	Color3.fromRGB(196, 92, 48),
	Color3.fromRGB(226, 176, 64),
}

-- Species come in stands: the same kind over a few neighbouring cells.
local function species(cx: number, cz: number): string
	local region = (cx // 6) * 131 + (cz // 6)
	local r = rand(region, 4)
	if r < 0.32 then
		return "Pine"
	elseif r < 0.44 then
		return "Birch"
	end
	return "Oak"
end

local function makePine(parent: Instance, i: number, x: number, z: number): { BasePart }
	local r1, r2, r3 = rand(i, 1), rand(i, 2), rand(i, 3)
	local ox, oz = (r1 - 0.5) * 1.4, (r2 - 0.5) * 1.4
	local trunkH = 1.8 + r3
	local trunk = newPart({
		Name = "Trunk",
		Size = Vector3.new(0.8, trunkH, 0.8),
		CFrame = CFrame.new(x + ox, trunkH / 2, z + oz),
		Color = Color3.fromRGB(92, 64, 42),
		Material = Enum.Material.Wood,
		CastShadow = false,
		Parent = parent,
	})
	local parts = { trunk }
	local width = 4.6 + r1 * 1.4
	local y = trunkH
	local color = PINE[1 + math.floor(r2 * #PINE) % #PINE]
	for k = 0, 1 do
		local w = width * (1 - k * 0.42)
		local h = 2.8 - k * 0.4 + r3 * 0.8
		table.insert(
			parts,
			newPart({
				Name = "Tier",
				Size = Vector3.new(w, h, w),
				CFrame = CFrame.new(x + ox, y + h / 2, z + oz) * CFrame.Angles(0, math.rad(45 * k + r1 * 30), 0),
				Color = color,
				Material = Enum.Material.Grass,
				CanCollide = false,
				Parent = parent,
			})
		)
		y += h * 0.8
	end
	return parts
end

local function makeBirch(parent: Instance, i: number, x: number, z: number): { BasePart }
	local r1, r2, r3 = rand(i, 1), rand(i, 2), rand(i, 3)
	local ox, oz = (r1 - 0.5) * 1.4, (r2 - 0.5) * 1.4
	local height = 3.4 + r3 * 1.6
	local trunk = newPart({
		Name = "Trunk",
		Size = Vector3.new(0.6, height, 0.6),
		CFrame = CFrame.new(x + ox, height / 2, z + oz),
		Color = Color3.fromRGB(226, 222, 210),
		Material = Enum.Material.SmoothPlastic,
		CastShadow = false,
		Parent = parent,
	})
	local s = 3.4 + r1 * 1.6
	local crown = newPart({
		Name = "Crown",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(s, s * 1.4, s),
		CFrame = CFrame.new(x + ox, height + s * 0.45, z + oz),
		Color = BIRCH_LEAVES[1 + math.floor(r2 * #BIRCH_LEAVES) % #BIRCH_LEAVES],
		Material = Enum.Material.Grass,
		CanCollide = false,
		Parent = parent,
	})
	return { trunk, crown }
end

local function makeTree(parent: Instance, i: number, x: number, z: number): { BasePart }
	local cx, cz = MapConfig.cellOfIndex(i)
	local kind = species(cx, cz)
	if kind == "Pine" then
		return makePine(parent, i, x, z)
	elseif kind == "Birch" then
		return makeBirch(parent, i, x, z)
	end
	local r1, r2, r3 = rand(i, 1), rand(i, 2), rand(i, 3)
	local ox, oz = (r1 - 0.5) * 1.4, (r2 - 0.5) * 1.4
	local height = 2.6 + r3 * 1.4
	local trunk = newPart({
		Name = "Trunk",
		Size = Vector3.new(0.9, height, 0.9),
		CFrame = CFrame.new(x + ox, height / 2, z + oz),
		Color = Color3.fromRGB(104, 74, 48),
		Material = Enum.Material.Wood,
		CastShadow = false,
		Parent = parent,
	})
	local crownSize = 4.6 + r1 * 2.2
	local crown = newPart({
		Name = "Crown",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(crownSize, crownSize * (1.05 + r2 * 0.35), crownSize),
		CFrame = CFrame.new(x + ox, height + crownSize * 0.42, z + oz),
		Color = if rand(i, 8) > 0.93
			then AUTUMN[1 + math.floor(r2 * #AUTUMN) % #AUTUMN]
			else LEAVES[1 + math.floor(r3 * #LEAVES) % #LEAVES],
		Material = Enum.Material.Grass,
		CanCollide = false,
		Parent = parent,
	})
	return { trunk, crown }
end

local function makeMine(parent: Instance, mine)
	local model = Instance.new("Model")
	model.Name = "Mine" .. mine.id
	model.Parent = parent
	local span = mine.size * CELL
	newPart({
		Name = "Rock",
		Size = Vector3.new(span - 1, 5, span - 1),
		CFrame = CFrame.new(mine.x, 2.5, mine.z) * CFrame.Angles(0, math.rad(12), 0),
		Color = Color3.fromRGB(118, 110, 104),
		Material = Enum.Material.Slate,
		Parent = model,
	})
	local nuggets = {}
	for k = 1, 4 do
		local angle = k * 1.7
		local nugget = newPart({
			Name = "Gold",
			Size = Vector3.new(2.2, 1.6, 2.2),
			CFrame = CFrame.new(mine.x + math.cos(angle) * 3, 5.4, mine.z + math.sin(angle) * 3)
				* CFrame.Angles(angle, angle * 0.5, 0),
			Color = Color3.fromRGB(246, 200, 64),
			Material = Enum.Material.Foil,
			CanCollide = false,
			Parent = model,
		})
		table.insert(nuggets, nugget)
	end
	local anchor = newPart({
		Name = "Anchor",
		Size = Vector3.new(0.2, 0.2, 0.2),
		CFrame = CFrame.new(mine.x, 9, mine.z),
		Transparency = 1,
		CanCollide = false,
		Parent = model,
	})
	local billboard = Ui.make("BillboardGui", {
		Name = "MineLabel",
		Adornee = anchor,
		Size = UDim2.fromOffset(70, 20),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 260,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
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
	falling = {}
	folder = nil
end

function WorldView.rebuild(world)
	clear()
	local root = Instance.new("Folder")
	root.Name = "FB_World"
	root.Parent = Workspace
	folder = root
	local token = buildToken
	for _, mine in world.mines do
		makeMine(root, mine)
	end
	-- Rocks and water are few: build at once. Trees in batches.
	local trees = Instance.new("Folder")
	trees.Name = "Trees"
	trees.Parent = root
	local n = world.w * world.w
	for i = 1, n do
		local t = world.terrain[i]
		if t == 2 or t == 3 then
			local cx, cz = MapConfig.cellOfIndex(i)
			local x, z = MapConfig.cellCenter(cx, cz)
			if t == 2 then
				local h = 3 + rand(i, 5) * 5
				newPart({
					Name = "Rock",
					Size = Vector3.new(CELL + 0.6, h, CELL + 0.6),
					CFrame = CFrame.new(x, h / 2 - 0.5, z) * CFrame.Angles(0, rand(i, 6) * 0.6, 0),
					Color = Color3.fromRGB(128 + rand(i, 7) * 20, 124, 118),
					Material = Enum.Material.Slate,
					Parent = root,
				})
			else
				newPart({
					Name = "Water",
					Size = Vector3.new(CELL, 0.3, CELL),
					CFrame = CFrame.new(x, 0.12, z),
					Color = Color3.fromRGB(64, 130, 190),
					Material = Enum.Material.Glass,
					Transparency = 0.15,
					CanCollide = false,
					CastShadow = false,
					Parent = root,
				})
				newPart({
					Name = "WaterWall",
					Size = Vector3.new(CELL, 6, CELL),
					CFrame = CFrame.new(x, 3, z),
					Transparency = 1,
					CastShadow = false,
					Parent = root,
				})
			end
		end
	end
	task.spawn(function()
		local made = 0
		for i = 1, n do
			if token ~= buildToken then
				return
			end
			if world.terrain[i] == 1 and not treeParts[i] then
				local cx, cz = MapConfig.cellOfIndex(i)
				local x, z = MapConfig.cellCenter(cx, cz)
				treeParts[i] = makeTree(trees, i, x, z)
				made += 1
				if made % 350 == 0 then
					RunService.Heartbeat:Wait()
				end
			end
		end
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
			table.insert(falling, { parts = parts, t = 0, base = base, dir = dir.Unit })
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
		if f.t > 1.2 then
			for _, part in f.parts do
				part:Destroy()
			end
			table.remove(falling, k)
		else
			-- Tip over around the trunk's foot, then sink.
			local angle = math.min(f.t / 0.6, 1) * math.rad(85)
			local sink = math.max(0, f.t - 0.7) * 6
			local axis = Vector3.new(f.dir.Z, 0, -f.dir.X)
			for i, part in f.parts do
				local foot = Vector3.new(f.base[1].Position.X, 0, f.base[1].Position.Z)
				local rel = f.base[i].Position - foot
				local rot = CFrame.fromAxisAngle(axis, angle)
				part.CFrame = CFrame.new(foot + rot * rel - Vector3.new(0, sink, 0)) * rot
			end
		end
	end
	for id, visual in mineVisuals do
		local gold = MatchStore.mineGold(id)
		if gold and gold ~= visual.last then
			visual.last = gold
			visual.label.Text = if gold > 0 then "⛏ " .. gold else "⛏ 0"
			for _, nugget in visual.nuggets do
				nugget.Transparency = if gold > 0 then 0 else 1
			end
		end
		visual.billboard.Enabled = MatchStore.state ~= nil
	end
end

function WorldView.start()
	MatchStore.worldChanged:connect(WorldView.rebuild)
	MatchStore.treesCut:connect(WorldView.cutTrees)
end

return WorldView
