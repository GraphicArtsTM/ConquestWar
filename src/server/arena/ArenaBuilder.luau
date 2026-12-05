--!nonstrict
-- Builds the "Valley of Beacons" grey-box from MapConfig with simple parts:
-- ground, roads, camps, beacons, the center crystal, boundary walls, decor and the
-- lobby platform. Built once per server; matches only recolour banners on the client.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared.MapConfig)
local Rng = require(Shared.Sim.Rng)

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

local function distanceToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local abx, abz = bx - ax, bz - az
	local len2 = abx * abx + abz * abz
	local t = if len2 > 0 then math.clamp(((px - ax) * abx + (pz - az) * abz) / len2, 0, 1) else 0
	local cx, cz = ax + abx * t, az + abz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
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

local function buildRoads(arena: Folder)
	local roads = Instance.new("Folder")
	roads.Name = "Roads"
	roads.Parent = arena
	for _, edge in MapConfig.edges do
		local a, b = MapConfig.node(edge.a), MapConfig.node(edge.b)
		local mid = Vector3.new((a.x + b.x) / 2, 0.05, (a.z + b.z) / 2)
		local look = Vector3.new(b.x, 0.05, b.z)
		part({
			Name = edge.a .. "-" .. edge.b,
			Size = Vector3.new(MapConfig.roadWidth, 0.2, edge.length),
			CFrame = CFrame.lookAt(mid, look),
			Color = COLORS.road,
			Material = Enum.Material.Ground,
			CanCollide = false,
			CastShadow = false,
			Parent = roads,
		})
	end
	for _, node in MapConfig.nodes do
		if node.kind == "Junction" then
			disc(
				roads,
				node.id,
				node.x,
				0.08,
				node.z,
				MapConfig.roadWidth * 0.8,
				0.2,
				COLORS.road,
				Enum.Material.Ground
			)
		end
	end
end

local function buildCamp(arena: Folder, node)
	local camp = Instance.new("Model")
	camp.Name = node.id
	camp:SetAttribute("NodeId", node.id)
	camp:SetAttribute("Seat", node.seat)
	camp.Parent = arena:FindFirstChild("Camps")

	disc(camp, "Plaza", node.x, 0.1, node.z, MapConfig.baseSafeRadius, 0.3, COLORS.plaza, Enum.Material.Cobblestone)
	-- Flag pole and banner (recoloured by the client once sides are known).
	part({
		Name = "Pole",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(16, 0.8, 0.8),
		CFrame = CFrame.new(node.x, 8, node.z) * FLAT,
		Color = COLORS.wood,
		Material = Enum.Material.Wood,
		Parent = camp,
	})
	part({
		Name = "Banner",
		Size = Vector3.new(0.3, 4.5, 7),
		CFrame = CFrame.new(node.x, 13.5, node.z) * CFrame.new(0, 0, 3.6),
		Color = COLORS.cloth,
		Material = Enum.Material.Fabric,
		CanCollide = false,
		Parent = camp,
	})
	-- Two tents behind the plaza, away from the center.
	local back = Vector3.new(node.x, 0, node.z).Unit
	local side = Vector3.new(-back.Z, 0, back.X)
	for i = -1, 1, 2 do
		local pos = Vector3.new(node.x, 0, node.z) + back * 15 + side * (i * 11)
		local tent = part({
			Name = "Tent",
			Size = Vector3.new(7, 5, 7),
			CFrame = CFrame.lookAt(pos + Vector3.new(0, 2.5, 0), pos + Vector3.new(0, 2.5, 0) - back)
				* CFrame.Angles(0, 0, 0),
			Color = COLORS.cloth,
			Material = Enum.Material.Fabric,
			Parent = camp,
		})
		local wedge = Instance.new("WedgePart")
		wedge.Name = "TentRoof"
		wedge.Anchored = true
		wedge.Size = Vector3.new(7, 2.5, 3.5)
		wedge.Color = Color3.fromRGB(190, 180, 160)
		wedge.Material = Enum.Material.Fabric
		wedge.CFrame = tent.CFrame * CFrame.new(0, 3.75, -1.75)
		wedge.Parent = camp
		local wedge2 = wedge:Clone()
		wedge2.CFrame = tent.CFrame * CFrame.new(0, 3.75, 1.75) * CFrame.Angles(0, math.rad(180), 0)
		wedge2.Parent = camp
	end
	-- Recruit pad in front of the banner.
	local front = -back
	local pad = Vector3.new(node.x, 0, node.z) + front * 6
	disc(camp, "RecruitPad", pad.X, 0.2, pad.Z, 3.5, 0.3, COLORS.stone, Enum.Material.Slate)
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
		part({
			Name = "Pillar",
			Size = Vector3.new(3, 9, 3),
			CFrame = CFrame.new(node.x, 4.5, node.z),
			Color = COLORS.stone,
			Material = Enum.Material.Slate,
			Parent = beacon,
		})
		part({
			Name = "Brazier",
			Size = Vector3.new(4, 1, 4),
			CFrame = CFrame.new(node.x, 9.5, node.z),
			Color = COLORS.stoneDark,
			Material = Enum.Material.Slate,
			Parent = beacon,
		})
	end
	-- Flag recoloured by the client by owner.
	local poleHeight = if isCenter then 14 else 16
	part({
		Name = "FlagPole",
		Size = Vector3.new(0.5, poleHeight, 0.5),
		CFrame = CFrame.new(node.x + (if isCenter then 6 else 2.2), poleHeight / 2, node.z),
		Color = COLORS.wood,
		Material = Enum.Material.Wood,
		Parent = beacon,
	})
	part({
		Name = "Flag",
		Size = Vector3.new(0.25, 3, 5),
		CFrame = CFrame.new(node.x + (if isCenter then 6 else 2.2), poleHeight - 1.6, node.z + 2.6),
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
			Name = "Fence" .. i,
			Size = Vector3.new(size.X, 3, size.Z),
			CFrame = CFrame.new(pos + Vector3.new(0, 1.5, 0)),
			Color = COLORS.wood,
			Material = Enum.Material.WoodPlanks,
			Parent = boundary,
		})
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

