--!strict
-- Mastery of troops and the hero (GDD section 8, stage 7i). Each troop type and the hero earn
-- mastery points in public matches from the blows they land themselves (MatchSim: 1 per enemy
-- unit or hero slain, 3 per enemy building razed). Levels 1..10: 20 Embers each, a title at 5
-- ("Adept of rangers") and at 10 ("Master of rangers"), and the level shows as a badge next to
-- that type's squads in battle. Nothing here makes a squad stronger. Pure.

local Mastery = {}

Mastery.kinds = { "Guard", "Ranger", "Rider", "Ram", "Hero" }
-- points needed for levels 1..10
Mastery.thresholds = { 10, 40, 90, 160, 260, 400, 580, 800, 1100, 1500 }
Mastery.levelEmbers = 20
Mastery.titleLevels = { 5, 10 }

-- The level (0..10) of `points`.
function Mastery.levelOf(points: number): number
	local level = 0
	for i, need in Mastery.thresholds do
		if points >= need then
			level = i
		end
	end
	return level
end

-- The points of the next level, or nil at level 10.
function Mastery.nextAt(level: number): number?
	return Mastery.thresholds[level + 1]
end

-- The title of a mastery level ("mastery:<kind>:<level>") or nil when the level gives none.
function Mastery.title(kind: string, level: number): string?
	if table.find(Mastery.titleLevels, level) then
		return "mastery:" .. kind .. ":" .. level
	end
	return nil
end

-- The SeatStats key of a kind's points.
function Mastery.statKey(kind: string): string
	return "mastery" .. kind
end

return Mastery
