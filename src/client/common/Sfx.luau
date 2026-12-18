--!strict
-- Interface and battle sounds (stages 7m, 8a, 8z). The game's own effects come from one sheet
-- asset (Shared/AudioConfig): each plays its region of it. Until that sheet is loaded the old
-- sheet (stage 8a) plays the effects it has, then a built-in sound stands in, else nothing.
--
-- Interface sounds play flat. Battlefield sounds (`world` effects) are heard from where they
-- happen: placed at that point in the world, louder near the camera's focus and silent far
-- from it, a few overlapping at most. Every effect picks one of its variations and a slightly
-- different pitch each time, and repeats are throttled, so a big battle never turns into noise.
-- All play through one SoundGroup whose volume is the player's setting.
--
-- Stage 9b: a second sheet, the ambience: effects that name it (`sheet = "ambience"`) play
-- from there, and `Sfx.loop` gives a looping voice of one of its loops (Ambience sets its level).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local AudioConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AudioConfig"))

local Sfx = {}

type Voice = { sound: Sound, attachment: Attachment? }
type Pool = { voices: { Voice }, next: number, from: number }

local group: SoundGroup? = nil
local probes: { [number]: Sound } = {} -- one silent sound per sheet: is it loaded yet?
local pools: { [string]: Pool } = {}
local lastAt: { [string]: number } = {}
local random = Random.new()

local function setup(): SoundGroup
	if group then
		return group
	end
	local g = Instance.new("SoundGroup")
	g.Name = "FB_Sfx"
	g.Volume = 0.75
	g.Parent = SoundService
	for _, id in { AudioConfig.sheet, AudioConfig.legacy.sheet, AudioConfig.ambience.sheet } do
		local probe = Instance.new("Sound")
		probe.Name = "FB_probe_" .. id
		probe.SoundId = AudioConfig.url(id)
		probe.Volume = 0
		probe.SoundGroup = g
		probe.Parent = g
		probes[id] = probe
	end
	group = g
	return g
end

local function loaded(id: number): boolean
	local probe: Sound? = probes[id]
	return probe ~= nil and probe.IsLoaded and probe.TimeLength > 0
end

-- Where a region plays from now: the new sheet, the old one, or nothing.
local function source(region: string, sheet: string?): (string?, { number }?)
	if sheet == "ambience" then
		local amb = AudioConfig.ambience
		if loaded(amb.sheet) then
			return AudioConfig.url(amb.sheet), amb.regions[region]
		end
		return nil, nil
	end
	if loaded(AudioConfig.sheet) then
		return AudioConfig.url(AudioConfig.sheet), AudioConfig.regions[region]
	end
	local old = AudioConfig.legacy.regions[region]
	if old and loaded(AudioConfig.legacy.sheet) then
		return AudioConfig.url(AudioConfig.legacy.sheet), old
	end
	return nil, nil
end

-- A pool of voices for one sound (a sheet region or a built-in file), made when first needed.
local function poolFor(key: string, id: string, range: { number }?, count: number, world: boolean): Pool
	local existing = pools[key]
	if existing then
		return existing
	end
	local g = setup()
	local pool: Pool = { voices = {}, next = 1, from = if range then range[1] else 0 }
	for i = 1, count do
		local sound = Instance.new("Sound")
		sound.Name = "FB_" .. key .. "_" .. i
		sound.SoundId = id
		sound.SoundGroup = g
		if range then
			sound.PlaybackRegionsEnabled = true
			sound.PlaybackRegion = NumberRange.new(range[1], range[2])
		end
		local attachment: Attachment? = nil
		if world then
			-- our own falloff sets the loudness: Roblox's only pans it left and right
			sound.RollOffMode = Enum.RollOffMode.Linear
			sound.RollOffMinDistance = 600
			sound.RollOffMaxDistance = 1200
			local a = Instance.new("Attachment")
			a.Name = "FB_SfxAt"
			a.Parent = Workspace.Terrain
			sound.Parent = a
			attachment = a
		else
			sound.Parent = g
		end
		table.insert(pool.voices, { sound = sound, attachment = attachment })
	end
	pools[key] = pool
	return pool
end

-- The volume setting, 0..100 (percent).
function Sfx.setVolume(percent: number)
	setup().Volume = math.clamp(percent, 0, 100) / 100
end

local function start(name: string, position: Vector3?, gain: number)
	local g = setup()
	if g.Volume <= 0 then
		return
	end
	local def = AudioConfig.effects[name]
	if not def then
		return
	end
	local t = os.clock()
	if lastAt[name] and t - lastAt[name] < def.gap then
		return
	end
	local level = def.volume * gain
	if position and def.world then
		local camera = Workspace.CurrentCamera
		if camera then
			local focus = camera.Focus.Position
			local d = Vector3.new(position.X - focus.X, 0, position.Z - focus.Z).Magnitude
			level *= AudioConfig.falloff(d, def.reach or 160)
		end
		if level < 0.02 then
			return -- too far to hear: no voice is spent on it
		end
	end
	lastAt[name] = t
	local region = def.regions[random:NextInteger(1, #def.regions)]
	local id, range = source(region, def.sheet)
	local key
	if id then
		key = name .. ":" .. id .. ":" .. region -- per effect: its own voices (click and reelTick share a region)
	elseif def.fallback then
		id, key = def.fallback, "fallback:" .. name
	else
		return -- the sheet is not here yet and nothing stands in
	end
	local world = def.world == true and position ~= nil
	local pool = poolFor(key .. (if world then ":w" else ""), id :: string, range, def.voices or 1, world)
	local voice = pool.voices[pool.next]
	pool.next = pool.next % #pool.voices + 1
	local sound = voice.sound
	if voice.attachment and position then
		voice.attachment.WorldPosition = position
	end
	sound.Volume = level
	sound.PlaybackSpeed = 1 + (random:NextNumber() * 2 - 1) * (def.jitter or 0)
	sound.TimePosition = pool.from
	sound:Play()
end

-- stage 9b: a looping voice of an ambience loop, made once the ambience sheet has loaded (nil
-- until then: ask again later). It starts silent and playing; the caller sets its Volume.
local loops: { [string]: Sound } = {}
function Sfx.loop(region: string): Sound?
	local existing = loops[region]
	if existing then
		return existing
	end
	local amb = AudioConfig.ambience
	local range = amb.regions[region]
	if not range or not loaded(amb.sheet) then
		return nil
	end
	local g = setup()
	local sound = Instance.new("Sound")
	sound.Name = "FB_loop_" .. region
	sound.SoundId = AudioConfig.url(amb.sheet)
	sound.SoundGroup = g
	sound.PlaybackRegionsEnabled = true
	sound.PlaybackRegion = NumberRange.new(range[1], range[2])
	sound.LoopRegion = NumberRange.new(range[1], range[2])
	sound.Looped = true
	sound.Volume = 0
	sound.Parent = g
	-- each loop starts at its own point, so two of them never swell together
	sound.TimePosition = range[1] + random:NextNumber() * (range[2] - range[1]) * 0.9
	sound:Play()
	loops[region] = sound
	return sound
end

-- A flat sound (the interface, my own orders and events).
function Sfx.play(name: string)
	start(name, nil, 1)
end

-- A sound of the battlefield at `position` (a flat one if the effect is not a world sound).
function Sfx.playAt(name: string, position: Vector3, gain: number?)
	start(name, position, gain or 1)
end

return Sfx
