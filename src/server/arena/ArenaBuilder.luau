--!nonstrict
-- Builds the fixed part of the arena with simple parts: a safety ground plate (the
-- clients cover it with terrain), beacons, the center crystal, invisible boundary walls
-- and the lobby platform. Forests, rocks, ponds, mines and all
-- buildings change every match: the clients draw them from the match seed (WorldView,
-- BuildingView), so the server builds them never.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared.MapConfig)
local Events = require(Shared.Events)

local ArenaBuilder = {}

local COLORS = {
	grass = Color3.fromRGB(120, 168, 92),
	grassDark = Color3.fromRGB(98, 146, 76),
	road = Color3.fromRGB(206, 182, 136),
	plaza = Color3.fromRGB(190, 176, 150),
	stone = Color3.fromRGB(150, 146, 140),
	stoneDark = Color3.fromRGB(110, 106, 102),
	wood = Color3.fromRGB(122, 86, 56),
	leaves = Color3.fromRGB(70, 130, 70),
	cloth = Color3.fromRGB(225, 220, 205),
	crystal = Color3.fromRGB(120, 230, 255),
	lobby = Color3.fromRGB(170, 160, 140),
}

local function part(props: { [string]: any }): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CastShadow = true
	for key, value in props do
		if key ~= "Parent" then
			p[key] = value
		end
	end
	p.Parent = props.Parent
	return p
end

local FLAT = CFrame.Angles(0, 0, math.rad(90)) -- turns a Cylinder (axis X) into a flat disc

local function disc(
	parent: Instance,
	name: string,
	x: number,
	y: number,
	z: number,
	radius: number,
	height: number,
	color: Color3,
	material: Enum.Material?
)
	return part({
		Name = name,
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, radius * 2, radius * 2),
		CFrame = CFrame.new(x, y, z) * FLAT,
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Parent = parent,
	})
end

local function buildGround(arena: Folder)
	local size = MapConfig.arenaSize + 40
	part({
		Name = "Ground",
		Size = Vector3.new(size, 4, size),
		CFrame = CFrame.new(0, -2, 0),
		Color = COLORS.grass,
		Material = Enum.Material.Grass,
		Parent = arena,
	})
end

