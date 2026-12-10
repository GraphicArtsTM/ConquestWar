--!strict
-- Achievements (GDD section 8, stage 7g): lasting marks of the profile, each with a title
-- ("ach:<id>") and a reward: Embers for the first steps, a Royal key for the long ones (keys
-- only by play). Pure: Shared/Profile counts the numbers and gives the rewards. Only what the
-- player did themself in public matches counts (Profile.applyMatch).

local Achievements = {}

export type Counts = {
	captures: number,
	deliveries: number,
	wins: number, -- first places in public modes
	townHalls: number,
	heroKills: number,
	gold: number,
	wins2v2: number,
	winsDuel: number,
	seasonMatches: number, -- public matches in the current season
	top100: number, -- 1 once the player was in a season's top 100 (the leaderboard)
	friendWins: number, -- public wins together with the lobby party mate (stage 7q)
	frostWins: number, -- public wins on the Frost Vale (stage 7v)
	commends: number, -- commends other players gave after matches (stage 7w)
}

export type Def = {
	id: string,
	stat: string, -- a key of Counts
	target: number,
	embers: number,
	royalKeys: number,
}

Achievements.list = {
	{ id = "first_beacon", stat = "captures", target = 1, embers = 30, royalKeys = 0 },
	{ id = "arena_winner", stat = "wins", target = 1, embers = 30, royalKeys = 0 },
	{ id = "courier", stat = "deliveries", target = 25, embers = 60, royalKeys = 0 },
	{ id = "wall_breaker", stat = "townHalls", target = 10, embers = 0, royalKeys = 1 },
	{ id = "hero_hunter", stat = "heroKills", target = 50, embers = 0, royalKeys = 1 },
	{ id = "economist", stat = "gold", target = 100000, embers = 0, royalKeys = 1 },
	{ id = "team_player", stat = "wins2v2", target = 25, embers = 0, royalKeys = 1 },
	{ id = "duelist", stat = "winsDuel", target = 25, embers = 0, royalKeys = 1 },
	{ id = "season_veteran", stat = "seasonMatches", target = 100, embers = 0, royalKeys = 1 },
	{ id = "legend", stat = "top100", target = 1, embers = 0, royalKeys = 1 },
	{ id = "brothers", stat = "friendWins", target = 10, embers = 0, royalKeys = 1 },
	{ id = "ice_conqueror", stat = "frostWins", target = 10, embers = 0, royalKeys = 1 },
	-- given by others, so only a title: nothing to farm with friends (stage 7w)
	{ id = "respected", stat = "commends", target = 25, embers = 0, royalKeys = 0 },
} :: { Def }

local byId: { [string]: Def } = {}
for _, def in Achievements.list do
	byId[def.id] = def
end

function Achievements.get(id: string): Def?
	return byId[id]
end

-- The title an achievement gives.
function Achievements.title(id: string): string
	return "ach:" .. id
end

-- The value of an achievement's number in `counts`.
function Achievements.value(def: Def, counts: Counts): number
	return (counts :: any)[def.stat] or 0
end

-- The achievements reached in `counts` and not in `earned` yet, in list order.
function Achievements.newly(counts: Counts, earned: { string }): { Def }
	local out = {}
	for _, def in Achievements.list do
		if not table.find(earned, def.id) and Achievements.value(def, counts) >= def.target then
			table.insert(out, def)
		end
	end
	return out
end

return Achievements
