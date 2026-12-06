--!nonstrict
-- Draws every squad as a formation of simple figures (5 for guards and rangers, 3 for
-- riders, one ram). One server squad = one formation; lost health removes figures, which
-- only shows the health share. Figures are pooled, anchored and moved with BulkMoveTo.
-- Silhouettes: guards carry wide shields, rangers a tall bow, riders sit on a mount, the
-- ram is a roofed wooden cart with a log. Projectiles are drawn by Fx.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)

local SquadView = {}

local HIDDEN = CFrame.new(0, -500, 0)
local SKIN = Color3.fromRGB(232, 196, 156)
local DARK = Color3.fromRGB(60, 58, 64)
local WOOD = Color3.fromRGB(116, 82, 52)
local MOUNT = Color3.fromRGB(126, 92, 62)
local METAL = Color3.fromRGB(170, 172, 178)

-- Formation offsets in squad space; the squad faces -Z.
local LUNGE_TIME = 0.26
-- How far a figure moves forward on an attack: riders charge, guards bash with the
-- shield, rangers recoil after the shot.
local LUNGE = { Guard = 1.0, Ranger = -0.35, Rider = 1.8, Ram = 1.4 }
local SPAWN_TIME = 0.5

local FORMATION = {
	[1] = { Vector3.new(0, 0, 0) },
	[5] = {
		Vector3.new(-2.4, 0, -1.0),
		Vector3.new(0, 0, -1.6),
		Vector3.new(2.4, 0, -1.0),
		Vector3.new(-1.2, 0, 1.4),
		Vector3.new(1.2, 0, 1.4),
	},
	[3] = {
		Vector3.new(0, 0, -1.2),
		Vector3.new(-2.7, 0, 0.6),
		Vector3.new(2.7, 0, 0.6),
	},
}

type PartSpec = {
	size: Vector3,
	offset: CFrame,
	color: Color3?,
	tint: number?,
	shape: Enum.PartType?,
	material: Enum.Material?,
}