local function buildBeacon(arena: Folder, node)
	local beacon = Instance.new("Model")
	beacon.Name = node.id
	beacon:SetAttribute("NodeId", node.id)
	beacon.Parent = arena:FindFirstChild("Beacons")
	local isCenter = node.kind == "Center"

	disc(beacon, "Plaza", node.x, 0.09, node.z, node.radius + 2, 0.25, COLORS.plaza, Enum.Material.Cobblestone)
	if isCenter then
		-- Crystal on a low stone base. Passable around it: units have no collisions anyway.
		disc(beacon, "Base", node.x, 0.8, node.z, 5, 1.6, COLORS.stoneDark, Enum.Material.Slate).CanCollide = true
		part({
			Name = "Crystal",
			Size = Vector3.new(4, 4, 4),
			CFrame = CFrame.new(node.x, 7, node.z) * CFrame.Angles(math.rad(45), 0, math.rad(45)),
			Color = COLORS.crystal,
			Material = Enum.Material.Neon,
			Transparency = 0.15,
			CanCollide = false,
			Parent = beacon,
		})
		local light = Instance.new("PointLight")
		light.Color = COLORS.crystal
		light.Range = 24
		light.Brightness = 2
		light.Parent = beacon:FindFirstChild("Crystal")
	else
		-- A watch-fire monument: stepped stone base, banded column, capital and a burning bowl.
		local x, z = node.x, node.z
		local function stone(name, size, y, color, shadow)
			return part({
				Name = name,
				Size = size,
				CFrame = CFrame.new(x, y, z),
				Color = color,
				Material = Enum.Material.Slate,
				CastShadow = shadow ~= false,
				Parent = beacon,
			})
		end
		disc(beacon, "Ring", x, 0.2, z, 7.5, 0.3, COLORS.stoneDark, Enum.Material.Cobblestone)
		stone("Step", Vector3.new(7, 0.8, 7), 0.4, COLORS.stoneDark)
		stone("Plinth", Vector3.new(5, 1, 5), 1.3, COLORS.stone)
		stone("Pillar", Vector3.new(3, 7, 3), 5.3, COLORS.stone)
		stone("BandLow", Vector3.new(3.5, 0.5, 3.5), 2.4, COLORS.stoneDark, false)
		stone("BandHigh", Vector3.new(3.5, 0.5, 3.5), 7.4, COLORS.stoneDark, false)
		stone("Capital", Vector3.new(4.2, 0.8, 4.2), 9.2, COLORS.stoneDark)
		local bowl = stone("Brazier", Vector3.new(4.6, 0.9, 4.6), 10.05, Color3.fromRGB(70, 62, 56))
		bowl.Material = Enum.Material.Metal
		for i = 0, 3 do
			local a = i * math.pi / 2 + math.pi / 4
			part({
				Name = "Lip",
				Size = Vector3.new(0.5, 0.8, 2.6),
				CFrame = CFrame.new(x + math.cos(a) * 2.3, 10.7, z + math.sin(a) * 2.3) * CFrame.Angles(0, -a, 0),
				Color = Color3.fromRGB(70, 62, 56),
				Material = Enum.Material.Metal,
				CanCollide = false,
				CastShadow = false,
				Parent = beacon,
			})
		end
		local flame = part({
			Name = "Flame",
			Size = Vector3.new(2.2, 1.8, 2.2),
			CFrame = CFrame.new(x, 11.3, z) * CFrame.Angles(0, math.rad(45), 0),
			Color = Color3.fromRGB(255, 160, 60),
			Material = Enum.Material.Neon,
			Transparency = 0.2,
			CanCollide = false,
			CastShadow = false,
			Parent = beacon,
		})
		part({
			Name = "FlameCore",
			Size = Vector3.new(1.2, 1.6, 1.2),
			CFrame = CFrame.new(x, 12.1, z),
			Color = Color3.fromRGB(255, 225, 120),
			Material = Enum.Material.Neon,
			CanCollide = false,
			CastShadow = false,
			Parent = beacon,
		})
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 170, 80)
		light.Range = 18
		light.Brightness = 1.5
		light.Parent = flame
		-- a few fallen stones round the foot, set by the node id so every server agrees
		local seed = #node.id * 7 + math.floor(math.abs(x) + math.abs(z))
		for i, deg in { 75, 130, 235, 300 } do -- clear of the flag (east) and the tower (west)
			local a = math.rad(deg + (seed + i) % 5 * 4)
			local r = 5.8 + ((seed + i) % 3) * 0.4
			local sz = 0.9 + ((seed + i * 3) % 4) * 0.2
			part({
				Name = "Rubble",
				Size = Vector3.new(sz * 1.3, sz * 0.7, sz),
				CFrame = CFrame.new(x + math.cos(a) * r, sz * 0.3, z + math.sin(a) * r)
					* CFrame.Angles(0, a * 1.7, math.rad(8)),
				Color = if i % 2 == 0 then COLORS.stone else COLORS.stoneDark,
				Material = Enum.Material.Slate,
				CanCollide = false,
				CastShadow = false,
				Parent = beacon,
			})
		end
	end
	-- Flag recoloured by the client by owner.
	local poleHeight = if isCenter then 14 else 16
	part({
		Name = "FlagPole",
		Size = Vector3.new(0.5, poleHeight, 0.5),
		CFrame = CFrame.new(node.x + (if isCenter then 6 else 4.4), poleHeight / 2, node.z),
		Color = COLORS.wood,
		Material = Enum.Material.Wood,
		Parent = beacon,
	})
	part({
		Name = "Flag",
		Size = Vector3.new(0.25, 3, 5),
		CFrame = CFrame.new(node.x + (if isCenter then 6 else 4.4), poleHeight - 1.6, node.z + 2.6),
		Color = COLORS.cloth,
		Material = Enum.Material.Fabric,
		CanCollide = false,
		Parent = beacon,
	})
end

local function buildAnchors(arena: Folder)
	local anchors = Instance.new("Folder")
	anchors.Name = "Anchors"
	anchors.Parent = arena
	for _, node in MapConfig.nodes do
		part({
			Name = node.id,
			Size = Vector3.new(1, 1, 1),
			CFrame = CFrame.new(node.x, 13, node.z),
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Parent = anchors,
		})
	end
end

