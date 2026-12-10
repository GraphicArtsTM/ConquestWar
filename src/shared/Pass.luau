--!strict
-- The battle pass (GDD section 9, stage 7d): one per rating season (Shared/Elo, 10 weeks), 60
-- levels of 1000 pass xp. Pass xp comes from match xp, quests and the daily login. Two tracks:
--   * free — keys (only here: keys are never paid), item tokens, Embers;
--   * premium — for 800 Embers or Robux; Embers enough for the next season's premium, and shards.
-- Rewards are given as the levels are reached (no claim button); premium bought mid-season gives
-- every premium reward already passed. Only looks and keys: nothing here changes a match.
-- Pure: Shared/Profile applies the rewards.

local Pass = {}

Pass.levels = 60
Pass.xpPerLevel = 1000
Pass.premiumEmbers = 800

export type Reward = {
	embers: number,
	fieldKeys: number,
	royalKeys: number,
	items: number, -- item tokens
	shards: number,
}

local function empty(): Reward
	return { embers = 0, fieldKeys = 0, royalKeys = 0, items = 0, shards = 0 }
end

-- The free track's reward of a level (some levels give nothing on it).
function Pass.free(level: number): Reward
	local r = empty()
	if level == 30 or level == 60 then
		r.royalKeys = 1
	elseif level % 12 == 0 then
		r.fieldKeys = 1
	elseif level % 3 == 0 then
		r.items = 1
	elseif level % 5 == 0 then
		r.embers = 50
	end
	return r
end

-- The premium track's reward of a level (every level gives something): 60 Embers every 3 levels
-- and 300 more at 60 (1500 in all: enough for the next premium), shards on the others.
function Pass.premium(level: number): Reward
	local r = empty()
	if level % 3 == 0 then
		r.embers = 60
	else
		r.shards = 20
	end
	if level == Pass.levels then
		r.embers += 300
	end
	return r
end

-- The level reached with `xp` pass xp (0..60) and the xp into the next level.
function Pass.levelOf(xp: number): (number, number)
	local level = math.min(Pass.levels, xp // Pass.xpPerLevel)
	local into = if level >= Pass.levels then Pass.xpPerLevel else xp - level * Pass.xpPerLevel
	return level, into
end

-- The sum of the rewards of levels from+1 .. to on a track ("free" | "premium").
function Pass.between(track: string, from: number, to: number): Reward
	local total = empty()
	for level = from + 1, math.min(to, Pass.levels) do
		local r = if track == "premium" then Pass.premium(level) else Pass.free(level)
		total.embers += r.embers
		total.fieldKeys += r.fieldKeys
		total.royalKeys += r.royalKeys
		total.items += r.items
		total.shards += r.shards
	end
	return total
end

return Pass
