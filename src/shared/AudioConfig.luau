--!strict
-- The game's own audio (stages 8a, 8z): three music loops and one sheet of effects, all synthesized
-- for the game (scripts/audio/synth.py) and uploaded to the owner's account. The effects sheet is
-- one asset: each effect plays its own region of it. The regions are the ones synth.py prints.

local AudioConfig = {}

AudioConfig.music = {
	menu = 81894768987179, -- calm, D dorian: lute, pad, flute (64 s loop)
	battle = 134701968758133, -- A minor, 120 BPM: taiko, strings, horns (64 s loop)
	tension = 113726708881857, -- the last minute's layer: same tempo and length as battle
} :: { [string]: number }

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

AudioConfig.musicLevel = 0.5 -- the loudness of music under the effects at 100%
AudioConfig.fadeSeconds = 1.6
AudioConfig.stingDuck = 0.25 -- music while a victory or defeat sting plays

function AudioConfig.url(id: number): string
	return "rbxassetid://" .. tostring(id)
end

-- What plays (pure, for tests): "battle" while a match of this player runs, "none" in the
-- training (its hints matter more), "menu" everywhere else (lobby, menu, results).
function AudioConfig.mode(running: boolean, tutorial: boolean): string
	if running then
		return if tutorial then "none" else "battle"
	end
	return "menu"
end

return AudioConfig
