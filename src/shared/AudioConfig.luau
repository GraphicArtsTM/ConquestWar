--!strict
-- The game's audio (stages 8a, 8z, 9d). The music: three loops the owner made in Suno, cut and
-- mastered by scripts/audio/suno (stage 9d). The effects: one sheet synthesized for the game
-- (scripts/audio/synth.py); each effect plays its own region of it, as synth.py prints them.

local AudioConfig = {}

AudioConfig.music = {
	menu = 98581971585565, -- "Kingdom's Dawn": 93 BPM, a 52-bar loop (134.19 s)
	battle = 116429017258767, -- "Steel and Ash": set on exactly 120 BPM, 48 bars = 96 s
	tension = 76326398800602, -- "Final Minute": the same grid and length as battle, in step with it
} :: { [string]: number }

-- The battle and last-minute loops share one grid (stage 9d): 120 BPM in 4/4, a bar every 2 s,
-- 48 bars each. Both play from the match's start; the last minute crossfades into its own loop
-- from the next bar line over two bars, so a beat of one lands on a beat of the other.
AudioConfig.musicBar = 2.0
AudioConfig.matchLoop = 96.0
AudioConfig.lastMinuteFade = 4.0
-- the match music gives way to the fighting near the view by up to this share (it never
-- covers the blows, the alarms and the orders the player listens for)
AudioConfig.fightDuck = 0.3
-- stage 9f: the two loads of the match loops can start apart, and two sounds drift over a long
-- match; the silent one is set to the heard one's position past this many seconds
AudioConfig.driftLimit = 0.04

-- stage 8z: the second sheet holds every effect: the first ten again, then the battlefield
-- (blades, arrows, shots, hooves, falls), the workers' tools, orders, events and the interface.
AudioConfig.sheet = 121424078627477

-- effect -> { from, to } in seconds of the sheet (as synth.py prints them)
AudioConfig.regions = {
	capture = { 0.0, 2.4 },
	alarm = { 2.75, 5.15 },
	built = { 5.5, 7.2 },
	coins = { 7.55, 9.15 },
	razed = { 9.5, 11.7 },
	lastMinute = { 12.05, 15.45 },
	tick = { 15.8, 16.25 },
	deliver = { 16.6, 18.4 },
	victory = { 18.75, 23.95 },
	defeat = { 24.3, 29.5 },
	clash1 = { 29.85, 30.57 },
	clash2 = { 30.92, 31.64 },
	clash3 = { 31.99, 32.71 },
	arrow = { 33.06, 33.86 },
	arrowHit = { 34.21, 34.73 },
	shot = { 35.08, 35.88 },
	charge = { 36.23, 38.13 },
	heavy = { 38.48, 40.08 },
	death = { 40.43, 41.23 },
	hitWood = { 41.58, 42.28 },
	hammer = { 42.63, 43.48 },
	chop = { 43.83, 44.43 },
	pick = { 44.78, 45.38 },
	select = { 45.73, 46.35 },
	move = { 46.7, 47.35 },
	attack = { 47.7, 49.25 },
	place = { 49.6, 50.35 },
	train = { 50.7, 52.4 },
	research = { 52.75, 54.75 },
	upgrade = { 55.1, 57.2 },
	rankUp = { 57.55, 59.35 },
	campCleared = { 59.7, 61.9 },
	payout = { 62.25, 64.05 },
	cargo = { 64.4, 66.8 },
	warning = { 67.15, 68.85 },
	centerOpen = { 69.2, 72.8 },
	mineEmpty = { 73.15, 74.85 },
	lost = { 75.2, 77.4 },
	heroDeath = { 77.75, 80.35 },
	heroRise = { 80.7, 82.8 },
	open = { 83.15, 83.7 },
	close = { 84.05, 84.55 },
	click = { 84.9, 85.28 },
	error = { 85.63, 86.33 },
	notify = { 86.68, 87.48 },
	pop = { 87.83, 88.27 },
	signal = { 88.62, 90.02 },
} :: { [string]: { number } }

