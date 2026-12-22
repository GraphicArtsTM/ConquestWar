--!strict
-- Roblox badges (stage 9r): shown on the player's Roblox profile. Each mirrors a moment the
-- profile already keeps (an achievement, the community reward, the first visit), so a badge
-- is given whenever the profile says so — also to players who earned it before the badge
-- existed. An id of 0: the badge is not created yet, nothing is given.

local Badges = {}

export type Def = {
	key: string,
	id: number,
	achievement: string?, -- given with this achievement (Shared/Achievements id)
	group: boolean?, -- given with the community reward (Shared/Group)
	visit: boolean?, -- given on the first visit
}

Badges.list = {
	{ key = "welcome", id = 27352268592990, visit = true },
	{ key = "first_beacon", id = 2987521476366218, achievement = "first_beacon" },
	{ key = "arena_winner", id = 449271093993091, achievement = "arena_winner" },
	{ key = "brothers", id = 2791560154752397, achievement = "brothers" },
	{ key = "community", id = 386241763864079, group = true },
	{ key = "legend", id = 0, achievement = "legend" }, -- the next day's free badge
} :: { Def }

-- The badge ids a profile has earned (created badges only).
function Badges.due(data: { achievements: { string }, groupReward: boolean }): { number }
	local ids = {}
	for _, def in Badges.list do
		if def.id > 0 then
			local earned = def.visit == true
				or (def.group == true and data.groupReward)
				or (def.achievement ~= nil and table.find(data.achievements, def.achievement) ~= nil)
			if earned then
				table.insert(ids, def.id)
			end
		end
	end
	return ids
end

return Badges
