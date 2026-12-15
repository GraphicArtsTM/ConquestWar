--!strict
-- The battle pass (GDD section 9, stage 7d): one per rating season (Shared/Elo, 10 weeks), 60
-- levels of 1000 pass xp. Pass xp comes from match xp, quests and the daily login. Two tracks:
--   * free — keys (only here: keys are never paid), item tokens, Embers, shards;
--   * premium — for 800 Embers or Robux; Embers enough for the next season's premium, and shards.
-- Stage 8r: both tracks also give the pass's own emblems, frames and capture effects (only from
-- here) and +50% xp boosts; after the last level a bonus chest every 2000 pass xp.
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
	boostMinutes: number, -- +50% match xp for this long (stage 8r)
	looks: { string }, -- the pass's own items (stage 8r): emblems, frames, capture effects
}

local function empty(): Reward
	return { embers = 0, fieldKeys = 0, royalKeys = 0, items = 0, shards = 0, boostMinutes = 0, looks = {} }
end

-- Stage 8r: the special levels of each track — the pass's own looks (exclusive: never sold, in
-- boxes or forged; Shared/Catalog, source "pass") and xp boosts. Faction sets are never here.
type Special = { look: string?, boostMinutes: number? }
Pass.freeSpecial = {
	[7] = { boostMinutes = 30 },
	[14] = { look = "emblem_pass_boar" },
	[26] = { look = "capture_pass_banner" },
	[38] = { look = "frame_pass_field" },
	[49] = { boostMinutes = 30 },
} :: { [number]: Special }
Pass.premiumSpecial = {
	[1] = { boostMinutes = 60 },
	[5] = { look = "emblem_pass_serpent" },
	[10] = { boostMinutes = 60 },
	[20] = { look = "capture_pass_blast" },
	[25] = { look = "frame_pass_war" },
	[35] = { look = "emblem_pass_scorpion" },
	[40] = { boostMinutes = 120 },
	[50] = { look = "capture_pass_storm" },
	[60] = { look = "frame_pass_conqueror" },
} :: { [number]: Special }
-- A free level with nothing else gives a few shards (stage 8r: no empty cell on the track).
Pass.freeShards = 10
Pass.premiumShards = 25
-- A look of the pass already owned (from an earlier season) gives shards instead.
Pass.ownedShards = 60

local function special(r: Reward, s: Special?): boolean
	if not s then
		return false
	end
	if s.look then
		table.insert(r.looks, s.look)
	end
	r.boostMinutes += s.boostMinutes or 0
	return true
end

-- The free track's reward of a level: keys (only here), item tokens, Embers, the pass's own
-- looks and boosts, shards on the rest.
function Pass.free(level: number): Reward
	local r = empty()
	if special(r, Pass.freeSpecial[level]) then
		return r
	end
	if level == 30 or level == 60 then
		r.royalKeys = 1
	elseif level % 12 == 0 then
		r.fieldKeys = 1
	elseif level % 3 == 0 then
		r.items = 1
	elseif level % 5 == 0 then
		r.embers = 50
	else
		r.shards = Pass.freeShards
	end
	return r
end

-- The premium track's reward of a level: 60 Embers every 3 levels and 300 more at 60 (1500 in
-- all: enough for the next premium), the pass's own looks and boosts, shards on the others.
function Pass.premium(level: number): Reward
	local r = empty()
	if level % 3 == 0 then
		r.embers = 60
	elseif not special(r, Pass.premiumSpecial[level]) then
		r.shards = Pass.premiumShards
	end
	if level == Pass.levels then
		r.embers += 300
		special(r, Pass.premiumSpecial[level])
	end
	return r
end

-- Bonus chests after the last level (stage 8r): one every `bonusXp` pass xp to the season's
-- end, for everyone; every third one holds a field key, the others shards and Embers.
Pass.bonusXp = 2000

function Pass.bonusCount(xp: number): number
	return math.max(0, xp - Pass.levels * Pass.xpPerLevel) // Pass.bonusXp
end

function Pass.bonus(n: number): Reward
	local r = empty()
	if n % 3 == 0 then
		r.fieldKeys = 1
	else
		r.shards = 25
		r.embers = 20
	end
	return r
end

-- Adds `b` into `a`.
function Pass.add(a: Reward, b: Reward)
	a.embers += b.embers
	a.fieldKeys += b.fieldKeys
	a.royalKeys += b.royalKeys
	a.items += b.items
	a.shards += b.shards
	a.boostMinutes += b.boostMinutes
	for _, id in b.looks do
		table.insert(a.looks, id)
	end
end

Pass.empty = empty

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
		Pass.add(total, if track == "premium" then Pass.premium(level) else Pass.free(level))
	end
	return total
end

return Pass