-- tint: nil = fixed colour; a number = side colour darkened/lightened by that factor.
local DESIGNS: { [string]: { PartSpec } } = {
	Guard = {
		{ size = Vector3.new(1.3, 0.8, 0.8), offset = CFrame.new(0, 0.4, 0), color = DARK },
		{ size = Vector3.new(1.5, 2.0, 1.0), offset = CFrame.new(0, 1.8, 0), tint = 0.8 },
		{ size = Vector3.new(1.0, 1.0, 1.0), offset = CFrame.new(0, 3.3, 0), color = SKIN, shape = Enum.PartType.Ball },
		{
			size = Vector3.new(1.1, 0.4, 1.1),
			offset = CFrame.new(0, 3.75, 0),
			color = METAL,
			material = Enum.Material.Metal,
		},
		{ size = Vector3.new(2.3, 2.6, 0.3), offset = CFrame.new(-0.3, 1.8, -0.8), tint = 1.1 }, -- wide shield
		{
			size = Vector3.new(0.5, 0.5, 0.32),
			offset = CFrame.new(-0.3, 1.9, -0.95),
			color = METAL,
			material = Enum.Material.Metal,
		},
	},
	Ranger = {
		{ size = Vector3.new(1.0, 0.8, 0.7), offset = CFrame.new(0, 0.4, 0), color = DARK },
		{ size = Vector3.new(1.1, 2.2, 0.9), offset = CFrame.new(0, 1.9, 0), tint = 1.0 },
		{
			size = Vector3.new(0.95, 0.95, 0.95),
			offset = CFrame.new(0, 3.45, 0),
			color = SKIN,
			shape = Enum.PartType.Ball,
		},
		{ size = Vector3.new(1.05, 0.55, 1.05), offset = CFrame.new(0, 3.85, 0.05), tint = 0.7 }, -- hood
		{
			size = Vector3.new(0.22, 4.2, 0.25),
			offset = CFrame.new(0.95, 2.2, -0.35),
			color = WOOD,
			material = Enum.Material.Wood,
		}, -- tall bow
		{
			size = Vector3.new(0.4, 1.3, 0.4),
			offset = CFrame.new(-0.35, 2.3, 0.6) * CFrame.Angles(0.3, 0, 0),
			color = WOOD,
		},
	},
	Rider = {
		{ size = Vector3.new(1.2, 1.2, 2.6), offset = CFrame.new(0, 0.6, 0), color = Color3.fromRGB(96, 70, 48) },
		{ size = Vector3.new(1.5, 1.4, 3.3), offset = CFrame.new(0, 1.8, 0), color = MOUNT },
		{
			size = Vector3.new(0.8, 1.7, 1.1),
			offset = CFrame.new(0, 2.9, -1.75) * CFrame.Angles(-0.35, 0, 0),
			color = MOUNT,
		},
		{ size = Vector3.new(1.6, 0.3, 1.7), offset = CFrame.new(0, 2.6, 0.25), tint = 1.0 }, -- saddle cloth
		{ size = Vector3.new(1.1, 1.6, 0.8), offset = CFrame.new(0, 3.55, 0.3), tint = 0.85 },
		{
			size = Vector3.new(0.9, 0.9, 0.9),
			offset = CFrame.new(0, 4.8, 0.3),
			color = SKIN,
			shape = Enum.PartType.Ball,
		},
		{ size = Vector3.new(0.2, 0.2, 4.6), offset = CFrame.new(0.85, 3.6, -1.3), color = WOOD },
	},
	Ram = {
		{
			size = Vector3.new(3.6, 1.2, 6.0),
			offset = CFrame.new(0, 1.4, 0),
			color = WOOD,
			material = Enum.Material.WoodPlanks,
		},
		{
			size = Vector3.new(1.6, 1.6, 0.6),
			offset = CFrame.new(-2.0, 0.8, -1.8) * CFrame.Angles(0, math.rad(90), 0),
			color = DARK,
			shape = Enum.PartType.Cylinder,
		},
		{
			size = Vector3.new(1.6, 1.6, 0.6),
			offset = CFrame.new(2.0, 0.8, -1.8) * CFrame.Angles(0, math.rad(90), 0),
			color = DARK,
			shape = Enum.PartType.Cylinder,
		},
		{
			size = Vector3.new(1.6, 1.6, 0.6),
			offset = CFrame.new(-2.0, 0.8, 1.8) * CFrame.Angles(0, math.rad(90), 0),
			color = DARK,
			shape = Enum.PartType.Cylinder,
		},
		{
			size = Vector3.new(1.6, 1.6, 0.6),
			offset = CFrame.new(2.0, 0.8, 1.8) * CFrame.Angles(0, math.rad(90), 0),
			color = DARK,
			shape = Enum.PartType.Cylinder,
		},
		{
			size = Vector3.new(7.4, 1.1, 1.1),
			offset = CFrame.new(0, 2.6, -0.8) * CFrame.Angles(0, math.rad(90), 0),
			color = Color3.fromRGB(140, 104, 66),
			shape = Enum.PartType.Cylinder,
			material = Enum.Material.Wood,
		},
		{
			size = Vector3.new(1.3, 1.3, 0.6),
			offset = CFrame.new(0, 2.6, -4.5),
			color = METAL,
			material = Enum.Material.Metal,
		},
		{ size = Vector3.new(4.2, 0.4, 5.4), offset = CFrame.new(0, 4.2, 0.4) * CFrame.Angles(0, 0, 0), tint = 0.8 },
		{ size = Vector3.new(0.3, 2.2, 0.3), offset = CFrame.new(-1.7, 3.0, 2.6), color = WOOD },
		{ size = Vector3.new(0.3, 2.2, 0.3), offset = CFrame.new(1.7, 3.0, 2.6), color = WOOD },
		{ size = Vector3.new(0.3, 2.2, 0.3), offset = CFrame.new(-1.7, 3.0, -1.8), color = WOOD },
		{ size = Vector3.new(0.3, 2.2, 0.3), offset = CFrame.new(1.7, 3.0, -1.8), color = WOOD },
	},
}

type Figure = { unitType: string, parts: { BasePart }, offsets: { CFrame }, tints: { [number]: number } }

local folder: Folder
local tagFolder: Instance
local pools: { [string]: { Figure } } = { Guard = {}, Ranger = {}, Rider = {}, Ram = {} }
local visuals: { [number]: any } = {}
local selected: { [number]: boolean } = {}

