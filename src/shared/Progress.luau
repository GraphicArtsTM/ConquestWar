--!strict
-- Player progress rules (GDD section 8): the level curve, level steps and track rewards, the
-- reward of a match and who qualifies for it. Pure functions; the profile (Shared/Profile)
-- and the servers use them, the tests check them.

local RulesConfig = require("./RulesConfig")

local Progress = {}

export type Reward = { xp: number, embers: number, firstWin: boolean }

export type LevelReward = {
	embers: number,
	fieldKeys: number,
	royalKeys: number,
	items: number, -- cosmetic items, granted once the shop exists (stage 7)
	title: string?,
}

-- Levels ---------------------------------------------------------------------------------------

local CURVE_END = 20
local LATE_STEP = 900

-- Total xp needed to reach `level` (level 1 = 0).
function Progress.xpForLevel(level: number): number
	if level <= 1 then
		return 0
	end
	local n = math.min(level, CURVE_END) - 1
	local base = 100 * n + 25 * n * (n - 1) / 2
	if level > CURVE_END then
		base += LATE_STEP * (level - CURVE_END)
	end
	return base
end

-- (level, xp into the level, xp the level needs)
function Progress.levelOf(xp: number): (number, number, number)
	local level = 1
	while Progress.xpForLevel(level + 1) <= xp do
		level += 1
	end
	local from = Progress.xpForLevel(level)
	return level, xp - from, Progress.xpForLevel(level + 1) - from
end

-- Steps of the "Commander's path" by level: locale key suffix.
local STEPS = {
	{ from = 100, id = "keeper" },
	{ from = 50, id = "warlord" },
	{ from = 20, id = "marshal" },
	{ from = 10, id = "captain" },
	{ from = 5, id = "sentry" },
	{ from = 1, id = "recruit" },
}

function Progress.step(level: number): string
	for _, s in STEPS do
		if level >= s.from then
			return s.id
		end
	end
	return "recruit"
end

-- What reaching `level` gives on the track.
function Progress.levelReward(level: number): LevelReward
	local r: LevelReward = { embers = 0, fieldKeys = 0, royalKeys = 0, items = 0, title = nil }
	if level > 100 then
		r.embers = 25
	elseif level == 100 then
		r.items = 1
		r.title = "keeper"
	elseif level % 25 == 0 then
		r.royalKeys = 1
		r.embers = 300
	elseif level % 10 == 0 then
		r.items = 1
	elseif level % 5 == 0 then
		r.fieldKeys = 1
	else
		r.embers = 20
	end
	return r
end

-- Modes open by level (GDD: 2 v 2 and custom from 5, ranked from 10). Not enforced while
-- RulesConfig.enforceUnlocks is off (closed beta: everyone tries everything).
local UNLOCK = { quick_ffa = 1, quick_2v2 = 5, custom = 5, ranked_ffa = 10, ranked_duel = 10 }

function Progress.unlockLevel(modeId: string): number
	return UNLOCK[modeId] or 1
end

function Progress.unlocked(level: number, modeId: string): boolean
	return not RulesConfig.enforceUnlocks or level >= Progress.unlockLevel(modeId)
end

-- Match reward ---------------------------------------------------------------------------------

local FFA_XP = { 120, 100, 85, 70 }
-- Embers are small numbers on purpose (no inflation): a match gives 14..31, a day of play
-- about 120, and no reward grows with the level or with time.
local FFA_EMBERS = { 26, 22, 18, 14 }
Progress.firstWinBonus = 100 -- xp
Progress.firstWinEmbers = 20
Progress.rankedBonus = 0.2

-- The reward of one qualified player. `place` is 1 for a win in team modes and duels.
function Progress.matchReward(modeId: string, place: number, firstWinToday: boolean): Reward
	local xp, embers = 0, 0
	if modeId == "quick_ffa" or modeId == "ranked_ffa" then
		local i = math.clamp(place, 1, 4)
		xp, embers = FFA_XP[i], FFA_EMBERS[i]
	elseif modeId == "quick_2v2" then
		xp, embers = if place == 1 then 115 else 80, if place == 1 then 24 else 16
	elseif modeId == "ranked_duel" then
		xp, embers = if place == 1 then 100 else 70, if place == 1 then 22 else 14
	else
		return { xp = 0, embers = 0, firstWin = false } -- custom games and training give nothing
	end
	if modeId == "ranked_ffa" or modeId == "ranked_duel" then
		xp = math.floor(xp * (1 + Progress.rankedBonus) + 0.5)
		embers = math.floor(embers * (1 + Progress.rankedBonus) + 0.5)
	end
	local firstWin = firstWinToday and place == 1
	if firstWin then
		xp += Progress.firstWinBonus
		embers += Progress.firstWinEmbers
	end
	return { xp = xp, embers = embers, firstWin = firstWin }
end

-- Participation (GDD): the player drove the seat at least half of their time in the match
-- (at least 180 s, or until they were knocked out), gave useful orders in three different
-- minutes (fewer when their time in the match was shorter: a duel won at 2:30 asks for
-- three, one lost at 1:40 for two) and stayed to the result. Times in ticks.
function Progress.qualified(controlTicks: number, seatTicks: number, usefulMinutes: number, stayed: boolean): boolean
	if not stayed or seatTicks <= 0 then
		return false
	end
	local need = math.min(seatTicks, math.max(seatTicks * 0.5, 180 * RulesConfig.ticksPerSecond))
	local minutes = math.clamp(math.ceil(seatTicks / (60 * RulesConfig.ticksPerSecond)), 1, 3)
	return controlTicks >= need and usefulMinutes >= minutes
end

-- The UTC day number of a unix time (a new day starts at 00:00 UTC).
function Progress.day(unixSeconds: number): number
	return math.floor(unixSeconds / 86400)
end

return Progress
