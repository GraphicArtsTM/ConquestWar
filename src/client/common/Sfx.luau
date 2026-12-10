--!strict
-- Interface and battle sounds (stage 7m). Only built-in rbxasset sounds for now (real audio
-- comes with the art pass); all of them play through one SoundGroup whose volume is the
-- player's setting (profile settings.volume). Repeats of one sound are throttled, so a big
-- battle or a fast clicker never turns into noise.

local SoundService = game:GetService("SoundService")

local Sfx = {}

-- name -> { id, speed, volume, gap (seconds between two plays) }
local DEFS = {
	click = { id = "rbxasset://sounds/clickfast.wav", speed = 1, volume = 0.35, gap = 0.05 },
	buy = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 1.3, volume = 0.5, gap = 0.2 },
	reward = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 1.6, volume = 0.5, gap = 0.2 },
	box = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 0.75, volume = 0.6, gap = 0.2 },
	error = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 0.45, volume = 0.35, gap = 0.3 },
	ping = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 1, volume = 0.5, gap = 0.1 },
	capture = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 0.8, volume = 0.5, gap = 0.1 },
	deliver = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 1.4, volume = 0.5, gap = 0.1 },
	built = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 1.2, volume = 0.5, gap = 0.1 },
	alarm = { id = "rbxasset://sounds/electronicpingshort.wav", speed = 0.6, volume = 0.5, gap = 0.5 },
	clash = { id = "rbxasset://sounds/swordslash.wav", speed = 1, volume = 0.22, gap = 0.16 },
	razed = { id = "rbxasset://sounds/collide.wav", speed = 0.6, volume = 0.6, gap = 0.4 },
} :: { [string]: { id: string, speed: number, volume: number, gap: number } }

local group: SoundGroup? = nil
local sounds: { [string]: Sound } = {}
local lastAt: { [string]: number } = {}

local function setup(): SoundGroup
	if group then
		return group
	end
	local g = Instance.new("SoundGroup")
	g.Name = "FB_Sfx"
	g.Volume = 0.75
	g.Parent = SoundService
	for name, def in DEFS do
		local sound = Instance.new("Sound")
		sound.Name = "FB_" .. name
		sound.SoundId = def.id
		sound.PlaybackSpeed = def.speed
		sound.Volume = def.volume
		sound.SoundGroup = g
		sound.Parent = g
		sounds[name] = sound
	end
	group = g
	return g
end

-- The volume setting, 0..100 (percent).
function Sfx.setVolume(percent: number)
	setup().Volume = math.clamp(percent, 0, 100) / 100
end

function Sfx.play(name: string)
	local g = setup()
	if g.Volume <= 0 then
		return
	end
	local def = DEFS[name]
	local sound = sounds[name]
	if not def or not sound then
		return
	end
	local t = os.clock()
	if lastAt[name] and t - lastAt[name] < def.gap then
		return
	end
	lastAt[name] = t
	-- a client-made sound plays only here; Play keeps the group's volume
	sound.TimePosition = 0
	sound:Play()
end

return Sfx
