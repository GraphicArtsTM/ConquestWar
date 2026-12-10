--!strict
-- The collection book (GDD section 8, stage 7j): sets of catalog items. Owning every part of a
-- set gives its title ("col:<id>") and Embers once; sets of Robux-only items give the title
-- only (Embers are never a refund for Robux). Pure: Shared/Profile checks ownership.

local Collection = {}

export type Set = { id: string, items: { string }, embers: number }

Collection.sets = {
	{ id = "sky", items = { "emblem_star", "emblem_moon", "emblem_sun" }, embers = 40 },
	{ id = "beasts", items = { "emblem_wolf", "emblem_bear", "emblem_eagle", "emblem_lion" }, embers = 150 },
	{ id = "realm", items = { "emblem_tree", "emblem_anchor", "emblem_fleur", "emblem_crown" }, embers = 150 },
	{ id = "metals", items = { "frame_bronze", "frame_iron", "frame_silver", "frame_gold" }, embers = 150 },
	{ id = "gems", items = { "frame_jade", "frame_ruby" }, embers = 100 },
	{ id = "legends", items = { "emblem_dragon", "emblem_trident", "frame_aurora", "frame_ember" }, embers = 0 },
} :: { Set }

function Collection.title(id: string): string
	return "col:" .. id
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
