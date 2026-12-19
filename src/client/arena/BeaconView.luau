--!nonstrict
-- Beacon visuals: capture ring coloured by state, a progress disc, the flag in
-- the owner's colour, and a large tappable marker (BillboardGui button) that sends the
-- selected squads there. Ring colour and the label show the state together on a phone:
-- "Free", "Capturing" + bar, owner, "Contested", and a lock timer on the center.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)

local BeaconView = {}

-- stage 9b: a rising chime at a quarter, a half and three quarters of my own capture
local CAPTURE_STEPS = { "captureStep1", "captureStep2", "captureStep3" }

local FLAT = CFrame.Angles(0, 0, math.rad(90))
local CLOTH = Color3.fromRGB(225, 220, 205)
local TIMBER = Color3.fromRGB(128, 92, 58)
local DARKTIMBER = Color3.fromRGB(92, 64, 40)
local STONE = Color3.fromRGB(150, 146, 138)
local DARKSTONE = Color3.fromRGB(110, 106, 100)
local GOLD = Color3.fromRGB(214, 176, 72)
local ROMAN = { "", "II", "III" }

local folder: Folder
local beacons: { [string]: any } = {}
local pulses: { { part: BasePart, t: number, radius: number } } = {}
local onTarget: (string) -> () = function(_id: string) end

local function disc(radius: number, y: number, transparency: number): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Shape = Enum.PartType.Cylinder
	part.Material = Enum.Material.Neon
	part.Size = Vector3.new(0.12, radius * 2, radius * 2)
	part.Transparency = transparency
	part.Parent = folder
	part:SetAttribute("Y", y)
	return part
end

-- A thin glowing outline of the capture zone (one adornment, no fill).
local function ringOutline(x: number, z: number, radius: number)
	local anchor = Instance.new("Part")
	anchor.Name = "RingAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(x, 0.35, z)
	anchor.Parent = folder
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Name = "Outline"
	ring.Adornee = anchor
	ring.Radius = radius
	ring.InnerRadius = radius - 0.9
	ring.Height = 0.15
	ring.CFrame = CFrame.Angles(math.rad(90), 0, 0) -- the adornment's axis is its Z axis
	ring.AlwaysOnTop = false
	ring.ZIndex = 1
	ring.Transparency = 0.2
	ring.Parent = anchor
	return ring
end

local function anchorOf(id: string): BasePart?
	local arena = Workspace:FindFirstChild("Arena")
	local anchors = arena and arena:FindFirstChild("Anchors")
	return anchors and anchors:FindFirstChild(id)
end

local function makeMarker(id: string, clickable: boolean)
	local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
		Name = "Marker_" .. id,
		Size = UDim2.fromOffset(132, 58),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 1000,
		ResetOnSpawn = false,
		Active = clickable,
		ClipsDescendants = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}))
	local button = Ui.make(if clickable then "TextButton" else "Frame", {
		Name = "Box",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(10), Ui.padding(4) })
	if clickable then
		button.Text = ""
		button.AutoButtonColor = true
		button.Activated:Connect(function()
			onTarget(id)
		end)
	end
	local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, 0.6)
	stroke.Parent = button
	local title = Ui.label({
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 18),
		FontFace = Ui.fontBold,
		TextSize = 14,
		Parent = button,
	})
	local status = Ui.label({
		Name = "Status",
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 18),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
		Parent = button,
	})
	local barBack = Ui.make("Frame", {
		Position = UDim2.new(0, 4, 1, -8),
		Size = UDim2.new(1, -8, 0, 5),
		BackgroundColor3 = Color3.fromRGB(20, 20, 20),
		BorderSizePixel = 0,
		Visible = false,
		Parent = button,
	}, { Ui.corner(3) })
	local barFill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BorderSizePixel = 0,
		Parent = barBack,
	}, { Ui.corner(3) })
	local points = Ui.label({
		Name = "Points",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 10, 0, -12),
		Size = UDim2.fromOffset(64, 18),
		BackgroundTransparency = 0,
		BackgroundColor3 = Ui.colors.accent,
		TextColor3 = Color3.new(0, 0, 0),
		FontFace = Ui.fontBold,
		TextSize = 12,
		Parent = button,
	})
	Ui.corner(9).Parent = points
	return {
		billboard = billboard,
		box = button,
		stroke = stroke,
		title = title,
		status = status,
		barBack = barBack,
		barFill = barFill,
		points = points,
	}