-- stage 9b: the ambience sheet: four seamless loops of the world (a meadow, a winter wind,
-- running water, a battle a little way off) and a few more effects. Its regions start on whole
-- hundredths of a second, so a loop region loops without a click.
AudioConfig.ambience = {
	sheet = 111087541436367,
	regions = {
		ambField = { 0.0, 20.0 },
		ambWinter = { 20.35, 40.35 },
		ambWater = { 40.7, 60.7 },
		ambBattle = { 61.05, 81.05 },
		treeFall = { 81.4, 84.1 },
		workerReady = { 84.45, 85.75 },
		campBack = { 86.1, 88.7 },
		captureStep1 = { 89.05, 90.65 },
		captureStep2 = { 91.0, 92.6 },
		captureStep3 = { 92.95, 94.55 },
		firework = { 94.9, 97.9 },
	} :: { [string]: { number } },
	loops = { "ambField", "ambWinter", "ambWater", "ambBattle" },
}

-- Until the new sheet passes moderation and loads, the old one (stage 8a) still plays its ten.
AudioConfig.legacy = {
	sheet = 85785722097762,
	regions = {
		capture = { 0.0, 2.4 },
		alarm = { 2.75, 5.15 },
		built = { 5.5, 7.2 },
		coins = { 7.55, 9.15 },
		razed = { 9.5, 11.7 },
		lastMinute = { 12.05, 15.45 },
		tick = { 15.8, 16.75 },
		deliver = { 17.1, 18.9 },
		victory = { 19.25, 24.45 },
		defeat = { 24.8, 30.0 },
	} :: { [string]: { number } },
}