local function buildBoundary(arena: Folder)
	local boundary = Instance.new("Folder")
	boundary.Name = "Boundary"
	boundary.Parent = arena
	local h = MapConfig.halfSize
	local sides = {
		{ Vector3.new(0, 0, -h), Vector3.new(MapConfig.arenaSize + 4, 0, 2) },
		{ Vector3.new(0, 0, h), Vector3.new(MapConfig.arenaSize + 4, 0, 2) },
		{ Vector3.new(-h, 0, 0), Vector3.new(2, 0, MapConfig.arenaSize + 4) },
		{ Vector3.new(h, 0, 0), Vector3.new(2, 0, MapConfig.arenaSize + 4) },
	}
	for i, entry in sides do
		local pos, size = entry[1], entry[2]
		part({
			Name = "Wall" .. i,
			Size = Vector3.new(size.X, 40, size.Z),
			CFrame = CFrame.new(pos + Vector3.new(0, 20, 0)),
			Transparency = 1,
			CanQuery = false,
			CastShadow = false,
			Parent = boundary,
		})
	end
end

local function buildLobby(): SpawnLocation
	local lobby = Instance.new("Folder")
	lobby.Name = "Lobby"
	lobby.Parent = Workspace
	local center = Vector3.new(MapConfig.lobby.x, 0, MapConfig.lobby.z)
	part({
		Name = "Platform",
		Size = Vector3.new(70, 4, 50),
		CFrame = CFrame.new(center + Vector3.new(0, -2, 0)),
		Color = COLORS.lobby,
		Material = Enum.Material.Cobblestone,
		Parent = lobby,
	})
	for i, offset in { Vector3.new(0, 0, 25), Vector3.new(0, 0, -25), Vector3.new(35, 0, 0), Vector3.new(-35, 0, 0) } do
		local size = if offset.X == 0 then Vector3.new(70, 30, 1) else Vector3.new(1, 30, 50)
		part({
			Name = "Wall" .. i,
			Size = size,
			CFrame = CFrame.new(center + offset + Vector3.new(0, 15, 0)),
			Transparency = 1,
			Parent = lobby,
		})
	end
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Size = Vector3.new(8, 1, 8)
	spawn.CFrame = CFrame.new(center + Vector3.new(0, 0.5, 0))
	spawn.Color = Color3.fromRGB(220, 200, 150)
	spawn.Material = Enum.Material.Slate
	spawn.Parent = lobby
	return spawn
end