end

local builtMap: string? = nil

-- Rings, markers and towers for the beacons of the active map (rebuilt when the map changes).
local function buildEntries()
	for _, entry in beacons do
		entry.marker.billboard:Destroy()
	end
	beacons = {}
	folder:ClearAllChildren()
	builtMap = MapConfig.key
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local entry = {
			id = id,
			node = node,
			ring = ringOutline(node.x, node.z, node.radius),
			inner = disc(node.radius - 1, 0.3, 0.9),
			progress = disc(1, 0.36, 0.35),
			marker = makeMarker(id, true),
			shownLevel = 1,
			tower = nil,
			teamParts = {},
		}
		entry.inner.CFrame = CFrame.new(node.x, 0.3, node.z) * FLAT
		entry.inner.Material = Enum.Material.SmoothPlastic
		entry.progress.CFrame = CFrame.new(node.x, -50, node.z) * FLAT
		-- stage 8p: a pillar of light in the taker's colour while a beacon is being taken,
		-- seen across the field
		local pillar = disc(1.6, 0, 0.6)
		pillar.Size = Vector3.new(46, 3.2, 3.2)
		pillar.CFrame = CFrame.new(node.x, -100, node.z)
		entry.pillar = pillar
		entry.nextPulse = 0
		beacons[id] = entry
	end
end

function BeaconView.start(targetCallback: (string) -> ())
	onTarget = targetCallback
	folder = Instance.new("Folder")
	folder.Name = "FB_Beacons"
	folder.Parent = Workspace
	buildEntries()
end

-- Fortification of a beacon (levels 2 and 3), beside the beacon's pillar or crystal:
-- level 2 a wooden watchtower, level 3 a stone tower with crenels and a beacon fire.
local function towerSpot(node): Vector3
	local offset = 9 -- clear of the monument's step on every node
	return Vector3.new(node.x - offset, 0, node.z)
end