local function scaleColor(color: Color3, factor: number): Color3
	return Color3.new(
		math.clamp(color.R * factor, 0, 1),
		math.clamp(color.G * factor, 0, 1),
		math.clamp(color.B * factor, 0, 1)
	)
end

local function newPart(): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.SmoothPlastic
	part.CFrame = HIDDEN
	return part
end

local function acquireFigure(unitType: string, color: Color3): Figure
	local pool = pools[unitType]
	local figure = table.remove(pool)
	if not figure then
		figure = { unitType = unitType, parts = {}, offsets = {}, tints = {} }
		for i, spec in DESIGNS[unitType] do
			local part = newPart()
			part.Size = spec.size
			if spec.shape then
				part.Shape = spec.shape
			end
			if spec.material then
				part.Material = spec.material
			end
			if spec.color then
				part.Color = spec.color
			end
			if spec.tint then
				figure.tints[i] = spec.tint
			end
			part.Parent = folder
			figure.parts[i] = part
			figure.offsets[i] = spec.offset
		end
	end
	for i, factor in figure.tints do
		figure.parts[i].Color = scaleColor(color, factor)
	end
	for _, part in figure.parts do
		part.Transparency = 0
	end
	return figure
end

local function releaseFigure(figure: Figure)
	local parts, cframes = {}, {}
	for _, part in figure.parts do
		table.insert(parts, part)
		table.insert(cframes, HIDDEN)
	end
	Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	table.insert(pools[figure.unitType], figure)
end

local function makeTag(visual)
	local mine = visual.seat == MatchStore.mySeat()
	local color = Ui.sideColor(visual.side)
	local billboard = Ui.make("BillboardGui", {
		Name = "Squad" .. visual.id,
		Adornee = visual.anchor,
		Size = UDim2.fromOffset(if mine then 46 else 54, 26),
		StudsOffsetWorldSpace = Vector3.new(0, 0, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 600,
		ResetOnSpawn = false,
		Parent = tagFolder,
	})
	local box = Ui.make("Frame", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(6) })
	local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, if mine then 0.2 else 1)
	stroke.Parent = box
	local icon = RulesConfig.units[visual.unitType].icon
	visual.tagText = if mine then icon else Ui.sideSymbol(visual.side) .. " " .. icon
	visual.tagLabel = Ui.label({
		Size = UDim2.fromScale(1, 1),
		Text = visual.tagText,
		FontFace = Ui.fontBold,
		TextSize = 13,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		Parent = box,
	})
	local bar = Ui.make("Frame", {
		Position = UDim2.new(0, 2, 0, 20),
		Size = UDim2.new(1, -4, 0, 5),
		BackgroundColor3 = Color3.fromRGB(30, 30, 30),
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(3) })
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.good,
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(3) })
	visual.billboard = billboard
	visual.hpFill = fill
	visual.tagStroke = stroke
end

local function createVisual(squad)
	local seat = MatchStore.seat(squad.seat)
	local side = if seat then seat.side else nil
	local color = Ui.sideColor(side)
	local stats = RulesConfig.units[squad.unitType]
	local visual = {
		id = squad.id,
		seat = squad.seat,
		side = side,
		unitType = squad.unitType,
		figures = {},
		lostAt = {},
		yaw = math.atan2(-squad.fx, -squad.fz),
		lunge = 0,
		spacing = 1,
		bornAt = os.clock(),
		hit = 0,
		dyingSince = nil,
		x = squad.x,
		z = squad.z,
	}
	for i = 1, stats.figures do
		visual.figures[i] = acquireFigure(squad.unitType, color)
	end
	local anchor = newPart()
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Transparency = 1
	anchor.Parent = folder
	visual.anchor = anchor
	-- Selection ring: drawn over the terrain's grass, hangs under the anchor (y 7.5).
	local radius = if squad.unitType == "Ram" then 5 else 4.5
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Adornee = anchor
	ring.Radius = radius
	ring.InnerRadius = radius - 0.55
	ring.Height = 0.1
	ring.CFrame = CFrame.new(0, -7.3, 0) * CFrame.Angles(math.rad(90), 0, 0)
	ring.AlwaysOnTop = true
	ring.ZIndex = 2
	ring.Color3 = Color3.new(1, 1, 1)
	ring.Transparency = 0.2
	ring.Visible = false
	ring.Parent = anchor
	visual.ring = ring
	makeTag(visual)
	visuals[squad.id] = visual
	return visual
