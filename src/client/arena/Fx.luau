--!nonstrict
-- Short one-shot effects driven by server events: particle bursts for captures, cargo,
-- new units, fallen squads and razed buildings, projectiles of rangers, towers and town
-- halls. Stage 8z: every one of them is heard too (Sfx): the battlefield where it happens,
-- my own events flat; and new ones: veterans' stars, cleared camps, the opening centre, a
-- worked-out mine, research, the workers' tools and the builders' hammers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Catalog = require(Shared:WaitForChild("Catalog"))
local Armies = require(Shared:WaitForChild("Armies"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local BuildingView = require(script.Parent.BuildingView)
local WorkerView = require(script.Parent.WorkerView)
local HeroView = require(script.Parent.HeroView)
local BeaconView = require(script.Parent.BeaconView)
local CampView = require(script.Parent.CampView)
local GroundHeight = require(script.Parent.GroundHeight)
local CameraController = require(script.Parent.CameraController)
local WorldView = require(script.Parent.WorldView)

local Fx = {}

local holder: Part
local emitter: ParticleEmitter
local sparkEmitter: ParticleEmitter -- blade on blade, blade on shield
local dustEmitter: ParticleEmitter -- falls, hooves, arrows landing
local captureHolder: Part -- capture effects (stage 7v): their own emitter, styles change it
local captureEmitter: ParticleEmitter
local folder: Folder
local smokeEmitter: ParticleEmitter -- stage 8h: dark smoke over a fallen building
local emberEmitter: ParticleEmitter -- stage 8h: glowing embers rising from fire
local motesHolder: Part -- stage 8h: soft glowing motes drifting around the view
local lights: { PointLight } = {} -- stage 8h: a few pooled flashes of light
local nextLight = 1
local arrows: { { part: BasePart, from: Vector3, to: Vector3, t: number, speed: number, arc: number } } = {}
local arrowPool: { BasePart } = {}
local HIDDEN = CFrame.new(0, -500, 0)
local lastOwner: { [string]: number } = {} -- stage 8z: who held each beacon (a lost one sounds)

function Fx.start()
	holder = Instance.new("Part")
	holder.Name = "FB_Fx"
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Transparency = 1
	holder.Size = Vector3.new(1, 1, 1)
	holder.CFrame = CFrame.new(0, -500, 0)
	holder.Parent = Workspace
	folder = Instance.new("Folder")
	folder.Name = "FB_Projectiles"
	folder.Parent = Workspace
	local attachment = Instance.new("Attachment")
	attachment.Parent = holder
	emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(0.5, 0.9)
	emitter.Speed = NumberRange.new(10, 18)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, -25, 0)
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	emitter.LightEmission = 0.6
	emitter.Parent = attachment
	sparkEmitter = Instance.new("ParticleEmitter")
	sparkEmitter.Enabled = false
	sparkEmitter.Rate = 0
	sparkEmitter.Lifetime = NumberRange.new(0.12, 0.28)
	sparkEmitter.Speed = NumberRange.new(9, 16)
	sparkEmitter.SpreadAngle = Vector2.new(180, 180)
	sparkEmitter.Acceleration = Vector3.new(0, -40, 0)
	sparkEmitter.Drag = 3
	sparkEmitter.Color = ColorSequence.new(Color3.fromRGB(255, 240, 190), Color3.fromRGB(255, 170, 60))
	sparkEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.28), NumberSequenceKeypoint.new(1, 0) })
	sparkEmitter.LightEmission = 1
	sparkEmitter.Parent = attachment
	dustEmitter = Instance.new("ParticleEmitter")
	dustEmitter.Enabled = false
	dustEmitter.Rate = 0
	dustEmitter.Lifetime = NumberRange.new(0.6, 1.1)
	dustEmitter.Speed = NumberRange.new(1.5, 4)
	dustEmitter.SpreadAngle = Vector2.new(70, 70)
	dustEmitter.EmissionDirection = Enum.NormalId.Top
	dustEmitter.Acceleration = Vector3.new(0, 1.5, 0)
	dustEmitter.Drag = 2
	dustEmitter.RotSpeed = NumberRange.new(-60, 60)
	dustEmitter.Color = ColorSequence.new(Color3.fromRGB(168, 146, 112))
	dustEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 2.4) })
	dustEmitter.Transparency =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 1) })
	dustEmitter.Parent = attachment
	captureHolder = holder:Clone()
	captureHolder.Name = "FB_CaptureFx"
	captureHolder:ClearAllChildren()
	captureHolder.Parent = Workspace
	local captureAttachment = Instance.new("Attachment")
	captureAttachment.Parent = captureHolder
	captureEmitter = Instance.new("ParticleEmitter")
	captureEmitter.Enabled = false
	captureEmitter.Rate = 0
	captureEmitter.LightEmission = 0.7
	captureEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
	captureEmitter.Transparency =
		NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	captureEmitter.Parent = captureAttachment

	-- stage 8h: smoke and embers share the main holder
	smokeEmitter = Instance.new("ParticleEmitter")
	smokeEmitter.Enabled = false
	smokeEmitter.Rate = 0
	smokeEmitter.Lifetime = NumberRange.new(2.2, 3.4)
	smokeEmitter.Speed = NumberRange.new(3, 6)
	smokeEmitter.SpreadAngle = Vector2.new(35, 35)
	smokeEmitter.EmissionDirection = Enum.NormalId.Top
	smokeEmitter.Acceleration = Vector3.new(1.5, 2.5, 0)
	smokeEmitter.Drag = 0.8
	smokeEmitter.RotSpeed = NumberRange.new(-40, 40)
	smokeEmitter.Rotation = NumberRange.new(0, 360)
	smokeEmitter.Color = ColorSequence.new(Color3.fromRGB(70, 62, 56), Color3.fromRGB(140, 132, 124))
	smokeEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 7) })
	smokeEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(0.15, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	smokeEmitter.Parent = attachment
	emberEmitter = Instance.new("ParticleEmitter")
	emberEmitter.Enabled = false
	emberEmitter.Rate = 0
	emberEmitter.Lifetime = NumberRange.new(1, 2)
	emberEmitter.Speed = NumberRange.new(4, 10)
	emberEmitter.SpreadAngle = Vector2.new(40, 40)
	emberEmitter.EmissionDirection = Enum.NormalId.Top
	emberEmitter.Acceleration = Vector3.new(0, 3, 0)
	emberEmitter.Drag = 1.2
	emberEmitter.LightEmission = 1
	emberEmitter.Color = ColorSequence.new(Color3.fromRGB(255, 220, 120), Color3.fromRGB(255, 90, 30))
	emberEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	emberEmitter.Parent = attachment

	-- a few lights, moved where a flash is wanted (no new instance per flash)
	for i = 1, 4 do
		local part = holder:Clone()
		part.Name = "FB_FxLight" .. i
		part:ClearAllChildren()
		local light = Instance.new("PointLight")
		light.Brightness = 0
		light.Range = 20
		light.Shadows = false
		light.Parent = part
		part.Parent = Workspace
		lights[i] = light
	end

	-- motes: a slow drift of little lights in the air around the view, for life
	motesHolder = holder:Clone()
	motesHolder.Name = "FB_Motes"
	motesHolder:ClearAllChildren()
	motesHolder.Size = Vector3.new(170, 24, 170)
	motesHolder.Parent = Workspace
	local motes = Instance.new("ParticleEmitter")
	motes.Name = "Motes"
	motes.Shape = Enum.ParticleEmitterShape.Box
	motes.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	motes.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	motes.Rate = 7
	motes.Lifetime = NumberRange.new(6, 10)
	motes.Speed = NumberRange.new(0.2, 0.8)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Acceleration = Vector3.new(0.3, 0.25, 0)
	motes.LightEmission = 1
	motes.LightInfluence = 0
	motes.Color = ColorSequence.new(Color3.fromRGB(255, 236, 170), Color3.fromRGB(255, 200, 120))
	motes.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.2, 0.32),
		NumberSequenceKeypoint.new(0.8, 0.32),
		NumberSequenceKeypoint.new(1, 0),
	})
	motes.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.25),
		NumberSequenceKeypoint.new(0.75, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	motes.Parent = motesHolder
	MatchStore.resultsReceived:connect(function(results)
		if not MatchStore.isTutorial() then
			Fx.finale(results)
		end
	end)
end

-- Particles come from three shared emitters (a pool: no instance per effect). A budget per
-- frame keeps a huge battle cheap on phones: past it, effects shrink, then are skipped.
local PARTICLE_BUDGET = 160
local MAX_ARROWS = 70
local particlesLeft = PARTICLE_BUDGET

local function take(count: number): number
	local n = math.min(count, particlesLeft)
	particlesLeft -= n
	return n
end

function Fx.burst(position: Vector3, color: Color3, count: number?)
	local n = take(count or 24)
	if n <= 0 then
		return
	end
	holder.CFrame = CFrame.new(position)
	emitter.Color = ColorSequence.new(color)
	emitter:Emit(n)
end

-- Sparks of a blow (a handful, at the point of contact).
local function colorsOf(colors: { { number } }?, fallback: Color3): ColorSequence
	if not colors or #colors == 0 then
		return ColorSequence.new(fallback)
	end
	if #colors == 1 then
		return ColorSequence.new(Color3.fromRGB(colors[1][1], colors[1][2], colors[1][3]))
	end
	local keys = {}
	for i, c in colors do
		table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#colors - 1), Color3.fromRGB(c[1], c[2], c[3])))
	end
	return ColorSequence.new(keys)
end

-- The capture effect a side wears (stage 7v, Catalog `fx`): sparks flying out ("burst"),
-- floating up ("rise"), or a ring spreading over the zone with sparks ("ring"). The plain one
-- is the old burst in the side's colour.
function Fx.capture(position: Vector3, sideColor: Color3, itemId: string?, radius: number?)
	local item = Catalog.get(itemId) or Catalog.get(Catalog.defaults.capture)
	local fx = (item and item.fx) or { style = "burst" }
	local colors = colorsOf(fx.colors, sideColor)
	captureHolder.CFrame = CFrame.new(position)
	local e = captureEmitter
	e.Color = colors
	if fx.style == "rise" then
		e.EmissionDirection = Enum.NormalId.Top
		e.SpreadAngle = Vector2.new(55, 55)
		e.Speed = NumberRange.new(4, 9)
		e.Lifetime = NumberRange.new(1, 1.6)
		e.Acceleration = Vector3.new(0, 6, 0)
		e.Drag = 1
	else
		e.EmissionDirection = Enum.NormalId.Top
		e.SpreadAngle = Vector2.new(180, 180)
		e.Speed = NumberRange.new(10, 18)
		e.Lifetime = NumberRange.new(0.5, 0.9)
		e.Acceleration = Vector3.new(0, -25, 0)
		e.Drag = 0
	end
	local n = take(if fx.style == "rise" then 50 else 40)
	if n > 0 then
		e:Emit(n)
	end
	if fx.style == "ring" then
		-- a flat glowing disc low over the ground of the zone, fading as it spreads
		local first = colors.Keypoints[1].Value
		local ring = Instance.new("Part")
		ring.Name = "CaptureRing"
		ring.Anchored = true
		ring.CanCollide = false
		ring.CanQuery = false
		ring.CanTouch = false
		ring.CastShadow = false
		ring.Material = Enum.Material.Neon
		ring.Color = first
		ring.Shape = Enum.PartType.Cylinder
		ring.Transparency = 0.55 -- see-through: units on the zone stay visible
		ring.Size = Vector3.new(0.3, 2, 2)
		ring.CFrame = CFrame.new(position.X, position.Y - 3.4, position.Z) * CFrame.Angles(0, 0, math.pi / 2)
		ring.Parent = folder
		local span = (radius or 18) * 2
		TweenService:Create(ring, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = Vector3.new(0.3, span, span),
			Transparency = 1,
		}):Play()
		task.delay(0.9, function()
			ring:Destroy()
		end)
	end
