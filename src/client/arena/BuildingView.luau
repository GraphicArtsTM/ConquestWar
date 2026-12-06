--!nonstrict
-- Buildings as simple block models tinted in the owner's colour. A foundation rises out
-- of the ground while it is being built (with a scaffold frame), every building has a
-- small health bar, the selected one gets an outline, and a razed one collapses.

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

local STONE = Color3.fromRGB(150, 146, 138)
local DARKSTONE = Color3.fromRGB(110, 106, 100)
local WOOD = Color3.fromRGB(128, 92, 58)
local DARKWOOD = Color3.fromRGB(92, 64, 40)
local STRAW = Color3.fromRGB(206, 178, 110)

type Spec = {
	size: Vector3,
	pos: Vector3, -- center relative to the footprint center at ground level
	color: Color3?,
	tint: number?,
	material: Enum.Material?,
	shape: Enum.PartType?,
	rot: CFrame?,
}

local function v(x: number, y: number, z: number): Vector3
	return Vector3.new(x, y, z)
end

local DESIGNS: { [string]: { Spec } } = {
	TownHall = {
		{ size = v(18.5, 5, 18.5), pos = v(0, 2.5, 0), color = STONE, material = Enum.Material.Cobblestone },
		{
			size = v(14, 6, 14),
			pos = v(0, 8, 0),
			color = Color3.fromRGB(226, 214, 190),
			material = Enum.Material.Plaster,
		},
		{ size = v(15.5, 1.4, 15.5), pos = v(0, 11.7, 0), tint = 0.8 },
		{ size = v(10, 3, 10), pos = v(0, 13.8, 0), tint = 1.0 },
		{ size = v(4, 16, 4), pos = v(7.5, 8, 7.5), color = DARKSTONE, material = Enum.Material.Cobblestone },
		{ size = v(4, 16, 4), pos = v(-7.5, 8, 7.5), color = DARKSTONE, material = Enum.Material.Cobblestone },
		{ size = v(4.8, 1.2, 4.8), pos = v(7.5, 16.6, 7.5), tint = 0.9 },
		{ size = v(4.8, 1.2, 4.8), pos = v(-7.5, 16.6, 7.5), tint = 0.9 },
		{ size = v(3.6, 4.4, 0.6), pos = v(0, 2.2, -9.3), color = DARKWOOD, material = Enum.Material.Wood },
		{ size = v(0.4, 10, 0.4), pos = v(0, 20, 0), color = DARKWOOD },
		{ size = v(0.15, 3, 4.5), pos = v(0, 23, 2.3), tint = 1.1 },
	},
	House = {
		{
			size = v(6.6, 3.6, 6.6),
			pos = v(0, 1.8, 0),
			color = Color3.fromRGB(222, 206, 176),
			material = Enum.Material.Plaster,
		},
		{ size = v(7.4, 1.6, 7.4), pos = v(0, 4.4, 0), color = STRAW, material = Enum.Material.Fabric },
		{ size = v(4.6, 1.4, 4.6), pos = v(0, 5.8, 0), tint = 0.9 },
		{ size = v(1.6, 2.6, 0.4), pos = v(0, 1.3, -3.35), color = DARKWOOD },
	},
	Storehouse = {
		{ size = v(10.5, 4, 8), pos = v(0, 2, 1), color = WOOD, material = Enum.Material.WoodPlanks },
		{ size = v(11.4, 1.4, 9), pos = v(0, 4.7, 1), tint = 0.85 },
		{ size = v(2, 2, 2), pos = v(-3.6, 1, -4), color = DARKWOOD, material = Enum.Material.WoodPlanks },
		{ size = v(2, 2, 2), pos = v(-1.2, 1, -4.2), color = DARKWOOD, material = Enum.Material.WoodPlanks },
		{
			size = v(1.6, 1.6, 4),
			pos = v(3, 0.8, -4),
			color = Color3.fromRGB(150, 110, 72),
			shape = Enum.PartType.Cylinder,
			rot = CFrame.Angles(0, math.rad(90), 0),
		},
	},
	Barracks = {
		{
			size = v(14.5, 5, 11),
			pos = v(0, 2.5, 1.5),
			color = Color3.fromRGB(176, 160, 134),
			material = Enum.Material.Brick,
		},
		{ size = v(15.4, 1.6, 12), pos = v(0, 5.8, 1.5), tint = 0.75 },
		{ size = v(10, 1.6, 8), pos = v(0, 7.3, 1.5), tint = 0.9 },
		{ size = v(0.4, 6, 0.4), pos = v(-6.5, 3, -6), color = DARKWOOD },
		{ size = v(0.4, 6, 0.4), pos = v(6.5, 3, -6), color = DARKWOOD },
		{ size = v(0.2, 2.6, 1.8), pos = v(-6.5, 4.6, -5.1), tint = 1.1 },
		{ size = v(0.2, 2.6, 1.8), pos = v(6.5, 4.6, -5.1), tint = 1.1 },
		{ size = v(0.8, 3, 0.8), pos = v(-2, 1.5, -6), color = STRAW },
		{ size = v(0.8, 3, 0.8), pos = v(2, 1.5, -6), color = STRAW },
	},
	Stable = {
		{ size = v(14.5, 4, 8), pos = v(0, 2, 3), color = WOOD, material = Enum.Material.WoodPlanks },
		{ size = v(15.4, 1.4, 9), pos = v(0, 4.7, 3), tint = 0.8 },
		{ size = v(14.5, 1, 0.4), pos = v(0, 1.6, -7), color = DARKWOOD },
		{ size = v(0.4, 1, 6), pos = v(-7, 1.6, -4), color = DARKWOOD },
		{ size = v(0.4, 1, 6), pos = v(7, 1.6, -4), color = DARKWOOD },
		{ size = v(3, 1, 1.4), pos = v(0, 0.5, -4), color = STRAW, material = Enum.Material.Fabric },
	},
	Forge = {
		{ size = v(10.5, 4.5, 10.5), pos = v(0, 2.25, 0), color = DARKSTONE, material = Enum.Material.Cobblestone },
		{ size = v(11.2, 1.4, 11.2), pos = v(0, 5.2, 0), tint = 0.7 },
		{
			size = v(2.4, 6, 2.4),
			pos = v(3.6, 8, 3.6),
			color = Color3.fromRGB(80, 74, 70),
			material = Enum.Material.Brick,
		},
		{
			size = v(3, 1.4, 1.6),
			pos = v(-2, 1.9, -6),
			color = Color3.fromRGB(70, 70, 76),
			material = Enum.Material.Metal,
		},
		{
			size = v(1.4, 0.6, 1.4),
			pos = v(-2, 0.3, -6),
			color = Color3.fromRGB(255, 140, 40),
			material = Enum.Material.Neon,
		},
	},
	Tower = {
		{ size = v(6.6, 11, 6.6), pos = v(0, 5.5, 0), color = STONE, material = Enum.Material.Cobblestone },
		{ size = v(7.8, 1.4, 7.8), pos = v(0, 11.7, 0), tint = 0.85 },
		{ size = v(1.4, 1.6, 1.4), pos = v(-3.2, 13.2, -3.2), color = STONE },
		{ size = v(1.4, 1.6, 1.4), pos = v(3.2, 13.2, -3.2), color = STONE },
		{ size = v(1.4, 1.6, 1.4), pos = v(-3.2, 13.2, 3.2), color = STONE },
		{ size = v(1.4, 1.6, 1.4), pos = v(3.2, 13.2, 3.2), color = STONE },
		{ size = v(0.15, 2.2, 2.6), pos = v(0, 9, -3.4), tint = 1.1, rot = CFrame.Angles(0, math.rad(90), 0) },
	},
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

local function newPart(parent: Instance): Part
	local p = Instance.new("Part")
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

local function createVisual(b)
	local stats = RulesConfig.buildings[b.btype]
	local x, z = MapConfig.rectCenter(b.cx, b.cz, stats.size)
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
	for _, spec in DESIGNS[b.btype] do
		local p = newPart(model)
		p.Size = spec.size
		if spec.shape then
			p.Shape = spec.shape
		end
		p.Material = spec.material or Enum.Material.SmoothPlastic
		p.Color = if spec.tint then scaleColor(color, spec.tint) else spec.color or STONE
		local cf = origin * CFrame.new(spec.pos) * (spec.rot or CFrame.identity)
		p.CFrame = cf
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
	local top = 0
	for _, spec in DESIGNS[b.btype] do
		top = math.max(top, spec.pos.Y + spec.size.Y / 2)
	end
	anchor.CFrame = CFrame.new(x, top + 3, z)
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
		scaffold = scaffold,
		anchor = anchor,
		span = span,
		shownProgress = -1,
		hit = 0,
		dyingSince = nil,
	}
	makeTag(visual, b.seat == MatchStore.mySeat())
	visuals[b.id] = visual
	return visual
