--!strict
-- Music (stage 8a): the menu theme in the lobby, menu and results; the battle theme in a match,
-- with the last minute's layer faded in over it (both loops share tempo and length and start
-- together, so they stay in step); a victory or defeat sting when the results open (the music
-- ducks under it); the countdown ticks and the last minute's gong. Volume: the player's music
-- setting. Nothing plays until the assets are loaded; nothing else waits for them.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local AudioConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AudioConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)

local Music = {}

local group: SoundGroup
local tracks: { [string]: Sound } = {}
local level: { [string]: number } = { menu = 0, battle = 0, tension = 0 }
local duckUntil = 0
local stungFor: string? = nil -- the match whose results played their sting
local lastCount: number? = nil
local gongFor: string? = nil -- the match whose last minute was announced

local function make(name: string, id: number): Sound
	local sound = Instance.new("Sound")
	sound.Name = "FB_Music_" .. name
	sound.SoundId = AudioConfig.url(id)
	sound.Looped = true
	sound.Volume = 0
	sound.SoundGroup = group
	sound.Parent = group
	return sound
end

function Music.start()
	group = Instance.new("SoundGroup")
	group.Name = "FB_Music"
	group.Volume = 0.5
	group.Parent = SoundService
	for name, id in AudioConfig.music do
		tracks[name] = make(name, id)
	end
end

-- The music setting, 0..100 (percent).
function Music.setVolume(percent: number)
	if group then
		group.Volume = math.clamp(percent, 0, 100) / 100
	end
end

local function approach(current: number, target: number, dt: number): number
	local step = dt / AudioConfig.fadeSeconds
	if current < target then
		return math.min(target, current + step)
	end
	return math.max(target, current - step)
end

-- Starts or stops a track by its fade level (battle and tension always together).
local function run(names: { string }, on: boolean)
	local first = tracks[names[1]]
	if on and not first.IsPlaying then
		for _, name in names do
			tracks[name].TimePosition = 0
			tracks[name]:Play()
		end
	elseif not on and first.IsPlaying then
		for _, name in names do
			tracks[name]:Stop()
		end
	end
end

local function events()
	local state = MatchStore.state
	local results = MatchStore.results
	-- the sting of my result, once per match
	if results and results.yourSeat and results.matchId ~= stungFor and MatchStore.resultsOpen() then
		stungFor = results.matchId
		local place = nil
		for _, entry in (results.result and results.result.places) or {} do
			if entry.seatId == results.yourSeat then
				place = entry.place
			end
		end
		if place then
			Sfx.play(if place == 1 then "victory" else "defeat")
			duckUntil = os.clock() + 5
		end
	end
	if not state or MatchStore.isTutorial() then
		lastCount = nil
		return
	end
	-- 3, 2, 1: a tick on each new number
	local count = MatchStore.countdownLeft()
	local shown = if count > 0 then math.ceil(count) else nil
	if shown and shown ~= lastCount then
		Sfx.play("tick")
	end
	lastCount = shown
	-- the last minute: a gong, once per match
	local matchId = MatchStore.matchId()
	if
		state.phase == "Running"
		and results == nil
		and matchId ~= gongFor
		and MatchStore.estimateTick() >= MatchStore.lastMinuteTick()
	then
		gongFor = matchId
		Sfx.play("lastMinute")
	end
end

function Music.update(dt: number)
	if not group then
		return
	end
	local ok, err = pcall(events :: any)
	if not ok then
		warn("[GeneralsConquest] Music: " .. tostring(err))
	end
	local state = MatchStore.state
	local running = state ~= nil and state.phase == "Running" and MatchStore.results == nil
	local mode = AudioConfig.mode(running, MatchStore.isTutorial())
	local lastMinute = running and MatchStore.estimateTick() >= MatchStore.lastMinuteTick()
	local duck = if os.clock() < duckUntil then AudioConfig.stingDuck else 1
	local target = {
		menu = if mode == "menu" then 1 else 0,
		battle = if mode == "battle" then 1 else 0,
		tension = if mode == "battle" and lastMinute then 1 else 0,
	}
	for name, sound in tracks do
		level[name] = approach(level[name] or 0, target[name], dt)
		sound.Volume = level[name] * duck * AudioConfig.musicLevel
	end
	run({ "menu" }, level.menu > 0)
	run({ "battle", "tension" }, level.battle > 0 or level.tension > 0)
end

return Music