-- What the game can play. `regions` lists sheet regions (one picked at random: a blow never
-- sounds the same twice in a row), `volume` 0..1, `gap` the least seconds between two plays,
-- `jitter` a random pitch spread, `world` a sound placed in the world (heard from where it
-- happens, fading with distance; `reach` studs from the camera's focus), `voices` how many
-- may overlap, `fallback` a built-in sound until the sheet loads.
export type Effect = {
	regions: { string },
	volume: number,
	gap: number,
	jitter: number?,
	world: boolean?,
	reach: number?,
	voices: number?,
	fallback: string?,
	sheet: string?, -- "ambience": a region of the ambience sheet (stage 9b), else the effects sheet
}

local PING = "rbxasset://sounds/electronicpingshort.wav"
local CLICK = "rbxasset://sounds/clickfast.wav"

AudioConfig.effects = {
	-- interface
	click = { regions = { "click" }, volume = 0.4, gap = 0.04, jitter = 0.04, fallback = CLICK },
	open = { regions = { "open" }, volume = 0.28, gap = 0.12 },
	close = { regions = { "close" }, volume = 0.25, gap = 0.12 },
	error = { regions = { "error" }, volume = 0.3, gap = 0.3, fallback = PING },
	notify = { regions = { "notify" }, volume = 0.4, gap = 0.4 },
	pop = { regions = { "pop" }, volume = 0.35, gap = 0.1, jitter = 0.08 },
	-- stage 9a: the box carousel clicks past the marker card by card
	reelTick = { regions = { "click" }, volume = 0.3, gap = 0.028, jitter = 0.06, voices = 4, fallback = CLICK },
	ping = { regions = { "signal" }, volume = 0.5, gap = 0.1, fallback = PING },
	buy = { regions = { "coins" }, volume = 0.5, gap = 0.2, fallback = PING },
	reward = { regions = { "coins" }, volume = 0.5, gap = 0.2, fallback = PING },
	box = { regions = { "coins" }, volume = 0.6, gap = 0.2, fallback = PING },
	-- orders (my own)
	select = { regions = { "select" }, volume = 0.3, gap = 0.15, jitter = 0.05 },
	move = { regions = { "move" }, volume = 0.4, gap = 0.18, jitter = 0.05 },
	attack = { regions = { "attack" }, volume = 0.45, gap = 0.35 },
	place = { regions = { "place" }, volume = 0.55, gap = 0.2 },
	-- events
	capture = { regions = { "capture" }, volume = 0.55, gap = 0.3, fallback = PING },
	deliver = { regions = { "deliver" }, volume = 0.55, gap = 0.2, fallback = PING },
	built = { regions = { "built" }, volume = 0.45, gap = 0.25, fallback = PING },
	alarm = { regions = { "alarm" }, volume = 0.5, gap = 1.2, fallback = PING },
	lastMinute = { regions = { "lastMinute" }, volume = 0.6, gap = 2, fallback = PING },
	tick = { regions = { "tick" }, volume = 0.45, gap = 0.5, fallback = CLICK },
	victory = { regions = { "victory" }, volume = 0.7, gap = 3, fallback = PING },
	defeat = { regions = { "defeat" }, volume = 0.6, gap = 3, fallback = PING },
	train = { regions = { "train" }, volume = 0.4, gap = 0.6 },
	research = { regions = { "research" }, volume = 0.45, gap = 0.5 },
	upgrade = { regions = { "upgrade" }, volume = 0.5, gap = 0.5 },
	rankUp = { regions = { "rankUp" }, volume = 0.4, gap = 0.6 },
	campCleared = { regions = { "campCleared" }, volume = 0.5, gap = 1 },
	payout = { regions = { "payout" }, volume = 0.4, gap = 1 },
	cargo = { regions = { "cargo" }, volume = 0.5, gap = 1.5 },
	warning = { regions = { "warning" }, volume = 0.45, gap = 1.5 },
	centerOpen = { regions = { "centerOpen" }, volume = 0.6, gap = 3 },
	mineEmpty = { regions = { "mineEmpty" }, volume = 0.45, gap = 1 },
	lost = { regions = { "lost" }, volume = 0.5, gap = 1 },
	heroDeath = { regions = { "heroDeath" }, volume = 0.55, gap = 1.5 },
	heroRise = { regions = { "heroRise" }, volume = 0.5, gap = 1.5 },
	-- the battlefield, heard where it happens
	clash = {
		regions = { "clash1", "clash2", "clash3" },
		volume = 0.3,
		gap = 0.07,
		jitter = 0.08,
		world = true,
		reach = 170,
		voices = 4,
		fallback = "rbxasset://sounds/swordslash.wav",
	},
	arrow = { regions = { "arrow" }, volume = 0.22, gap = 0.09, jitter = 0.1, world = true, reach = 160, voices = 3 },
	arrowHit = {
		regions = { "arrowHit" },
		volume = 0.2,
		gap = 0.1,
		jitter = 0.12,
		world = true,
		reach = 140,
		voices = 3,
	},
	shot = { regions = { "shot" }, volume = 0.22, gap = 0.08, jitter = 0.1, world = true, reach = 190, voices = 3 },
	charge = { regions = { "charge" }, volume = 0.5, gap = 0.6, world = true, reach = 200, voices = 2 },
	heavy = { regions = { "heavy" }, volume = 0.55, gap = 0.25, jitter = 0.05, world = true, reach = 190, voices = 2 },
	death = { regions = { "death" }, volume = 0.25, gap = 0.12, jitter = 0.12, world = true, reach = 150, voices = 3 },
	hitWood = { regions = { "hitWood" }, volume = 0.3, gap = 0.15, jitter = 0.1, world = true, reach = 160, voices = 2 },
	hammer = { regions = { "hammer" }, volume = 0.22, gap = 0.3, jitter = 0.08, world = true, reach = 120, voices = 2 },
	chop = { regions = { "chop" }, volume = 0.16, gap = 0.18, jitter = 0.12, world = true, reach = 100, voices = 2 },
	pick = { regions = { "pick" }, volume = 0.14, gap = 0.18, jitter = 0.12, world = true, reach = 100, voices = 2 },
	-- stage 9b: from the ambience sheet
	treeFall = {
		regions = { "treeFall" },
		volume = 0.35,
		gap = 0.5,
		jitter = 0.08,
		world = true,
		reach = 130,
		voices = 2,
		sheet = "ambience",
	},
	workerReady = { regions = { "workerReady" }, volume = 0.3, gap = 0.4, jitter = 0.04, sheet = "ambience" },
	campBack = { regions = { "campBack" }, volume = 0.45, gap = 2, world = true, reach = 260, sheet = "ambience" },
	captureStep1 = { regions = { "captureStep1" }, volume = 0.3, gap = 0.3, sheet = "ambience" },
	captureStep2 = { regions = { "captureStep2" }, volume = 0.32, gap = 0.3, sheet = "ambience" },
	captureStep3 = { regions = { "captureStep3" }, volume = 0.34, gap = 0.3, sheet = "ambience" },
	firework = {
		regions = { "firework" },
		volume = 0.45,
		gap = 0.25,
		jitter = 0.12,
		voices = 3,
		sheet = "ambience",
	},
	razed = {
		regions = { "razed" },
		volume = 0.6,
		gap = 0.4,
		world = true,
		reach = 260,
		voices = 2,
		fallback = "rbxasset://sounds/collide.wav",
	},
} :: { [string]: Effect }

-- How loud a world sound is at `distance` studs from the camera's focus (pure, for tests):
-- full near the focus, fading to nothing at `reach`.
function AudioConfig.falloff(distance: number, reach: number): number
	if distance >= reach then
		return 0
	end
	local t = math.max(0, distance - reach * 0.25) / (reach * 0.75)
	return (1 - t) ^ 2
end

-- stage 9b: how loud each ambience loop plays (0..1, under the effects volume), from what is
-- around the camera (pure, for tests). map: the map key; water: the share of water near the
-- view's focus 0..1; battle: how much fighting goes on near it 0..1; zoom: 0 close .. 1 far.
-- A winter map has its wind instead of the meadow, the desert canyon a softer meadow under a dry
-- wind; a battle near the view drowns the birds.
function AudioConfig.ambienceLevels(map: string?, water: number, battle: number, zoom: number): { [string]: number }
	water = math.clamp(water, 0, 1)
	battle = math.clamp(battle, 0, 1)
	zoom = math.clamp(zoom, 0, 1)
	local near = 1 - 0.45 * zoom -- the land's own sounds are softer from high above
	local calm = 1 - 0.65 * battle
	local winter = map == "frost"
	local desert = map == "canyon"
	local wind = (1 - 0.25 * zoom) * (1 - 0.4 * battle)
	return {
		ambField = if winter then 0 elseif desert then 0.16 * near * calm else 0.3 * near * calm,
		ambWinter = if winter then 0.34 * wind elseif desert then 0.14 * wind else 0,
		ambWater = 0.45 * math.sqrt(water) * near * calm,
		ambBattle = 0.5 * battle,
	}
end

AudioConfig.musicLevel = 0.5 -- the loudness of music under the effects at 100%
AudioConfig.fadeSeconds = 1.6
AudioConfig.stingDuck = 0.25 -- music while a victory or defeat sting plays
AudioConfig.stingSeconds = 5 -- the victory and defeat stings last about this long
AudioConfig.duckRelease = 1.5 -- seconds for the music to come back up after a sting (not a jump)

-- The music under a sting, smoothed (pure, for tests): down in a quarter of a second, back up
-- over duckRelease, so the end of a sting does not switch the music back on at full.
function AudioConfig.duckStep(current: number, target: number, dt: number): number
	if current > target then
		return math.max(target, current - dt * 4)
	end
	return math.min(target, current + dt * (1 - AudioConfig.stingDuck) / AudioConfig.duckRelease)
end

-- How far b is ahead of a in a loop of this length, -length/2 .. length/2 (pure, for tests):
-- 95.9 and 0.1 in a 96 s loop are 0.2 s apart, not 95.8.
function AudioConfig.loopOffset(a: number, b: number, length: number): number
	local d = (b - a) % length
	if d > length / 2 then
		d -= length
	end
	return d
end

-- Seconds from a position in the match loop to its next bar line (pure, for tests); a line
-- closer than a tenth of a second is too near to start on, the one after it is taken.
function AudioConfig.barWait(position: number): number
	local bar = AudioConfig.musicBar
	local wait = bar - (position % bar)
	if wait < 0.1 then
		wait += bar
	end
	return wait
end

-- The battle and last-minute gains at x of the crossfade (0 -> 1): equal power, so the music
-- keeps its loudness through the change.
function AudioConfig.crossfade(x: number): (number, number)
	local t = math.clamp(x, 0, 1) * math.pi / 2
	return math.cos(t), math.sin(t)
end

function AudioConfig.url(id: number): string
	return "rbxassetid://" .. tostring(id)
end

-- What plays (pure, for tests): "battle" while a match of this player runs, "menu" everywhere
-- else (lobby, menu, results). The training (stage 9h) plays the calm menu theme under its
-- lessons and the battle music for its raid (`fighting`).
function AudioConfig.mode(running: boolean, tutorial: boolean, fighting: boolean?): string
	if running then
		if tutorial then
			return if fighting then "battle" else "menu"
		end
		return "battle"
	end
	return "menu"
end

return AudioConfig