end

local function destroyVisual(visual)
	for _, figure in visual.figures do
		releaseFigure(figure)
	end
	visual.figures = {}
	if visual.billboard then
		visual.billboard:Destroy()
	end
	visual.anchor:Destroy()
	visual.ring:Destroy()
	visuals[visual.id] = nil
end

local function nearestEnemyDirection(squad, state): (number?, number?)
	-- Attacking a building: face it.
	local target = squad.target
	if target and string.sub(target, 1, 1) == "B" and target ~= "BASE" then
		local b = MatchStore.building(tonumber(string.sub(target, 2)))
		if b then
			local bx, bz = MatchStore.buildingCenter(b)
			local d = math.sqrt((bx - squad.x) ^ 2 + (bz - squad.z) ^ 2)
			if d > 0.1 and d < 40 then
				return (bx - squad.x) / d, (bz - squad.z) / d
			end
		end
	end
	local best, bestD = nil, 35
	for _, other in state.squads do
		if other.seat ~= squad.seat then
			local d = math.sqrt((other.x - squad.x) ^ 2 + (other.z - squad.z) ^ 2)
			if d < bestD then
				best, bestD = other, d
			end
		end
	end
	if best and bestD > 0.1 then
		return (best.x - squad.x) / bestD, (best.z - squad.z) / bestD
	end
	return nil, nil
end

local function lerpAngle(a: number, b: number, t: number): number
	local diff = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + diff * t
end

function SquadView.setSelection(ids: { [number]: boolean })
	selected = ids
end

function SquadView.onEvents(events)
	for _, event in events do
		if event.kind == "attack" then
			local target = visuals[event.b]
			if target then
				target.hit = 0.18
			end
		end
		if event.kind == "attack" or event.kind == "hitBuilding" then
			local attacker = visuals[event.a]
			if attacker then
				attacker.lunge = LUNGE_TIME
			end
		end
	end
end

function SquadView.clear()
	for _, visual in visuals do
		destroyVisual(visual)
	end
	visuals = {}
end

