--!strict
-- Music (stages 8a, 9d): the menu theme in the lobby, menu and results; the battle theme in a
-- match. The last minute has its own loop on the battle's grid (120 BPM, 48 bars): both start
-- together, and at the last minute the music crossfades from the next bar line over two bars,
-- beat on beat. In a fight near the view the match music gives way a little. A victory or defeat
-- sting when the results open (the music ducks under it); the countdown ticks and the last
-- minute's gong. Volume: the player's music setting. Nothing waits for the assets to load.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local AudioConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("AudioConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)
local Ambience = require(script.Parent.Ambience)

local Music = {}

local group: SoundGroup
local tracks: { [string]: Sound } = {}
local level: { [string]: number } = { menu = 0, match = 0 }
local cross = 0 -- 0: the battle loop .. 1: the last minute's
local crossAt: number? = nil -- os.clock() of the bar line the crossfade starts on
local crossFor: string? = nil -- the match whose last minute is under way
local fight = 0 -- the fighting near the view, smoothed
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

-- Starts or stops a track by its fade level (battle and tension always together, from 0: in step).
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

-- The last minute: once per match, from the next bar line of the battle loop (the silent
-- last-minute loop is set to the battle's position first, so they are in step to the frame).
local function lastMinute(on: boolean, dt: number)
	local matchId = MatchStore.matchId()
	if not on then
		if level.match <= 0 then
			cross, crossAt, crossFor = 0, nil, nil
		end
		return
	end
	if crossFor ~= matchId then
		crossFor = matchId
		local battle, tension = tracks.battle, tracks.tension
		if level.match < 0.05 or not battle.IsPlaying then
			-- came in during the last minute: it plays from the start
			cross, crossAt = 1, nil
		else
			local position = battle.TimePosition
			tension.TimePosition = position
			cross, crossAt = 0, os.clock() + AudioConfig.barWait(position)
		end
	end
	if crossAt and os.clock() >= crossAt then
		cross = math.min(1, cross + dt / AudioConfig.lastMinuteFade)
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
	local last = running and MatchStore.estimateTick() >= MatchStore.lastMinuteTick()
	local duck = if os.clock() < duckUntil then AudioConfig.stingDuck else 1
	level.menu = approach(level.menu, if mode == "menu" then 1 else 0, dt)
	level.match = approach(level.match, if mode == "battle" then 1 else 0, dt)
	lastMinute(mode == "battle" and last, dt)
	-- the fighting rises fast and settles slowly, so the music does not pump with each blow
	local target = if mode == "battle" then Ambience.fight() else 0
	fight += (target - fight) * math.min(1, dt * (if target > fight then 3 else 0.5))
	local give = 1 - AudioConfig.fightDuck * fight
	local battleGain, tensionGain = AudioConfig.crossfade(cross)
	local base = duck * AudioConfig.musicLevel
	tracks.menu.Volume = level.menu * base
	tracks.battle.Volume = level.match * battleGain * give * base
	tracks.tension.Volume = level.match * tensionGain * give * base
	run({ "menu" }, level.menu > 0)
	run({ "battle", "tension" }, level.match > 0)
end

return Music
