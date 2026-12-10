--!nonstrict
-- Short one-shot effects driven by server events: particle bursts for captures, cargo,
-- new units, fallen squads and razed buildings, projectiles of rangers, towers and town
-- halls, plus a short ping for important moments. Sounds use only
-- built-in rbxasset content; real audio comes with the art pass (stage 5).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local Catalog = require(Shared:WaitForChild("Catalog"))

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

local Fx = {}

local holder: Part
local emitter: ParticleEmitter
local sparkEmitter: ParticleEmitter -- blade on blade, blade on shield
local dustEmitter: ParticleEmitter -- falls, hooves, arrows landing
local captureHolder: Part -- capture effects (stage 7v): their own emitter, styles change it
local captureEmitter: ParticleEmitter
local folder: Folder
local arrows: { { part: BasePart, from: Vector3, to: Vector3, t: number, speed: number } } = {}
local arrowPool: { BasePart } = {}
local HIDDEN = CFrame.new(0, -500, 0)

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

function Fx.spark(position: Vector3)
	local n = take(7)
	if n <= 0 then
		return
	end
	holder.CFrame = CFrame.new(position)
	sparkEmitter:Emit(n)
	-- the clash is heard only near the view (throttled in Sfx)
	local camera = Workspace.CurrentCamera
	if camera and (camera.Focus.Position - position).Magnitude < 110 then
		Sfx.play("clash")
	end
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

local function shoot(from: Vector3, to: Vector3, big: boolean)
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
		part.Color = Color3.fromRGB(240, 230, 200)
		part.Parent = folder
	end
	part.Size = if big then Vector3.new(0.3, 0.3, 3) else Vector3.new(0.18, 0.18, 2.4)
	local speed = math.max(0.2, (to - from).Magnitude / 60)
	table.insert(arrows, { part = part, from = from, to = to, t = 0, speed = speed })
end

function Fx.update(dt: number)
	particlesLeft = PARTICLE_BUDGET
	local parts, cframes = {}, {}
	local landed = 0
	for i = #arrows, 1, -1 do
		local arrow = arrows[i]
		arrow.t += dt / arrow.speed
		if arrow.t >= 1 then
			if landed < 6 then
				landed += 1
				Fx.dust(arrow.to - Vector3.new(0, 1.4, 0), 1)
			end
			table.insert(parts, arrow.part)
			table.insert(cframes, HIDDEN)
			table.insert(arrowPool, arrow.part)
			table.remove(arrows, i)
		else
			local pos = arrow.from:Lerp(arrow.to, arrow.t) + Vector3.new(0, math.sin(arrow.t * math.pi) * 3, 0)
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
					shoot(building, to, true)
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
			end
		end
		if kind == "upgraded" then
			local pos = if event.node
				then Vector3.new(MapConfig.node(event.node).x, 6, MapConfig.node(event.node).z)
				else BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(255, 215, 90), 45)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("built")
			end
		elseif kind == "capture" and event.node then
			local node = MapConfig.node(event.node)
			-- the capturer's effect (stage 7v); "classic looks" shows the plain one
			local look = MatchStore.seatLook(event.seat)
			local ground = GroundHeight.at(node.x, node.z) -- a beacon on a hill: not under the ground
			Fx.capture(Vector3.new(node.x, ground + 4, node.z), seatColor(event.seat), look.capture, node.radius)
			if event.seat == MatchStore.mySeat() then
				Fx.sound("capture")
			end
		elseif kind == "cargoSpawn" then
			Fx.burst(Vector3.new(0, 5, 0), Color3.fromRGB(120, 230, 255), 50)
			Fx.sound("ping")
		elseif kind == "cargoDelivered" and event.seat then
			local base = MapConfig.node(MapConfig.baseIdBySeat[event.seat])
			Fx.burst(Vector3.new(base.x, 6, base.z), Color3.fromRGB(120, 230, 255), 60)
			if event.seat == MatchStore.mySeat() then
				Fx.sound("deliver")
			end
		elseif kind == "spawn" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				Fx.burst(Vector3.new(visual.x, 1, visual.z), Color3.fromRGB(200, 185, 150), 16)
			end
		elseif kind == "built" and event.a then
			local pos = BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(240, 220, 150), 30)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("built")
			end
		elseif kind == "razed" and event.a then
			local pos = BuildingView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(110, 100, 90), 50)
				Fx.burst(pos, Color3.fromRGB(255, 150, 60), 20)
				local camera = Workspace.CurrentCamera
				if camera and (camera.Focus.Position - pos).Magnitude < 160 then
					Fx.sound("razed")
				end
			end
		elseif kind == "eliminated" then
			Fx.sound("alarm")
		elseif kind == "heroDeath" and event.a then
			local pos = HeroView.position(event.a)
			if pos then
				Fx.burst(pos, Color3.fromRGB(230, 60, 60), 40)
			end
			if event.seat == MatchStore.mySeat() then
				Fx.sound("alarm")
			end
		elseif kind == "heroRespawn" and event.seat == MatchStore.mySeat() then
			Fx.sound("built")
		elseif kind == "death" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				Fx.dust(Vector3.new(visual.x, 1, visual.z), 10)
			end
		end
	end
end

-- The battle staging in SquadView asks for positions and effects through these hooks.
SquadView.positionOf = positionOf
SquadView.onArrow = function(from: Vector3, to: Vector3)
	if holder and #arrows < 140 then
		shoot(from, to, false)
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
SquadView.onHeal = function(position: Vector3)
	if holder then
		Fx.burst(position, Color3.fromRGB(140, 240, 150), 14)
	end
end
BuildingView.onCollapse = function(position: Vector3, span: number)
	if holder then
		Fx.dust(position, math.floor(math.clamp(span * 1.5, 6, 30)))
		Fx.dust(position + Vector3.new(0, span * 0.3, 0), math.floor(math.clamp(span, 4, 18)))
	end
end

return Fx
