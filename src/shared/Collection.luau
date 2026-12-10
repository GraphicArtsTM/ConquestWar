--!strict
-- The collection book (GDD section 8, stage 7j): sets of catalog items. Owning every part of a
-- set gives its title ("col:<id>") and Embers once; sets of Robux-only items give the title
-- only (Embers are never a refund for Robux). Pure: Shared/Profile checks ownership.

local Collection = {}

export type Set = { id: string, items: { string }, embers: number, event: string? }

Collection.bundlePercent = 30 -- the bundle of the week: its missing parts this much cheaper

Collection.sets = {
	{ id = "sky", items = { "emblem_star", "emblem_moon", "emblem_sun" }, embers = 40 },
	{ id = "beasts", items = { "emblem_wolf", "emblem_bear", "emblem_eagle", "emblem_lion" }, embers = 150 },
	{ id = "realm", items = { "emblem_tree", "emblem_anchor", "emblem_fleur", "emblem_crown" }, embers = 150 },
	{ id = "metals", items = { "frame_bronze", "frame_iron", "frame_silver", "frame_gold" }, embers = 150 },
	{ id = "gems", items = { "frame_jade", "frame_ruby" }, embers = 100 },
	-- capture effects (stage 7v)
	{ id = "signs", items = { "capture_gold", "capture_leaves", "capture_embers", "capture_petals" }, embers = 150 },
	{
		id = "winter",
		items = {
			"emblem_winter_fox",
			"emblem_winter_owl",
			"emblem_winter_snowman",
			"frame_winter_ice",
			"frame_winter_frost",
		},
		embers = 100,
		event = "winter", -- from the event box only: never the bundle of the week
	},
	{ id = "legends", items = { "emblem_dragon", "emblem_trident", "frame_aurora", "frame_ember" }, embers = 0 },
} :: { Set }

function Collection.title(id: string): string
	return "col:" .. id
end

-- The exclusive frame a completed set gives.
function Collection.frame(id: string): string
	return "frame_set_" .. id
end

function Collection.get(id: string?): Set?
	for _, set in Collection.sets do
		if set.id == id then
			return set
		end
	end
	return nil
end

-- The set sold whole in week `week` (Quests.week): the sets with an Embers reward (not event
-- sets), in turn.
function Collection.bundleOf(week: number): Set
	local pool = {}
	for _, set in Collection.sets do
		if set.embers > 0 and not set.event then
			table.insert(pool, set)
		end
	end
	return pool[week % #pool + 1]
end

-- The bundle price of the parts not owned yet: their list prices (`priceOf`) minus the bundle
-- discount; 0 when nothing is missing.
function Collection.bundlePrice(set: Set, owns: (string) -> boolean, priceOf: (string) -> number?): number
	local sum = 0
	for _, id in set.items do
		if not owns(id) then
			sum += priceOf(id) or 0
		end
	end
	return math.floor(sum * (100 - Collection.bundlePercent) / 100 + 0.5)
end

-- How many parts of `set` are owned (`owns` tells one item).
function Collection.progress(set: Set, owns: (string) -> boolean): number
	local n = 0
	for _, id in set.items do
		if owns(id) then
			n += 1
		end
	end
	return n
end

return Collection