end

local function destroyVisual(visual)
	visual.model:Destroy()
	if visual.billboard then
		visual.billboard:Destroy()
	end
	visuals[visual.id] = nil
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

function BuildingView.update(dt: number)
	local state = MatchStore.state
	if not state then
		return
	end
	local now = os.clock()
	local seen = {}
	local framed = false
	local rallied = false
	for _, b in state.buildings do
		seen[b.id] = true
		local visual = visuals[b.id] or createVisual(b)
		visual.hit = math.max(0, visual.hit - dt)
		local progress = if b.built then 1 else b.progress
		local shake = if visual.hit > 0 then math.sin(now * 70) * 0.12 else 0
		if math.abs(progress - visual.shownProgress) > 0.004 or visual.hit > 0 or visual.wasHit then
			visual.shownProgress = progress
			-- A foundation rises out of the ground; at least a stub is always visible.
			local sink = (1 - progress) * (visual.top * 0.85)
			placeParts(visual, sink, shake)
			for _, post in visual.scaffold do
				post.Transparency = if b.built then 1 else 0
			end
		end
		visual.wasHit = visual.hit > 0
		local ratio = math.clamp(b.hp / math.max(1, b.maxHp), 0, 1)
		visual.hpFill.Size = UDim2.fromScale(ratio, 1)
		if b.seat == MatchStore.mySeat() then
			visual.hpFill.BackgroundColor3 = if ratio > 0.5
				then Ui.colors.good
				elseif ratio > 0.25 then Ui.colors.accent
				else Ui.colors.bad
		end
		-- Palisades show their bar only when damaged, to keep walls readable.
		visual.billboard.Enabled = visual.btype ~= "Palisade" or ratio < 0.999
		visual.icon.Text = if b.built
			then RulesConfig.buildings[b.btype].icon
			else "🔨" .. math.floor(progress * 100) .. "%"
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
				visual.outline.Visible = false
				for _, part in visual.parts do
					part.Color = part.Color:Lerp(Color3.fromRGB(50, 44, 40), math.clamp(dt * 3, 0, 1))
				end
				placeParts(visual, t * visual.top * 0.6, math.sin(now * 40) * 0.2)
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
