--!strict
-- The banner rating (GDD section 6): one honest number per season, like the ladders of
-- competitive platforms, not a number that only grows.
--
--   * Everyone starts a season at 1000. A match moves the number by the classic Elo formula:
--     what you got minus what was expected of you against those particular opponents. Beating
--     stronger players gives more, losing to weaker ones costs more.
--   * The changes of the people in one match add up to zero (before rounding), so the ladder
--     does not inflate: nobody gets points that nobody lost. Bots keep a fixed nominal rating
--     and count half.
--   * Sizes: an equal duel +15 / -15; four equal people in FFA: about +20, +7, -7, -20. The
--     most a match can move is 40 (80 in the 5 calibration matches of a season).
--   * Level 1..10 by the number (table below); Legend: the top 100 of level 10 in the season's
--     leaderboard. No hidden "protection": the level always matches the number.
--   * A season lasts 10 weeks; the next one starts at 1000 + half the distance from 1000
--     (2000 -> 1500, 600 -> 800) with 5 calibration matches.
--   * Leaving a ranked match (or standing idle in it) is the last place plus 10 more.
--   * Quick modes keep a hidden skill by the same formula (never shown; it picks bot
--     difficulty).
-- Pure functions; Shared/Profile applies them, the tests check them.

local Elo = {}

Elo.start = 1000
Elo.floor = 100 -- the number never goes below this
Elo.kFfa = 40 -- spread over the N - 1 opponents
Elo.kDuel = 30
Elo.kTeam = 32 -- hidden skill in 2 v 2 (team average against team average)
Elo.botWeight = 0.5
Elo.calibrationMatches = 5
Elo.calibrationFactor = 2
Elo.leavePenalty = 10
Elo.maxChange = 40
Elo.legendTop = 100

-- Level thresholds: the lowest rating of each level.
Elo.levels = { 0, 700, 850, 950, 1050, 1200, 1350, 1500, 1700, 2000 }
Elo.levelNames = {
	"militia",
	"manAtArms",
	"spearman",
	"shieldbearer",
	"knight",
	"champion",
	"centurion",
	"commander",
	"warlord",
	"overlord",
}

-- Seasons: season 1 starts on Monday 2026-12-07 00:00 UTC; each lasts 10 weeks.
Elo.seasonStart = 1796601600
Elo.seasonSeconds = 10 * 7 * 86400

export type Opponent = {
	rating: number,
	place: number,
	bot: boolean?,
}

-- The chance to finish above an opponent (0..1).
function Elo.expected(rating: number, opponent: number): number
	return 1 / (1 + 10 ^ ((opponent - rating) / 400))
end

local function score(myPlace: number, theirPlace: number): number
	if myPlace < theirPlace then
		return 1
	elseif myPlace == theirPlace then
		return 0.5
	end
	return 0
end

local function round(x: number): number
	return if x >= 0 then math.floor(x + 0.5) else -math.floor(-x + 0.5)
end

-- The exact (unrounded) change of one player. `kind`: "ffa" (pairwise against everyone,
-- K spread over the N - 1 opponents) or "duel" (one opponent, K = 30).
function Elo.exactChange(rating: number, place: number, opponents: { Opponent }, kind: string): number
	if #opponents == 0 then
		return 0
	end
	local sum = 0
	for _, o in opponents do
		local w = if o.bot then Elo.botWeight else 1
		sum += (score(place, o.place) - Elo.expected(rating, o.rating)) * w
	end
	if kind == "duel" then
		return Elo.kDuel * sum
	end
	return Elo.kFfa / #opponents * sum
end

export type ChangeOptions = {
	calibrating: boolean?, -- double K
	left: boolean?, -- left the match (or stood idle): the caller passes the last place
}

-- The whole-number change of one player in a ranked match.
function Elo.change(
	rating: number,
	place: number,
	opponents: { Opponent },
	kind: string,
	options: ChangeOptions?
): number
	local opts: ChangeOptions = options or {}
	local exact = Elo.exactChange(rating, place, opponents, kind)
	local limit = Elo.maxChange
	if opts.calibrating then
		exact *= Elo.calibrationFactor
		limit *= Elo.calibrationFactor
	end
	local d = math.clamp(round(exact), -limit, limit)
	if opts.left then
		d -= Elo.leavePenalty
	end
	return d
end

-- The hidden skill change in 2 v 2: my team's average against theirs.
function Elo.teamChange(myTeam: number, theirTeam: number, won: boolean): number
	return round(Elo.kTeam * ((if won then 1 else 0) - Elo.expected(myTeam, theirTeam)))
end

-- A new rating after a change (never under the floor).
function Elo.apply(rating: number, d: number): number
	return math.max(Elo.floor, rating + d)
end

-- Levels ---------------------------------------------------------------------------------------

-- (level 1..10, the lowest rating of it, the lowest rating of the next level or nil at 10).
function Elo.levelOf(rating: number): (number, number, number?)
	local level = 1
	for i, min in Elo.levels do
		if rating >= min then
			level = i
		end
	end
	return level, Elo.levels[level], Elo.levels[level + 1]
end

function Elo.levelName(level: number): string
	return Elo.levelNames[math.clamp(level, 1, #Elo.levelNames)]
end

-- Seasons --------------------------------------------------------------------------------------

-- (season number, its start, its end) at a unix time. Before season 1 it is season 1.
function Elo.seasonOf(unixSeconds: number): (number, number, number)
	local n = math.max(0, math.floor((unixSeconds - Elo.seasonStart) / Elo.seasonSeconds))
	local starts = Elo.seasonStart + n * Elo.seasonSeconds
	return n + 1, starts, starts + Elo.seasonSeconds
end

-- The starting rating of the next season.
function Elo.softReset(rating: number): number
	return round(Elo.start + 0.5 * (rating - Elo.start))
end

return Elo
