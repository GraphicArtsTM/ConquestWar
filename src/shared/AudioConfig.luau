--!strict
-- The game's own audio (stage 8a): three music loops and one sheet of effects, all synthesized
-- for the game (scripts/audio/synth.py) and uploaded to the owner's account. The effects sheet is
-- one asset: each effect plays its own region of it. The regions are the ones synth.py prints.

local AudioConfig = {}

AudioConfig.music = {
	menu = 81894768987179, -- calm, D dorian: lute, pad, flute (64 s loop)
	battle = 134701968758133, -- A minor, 120 BPM: taiko, strings, horns (64 s loop)
	tension = 113726708881857, -- the last minute's layer: same tempo and length as battle
} :: { [string]: number }

AudioConfig.sheet = 85785722097762

-- effect -> { from, to } in seconds of the sheet
AudioConfig.regions = {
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
} :: { [string]: { number } }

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