end

-- stage 8h: a ring of light spreading over the ground (a building rises, a squad is
-- trained, cargo arrives).
function Fx.ring(position: Vector3, color: Color3, radius: number?, seconds: number?)
	local ring = Instance.new("Part")
	ring.Name = "FxRing"
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Shape = Enum.PartType.Cylinder
	ring.Transparency = 0.45
	ring.Size = Vector3.new(0.25, 2, 2)
	local ground = GroundHeight.at(position.X, position.Z)
	ring.CFrame = CFrame.new(position.X, ground + 0.4, position.Z) * CFrame.Angles(0, 0, math.pi / 2)
	ring.Parent = folder
	local span = (radius or 10) * 2
	local time = seconds or 0.7
	TweenService:Create(ring, TweenInfo.new(time, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.25, span, span),
		Transparency = 1,
	}):Play()
	task.delay(time + 0.1, function()
		ring:Destroy()
	end)
end

-- stage 8h: a short flash of light (a building catches fire, a heavy blow, a capture).
function Fx.flash(position: Vector3, color: Color3, range: number?, seconds: number?)
	local light = lights[nextLight]
	if not light then
		return
	end
	nextLight = nextLight % #lights + 1
	local part = light.Parent :: BasePart
	part.CFrame = CFrame.new(position + Vector3.new(0, 3, 0))
	light.Color = color
	light.Range = range or 22
	light.Brightness = 4
	TweenService:Create(light, TweenInfo.new(seconds or 0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
	}):Play()
