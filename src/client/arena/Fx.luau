--!nonstrict
-- Short one-shot effects driven by server events: particle bursts for captures, cargo,
-- new units, fallen squads and razed buildings, projectiles of rangers, towers and town
-- halls, plus a short ping for important moments. Sounds use only
-- built-in rbxasset content; real audio comes with the art pass (stage 5).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local BuildingView = require(script.Parent.BuildingView)
local WorkerView = require(script.Parent.WorkerView)
local HeroView = require(script.Parent.HeroView)

local Fx = {}

local PING = "rbxasset://sounds/electronicpingshort.wav"

local holder: Part
local emitter: ParticleEmitter
local sounds: { [string]: Sound } = {}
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
	for name, speed in { ping = 1, capture = 0.8, deliver = 1.4, built = 1.2, alarm = 0.6 } do
		local sound = Instance.new("Sound")
		sound.Name = "FB_" .. name
		sound.SoundId = PING
		sound.PlaybackSpeed = speed
		sound.Volume = 0.5
		sound.Parent = SoundService
		sounds[name] = sound
	end
end

function Fx.burst(position: Vector3, color: Color3, count: number?)
	holder.CFrame = CFrame.new(position)
	emitter.Color = ColorSequence.new(color)
	emitter:Emit(count or 24)
end

function Fx.sound(name: string)
	local sound = sounds[name]
	if sound then
		pcall(function()
			SoundService:PlayLocalSound(sound)
		end)
	end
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
		return Vector3.new(visual.x, 2.5, visual.z)
	end
	return WorkerView.position(id) or BuildingView.position(id) or HeroView.position(id)
end

local function shoot(from: Vector3, to: Vector3, big: boolean)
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
	local parts, cframes = {}, {}
	for i = #arrows, 1, -1 do
		local arrow = arrows[i]
		arrow.t += dt / arrow.speed
		if arrow.t >= 1 then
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
			local squad = SquadView.visual(event.a)
			local building = if squad then nil else BuildingView.position(event.a)
			if (squad and squad.unitType == "Ranger") or building then
				local from = if squad then Vector3.new(squad.x, 3, squad.z) else building
				local to = positionOf(event.b)
				if from and to then
					shots += 1
					shoot(from, to, building ~= nil)
				end
			end
		end
		if kind == "capture" and event.node then
			local node = MapConfig.node(event.node)
			Fx.burst(Vector3.new(node.x, 4, node.z), seatColor(event.seat), 40)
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
				Fx.burst(Vector3.new(visual.x, 1.5, visual.z), Color3.fromRGB(160, 160, 160), 18)
			end
		end
	end
end

return Fx
