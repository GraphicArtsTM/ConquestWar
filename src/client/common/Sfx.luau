--!strict
-- Interface and battle sounds (stages 7m, 8a). The game's own effects come from one sheet asset
-- (Shared/AudioConfig): each plays its region of it. Until the sheet is loaded (or if it never
-- is) the built-in rbxasset sound stands in. All play through one SoundGroup whose volume is the
-- player's setting (profile settings.volume). Repeats of one sound are throttled, so a big
-- battle or a fast clicker never turns into noise.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local AudioConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AudioConfig"))

local Sfx = {}

local PING = "rbxasset://sounds/electronicpingshort.wav"

-- name -> { fallback id, region of the sheet (or none), speed, volume, gap (seconds) }
type Def = { id: string, region: string?, speed: number, volume: number, gap: number }
local DEFS: { [string]: Def } = {
	click = { id = "rbxasset://sounds/clickfast.wav", speed = 1, volume = 0.35, gap = 0.05 },
	buy = { id = PING, region = "coins", speed = 1, volume = 0.5, gap = 0.2 },
	reward = { id = PING, region = "coins", speed = 1.1, volume = 0.5, gap = 0.2 },
	box = { id = PING, region = "coins", speed = 0.8, volume = 0.6, gap = 0.2 },
	error = { id = PING, speed = 0.45, volume = 0.35, gap = 0.3 },
	ping = { id = PING, speed = 1, volume = 0.5, gap = 0.1 },
	capture = { id = PING, region = "capture", speed = 1, volume = 0.55, gap = 0.3 },
	deliver = { id = PING, region = "deliver", speed = 1, volume = 0.55, gap = 0.2 },
	built = { id = PING, region = "built", speed = 1, volume = 0.45, gap = 0.25 },
	alarm = { id = PING, region = "alarm", speed = 1, volume = 0.5, gap = 1.2 },
	clash = { id = "rbxasset://sounds/swordslash.wav", speed = 1, volume = 0.22, gap = 0.16 },
	razed = { id = "rbxasset://sounds/collide.wav", region = "razed", speed = 1, volume = 0.6, gap = 0.4 },
	lastMinute = { id = PING, region = "lastMinute", speed = 1, volume = 0.6, gap = 2 },
	tick = { id = "rbxasset://sounds/clickfast.wav", region = "tick", speed = 1, volume = 0.45, gap = 0.5 },
	victory = { id = PING, region = "victory", speed = 1, volume = 0.7, gap = 3 },
	defeat = { id = PING, region = "defeat", speed = 1, volume = 0.6, gap = 3 },
}

local group: SoundGroup? = nil
local fallbacks: { [string]: Sound } = {}
local regions: { [string]: Sound } = {}
local lastAt: { [string]: number } = {}

local function newSound(g: SoundGroup, name: string, id: string, def: Def): Sound
	local sound = Instance.new("Sound")
	sound.Name = name
	sound.SoundId = id
	sound.PlaybackSpeed = def.speed
	sound.Volume = def.volume
	sound.SoundGroup = g
	sound.Parent = g
	return sound
end

local function setup(): SoundGroup
	if group then
		return group
	end
	local g = Instance.new("SoundGroup")
	g.Name = "FB_Sfx"
	g.Volume = 0.75
	g.Parent = SoundService
	for name, def in DEFS do
		fallbacks[name] = newSound(g, "FB_" .. name, def.id, def)
		local region = def.region and AudioConfig.regions[def.region]
		if region then
			local sound = newSound(g, "FB_sheet_" .. name, AudioConfig.url(AudioConfig.sheet), def)
			sound.PlaybackRegionsEnabled = true
			sound.PlaybackRegion = NumberRange.new(region[1], region[2])
			regions[name] = sound
		end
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
	if not def then
		return
	end
	local t = os.clock()
	if lastAt[name] and t - lastAt[name] < def.gap then
		return
	end
	lastAt[name] = t
	-- the game's own effect once its sheet is loaded; the built-in one until then
	local own = regions[name]
	local sound = if own and own.IsLoaded and own.TimeLength > 0 then own else fallbacks[name]
	sound.TimePosition = if sound == own then (AudioConfig.regions[def.region :: string])[1] else 0
	sound:Play()
end

return Sfx