-- Winter decoration of the lobby platform while the winter event runs (stage 7r): a fir tree
-- with lights in a corner and snow on the stones. Checked every minute (servers live long).
local function buildWinterDecor(lobby: Instance, center: Vector3): Folder
	local decor = Instance.new("Folder")
	decor.Name = "WinterDecor"
	part({
		Name = "Snow",
		Size = Vector3.new(68, 0.2, 48),
		CFrame = CFrame.new(center + Vector3.new(0, 0.1, 0)),
		Color = Color3.fromRGB(240, 245, 255),
		Material = Enum.Material.Snow,
		CanCollide = false,
		CastShadow = false,
		Parent = decor,
	})
	local base = center + Vector3.new(-24, 0, -14)
	part({
		Name = "Trunk",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(3, 1.6, 1.6),
		CFrame = CFrame.new(base + Vector3.new(0, 1.5, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = Color3.fromRGB(100, 66, 40),
		Material = Enum.Material.Wood,
		Parent = decor,
	})
	local lights = {
		Color3.fromRGB(255, 80, 80),
		Color3.fromRGB(255, 210, 80),
		Color3.fromRGB(90, 170, 255),
		Color3.fromRGB(120, 230, 120),
	}
	for tier = 0, 3 do
		local radius = 5.5 - tier * 1.3
		local y = 3 + tier * 2.6
		part({
			Name = "Branches" .. tier,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(2.6, radius * 2, radius * 2),
			CFrame = CFrame.new(base + Vector3.new(0, y + 1.3, 0)) * CFrame.Angles(0, 0, math.rad(90)),
			Color = Color3.fromRGB(30, 100 + tier * 10, 55),
			Material = Enum.Material.Grass,
			Parent = decor,
		})
		local count = 8 - tier
		for i = 1, count do
			local a = (i / count + tier * 0.13) * math.pi * 2
			local bulb = part({
				Name = "Light",
				Shape = Enum.PartType.Ball,
				Size = Vector3.new(0.6, 0.6, 0.6),
				CFrame = CFrame.new(base + Vector3.new(math.cos(a) * radius, y + 0.4, math.sin(a) * radius)),
				Color = lights[(i + tier) % #lights + 1],
				Material = Enum.Material.Neon,
				CanCollide = false,
				CastShadow = false,
				Parent = decor,
			})
			bulb.CanQuery = false
		end
	end
	local star = part({
		Name = "Star",
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.4, 1.4, 1.4),
		CFrame = CFrame.new(base + Vector3.new(0, 14.2, 0)),
		Color = Color3.fromRGB(255, 220, 90),
		Material = Enum.Material.Neon,
		CanCollide = false,
		Parent = decor,
	})
	local glow = Instance.new("PointLight")
	glow.Color = Color3.fromRGB(255, 220, 140)
	glow.Range = 18
	glow.Brightness = 1.5
	glow.Parent = star
	decor.Parent = lobby
	return decor
end

function ArenaBuilder.watchWinter()
	task.spawn(function()
		while true do
			local lobby = Workspace:FindFirstChild("Lobby")
			if lobby then
				local event = Events.eventAt(os.time())
				local on = event ~= nil and event.id == "winter"
				local decor = lobby:FindFirstChild("WinterDecor")
				if on and not decor then
					buildWinterDecor(lobby, Vector3.new(MapConfig.lobby.x, 0, MapConfig.lobby.z))
				elseif not on and decor then
					decor:Destroy()
				end
			end
			task.wait(60)
		end
	end)
end

-- Warm afternoon light: long soft shadows that model the trees, a light haze that gives
-- the mountains depth, gentle grading. (Lighting.Technology is set in Studio: Future or
-- ShadowMap, see README.)
local function setupLighting()
	Lighting.ClockTime = 15.2
	Lighting.GeographicLatitude = 35
	Lighting.Brightness = 2.6
	Lighting.OutdoorAmbient = Color3.fromRGB(128, 132, 140)
	Lighting.Ambient = Color3.fromRGB(70, 72, 80)
	Lighting.EnvironmentDiffuseScale = 0.6
	Lighting.EnvironmentSpecularScale = 0.3
	Lighting.ShadowSoftness = 0.35
	Lighting.GlobalShadows = true
	local function effect(className: string, props: { [string]: any })
		local existing = Lighting:FindFirstChildOfClass(className)
		local instance = existing or Instance.new(className)
		for key, value in props do
			instance[key] = value
		end
		instance.Parent = Lighting
	end
	effect("Atmosphere", {
		Density = 0.28,
		Offset = 0.1,
		Haze = 1.2,
		Glare = 0.2,
		Color = Color3.fromRGB(206, 218, 230),
		Decay = Color3.fromRGB(110, 120, 140),
	})
	effect("ColorCorrectionEffect", {
		Brightness = 0.02,
		Contrast = 0.08,
		Saturation = 0.06,
		TintColor = Color3.fromRGB(255, 250, 240),
	})
	effect("BloomEffect", { Intensity = 0.35, Size = 24, Threshold = 1.6 })
	effect("SunRaysEffect", { Intensity = 0.04, Spread = 0.6 })
end

function ArenaBuilder.build(): Folder
	local existing = Workspace:FindFirstChild("Arena")
	if existing then
		existing:Destroy()
	end
	local arena = Instance.new("Folder")
	arena.Name = "Arena"
	for _, name in { "Beacons" } do
		local folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = arena
	end
	buildGround(arena)
	for _, node in MapConfig.nodes do
		if node.kind == "Beacon" or node.kind == "Center" then
			buildBeacon(arena, node)
		end
	end
	buildAnchors(arena)
	buildBoundary(arena)
	arena.Parent = Workspace
	if not Workspace:FindFirstChild("Lobby") then
		buildLobby()
	end
	-- Remove the default baseplate / spawn of an empty place so players spawn in the lobby.
	for _, child in Workspace:GetChildren() do
		if
			(child.Name == "Baseplate" and child:IsA("BasePart"))
			or (child:IsA("SpawnLocation") and child.Name ~= "LobbySpawn")
		then
			child:Destroy()
		end
	end
	setupLighting()
	return arena
end

return ArenaBuilder
