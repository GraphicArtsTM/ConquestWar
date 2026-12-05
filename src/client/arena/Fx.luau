--!nonstrict
-- Short one-shot effects driven by server events: particle bursts for captures, cargo,
-- recruits and fallen squads, plus a short ping for important moments. Sounds use only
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

local Fx = {}

local PING = "rbxasset://sounds/electronicpingshort.wav"

local holder: Part
local emitter: ParticleEmitter
local sounds: { [string]: Sound } = {}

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
	for name, speed in { ping = 1, capture = 0.8, deliver = 1.4 } do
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

function Fx.onEvents(events)
	for _, event in events do
		local kind = event.kind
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
		elseif kind == "spawn" and event.seat then
			local base = MapConfig.node(MapConfig.baseIdBySeat[event.seat])
			Fx.burst(Vector3.new(base.x, 1, base.z), Color3.fromRGB(200, 185, 150), 16)
		elseif kind == "death" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				Fx.burst(Vector3.new(visual.x, 1.5, visual.z), Color3.fromRGB(160, 160, 160), 18)
			end
		end
	end
end

return Fx