function SquadView.update(dt: number)
	local state = MatchStore.state
	if not state then
		return
	end
	local now = os.clock()
	local parts, cframes = {}, {}
	local seen = {}
	for _, squad in state.squads do
		seen[squad.id] = true
		local visual = visuals[squad.id] or createVisual(squad)
		local x, z, fx, fz = MatchStore.squadPose(squad.id)
		x, z = x or squad.x, z or squad.z
		visual.x, visual.z = x, z
		local wantYaw = visual.yaw
		if squad.moving then
			wantYaw = math.atan2(-(fx or 0), -(fz or -1))
		else
			local ex, ez = nearestEnemyDirection(squad, state)
			if ex then
				wantYaw = math.atan2(-ex, -ez)
			end
		end
		visual.yaw = lerpAngle(visual.yaw, wantYaw, math.clamp(dt * 8, 0, 1))
		visual.lunge = math.max(0, visual.lunge - dt)
		visual.hit = math.max(0, visual.hit - dt)

		local stats = RulesConfig.units[squad.unitType]
		local visible = math.clamp(math.ceil(squad.hp / squad.maxHp * stats.figures - 1e-6), 1, stats.figures)
		-- Marching formations close up on the road and open again when they stop.
		local wantSpacing = if squad.moving then 0.7 else 1
		visual.spacing += (wantSpacing - visual.spacing) * math.clamp(dt * 4, 0, 1)
		local rise = math.clamp((now - visual.bornAt) / SPAWN_TIME, 0, 1)
		local base = CFrame.new(x, (rise - 1) * 4, z) * CFrame.Angles(0, visual.yaw, 0)
		local offsets = FORMATION[stats.figures]
		local isRider = squad.unitType == "Rider"
		local isRam = squad.unitType == "Ram"
		local stride = if isRider then 11 else 9
		local lungeAmount = LUNGE[squad.unitType] or 0.9
		for i, figure in visual.figures do
			local offset = offsets[i]
			local phase = now * stride + i * 1.3
			local bob, lean, sway
			if isRam then
				bob = if squad.moving then math.abs(math.sin(phase * 0.5)) * 0.1 else 0
				lean = 0
				sway = 0
			elseif squad.moving then
				bob = math.abs(math.sin(phase)) * (if isRider then 0.55 else 0.3)
				lean = if isRider then math.sin(phase * 2) * 0.08 - 0.05 else -0.12
				sway = math.sin(phase) * 0.06
			else
				bob = math.sin(now * 2 + i) * 0.04 -- idle breathing
				lean = 0
				sway = 0
			end
			local lunge = if visual.lunge > 0 then math.sin(visual.lunge / LUNGE_TIME * math.pi) * lungeAmount else 0
			local shake = if visual.hit > 0 then math.sin(now * 80 + i) * 0.15 else 0
			local root = base
				* CFrame.new(offset.X * visual.spacing + shake, bob, offset.Z * visual.spacing - lunge)
				* CFrame.Angles(lean, sway, 0)
			if i > visible then
				-- Lost figure: falls over and sinks for half a second, then hides.
				visual.lostAt[i] = visual.lostAt[i] or now
				local t = now - visual.lostAt[i]
				if t < 0.6 then
					root = root * CFrame.new(0, -t * 2, 0) * CFrame.Angles(math.min(t * 4, 1.5), 0, 0)
				else
					root = HIDDEN
				end
			else
				visual.lostAt[i] = nil
			end
			for j, part in figure.parts do
				table.insert(parts, part)
				table.insert(cframes, if root == HIDDEN then HIDDEN else root * figure.offsets[j])
			end
		end
		table.insert(parts, visual.anchor)
		table.insert(cframes, CFrame.new(x, 7.5, z))
		visual.ring.Visible = selected[squad.id] == true
		if visual.tagLabel then
			local carrying = state.cargo ~= nil and state.cargo.carrier == squad.id
			-- veteran stars after the icon
			local rank = squad.rank or 0
			local text = visual.tagText .. string.rep("★", rank)
			visual.tagLabel.Text = if carrying then "💎 " .. text else text
			if visual.shownRank ~= rank then
				visual.shownRank = rank
				local base = if squad.seat == MatchStore.mySeat() then 46 else 54
				visual.billboard.Size = UDim2.fromOffset(base + rank * 13, 26)
			end
		end
		if visual.hpFill then
			local ratio = squad.hp / squad.maxHp
			visual.hpFill.Size = UDim2.fromScale(ratio, 1)
			visual.hpFill.BackgroundColor3 = if ratio > 0.5
				then Ui.colors.good
				elseif ratio > 0.25 then Ui.colors.accent
				else Ui.colors.bad
			visual.tagStroke.Transparency = if selected[squad.id]
				then 0
				elseif squad.seat == MatchStore.mySeat() then 0.5
				else 1
		end
	end
	-- Squads gone from the state: the whole formation falls, then returns to the pool.
	for id, visual in visuals do
		if not seen[id] then
			visual.dyingSince = visual.dyingSince or now
			local t = now - visual.dyingSince
			if t > 0.7 then
				destroyVisual(visual)
			else
				if visual.billboard then
					visual.billboard.Enabled = false
				end
				local base = CFrame.new(visual.x, -t * 1.5, visual.z) * CFrame.Angles(0, visual.yaw, 0)
				local offsets = FORMATION[#visual.figures] or FORMATION[5]
				for i, figure in visual.figures do
					local offset = offsets[i] or Vector3.zero
					local root = base * CFrame.new(offset) * CFrame.Angles(math.min(t * 3, 1.5), 0, 0)
					for j, part in figure.parts do
						table.insert(parts, part)
						table.insert(cframes, root * figure.offsets[j])
					end
				end
				visual.ring.Visible = false
			end
		end
	end
	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function SquadView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Squads"
	folder.Parent = Workspace
	-- BillboardGuis live directly in PlayerGui (ResetOnSpawn = false) so they stay interactive.
	tagFolder = Players.LocalPlayer:WaitForChild("PlayerGui")
end

function SquadView.visual(id: number)
	return visuals[id]
end

return SquadView