local function buildDecor(arena: Folder)
	local decor = Instance.new("Folder")
	decor.Name = "Decor"
	decor.Parent = arena
	local rng = Rng.new(20261205)
	local placed = 0
	local tries = 0
	-- Generated for one quarter and rotated, so the arena stays symmetric.
	local quarter = {}
	while placed < 14 and tries < 600 do
		tries += 1
		local x = rng:nextFloat() * 380 - 190
		local z = -(rng:nextFloat() * 190 + 5)
		-- keep to the northern quarter (|x| < -z) so rotations do not overlap
		if math.abs(x) < -z - 6 then
			local ok = true
			for _, edge in MapConfig.edges do
				local a, b = MapConfig.node(edge.a), MapConfig.node(edge.b)
				if distanceToSegment(x, z, a.x, a.z, b.x, b.z) < MapConfig.roadWidth + 6 then
					ok = false
					break
				end
			end
			if ok then
				for _, node in MapConfig.nodes do
					if math.sqrt((node.x - x) ^ 2 + (node.z - z) ^ 2) < node.radius + 14 then
						ok = false
						break
					end
				end
			end
			if ok then
				placed += 1
				table.insert(quarter, {
					x = x,
					z = z,
					kind = if rng:nextFloat() < 0.65 then "tree" else "rock",
					s = 0.8 + rng:nextFloat() * 0.6,
				})
			end
		end
	end
	for k = 0, 3 do
		for _, item in quarter do
			local x, z = MapConfig.rotate(item.x, item.z, k)
			if item.kind == "tree" then
				part({
					Name = "Trunk",
					Size = Vector3.new(1.4, 6 * item.s, 1.4),
					CFrame = CFrame.new(x, 3 * item.s, z),
					Color = COLORS.wood,
					Material = Enum.Material.Wood,
					Parent = decor,
				})
				part({
					Name = "Leaves",
					Shape = Enum.PartType.Ball,
					Size = Vector3.new(7, 7, 7) * item.s,
					CFrame = CFrame.new(x, 7.5 * item.s, z),
					Color = COLORS.leaves,
					Material = Enum.Material.Grass,
					CanCollide = false,
					Parent = decor,
				})
			else
				part({
					Name = "Rock",
					Size = Vector3.new(5, 2.5, 4) * item.s,
					CFrame = CFrame.new(x, 1 * item.s, z) * CFrame.Angles(0, (x + z) % 3, 0.15),
					Color = COLORS.stoneDark,
					Material = Enum.Material.Rock,
					Parent = decor,
				})
			end
		end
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

local function setupLighting()
	Lighting.ClockTime = 14.5
	Lighting.Brightness = 2.2
	Lighting.OutdoorAmbient = Color3.fromRGB(150, 150, 150)
	Lighting.Ambient = Color3.fromRGB(90, 90, 90)
	Lighting.GlobalShadows = true
	if not Lighting:FindFirstChildOfClass("Atmosphere") then
		local atmosphere = Instance.new("Atmosphere")
		atmosphere.Density = 0.25
		atmosphere.Haze = 0.6
		atmosphere.Color = Color3.fromRGB(200, 215, 230)
		atmosphere.Parent = Lighting
	end
end

function ArenaBuilder.build(): Folder
	local existing = Workspace:FindFirstChild("Arena")
	if existing then
		existing:Destroy()
	end
	local arena = Instance.new("Folder")
	arena.Name = "Arena"
	for _, name in { "Camps", "Beacons" } do
		local folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = arena
	end
	buildGround(arena)
	buildRoads(arena)
	for _, node in MapConfig.nodes do
		if node.kind == "Base" then
			buildCamp(arena, node)
		elseif node.kind == "Beacon" or node.kind == "Center" then
			buildBeacon(arena, node)
		end
	end
	buildAnchors(arena)
	buildBoundary(arena)
	buildDecor(arena)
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
