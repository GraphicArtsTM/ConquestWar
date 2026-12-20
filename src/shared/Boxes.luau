--!strict
-- Boxes, keys, shards and the Forge (GDD section 9, stage 7c). A box opens only with its key, and
-- keys come only from play (levels, the login row, weekly quests): never for Robux or Embers, so
-- a box is a free reward, not a paid random item. The odds are shown on every box before it is
-- opened; a legendary item is guaranteed by the pity counter. A repeat of an item already owned
-- turns into shards; the Forge turns shards into a chosen common, rare or epic item.
-- Pure: the server passes its random numbers in (`roll(n)` gives 1..n), the tests pass theirs.

local Catalog = require("./Catalog")
local Events = require("./Events")

local Boxes = {}

export type Kind = "field" | "royal" | "event"

export type Box = {
	key: string, -- the key it needs (Profile keys.field / keys.royal)
	picks: number, -- items inside
	odds: { [string]: number }, -- rarity -> per mille (sums to 1000)
	atLeast: string?, -- every pick is at least this rarity (the royal box: rare)
	pity: number, -- a legendary item is guaranteed on this box at the latest (0: no guarantee)
	event: boolean?, -- the event box: the running event's items only (stage 7l)
}

Boxes.kinds = { "field", "royal" } :: { Kind }

Boxes.boxes = {
	field = {
		key = "field",
		picks = 1,
		odds = { common = 620, rare = 280, epic = 80, legendary = 20 },
		pity = 40,
	},
	royal = {
		key = "royal",
		picks = 2,
		odds = { rare = 700, epic = 220, legendary = 80 },
		atLeast = "rare",
		pity = 20,
	},
	event = {
		key = "event",
		picks = 1,
		odds = { rare = 650, epic = 350 },
		atLeast = "rare",
		pity = 0,
		event = true,
	},
} :: { [string]: Box }

-- Shards for a repeat, by its rarity; the Forge prices by rarity (about four repeats of a rarity
-- forge one item of it).
Boxes.shardsFor = { common = 10, rare = 25, epic = 60, legendary = 150 } :: { [string]: number }
Boxes.forgePrices = { common = 40, rare = 100, epic = 240 } :: { [string]: number }

Boxes.rarityOrder = { "common", "rare", "epic", "legendary" }

-- The items a box can give of a rarity (every catalog item of it, Robux ones included).
function Boxes.itemsOf(rarity: string): { string }
	local list = {}
	for _, item in Catalog.items do
		if item.rarity == rarity and not item.exclusive then
			table.insert(list, item.id)
		end
	end
	return list
end

-- The rarity of one pick: by the odds, or legendary when the pity counter says so.
function Boxes.rollRarity(box: Box, roll: (number) -> number, forceLegendary: boolean): string
	if forceLegendary then
		return "legendary"
	end
	local r = roll(1000)
	local acc = 0
	for _, rarity in Boxes.rarityOrder do
		acc += box.odds[rarity] or 0
		if r <= acc then
			return rarity
		end
	end
	return box.atLeast or "common"
end

export type Pick = { id: string, rarity: string, repeated: boolean, shards: number }

-- The items of event `eventId` of one rarity.
function Boxes.eventItemsOf(eventId: string, rarity: string, now: number?): { string }
	local ids = {}
	for _, item in Catalog.items do
		if
			item.event == eventId
			and item.rarity == rarity
			and not item.trail
			and not item.source -- given (a gift, the shared goal), never rolled
			and (item.after == nil or (now ~= nil and now >= item.after)) -- the second wave
		then
			table.insert(ids, item.id)
		end
	end
	return ids
end

-- Opens a box over the owned list (a function: is it owned?) and the pity count before it (boxes
-- since the last legendary). Prefers items not owned yet within the rolled rarity, so a repeat
-- happens only when that whole rarity is owned (or was just given by this same box). Returns the
-- picks and the new pity count.
function Boxes.open(
	kind: string,
	owns: (string) -> boolean,
	pityBefore: number,
	roll: (number) -> number,
	eventId: string?,
	now: number?
): ({ Pick }, number)
	local box = Boxes.boxes[kind]
	local picks: { Pick } = {}
	local given: { [string]: boolean } = {}
	local legendary = false
	local pity = pityBefore + 1
	for i = 1, box.picks do
		-- the guarantee falls on the last pick of the pity box, unless a legendary came already
		local force = box.pity > 0 and not legendary and i == box.picks and pity >= box.pity
		local rarity = Boxes.rollRarity(box, roll, force)
		legendary = legendary or rarity == "legendary"
		local all: { string } = if box.event
			then Boxes.eventItemsOf(eventId or "", rarity, now)
			else Boxes.itemsOf(rarity)
		local fresh = {}
		for _, id in all do
			if not owns(id) and not given[id] then
				table.insert(fresh, id)
			end
		end
		local pool = if #fresh > 0 then fresh else all
		local id = pool[roll(#pool)]
		local repeated = #fresh == 0
		given[id] = true
		table.insert(picks, {
			id = id,
			rarity = rarity,
			repeated = repeated,
			shards = if repeated then Boxes.shardsFor[rarity] or 0 else 0,
		})
	end
	return picks, if legendary or box.pity <= 0 then 0 else pity
end

-- Boxes left until the guaranteed legendary (1: the next box; 0: the box has no guarantee).
function Boxes.untilPity(kind: string, pity: number): number
	local box = Boxes.boxes[kind]
	if box.pity <= 0 then
		return 0
	end
	return math.max(1, box.pity - pity)
end

-- The Forge price of an item (nil: not forgeable — free, legendary, exclusive or unknown). An
-- item of the month is forgeable once its first month is over (stage 7k; needs `now`).
function Boxes.forgePrice(id: string, now: number?): number?
	local item = Catalog.get(id)
	if not item then
		return nil
	elseif item.exclusive then
		local month = item.month
		if month and now and Events.monthItemPast(month, now) then
			return Boxes.forgePrices[item.rarity]
		end
		return nil
	elseif item.robuxOnly then
		return nil -- a set sold for Robux only (stage 9o)
	end
	local price = Boxes.forgePrices[item.rarity]
	-- a faction set (stage 8i) is a whole army: it costs as much more as its Embers price
	if price and item.slot == "army" then
		local small = Catalog.prices[item.rarity]
		if small and small > 0 and item.price then
			price = math.floor(price * item.price / small + 0.5)
		end
	end
	return price
end

return Boxes