end

-- stage 8h: smoke and embers rising from a fallen building.
function Fx.smoke(position: Vector3, count: number?)
	local n = take(count or 12)
	if n > 0 then
		holder.CFrame = CFrame.new(position)
		smokeEmitter:Emit(n)
	end
	local e = take(math.floor((count or 12) * 1.2))
	if e > 0 then
		holder.CFrame = CFrame.new(position)
		emberEmitter:Emit(e)
	end
end

-- stage 8h: a sign that floats up over the world and fades (my building is done, a beacon
-- is mine). Only for my own events, so the field never fills with signs.
function Fx.float(position: Vector3, text: string, color: Color3?)
	local sign = Instance.new("BillboardGui")
	sign.Name = "FxSign"
	sign.Size = UDim2.fromOffset(120, 44)
	sign.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	sign.AlwaysOnTop = true
	sign.LightInfluence = 0
	sign.MaxDistance = 260
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundTransparency = 1
	label.Text = text
	label.TextScaled = true
	label.FontFace = Ui.fontBold
	label.TextColor3 = color or Color3.fromRGB(255, 230, 150)
	label.TextStrokeTransparency = 0.2
	label.TextStrokeColor3 = Color3.fromRGB(40, 24, 10)
	label.Parent = sign
	Ui.worldLabel(sign)
	local anchor = Instance.new("Attachment")
	anchor.Name = "FxSignAnchor"
	anchor.Parent = Workspace.Terrain
	anchor.Position = position -- the terrain sits at the origin
	sign.Adornee = anchor
	sign.Parent = anchor
	local info = TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(sign, info, { StudsOffsetWorldSpace = Vector3.new(0, 10, 0) }):Play()
	TweenService:Create(label, TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	task.delay(1.5, function()
		anchor:Destroy()
	end)
end

-- stage 8h: shake the view when something heavy happens close to it.
local function shakeNear(position: Vector3, strength: number, duration: number, reach: number)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local away = (camera.Focus.Position - position).Magnitude
	if away < reach then
		CameraController.shake(strength * (1 - away / reach), duration)
	end
end

function Fx.spark(position: Vector3)
	local n = take(7)
	if n <= 0 then
		return
	end
	holder.CFrame = CFrame.new(position)
	sparkEmitter:Emit(n)
	-- the clash is heard where it happens, fading with distance (throttled in Sfx)
	Sfx.playAt("clash", position)
end

function Fx.dust(position: Vector3, count: number?)
	local n = take(count or 4)
	if n <= 0 then
		return
	end
	holder.CFrame = CFrame.new(position)
	dustEmitter:Emit(n)
end

-- Sounds go through Sfx (stage 7m: one volume setting, throttled repeats).
function Fx.sound(name: string)
	Sfx.play(name)
end

-- stage 8z: a sound of the battlefield, heard from where it happens.
function Fx.soundAt(name: string, position: Vector3, gain: number?)
	Sfx.playAt(name, position, gain)
end

local function nearView(position: Vector3, reach: number): boolean
	local camera = Workspace.CurrentCamera
	return camera ~= nil and (camera.Focus.Position - position).Magnitude < reach
end

local function seatColor(seatId: number?): Color3
	local seat = MatchStore.seat(seatId)
	return Ui.sideColor(seat and seat.side)
end

-- Position of anything with an id: squad, worker or building.
local function positionOf(id: number?): Vector3?
	if not id then
		return nil
	end
	local visual = SquadView.visual(id)
	if visual then
		return Vector3.new(visual.x, GroundHeight.at(visual.x, visual.z) + 3, visual.z)
	end
	return WorkerView.position(id) or BuildingView.position(id) or HeroView.position(id) or CampView.position(id)
end

-- What a themed set's ranged troops fire (stage 8m): rifles fire straight yellow tracers, the
-- cyber legion's rifles a beam of the set's glow; everyone else looses arcing arrows.
local ARROW = Color3.fromRGB(240, 230, 200)
local TRACER = Color3.fromRGB(255, 214, 120)
local function shotOf(army: string?)
	local style = Armies.style(army)
	if style.theme == "modern" then
		return { color = TRACER, size = Vector3.new(0.12, 0.12, 1.8), arc = 0, pace = 240 }
	elseif style.theme == "cyber" then
		local a = style.troops.accent
		return { color = Color3.fromRGB(a[1], a[2], a[3]), size = Vector3.new(0.18, 0.18, 3.4), arc = 0, pace = 320 }
	end
	return nil
end

local function shoot(from: Vector3, to: Vector3, big: boolean, army: string?)
	if #arrows >= MAX_ARROWS then
		return -- the volley is already thick enough to read
	end
	local part = table.remove(arrowPool)
	if not part then
		part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = Enum.Material.Neon
		part.Parent = folder
	end
	local shot = shotOf(army)
	-- stage 8z: a bowstring (or a gun) where it is loosed
	Sfx.playAt(if shot then "shot" else "arrow", from, if big then 1.2 else 1)
	part.Color = if shot then shot.color else ARROW
	part.Size = if shot then shot.size elseif big then Vector3.new(0.3, 0.3, 3) else Vector3.new(0.18, 0.18, 2.4)
	local distance = (to - from).Magnitude
	local speed = if shot then math.max(0.06, distance / shot.pace) else math.max(0.2, distance / 60)
	table.insert(
		arrows,
		{ part = part, from = from, to = to, t = 0, speed = speed, arc = if shot then shot.arc else 3 }
	)
end

function Fx.update(dt: number)
	particlesLeft = PARTICLE_BUDGET
	local camera = Workspace.CurrentCamera
	if motesHolder and camera then
		local at = camera.Focus.Position
		motesHolder.CFrame = CFrame.new(at.X, GroundHeight.at(at.X, at.Z) + 12, at.Z)
	end
	local parts, cframes = {}, {}
	local landed = 0
	for i = #arrows, 1, -1 do
		local arrow = arrows[i]
		arrow.t += dt / arrow.speed
		if arrow.t >= 1 then
			if landed < 6 then
				landed += 1
				Fx.dust(arrow.to - Vector3.new(0, 1.4, 0), 1)
				if landed == 1 then
					Sfx.playAt("arrowHit", arrow.to) -- one thunk per frame is enough
				end
			end
			table.insert(parts, arrow.part)
			table.insert(cframes, HIDDEN)
			table.insert(arrowPool, arrow.part)
			table.remove(arrows, i)
		else
			local pos = arrow.from:Lerp(arrow.to, arrow.t) + Vector3.new(0, math.sin(arrow.t * math.pi) * arrow.arc, 0)
			table.insert(parts, arrow.part)
			table.insert(cframes, CFrame.lookAt(pos, arrow.to + Vector3.new(0, 0.001, 0)))
		end
	end
	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function Fx.clear()
	for _, arrow in arrows do
		arrow.part.CFrame = HIDDEN
		table.insert(arrowPool, arrow.part)
	end
	arrows = {}
	lastOwner = {}
end

function Fx.onEvents(events)
	local shots = 0
	for _, event in events do
		local kind = event.kind
		if (kind == "attack" or kind == "hitBuilding") and shots < 30 then
			-- Ranged attackers: rangers, towers and town halls.
			-- (Archers loose their own arrows from SquadView, figure by figure.)
			local squad = SquadView.visual(event.a)
			local building = if squad then nil else BuildingView.position(event.a) or CampView.position(event.a)
			if event.node then
				-- Arrows from a fortified beacon's tower.
				local node = MapConfig.node(event.node)
				building = BeaconView.towerTop(event.node) or Vector3.new(node.x, 14, node.z)
			end
			if building then
				local to = positionOf(event.b)
				if to then
					shots += 1
					-- a themed set's towers fire its own shots (stage 8m)
					local owner = if event.node then nil else MatchStore.building(event.a)
					local army = if owner then MatchStore.seatLook(owner.seat).army else nil
					shoot(building, to, true, army)
				end
			end
		end
		if kind == "hitBuilding" and event.b and SquadView.visual(event.a) then
			-- stage 8z: blows and rams on a wall or a house: a wooden knock and chips
			local squad = MatchStore.squad(event.a)
			if squad and squad.unitType ~= "Ranger" then
				local pos = BuildingView.position(event.b)
				if pos then
					Sfx.playAt("hitWood", pos, if squad.unitType == "Ram" then 1.6 else 1)
					if squad.unitType == "Ram" then
						Fx.dust(pos - Vector3.new(0, 2, 0), 4)
						shakeNear(pos, 0.12, 0.15, 60)
					end
				end
			end
		end
		if kind == "attack" and event.text == "heavy" and HeroView.isHero(event.a) then
			-- The hero's heavy blow: sparks and dust where it lands.
			local to = positionOf(event.b)
			if to then
				Fx.burst(to + Vector3.new(0, 1, 0), Color3.fromRGB(255, 225, 140), 18)
				Fx.spark(to + Vector3.new(0, 2, 0))
				Fx.dust(to - Vector3.new(0, 1.5, 0), 6)
				Fx.ring(to, Color3.fromRGB(255, 220, 150), 6, 0.35)
				Fx.flash(to, Color3.fromRGB(255, 210, 140), 16, 0.3)
				shakeNear(to, 0.35, 0.25, 70)
				Sfx.playAt("heavy", to)
			end
		end
		if kind == "attack" and event.text == "charge" then
			-- stage 8q: a cavalry charge strikes home: a burst of dust and a thud
			local to = positionOf(event.b)
			if to then
				Fx.dust(to - Vector3.new(0, 1.5, 0), 8)
				Fx.burst(to + Vector3.new(0, 1, 0), Color3.fromRGB(235, 200, 140), 12)
				Fx.ring(to, Color3.fromRGB(230, 200, 150), 7, 0.4)
				shakeNear(to, 0.25, 0.2, 60)
				Sfx.playAt("charge", to)
			end
		end
		if kind == "upgraded" then
			local pos = if event.node
				then Vector3.new(MapConfig.node(event.node).x, 6, MapConfig.node(event.node).z)
				else BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(255, 215, 90), 45)
				Fx.ring(pos, Color3.fromRGB(255, 215, 90), 14, 0.8)
				Fx.flash(pos, Color3.fromRGB(255, 215, 120), 26, 0.7)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("upgrade")
				if pos then
					Fx.float(pos, "⬆", Color3.fromRGB(255, 220, 110))
				end
			end
		elseif kind == "capture" and event.node then
			local node = MapConfig.node(event.node)
			-- the capturer's effect (stage 7v); "classic looks" shows the plain one
			local look = MatchStore.seatLook(event.seat)
			local ground = GroundHeight.at(node.x, node.z) -- a beacon on a hill: not under the ground
			Fx.capture(Vector3.new(node.x, ground + 4, node.z), seatColor(event.seat), look.capture, node.radius)
			Fx.flash(Vector3.new(node.x, ground + 4, node.z), seatColor(event.seat), 30, 0.8)
			if event.seat == MatchStore.mySeat() then
				Fx.sound("capture")
				Fx.float(Vector3.new(node.x, ground + 6, node.z), "🚩", seatColor(event.seat))
			elseif lastOwner[event.node] == MatchStore.mySeat() then
				Fx.sound("lost") -- stage 8z: my beacon fell: a falling horn call
			end
			lastOwner[event.node] = event.seat
		elseif kind == "cargoSpawn" then
			Fx.burst(Vector3.new(0, 5, 0), Color3.fromRGB(120, 230, 255), 50)
			Fx.ring(Vector3.new(0, GroundHeight.at(0, 0), 0), Color3.fromRGB(120, 230, 255), 16, 0.9)
			Fx.sound("cargo")
		elseif kind == "cargoWarning" then
			Fx.sound("warning")
		elseif kind == "cargoPickup" and event.a then
			local to = positionOf(event.a)
			if to then
				Fx.ring(to - Vector3.new(0, 2.5, 0), Color3.fromRGB(120, 230, 255), 8, 0.5)
				Fx.burst(to, Color3.fromRGB(120, 230, 255), 16)
			end
			Fx.sound("pop")
		elseif kind == "cargoDrop" and event.a then
			local to = positionOf(event.a)
			if to then
				Fx.burst(to, Color3.fromRGB(120, 230, 255), 20)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("warning")
			end
		elseif kind == "cargoDelivered" and event.seat then
			local base = MapConfig.node(MapConfig.baseIdBySeat[event.seat])
			Fx.burst(Vector3.new(base.x, 6, base.z), Color3.fromRGB(120, 230, 255), 60)
			Fx.ring(Vector3.new(base.x, 0, base.z), Color3.fromRGB(120, 230, 255), 20, 1)
			Fx.flash(Vector3.new(base.x, 6, base.z), Color3.fromRGB(120, 230, 255), 30, 0.8)
			if event.seat == MatchStore.mySeat() then
				Fx.sound("deliver")
				Fx.float(Vector3.new(base.x, 8, base.z), "📦", Color3.fromRGB(150, 235, 255))
			end
		elseif kind == "spawn" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				Fx.burst(Vector3.new(visual.x, 1, visual.z), Color3.fromRGB(200, 185, 150), 16)
				if event.seat == MatchStore.mySeat() then
					Fx.ring(Vector3.new(visual.x, 0, visual.z), seatColor(event.seat), 6, 0.5)
				end
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("train") -- stage 8z: a short call: a new squad is ready
			end
		elseif kind == "research" and event.a then
			local pos = BuildingView.position(event.a)
			if pos then
				Fx.burst(pos + Vector3.new(0, 3, 0), Color3.fromRGB(150, 200, 255), 30)
				Fx.ring(pos, Color3.fromRGB(150, 200, 255), 12, 0.7)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("research")
				if pos then
					Fx.float(pos, "📜", Color3.fromRGB(170, 210, 255))
				end
			end
		elseif kind == "rankUp" and event.a then
			-- stage 8z: a squad earns a veteran's star: a golden shower and a star above it
			local visual = SquadView.visual(event.a)
			if visual then
				local pos = Vector3.new(visual.x, GroundHeight.at(visual.x, visual.z) + 3, visual.z)
				Fx.burst(pos, Color3.fromRGB(255, 220, 90), 26)
				Fx.ring(pos - Vector3.new(0, 2.5, 0), Color3.fromRGB(255, 220, 90), 7, 0.6)
				if event.seat == MatchStore.mySeat() then
					Fx.float(
						pos + Vector3.new(0, 2, 0),
						string.rep("⭐", math.clamp(event.amount or 1, 1, 3)),
						Color3.fromRGB(255, 220, 90)
					)
					Fx.sound("rankUp")
				end
			end
		elseif kind == "campCleared" and event.a then
			local pos = CampView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(255, 210, 80), 40)
				Fx.ring(pos - Vector3.new(0, 2, 0), Color3.fromRGB(255, 210, 80), 14, 0.8)
				Fx.flash(pos, Color3.fromRGB(255, 210, 100), 24, 0.6)
			end
			if event.seat and event.seat == MatchStore.mySeat() then
				Fx.sound("campCleared")
				if pos and (event.amount or 0) > 0 then
					Fx.float(pos + Vector3.new(0, 2, 0), "+" .. event.amount .. " 💰", Color3.fromRGB(255, 220, 110))
				end
			end
		elseif kind == "centerOpen" then
			local node = MapConfig.node("C")
			local pos = Vector3.new(node.x, GroundHeight.at(node.x, node.z) + 4, node.z)
			Fx.ring(pos - Vector3.new(0, 3.5, 0), Color3.fromRGB(150, 230, 255), node.radius + 6, 1.2)
			Fx.flash(pos, Color3.fromRGB(150, 230, 255), 40, 1)
			Fx.burst(pos, Color3.fromRGB(150, 230, 255), 50)
			Fx.sound("centerOpen")
		elseif kind == "mineEmpty" and event.a then
			for _, mine in (MatchStore.world and MatchStore.world.mines) or {} do
				if mine.id == event.a then
					local pos = Vector3.new(mine.x, GroundHeight.at(mine.x, mine.z) + 2, mine.z)
					Fx.dust(pos, 14)
					Fx.smoke(pos, 4)
					if nearView(pos, 220) then
						Fx.sound("mineEmpty")
					end
				end
			end
		elseif kind == "placed" and event.seat == MatchStore.mySeat() then
			Fx.sound("place")
		elseif kind == "repaired" and event.seat == MatchStore.mySeat() then
			Fx.sound("built")
		elseif kind == "payout" then
			Fx.sound("payout")
		elseif (kind == "trophy" or kind == "gift") and event.seat == MatchStore.mySeat() then
			Fx.sound("reward")
		elseif kind == "built" and event.a then
			local pos = BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(240, 220, 150), 30)
				Fx.ring(pos, Color3.fromRGB(240, 220, 150), 12, 0.7)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("built")
				if pos then
					Fx.float(pos, "✔", Color3.fromRGB(160, 240, 140))
				end
			end
		elseif kind == "razed" and event.a then
			local pos = BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(110, 100, 90), 50)
				Fx.burst(pos, Color3.fromRGB(255, 150, 60), 20)
				Fx.smoke(pos, 16)
				Fx.flash(pos, Color3.fromRGB(255, 140, 60), 34, 1)
				Fx.ring(pos, Color3.fromRGB(255, 150, 70), 16, 0.6)
				shakeNear(pos, 0.9, 0.5, 150)
				Sfx.playAt("razed", pos)
			end
		elseif kind == "eliminated" and event.seat == MatchStore.mySeat() then
			Fx.sound("alarm") -- (others falling: the news line says it, with its own sound)
		elseif kind == "heroDeath" and event.a then
			local pos = HeroView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(230, 60, 60), 40)
				Fx.flash(pos, Color3.fromRGB(230, 60, 60), 22, 0.6)
				Fx.dust(pos - Vector3.new(0, 2, 0), 10)
				Fx.ring(pos - Vector3.new(0, 2.5, 0), Color3.fromRGB(230, 60, 60), 9, 0.6)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("heroDeath")
			elseif pos then
				Sfx.playAt("heavy", pos)
			end
		elseif kind == "heroRespawn" and event.seat == MatchStore.mySeat() then
			Fx.sound("heroRise")
			local pos = event.a and HeroView.position(event.a)
			if pos then
				Fx.ring(pos, Color3.fromRGB(255, 225, 140), 10, 0.8)
				Fx.burst(pos, Color3.fromRGB(255, 225, 140), 24)
			end
		elseif kind == "death" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				Fx.dust(Vector3.new(visual.x, 1, visual.z), 10) -- (each falling figure cries out itself)
			end
		elseif kind == "worker" and event.a and event.seat == MatchStore.mySeat() then
			-- stage 9b: a new worker steps out of the Town Hall
			local pos = WorkerView.position(event.a)
			if pos then
				Fx.ring(pos, seatColor(event.seat), 4, 0.45)
				Fx.dust(pos - Vector3.new(0, 1, 0), 3)
			end
			if MatchStore.isStarted() then
				Fx.sound("workerReady")
			end
		elseif kind == "campBack" and event.a then
			-- stage 9b: bandits are back at their ruin: a rough horn there, dust and a dark ring
			local pos = CampView.position(event.a)
			if pos then
				Fx.dust(pos - Vector3.new(0, 1.5, 0), 12)
				Fx.ring(pos - Vector3.new(0, 2, 0), Color3.fromRGB(150, 60, 50), 12, 0.8)
				Sfx.playAt("campBack", pos)
			end
		elseif kind == "workerDeath" and event.a then
			local pos = WorkerView.position(event.a)
			if pos then
				Fx.dust(pos, 6)
				Sfx.playAt("death", pos)
			end
		end
	end