local function piece(model: Model, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, wedge: boolean?)
	local p = Instance.new(if wedge then "WedgePart" else "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Parent = model
	return p
end

local function roof(model: Model, at: Vector3, width: number, height: number, teamParts)
	local half = width / 2
	for _, k in { -1, 1 } do
		local cf = CFrame.new(at + Vector3.new(0, height / 2, k * half / 2))
			* (if k > 0 then CFrame.Angles(0, math.pi, 0) else CFrame.identity)
		local p = piece(model, Vector3.new(width, height, half), cf, CLOTH, Enum.Material.Slate, true)
		table.insert(teamParts, { part = p, roof = true })
	end
end

local function buildTower(entry, level: number)
	if entry.tower then
		entry.tower:Destroy()
		entry.tower = nil
	end
	entry.teamParts = {}
	entry.towerTop = nil
	if level < 2 then
		return
	end
	local model = Instance.new("Model")
	model.Name = "Tower_" .. entry.id
	model.Parent = folder
	local base = towerSpot(entry.node)
	local team = entry.teamParts
	local wood, plank = Enum.Material.Wood, Enum.Material.WoodPlanks
	local cobble = Enum.Material.Cobblestone
	if level == 2 then
		-- wooden watchtower on four legs
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				piece(
					model,
					Vector3.new(0.6, 11, 0.6),
					CFrame.new(base + Vector3.new(sx * 1.9, 5.5, sz * 1.9)),
					TIMBER,
					wood
				)
				piece(
					model,
					Vector3.new(0.4, 3.4, 0.4),
					CFrame.new(base + Vector3.new(sx * 2.3, 13.2, sz * 2.3)),
					DARKTIMBER,
					wood
				)
			end
		end
		for _, y in { 3.5, 7.5 } do
			for _, sz in { -1, 1 } do
				piece(
					model,
					Vector3.new(4.2, 0.3, 0.3),
					CFrame.new(base + Vector3.new(0, y, sz * 1.9)),
					DARKTIMBER,
					wood
				)
				piece(
					model,
					Vector3.new(0.3, 0.3, 4.2),
					CFrame.new(base + Vector3.new(sz * 1.9, y, 0)),
					DARKTIMBER,
					wood
				)
			end
		end
		piece(model, Vector3.new(5.4, 0.5, 5.4), CFrame.new(base + Vector3.new(0, 11.2, 0)), TIMBER, plank)
		for _, sz in { -1, 1 } do
			piece(
				model,
				Vector3.new(5.4, 1, 0.25),
				CFrame.new(base + Vector3.new(0, 11.9, sz * 2.6)),
				DARKTIMBER,
				plank
			)
			piece(
				model,
				Vector3.new(0.25, 1, 5.4),
				CFrame.new(base + Vector3.new(sz * 2.6, 11.9, 0)),
				DARKTIMBER,
				plank
			)
		end
		roof(model, base + Vector3.new(0, 14.9, 0), 5.8, 2.2, team)
		local banner = piece(
			model,
			Vector3.new(2, 2.4, 0.12),
			CFrame.new(base + Vector3.new(0, 10, -2.75)),
			CLOTH,
			Enum.Material.Fabric
		)
		table.insert(team, { part = banner })
		entry.towerTop = base + Vector3.new(0, 12.5, 0)
	else
		-- stone tower with crenels, a gilded band, banners and a beacon fire
		piece(model, Vector3.new(6, 1.6, 6), CFrame.new(base + Vector3.new(0, 0.8, 0)), DARKSTONE, cobble)
		piece(model, Vector3.new(5, 13, 5), CFrame.new(base + Vector3.new(0, 7.5, 0)), STONE, cobble)
		piece(model, Vector3.new(6.2, 0.9, 6.2), CFrame.new(base + Vector3.new(0, 14.4, 0)), DARKSTONE, cobble)
		piece(model, Vector3.new(5.2, 0.3, 5.2), CFrame.new(base + Vector3.new(0, 9.5, 0)), GOLD, Enum.Material.Metal)
		for _, x in { -2.6, 0, 2.6 } do
			for _, z in { -2.6, 0, 2.6 } do
				if x ~= 0 or z ~= 0 then
					piece(model, Vector3.new(1.1, 1.3, 1.1), CFrame.new(base + Vector3.new(x, 15.5, z)), STONE, cobble)
				end
			end
		end
		for _, sx in { -1, 1 } do
			local banner = piece(
				model,
				Vector3.new(0.12, 3.4, 2),
				CFrame.new(base + Vector3.new(sx * 2.57, 6.5, 0)),
				CLOTH,
				Enum.Material.Fabric
			)
			table.insert(team, { part = banner })
		end
		piece(
			model,
			Vector3.new(0.5, 1.6, 0.25),
			CFrame.new(base + Vector3.new(0, 4, -2.55)),
			Color3.fromRGB(44, 40, 38),
			Enum.Material.SmoothPlastic
		)
		local brazier = piece(
			model,
			Vector3.new(2, 0.8, 2),
			CFrame.new(base + Vector3.new(0, 15.4, 0)),
			DARKSTONE,
			Enum.Material.Slate
		)
		local fire = Instance.new("Fire")
		fire.Size = 4
		fire.Heat = 6
		fire.Parent = brazier
		local light = Instance.new("PointLight")
		light.Color = Color3.fromRGB(255, 170, 80)
		light.Range = 18
		light.Brightness = 1.5
		light.Parent = brazier
		entry.towerTop = base + Vector3.new(0, 16, 0)
	end
	entry.tower = model
	entry.towerColor = nil
end

local function paintTower(entry, color: Color3)
	if entry.towerColor == color then
		return
	end
	entry.towerColor = color
	for _, item in entry.teamParts do
		item.part.Color = if item.roof then color:Lerp(Color3.fromRGB(78, 70, 66), 0.45) else color
	end
end

-- Where a fortified beacon's arrows fly from (nil = not fortified).
function BeaconView.towerTop(id: string): Vector3?
	local entry = beacons[id]
	return entry and entry.towerTop
end

-- Visible pulse at a target when an order is accepted.
function BeaconView.pulse(id: string, color: Color3)
	local node = MapConfig.nodeById[id]
	if not node then
		return
	end
	local part = disc(4, 0.4, 0.2)
	part.Color = color
	part.CFrame = CFrame.new(node.x, 0.4, node.z) * FLAT
	table.insert(pulses, { part = part, t = 0, radius = math.max(node.radius, 10) })
end

-- Flags wave around their pole; a captured flag is raised from below.
local cloths: { [BasePart]: { orig: CFrame, phase: number } } = {}
local raiseAt: { [string]: number } = {}
local highlightId: string? = nil
local lastHighlightPulse = 0

local function animateCloth(cloth: BasePart, color: Color3, hinge: number, raise: number?)
	local info = cloths[cloth]
	if not info then
		info = { orig = cloth.CFrame, phase = math.random() * 6 }
		cloths[cloth] = info
	end
	if cloth.Color ~= color then
		cloth.Color = color
	end
	local drop = if raise then (1 - raise) * 6 else 0
	local pivot = info.orig * CFrame.new(0, -drop, -hinge)
	cloth.CFrame = pivot * CFrame.Angles(0, math.sin(os.clock() * 3 + info.phase) * 0.2, 0) * CFrame.new(0, 0, hinge)
end

-- The center's monument: whoever holds the center gets a bronze statue of their hero on a
-- pedestal in place of the crystal: the avatar of a player (a copy of their character),
-- a knight for a bot or while a player's character is not loaded. It faces the owner's home.
local BRONZE = Color3.fromRGB(172, 130, 74)
local STATUE_HEIGHT = 9
local CENTER_BASE_TOP = 1.6 -- top of the stone base the server builds under the crystal

local function setCrystal(id: string, shown: boolean)
	local arena = Workspace:FindFirstChild("Arena")
	local group = arena and arena:FindFirstChild("Beacons")
	local model = group and group:FindFirstChild(id)
	local crystal = model and model:FindFirstChild("Crystal")
	if crystal and crystal:IsA("BasePart") then
		crystal.LocalTransparencyModifier = if shown then 0 else 1
		local light = crystal:FindFirstChildOfClass("PointLight")
		if light then
			light.Enabled = shown
		end
	end
end

-- A knight with a raised sword, a shield and a cape, feet at `at`, facing its -Z.
local function knightStatue(model: Model, at: CFrame)
	local metal = Enum.Material.Metal
	local function bronze(size: Vector3, offset: CFrame)
		piece(model, size, at * offset, BRONZE, metal)
	end
	for _, x in { -0.55, 0.55 } do
		bronze(Vector3.new(0.9, 3, 0.9), CFrame.new(x, 1.5, 0))
	end
	bronze(Vector3.new(2.5, 0.4, 1.4), CFrame.new(0, 3.2, 0))
	bronze(Vector3.new(2.4, 2.8, 1.3), CFrame.new(0, 4.6, 0))
	bronze(Vector3.new(3.2, 0.7, 1.5), CFrame.new(0, 5.9, 0))
	bronze(Vector3.new(1.3, 1.4, 1.3), CFrame.new(0, 6.95, 0))
	bronze(Vector3.new(0.3, 0.9, 1.5), CFrame.new(0, 8, 0.1))
	bronze(Vector3.new(2.2, 4.2, 0.2), CFrame.new(0, 4, 0.8) * CFrame.Angles(math.rad(8), 0, 0))
	-- sword arm raised, shield arm before the body
	bronze(Vector3.new(0.8, 2.6, 0.8), CFrame.new(1.6, 6.6, 0))
	bronze(Vector3.new(1.4, 0.25, 0.35), CFrame.new(1.6, 8.05, 0))
	bronze(Vector3.new(0.3, 4.2, 0.14), CFrame.new(1.6, 10.3, 0))
	bronze(Vector3.new(0.8, 2.6, 0.8), CFrame.new(-1.6, 4.6, 0))
	bronze(Vector3.new(2.2, 2.8, 0.3), CFrame.new(-1.75, 4.4, -0.8))
end

-- A bronze copy of a player's character, scaled up, feet at `at`, facing its -Z.
local function avatarStatue(seat, at: CFrame): Model?
	local player = if seat.userId then Players:GetPlayerByUserId(seat.userId) else nil
	local character = player and player.Character
	if not character or not character:FindFirstChild("HumanoidRootPart") then
		return nil
	end
	local ok, copy = pcall(function()
		local was = character.Archivable
		character.Archivable = true
		local c = character:Clone()
		character.Archivable = was
		return c
	end)
	if not ok or not copy then
		return nil
	end
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Material = Enum.Material.Metal
			d.Color = BRONZE
			if d:IsA("MeshPart") then
				pcall(function()
					d.TextureID = ""
				end)
			end
		elseif d:IsA("SpecialMesh") then
			d.TextureId = ""
		elseif
			d:IsA("Decal")
			or d:IsA("Clothing")
			or d:IsA("ShirtGraphic")
			or d:IsA("BodyColors")
			or d:IsA("BaseScript")
			or d:IsA("Sound")
			or d:IsA("LayerCollector")
			or d:IsA("ParticleEmitter")
			or d:IsA("Light")
			or d:IsA("Fire")
			or d:IsA("Smoke")
			or d:IsA("Sparkles")
			or d:IsA("Trail")
			or d:IsA("Beam")
			or d:IsA("ForceField")
		then
			d:Destroy()
		end
	end
	local humanoid = copy:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Destroy()
	end
	copy.Name = "Hero"
	local root = copy:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		copy.PrimaryPart = root
		root.Transparency = 1
	end
	copy:PivotTo(at)
	pcall(function()
		local _, size = copy:GetBoundingBox()
		copy:ScaleTo(copy:GetScale() * math.clamp(STATUE_HEIGHT / math.max(1, size.Y), 1, 4))
	end)
	local box, size = copy:GetBoundingBox()
	local bottom = box.Position.Y - size.Y / 2
	copy:PivotTo(copy:GetPivot() + Vector3.new(0, at.Position.Y - bottom, 0))
	return copy
end

local function updateStatue(entry, ownerSeat, now: number)
	local owner = if ownerSeat then ownerSeat.seatId else nil
	local retry = entry.statueRetry ~= nil and now >= entry.statueRetry
	if owner == entry.statueOwner and not retry then
		setCrystal(entry.id, entry.statue == nil)
		return
	end
	if entry.statue then
		entry.statue:Destroy()
		entry.statue = nil
	end
	if owner ~= entry.statueOwner then
		entry.statueTries = 0
	end
	entry.statueOwner = owner
	entry.statueRetry = nil
	entry.marker.billboard.StudsOffsetWorldSpace = Vector3.new(0, if ownerSeat then 5 else 0, 0)
	setCrystal(entry.id, ownerSeat == nil)
	if not ownerSeat then
		return
	end
	local node = entry.node
	local model = Instance.new("Model")
	model.Name = "Statue_" .. entry.id
	model.Parent = folder
	entry.statue = model
	local y0 = CENTER_BASE_TOP
	local cobble, slate = Enum.Material.Cobblestone, Enum.Material.Slate
	local at = CFrame.new(node.x, y0, node.z)
	piece(model, Vector3.new(5.6, 0.5, 5.6), at * CFrame.new(0, 0.25, 0), DARKSTONE, slate)
	piece(model, Vector3.new(4.6, 3, 4.6), at * CFrame.new(0, 2, 0), STONE, cobble)
	piece(
		model,
		Vector3.new(4.75, 0.7, 4.75),
		at * CFrame.new(0, 2.3, 0),
		Ui.sideColor(ownerSeat.side),
		Enum.Material.Fabric
	)
	piece(model, Vector3.new(5.2, 0.5, 5.2), at * CFrame.new(0, 3.75, 0), DARKSTONE, slate)
	piece(model, Vector3.new(2.6, 0.9, 0.2), at * CFrame.new(0, 1.3, -2.36), GOLD, Enum.Material.Metal)
	-- the hero faces the owner's town hall
	local top = y0 + 4
	local dir = Vector3.new(0, 0, -1)
	local hall = MapConfig.townHalls[owner]
	if hall then
		local hx, hz = MapConfig.rectCenter(hall.cx, hall.cz, MapConfig.townHallSize)
		local d = Vector3.new(hx - node.x, 0, hz - node.z)
		if d.Magnitude > 1 then
			dir = d.Unit
		end
	end
	local feet = CFrame.lookAt(Vector3.new(node.x, top, node.z), Vector3.new(node.x + dir.X, top, node.z + dir.Z))
	local figure = avatarStatue(ownerSeat, feet)
	if figure then
		figure.Parent = model
	else
		knightStatue(model, feet)
		-- a player's character may not be loaded yet: try again in a while
		entry.statueTries = (entry.statueTries or 0) + 1
		if ownerSeat.userId and entry.statueTries < 10 then
			entry.statueRetry = now + 3
		end
	end
end

local function setFlag(id: string, color: Color3)
	local arena = Workspace:FindFirstChild("Arena")
	if not arena then
		return
	end
	local group = arena:FindFirstChild("Beacons")
	local model = group and group:FindFirstChild(id)
	local flag = model and model:FindFirstChild("Flag")
	if flag then
		local raise = nil
		if raiseAt[id] then
			raise = math.clamp(os.clock() - raiseAt[id], 0, 1)
			if raise >= 1 then
				raiseAt[id] = nil
			end
		end
		animateCloth(flag, color, 2.6, raise)
	end
end

function BeaconView.onEvents(events)
	for _, event in events do
		if event.kind == "capture" and event.node then
			raiseAt[event.node] = os.clock()
		end
	end
end

-- Tutorial: keep pulsing one target so the player knows where to tap.
function BeaconView.highlight(id: string?)
	highlightId = id
end

-- The beacon the training lights up, if any.
function BeaconView.highlighted(): string?
	return highlightId
end

function BeaconView.update(dt: number)
	if builtMap ~= MapConfig.key then
		buildEntries()
	end
	local state = MatchStore.state
	local now = os.clock()
	local inMatch = state ~= nil
	for id, entry in beacons do
		local marker = entry.marker
		local anchor = anchorOf(id)
		marker.billboard.Adornee = anchor
		marker.billboard.Enabled = inMatch and anchor ~= nil
		local beacon = MatchStore.beacon(id)
		local node = entry.node
		local level = if beacon then beacon.level or 1 else 1
		marker.title.Text = Lang.t(node.nameKey) .. (if level > 1 then " " .. ROMAN[level] else "")
		local isCenter = node.kind == "Center"
		marker.points.Text = string.format(
			"+%d ⭐ +%d💰",
			if isCenter then RulesConfig.centerBeaconPoints else RulesConfig.sideBeaconPoints,
			(if isCenter then RulesConfig.centerBeaconGold else RulesConfig.sideBeaconGold)
				+ (RulesConfig.beaconLevelGold[level] or 0)
		)
		if level ~= entry.shownLevel then
			entry.shownLevel = level
			buildTower(entry, level)
		end
		if not beacon then
			entry.ring.Color3 = Ui.colors.neutral
			setFlag(id, CLOTH)
			continue
		end
		local ownerSeat = MatchStore.seat(beacon.owner)
		if isCenter then
			updateStatue(entry, ownerSeat, now)
		end
		local ownerColor = if ownerSeat then Ui.sideColor(ownerSeat.side) else Ui.colors.neutral
		local status = beacon.status
		local ringColor = ownerColor
		local text
		if status == "Locked" then
			local left = (MapConfig.centerOpenTick - MatchStore.estimateTick()) * RulesConfig.tickSeconds
			text = "🔒 " .. Lang.t("ring.Locked", Lang.formatTime(left))
			ringColor = Color3.fromRGB(120, 120, 130)
		elseif status == "Contested" then
			text = "⚔ " .. Lang.t("ring.Contested")
			local blink = math.sin(now * 10) > 0
			ringColor = if blink then Ui.colors.contested else Color3.new(1, 1, 1)
		elseif status == "Capturing" then
			text = Lang.t("ring.Capturing")
		elseif status == "Owned" and ownerSeat then
			local who = if beacon.owner == MatchStore.mySeat() then Lang.t("hud.you") else ownerSeat.name
			text = Ui.sideSymbol(ownerSeat.side) .. " " .. who
		else
			text = Lang.t("ring.Neutral")
		end
		marker.status.Text = text
		marker.status.TextColor3 = if status == "Contested" then Ui.colors.contested else Ui.colors.textDim
		marker.stroke.Color = ringColor
		marker.stroke.Transparency = if status == "Owned" or status == "Contested" then 0 else 0.6
		entry.ring.Color3 = ringColor
		entry.inner.Color = ringColor
		entry.ring.Transparency = if status == "Owned" or status == "Contested" then 0.1 else 0.45
		entry.inner.Transparency = if status == "Owned" then 0.88 else 0.95
		setFlag(id, if ownerSeat then ownerColor else CLOTH)
		paintTower(entry, if ownerSeat then ownerColor else CLOTH)

		-- Capture progress: growing disc and bar in the challenger's colour.
		-- (also while contested or fading back: a started capture is not lost at once)
		if beacon.progressSeat and (beacon.progress or 0) > 0 and status ~= "Locked" then
			local challenger = MatchStore.seat(beacon.progressSeat)
			local color = Ui.sideColor(challenger and challenger.side)
			local radius = math.max(0.5, node.radius * beacon.progress)
			entry.progress.Size = Vector3.new(0.12, radius * 2, radius * 2)
			entry.progress.Color = color
			entry.progress.CFrame = CFrame.new(node.x, 0.36, node.z) * FLAT
			marker.barBack.Visible = true
			marker.barFill.BackgroundColor3 = color
			marker.barFill.Size = UDim2.fromScale(beacon.progress, 1)
			-- stage 8p: who takes it and how far, a light pillar and rings rolling out
			if status == "Capturing" and challenger then
				marker.status.Text = string.format(
					"%s %s %d%%",
					Ui.sideSymbol(challenger.side),
					Lang.t("ring.Capturing"),
					math.floor(beacon.progress * 100)
				)
				marker.status.TextColor3 = color
			end
			local flicker = 0.5 + math.sin(now * 6) * 0.08
			entry.pillar.Color = color
			entry.pillar.Transparency = flicker
			entry.pillar.CFrame = CFrame.new(node.x, 23, node.z) * CFrame.Angles(0, 0, math.rad(90))
			if now >= entry.nextPulse then
				entry.nextPulse = now + 1.1
				BeaconView.pulse(id, color)
			end
			-- stage 9b: my own capture rings a rising chime at each quarter
			local quarter = math.clamp(math.floor(beacon.progress * 4), 0, 3)
			if beacon.progressSeat ~= entry.stepSeat or quarter < (entry.step or 0) then
				entry.stepSeat = beacon.progressSeat
				entry.step = quarter
			elseif quarter > (entry.step or 0) then
				entry.step = quarter
				if status == "Capturing" and beacon.progressSeat == MatchStore.mySeat() then
					Sfx.play(CAPTURE_STEPS[quarter])
					BeaconView.pulse(id, color)
				end
			end
		else
			entry.pillar.CFrame = CFrame.new(node.x, -100, node.z)
			entry.progress.CFrame = CFrame.new(node.x, -50, node.z) * FLAT
			local upgrade = beacon.upgradeProgress or 0
			marker.barBack.Visible = upgrade > 0
			if upgrade > 0 then
				-- fortifying: a gold bar
				marker.barFill.BackgroundColor3 = GOLD
				marker.barFill.Size = UDim2.fromScale(upgrade, 1)
				marker.status.Text = "⬆ " .. math.floor(upgrade * 100) .. "%"
			end
		end
	end

	if highlightId and os.clock() - lastHighlightPulse > 0.9 then
		lastHighlightPulse = os.clock()
		BeaconView.pulse(highlightId, Ui.colors.accent)
	end
	for i = #pulses, 1, -1 do
		local pulse = pulses[i]
		pulse.t += dt / 0.6
		if pulse.t >= 1 then
			pulse.part:Destroy()
			table.remove(pulses, i)
		else
			local r = 3 + (pulse.radius - 3) * pulse.t
			pulse.part.Size = Vector3.new(0.12, r * 2, r * 2)
			pulse.part.Transparency = 0.2 + 0.8 * pulse.t
		end
	end
end

return BeaconView