end

-- stage 9b: the finale. When a match ends, fireworks rise over the winners' Town Halls (in
-- their colours, gold and white) and the camera glides there; the results window opens after
-- MatchStore.FINALE seconds.
local FIREWORK = { Color3.fromRGB(255, 214, 90), Color3.fromRGB(255, 255, 255) }
local function firework(at: Vector3, color: Color3)
	local rocket = Instance.new("Part")
	rocket.Name = "FxRocket"
	rocket.Anchored = true
	rocket.CanCollide = false
	rocket.CanQuery = false
	rocket.CanTouch = false
	rocket.CastShadow = false
	rocket.Material = Enum.Material.Neon
	rocket.Color = color
	rocket.Size = Vector3.new(0.4, 1.6, 0.4)
	rocket.CFrame = CFrame.new(at)
	rocket.Parent = folder
	local top = at + Vector3.new(math.random(-6, 6), math.random(30, 40), math.random(-6, 6))
	Sfx.playAt("firework", at)
	TweenService:Create(rocket, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(top),
	}):Play()
	task.delay(0.8, function()
		rocket:Destroy()
		if not holder then
			return
		end
		Fx.burst(top, color, 60)
		Fx.burst(top, FIREWORK[math.random(1, #FIREWORK)], 30)
		Fx.flash(top, color, 60, 0.6)
	end)
end

function Fx.finale(results)
	if not holder or not results or not results.result then
		return
	end
	local halls = {}
	for _, entry in results.result.places or {} do
		if entry.place == 1 then
			local base = MapConfig.baseIdBySeat[entry.seatId]
			local node = base and MapConfig.node(base)
			if node then
				local ground = GroundHeight.at(node.x, node.z)
				table.insert(halls, { at = Vector3.new(node.x, ground + 6, node.z), color = seatColor(entry.seatId) })
			end
		end
	end
	if #halls == 0 then
		return
	end
	-- the camera looks at the winner (mine first, when I won with an ally)
	local look = halls[1]
	for _, entry in results.result.places or {} do
		if entry.place == 1 and entry.seatId == results.yourSeat then
			local base = MapConfig.node(MapConfig.baseIdBySeat[entry.seatId])
			look = { at = Vector3.new(base.x, 0, base.z), color = look.color }
		end
	end
	CameraController.inspect(look.at)
	for k = 0, 6 do
		local hall = halls[k % #halls + 1]
		task.delay(0.15 + k * 0.32, function()
			if holder then
				firework(hall.at, if k % 3 == 2 then FIREWORK[1] else hall.color)
			end
		end)
	end
end

-- The battle staging in SquadView asks for positions and effects through these hooks.
SquadView.positionOf = positionOf
SquadView.onArrow = function(from: Vector3, to: Vector3, army: string?)
	if holder and #arrows < 140 then
		shoot(from, to, false, army)
	end
end
SquadView.onSpark = function(position: Vector3)
	if holder then
		Fx.spark(position)
	end
end
SquadView.onDust = function(position: Vector3, count: number)
	if holder then
		Fx.dust(position, count)
	end
end
SquadView.onFall = function(position: Vector3)
	if holder then
		Sfx.playAt("death", position)
	end
end
SquadView.onHeal = function(position: Vector3)
	if holder then
		Fx.burst(position, Color3.fromRGB(140, 240, 150), 14)
	end
end
local CHIPS = {
	chop = Color3.fromRGB(196, 150, 96), -- wood chips
	pick = Color3.fromRGB(255, 214, 90), -- a glint of gold from the rock
	hammer = Color3.fromRGB(255, 230, 170), -- a spark off the nail
}
WorkerView.onStrike = function(position: Vector3, kind: string)
	if holder and nearView(position, 150) then
		Fx.burst(position, CHIPS[kind] or CHIPS.chop, if kind == "chop" then 3 else 2)
		Sfx.playAt(kind, position)
	end
end
BuildingView.onHammer = function(position: Vector3)
	if holder and nearView(position, 170) then
		Fx.burst(position, CHIPS.hammer, 2)
		Fx.dust(position - Vector3.new(0, 1, 0), 1)
		Sfx.playAt("hammer", position, 0.8)
	end
end
BuildingView.onRaised = function(position: Vector3, span: number)
	if holder then
		Fx.dust(position, math.floor(math.clamp(span, 6, 18)))
		Fx.ring(position, Color3.fromRGB(255, 225, 150), span * 0.75, 0.5)
	end
end
-- stage 9b: a tree creaks as it starts to fall, and lands with leaves, dust and a thud
WorldView.onTreeFall = function(position: Vector3)
	if holder and nearView(position, 140) then
		Sfx.playAt("treeFall", position)
	end
end
local LEAVES = Color3.fromRGB(96, 140, 70)
local SNOW = Color3.fromRGB(236, 242, 250)
WorldView.onTreeLand = function(position: Vector3, height: number)
	if not holder or not nearView(position, 160) then
		return
	end
	local ground = GroundHeight.at(position.X, position.Z)
	local at = Vector3.new(position.X, ground + 1, position.Z)
	local winter = MatchStore.world ~= nil and MatchStore.world.map == "frost"
	Fx.burst(at + Vector3.new(0, 1.5, 0), if winter then SNOW else LEAVES, math.floor(math.clamp(height, 6, 14)))
	Fx.dust(at, math.floor(math.clamp(height * 0.6, 4, 10)))
	shakeNear(at, 0.08, 0.12, 50)
end
BuildingView.onCollapse = function(position: Vector3, span: number)
	if holder then
		Fx.dust(position, math.floor(math.clamp(span * 1.5, 6, 30)))
		Fx.dust(position + Vector3.new(0, span * 0.3, 0), math.floor(math.clamp(span, 4, 18)))
		Fx.smoke(position + Vector3.new(0, span * 0.2, 0), math.floor(math.clamp(span * 0.6, 4, 12)))
	end
end

return Fx
