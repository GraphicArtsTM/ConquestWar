--!strict
-- The cosmetics catalog (GDD section 9): what can be owned and worn, its rarity and its price in
-- Embers. Only looks: no item changes units, resources, speed, sight or how readable a side is
-- (the side colour stays the main colour of everything a side owns).
--
-- Slots (stage 7a):
--   * emblem — the sign on the banners of the Town Hall, next to the name in the scoreboard and
--     the player card;
--   * frame — the ring around the rating level badge (profile strip, scoreboard, leaderboard);
--   * title — chosen from the titles the profile holds (levels, seasons); not sold;
--   * army — a faction set (stage 8i): the whole army's look, troops and buildings
--     (Shared/Armies). Dearer than the small items, never taken with an item token.
-- Free items are owned by everyone. Level and season rewards give item tokens: a token takes any
-- common or rare item for free. Legendary items are for Robux only (stage 7b).
-- Pure; Shared/Profile runs the purchases, the shop window shows the same numbers.

local Rng = require("./Sim/Rng")

local Catalog = {}

export type Rarity = "free" | "common" | "rare" | "epic" | "legendary"
export type Slot = "emblem" | "frame" | "title" | "capture" | "army"

export type Item = {
	id: string,
	slot: Slot,
	rarity: Rarity,
	glyph: string?, -- emblem: the sign
	color: { number }?, -- frame: the ring colour { r, g, b } (0..255; the client makes a Color3)
	colors: { { number } }?, -- frame: a gradient ring (legendary)
	exclusive: boolean?, -- only from an offer (the starter pack): never sold, in boxes or forged
	trail: boolean?, -- an event trail reward (stages 7r, 7s): never in the event box
	after: number?, -- an event item's second wave (stage 7s): in the event box from this time
	source: string?, -- "gift" | "community" (stage 7t): given, never in the event box; "pass" (8r); "group" (9q)
	month: number?, -- an item of the month (1..12, stage 7k): the month calendar's reward
	event: string?, -- an event item (Events.events id, stage 7l): only from that event's box
	-- a capture effect (stage 7v): the burst over a beacon its wearer captures. `style`:
	-- "burst" (sparks fly out), "rise" (they float up), "ring" (a ring spreads over the zone
	-- and sparks fly out). No `colors`: the side's own colour.
	fx: { style: string, colors: { { number } }? }?,
	price: number?, -- a price in Embers of its own (faction sets, stage 8i)
	robux: number?, -- a guide price in Robux of its own (faction sets sold for Robux, stage 9o)
	robuxOnly: boolean?, -- sold for Robux only, never for Embers or in the Forge (stage 9o)
}

-- Prices in Embers. Legendary items are never sold for Embers (GDD section 9): only for Robux
-- directly (a developer product each, Shared/Products), at about the guide price below.
Catalog.prices = { free = 0, common = 60, rare = 160, epic = 600 } :: { [Rarity]: number }
Catalog.robuxPrices = { legendary = 149 } :: { [Rarity]: number }
Catalog.rarityOrder = { "free", "common", "rare", "epic", "legendary" } :: { Rarity }
Catalog.tokenRarities = { free = true, common = true, rare = true } :: { [Rarity]: boolean }
Catalog.slots = { "emblem", "frame", "title", "capture", "army" } :: { Slot }
-- Faction sets cost more than the small items (a whole army and every building).
Catalog.armyPrices = { common = 450, rare = 900, epic = 1500, legendary = 2400 } :: { [Rarity]: number }

local function rgb(r: number, g: number, b: number): { number }
	return { r, g, b }
end

Catalog.items = {
	-- emblems
	{ id = "emblem_swords", slot = "emblem", rarity = "free", glyph = "⚔" },
	{ id = "emblem_shield", slot = "emblem", rarity = "free", glyph = "🛡" },
	{ id = "emblem_star", slot = "emblem", rarity = "free", glyph = "⭐" },
	{ id = "emblem_tree", slot = "emblem", rarity = "common", glyph = "🌲" },
	{ id = "emblem_anchor", slot = "emblem", rarity = "common", glyph = "⚓" },
	{ id = "emblem_moon", slot = "emblem", rarity = "common", glyph = "🌙" },
	{ id = "emblem_sun", slot = "emblem", rarity = "common", glyph = "☀" },
	{ id = "emblem_wolf", slot = "emblem", rarity = "rare", glyph = "🐺" },
	{ id = "emblem_bear", slot = "emblem", rarity = "rare", glyph = "🐻" },
	{ id = "emblem_eagle", slot = "emblem", rarity = "rare", glyph = "🦅" },
	{ id = "emblem_fleur", slot = "emblem", rarity = "rare", glyph = "⚜" },
	{ id = "emblem_lion", slot = "emblem", rarity = "epic", glyph = "🦁" },
	{ id = "emblem_fire", slot = "emblem", rarity = "epic", glyph = "🔥" },
	{ id = "emblem_crown", slot = "emblem", rarity = "epic", glyph = "👑" },
	{ id = "emblem_dragon", slot = "emblem", rarity = "legendary", glyph = "🐉" },
	{ id = "emblem_trident", slot = "emblem", rarity = "legendary", glyph = "🔱" },
	{ id = "emblem_vanguard", slot = "emblem", rarity = "epic", glyph = "🏹", exclusive = true },
	-- stage 9q: for joining the game's Roblox community (Shared/Group), never sold or rolled
	{ id = "emblem_group", slot = "emblem", rarity = "epic", glyph = "🎖", exclusive = true, source = "group" },
	-- items of the month (stage 7k): the month calendar's reward, later only in the Forge
	{ id = "emblem_month01", slot = "emblem", rarity = "epic", glyph = "❄", exclusive = true, month = 1 },
	{ id = "emblem_month02", slot = "emblem", rarity = "epic", glyph = "🕯", exclusive = true, month = 2 },
	{ id = "emblem_month03", slot = "emblem", rarity = "epic", glyph = "🌱", exclusive = true, month = 3 },
	{ id = "emblem_month04", slot = "emblem", rarity = "epic", glyph = "🌧", exclusive = true, month = 4 },
	{ id = "emblem_month05", slot = "emblem", rarity = "epic", glyph = "🌸", exclusive = true, month = 5 },
	{ id = "emblem_month06", slot = "emblem", rarity = "epic", glyph = "🌻", exclusive = true, month = 6 },
	{ id = "emblem_month07", slot = "emblem", rarity = "epic", glyph = "🌊", exclusive = true, month = 7 },
	{ id = "emblem_month08", slot = "emblem", rarity = "epic", glyph = "🍇", exclusive = true, month = 8 },
	{ id = "emblem_month09", slot = "emblem", rarity = "epic", glyph = "🍂", exclusive = true, month = 9 },
	{ id = "emblem_month10", slot = "emblem", rarity = "epic", glyph = "🎃", exclusive = true, month = 10 },
	{ id = "emblem_month11", slot = "emblem", rarity = "epic", glyph = "🍁", exclusive = true, month = 11 },
	{ id = "emblem_month12", slot = "emblem", rarity = "epic", glyph = "🎄", exclusive = true, month = 12 },
	-- the winter event (stage 7l): only from the event box
	{ id = "emblem_winter_fox", slot = "emblem", rarity = "rare", glyph = "🦊", exclusive = true, event = "winter" },
	{ id = "emblem_winter_owl", slot = "emblem", rarity = "rare", glyph = "🦉", exclusive = true, event = "winter" },
	{
		id = "emblem_winter_snowman",
		slot = "emblem",
		rarity = "epic",
		glyph = "⛄",
		exclusive = true,
		event = "winter",
	},
	-- the second wave of the winter (stage 7s): in the event box from 2027-01-25 (UTC)
	{
		id = "emblem_winter_reindeer",
		slot = "emblem",
		rarity = "rare",
		glyph = "🦌",
		exclusive = true,
		event = "winter",
		after = 1800835200,
	},
	-- given, never rolled (stage 7t): the "All together" goal of the winter
	{
		id = "emblem_winter_bonfire",
		slot = "emblem",
		rarity = "epic",
		glyph = "🔥",
		exclusive = true,
		event = "winter",
		source = "community",
	},
	-- the winter trail (stage 7r): played for, never rolled
	{
		id = "emblem_winter_star",
		slot = "emblem",
		rarity = "epic",
		glyph = "🌟",
		exclusive = true,
		event = "winter",
		trail = true,
	},
	-- frames
	{ id = "frame_plain", slot = "frame", rarity = "free", color = rgb(255, 255, 255) },
	{ id = "frame_bronze", slot = "frame", rarity = "common", color = rgb(190, 125, 75) },
	{ id = "frame_iron", slot = "frame", rarity = "common", color = rgb(130, 140, 150) },
	{ id = "frame_silver", slot = "frame", rarity = "rare", color = rgb(210, 220, 232) },
	{ id = "frame_jade", slot = "frame", rarity = "rare", color = rgb(80, 200, 150) },
	{ id = "frame_gold", slot = "frame", rarity = "epic", color = rgb(245, 200, 70) },
	{ id = "frame_ruby", slot = "frame", rarity = "epic", color = rgb(225, 60, 80) },
	{
		id = "frame_aurora",
		slot = "frame",
		rarity = "legendary",
		colors = { rgb(90, 220, 200), rgb(120, 120, 255), rgb(240, 110, 220) },
	},
	{
		id = "frame_ember",
		slot = "frame",
		rarity = "legendary",
		colors = { rgb(255, 220, 90), rgb(255, 120, 40), rgb(200, 40, 40) },
	},
	{
		id = "frame_winter_ice",
		slot = "frame",
		rarity = "rare",
		exclusive = true,
		event = "winter",
		color = rgb(170, 225, 255),
	},
	{
		id = "frame_winter_frost",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		event = "winter",
		colors = { rgb(255, 255, 255), rgb(150, 210, 255), rgb(90, 130, 230) },
	},
	{
		id = "frame_winter_aurora",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		event = "winter",
		after = 1800835200, -- the second wave (stage 7s)
		colors = { rgb(120, 255, 200), rgb(80, 180, 255), rgb(170, 110, 255) },
	},
	{
		id = "frame_winter_first",
		slot = "frame",
		rarity = "rare",
		exclusive = true,
		event = "winter",
		source = "gift", -- the first three days of the winter (stage 7t)
		color = rgb(200, 235, 255),
	},
	{
		id = "frame_winter_veteran",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		event = "winter",
		trail = true, -- the end of the winter trail (stage 7s)
		colors = { rgb(230, 240, 255), rgb(255, 215, 110), rgb(140, 190, 255) },
	},
	-- frames of the collection book (stage 7k): a completed set gives its frame
	{
		id = "frame_set_sky",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(140, 200, 255), rgb(255, 230, 140) },
	},
	{
		id = "frame_set_beasts",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(150, 95, 50), rgb(230, 190, 120) },
	},
	{
		id = "frame_set_realm",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(40, 120, 70), rgb(240, 210, 90) },
	},
	{
		id = "frame_set_metals",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(190, 125, 75), rgb(210, 220, 232), rgb(245, 200, 70) },
	},
	{
		id = "frame_set_gems",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(80, 200, 150), rgb(225, 60, 80) },
	},
	{
		id = "frame_set_winter",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(220, 240, 255), rgb(120, 170, 240) },
	},
	{
		id = "frame_set_legends",
		slot = "frame",
		rarity = "legendary",
		exclusive = true,
		colors = { rgb(255, 120, 40), rgb(120, 120, 255), rgb(90, 220, 200), rgb(255, 220, 90) },
	},
	-- capture effects (stage 7v): seen by everyone for a moment when a beacon is taken. Short
	-- and above the zone: they never hide units. No legendary ones (no Robux products).
	{ id = "capture_plain", slot = "capture", rarity = "free", glyph = "💫", fx = { style = "burst" } },
	{
		id = "capture_gold",
		slot = "capture",
		rarity = "common",
		glyph = "✨",
		fx = { style = "burst", colors = { rgb(255, 230, 120), rgb(240, 170, 50) } },
	},
	{
		id = "capture_leaves",
		slot = "capture",
		rarity = "common",
		glyph = "🍃",
		fx = { style = "burst", colors = { rgb(150, 210, 90), rgb(230, 200, 80) } },
	},
	{
		id = "capture_embers",
		slot = "capture",
		rarity = "rare",
		glyph = "🔆",
		fx = { style = "rise", colors = { rgb(255, 200, 90), rgb(240, 90, 40) } },
	},
	{
		id = "capture_petals",
		slot = "capture",
		rarity = "rare",
		glyph = "🌸",
		fx = { style = "rise", colors = { rgb(255, 190, 220), rgb(240, 120, 170) } },
	},
	{
		id = "capture_azure",
		slot = "capture",
		rarity = "rare",
		glyph = "💠",
		fx = { style = "ring", colors = { rgb(150, 220, 255), rgb(70, 140, 240) } },
	},
	{
		id = "capture_thunder",
		slot = "capture",
		rarity = "epic",
		glyph = "⚡",
		fx = { style = "ring", colors = { rgb(255, 255, 255), rgb(140, 170, 255) } },
	},
	{
		id = "capture_royal",
		slot = "capture",
		rarity = "epic",
		glyph = "👑",
		fx = { style = "ring", colors = { rgb(190, 110, 240), rgb(255, 215, 90) } },
	},
	{
		id = "capture_phoenix",
		slot = "capture",
		rarity = "epic",
		glyph = "🔥",
		fx = { style = "rise", colors = { rgb(255, 235, 120), rgb(255, 110, 30), rgb(200, 30, 30) } },
	},
	-- stage 8i: more emblems (the four banners of the logo among them), frames and captures
	{ id = "emblem_diamond", slot = "emblem", rarity = "common", glyph = "♦" },
	{ id = "emblem_mountain", slot = "emblem", rarity = "common", glyph = "⛰" },
	{ id = "emblem_hammer", slot = "emblem", rarity = "rare", glyph = "⚒" },
	{ id = "emblem_castle", slot = "emblem", rarity = "rare", glyph = "🏰" },
	{ id = "emblem_horse", slot = "emblem", rarity = "rare", glyph = "🐎" },
	{ id = "emblem_unicorn", slot = "emblem", rarity = "epic", glyph = "🦄" },
	{ id = "emblem_kraken", slot = "emblem", rarity = "epic", glyph = "🐙" },
	{ id = "frame_emerald", slot = "frame", rarity = "rare", color = rgb(60, 190, 110) },
	{ id = "frame_frost", slot = "frame", rarity = "rare", color = rgb(170, 225, 255) },
	{ id = "frame_obsidian", slot = "frame", rarity = "epic", color = rgb(120, 70, 190) },
	{ id = "frame_sunfire", slot = "frame", rarity = "epic", color = rgb(255, 150, 40) },
	{
		id = "capture_stars",
		slot = "capture",
		rarity = "rare",
		glyph = "🌟",
		fx = { style = "burst", colors = { rgb(255, 255, 255), rgb(255, 225, 130) } },
	},
	{
		id = "capture_frost",
		slot = "capture",
		rarity = "rare",
		glyph = "❄",
		fx = { style = "ring", colors = { rgb(235, 250, 255), rgb(130, 210, 255) } },
	},
	{
		id = "capture_arcane",
		slot = "capture",
		rarity = "epic",
		glyph = "🔮",
		fx = { style = "rise", colors = { rgb(220, 180, 255), rgb(130, 70, 230) } },
	},
	-- faction sets (stage 8i): the look of a whole army (Shared/Armies has each style)
	-- stage 8o: sorted into three kinds — common: the medieval army in other colours and
	-- materials; rare: a set of its own models; legendary: its own models and the brightest
	-- look. Stage 9o: every paid set is a developer product (`robux`, the guide price; the real
	-- one is set in the Creator Hub); six are sold for Robux only (`robuxOnly`), the others for
	-- Embers too
	{ id = "army_classic", slot = "army", rarity = "free", glyph = "🏰" },
	{ id = "army_iron", slot = "army", rarity = "common", glyph = "⚙", robux = 59 },
	{ id = "army_north", slot = "army", rarity = "common", glyph = "🪓", robux = 59 },
	{ id = "army_royal", slot = "army", rarity = "common", glyph = "👑", robux = 59 },
	{ id = "army_ash", slot = "army", rarity = "common", glyph = "🌋", robux = 49, robuxOnly = true },
	{ id = "army_frost", slot = "army", rarity = "common", glyph = "❄", robux = 79, robuxOnly = true },
	{ id = "army_moon", slot = "army", rarity = "common", glyph = "🌙", robux = 59 },
	{ id = "army_sun", slot = "army", rarity = "common", glyph = "☀", robux = 59 },
	{ id = "army_modern", slot = "army", rarity = "rare", glyph = "🎖", robux = 99, robuxOnly = true },
	{ id = "army_forest", slot = "army", rarity = "rare", glyph = "🌲", robux = 129 },
	{ id = "army_samurai", slot = "army", rarity = "rare", glyph = "⛩", robux = 169, robuxOnly = true },
	{ id = "army_dune", slot = "army", rarity = "legendary", glyph = "🏜", robux = 199 },
	{ id = "army_cyber", slot = "army", rarity = "legendary", glyph = "🤖", robux = 219, robuxOnly = true },
	{ id = "army_viking", slot = "army", rarity = "legendary", glyph = "⛵", robux = 249, robuxOnly = true },
	{
		id = "frame_set_signs",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		colors = { rgb(255, 215, 90), rgb(150, 210, 90), rgb(255, 150, 190) },
	},
	-- the battle pass's own looks (stage 8r): only from its levels (Shared/Pass), never sold, in
	-- boxes or forged; the legendary frame tops the premium track
	{ id = "emblem_pass_boar", slot = "emblem", rarity = "rare", glyph = "🐗", exclusive = true, source = "pass" },
	{
		id = "emblem_pass_serpent",
		slot = "emblem",
		rarity = "epic",
		glyph = "🐍",
		exclusive = true,
		source = "pass",
	},
	{
		id = "emblem_pass_scorpion",
		slot = "emblem",
		rarity = "epic",
		glyph = "🦂",
		exclusive = true,
		source = "pass",
	},
	{
		id = "frame_pass_field",
		slot = "frame",
		rarity = "rare",
		exclusive = true,
		source = "pass",
		colors = { rgb(150, 200, 90), rgb(240, 215, 120) },
	},
	{
		id = "frame_pass_war",
		slot = "frame",
		rarity = "epic",
		exclusive = true,
		source = "pass",
		colors = { rgb(230, 60, 50), rgb(60, 40, 40), rgb(250, 170, 60) },
	},
	{
		id = "frame_pass_conqueror",
		slot = "frame",
		rarity = "legendary",
		exclusive = true,
		source = "pass",
		colors = { rgb(255, 225, 110), rgb(170, 80, 230), rgb(230, 50, 70), rgb(255, 225, 110) },
	},
	{
		id = "capture_pass_banner",
		slot = "capture",
		rarity = "rare",
		glyph = "🚩",
		exclusive = true,
		source = "pass",
		fx = { style = "burst", colors = { rgb(255, 110, 90), rgb(255, 230, 200) } },
	},
	{
		id = "capture_pass_blast",
		slot = "capture",
		rarity = "epic",
		glyph = "💥",
		exclusive = true,
		source = "pass",
		fx = { style = "ring", colors = { rgb(255, 230, 110), rgb(255, 120, 40), rgb(220, 40, 40) } },
	},
	{
		id = "capture_pass_storm",
		slot = "capture",
		rarity = "epic",
		glyph = "🌪",
		exclusive = true,
		source = "pass",
		fx = { style = "rise", colors = { rgb(235, 245, 255), rgb(140, 180, 255), rgb(90, 110, 200) } },
	},
} :: { Item }

local byId: { [string]: Item } = {}
for _, item in Catalog.items do
	if item.slot == "army" and item.price == nil then
		item.price = Catalog.armyPrices[item.rarity]
	end
	byId[item.id] = item
end

Catalog.defaults =
	{ emblem = "emblem_swords", frame = "frame_plain", capture = "capture_plain", army = "army_classic" } :: {
		[string]: string,
	}

-- The list price of an item in Embers (its own price, else its rarity's); nil if not sold.
function Catalog.priceOf(item: Item): number?
	return item.price or Catalog.prices[item.rarity]
end

-- An item token takes a common or rare small item; never a faction set.
function Catalog.tokenTakes(item: Item): boolean
	return Catalog.tokenRarities[item.rarity] == true and item.slot ~= "army"
end

function Catalog.get(id: string?): Item?
	return if id then byId[id] else nil
end

function Catalog.isFree(id: string): boolean
	local item = byId[id]
	return item ~= nil and item.rarity == "free"
end

-- The free items of a slot (bots wear these).
function Catalog.freeOf(slot: Slot): { Item }
	local list = {}
	for _, item in Catalog.items do
		if item.slot == slot and item.rarity == "free" then
			table.insert(list, item)
		end
	end
	return list
end

-- Robux products (stage 7b) ------------------------------------------------------------------------

-- Embers packs (GDD section 9). The first purchase of every pack gives double Embers, once per
-- account. Robux prices are guides: the real price is the product's, shown by Roblox.
export type Pack = { id: string, robux: number, embers: number }

Catalog.packs = {
	{ id = "pack_handful", robux = 19, embers = 40 },
	{ id = "pack_campfire", robux = 49, embers = 110 },
	{ id = "pack_bonfire", robux = 99, embers = 240 },
	{ id = "pack_signal", robux = 199, embers = 520 },
	{ id = "pack_beacon", robux = 399, embers = 1120 },
	{ id = "pack_eternal", robux = 799, embers = 2400 },
} :: { Pack }

local packById: { [string]: Pack } = {}
for _, pack in Catalog.packs do
	packById[pack.id] = pack
end

-- Embers given instead of a Robux item the player already owns (the purchase prompt is refused
-- for owned items, so this only covers a purchase made twice in a race).
Catalog.ownedCompensation = 600

-- The premium battle pass of the current season (Shared/Pass), for Robux.
Catalog.passProduct = { id = "pass_premium", robux = 199 }

-- The starter pack (GDD section 9, stage 7h): once per account, in the first 7 days after the
-- first match: an exclusive epic emblem, Embers and x2 match xp for 3 days.
Catalog.starterPack = {
	id = "starter_pack",
	robux = 99,
	embers = 300,
	itemId = "emblem_vanguard",
	boostDays = 3,
	offerDays = 7,
}

-- Presents for a friend (stage 7x): the buyer pays, a Roblox friend on the same server gets it.
-- The premium pass of the season, or Embers (never doubled: the first-purchase bonus is the
-- friend's own). Keys are never in a present: keys are never sold.
export type Present = { id: string, robux: number, pass: boolean?, embers: number? }

Catalog.presents = {
	{ id = "present_pass", robux = 199, pass = true },
	{ id = "present_embers", robux = 99, embers = 240 },
} :: { Present }

-- Rewarded video ads (stage 7x): the reward is the smallest Embers pack's product (a reward must
-- be a product sold in the shop), granted without the first-purchase bonus, a few times a day.
Catalog.adReward = { productKey = "pack_handful", embers = 40, perDay = 2 }

-- What a product key sells: ("pack", pack), ("item", a Robux-only item), ("pass", the premium
-- pass), ("starter", the starter pack), ("present", a present for a friend) or nil.
function Catalog.product(key: string?): (string?, any)
	if not key then
		return nil, nil
	elseif key == Catalog.passProduct.id then
		return "pass", Catalog.passProduct
	elseif key == Catalog.starterPack.id then
		return "starter", Catalog.starterPack
	end
	for _, present in Catalog.presents do
		if present.id == key then
			return "present", present
		end
	end
	local pack = packById[key]
	if pack then
		return "pack", pack
	end
	local item = byId[key]
	if item and Catalog.forRobux(item) then
		return "item", item
	end
	return nil, nil
end

-- Every product key: the packs, the premium pass, the starter pack, then the Robux-only items.
function Catalog.productKeys(): { string }
	local keys = {}
	for _, pack in Catalog.packs do
		table.insert(keys, pack.id)
	end
	table.insert(keys, Catalog.passProduct.id)
	table.insert(keys, Catalog.starterPack.id)
	for _, present in Catalog.presents do
		table.insert(keys, present.id)
	end
	for _, item in Catalog.items do
		if Catalog.forRobux(item) then
			table.insert(keys, item.id)
		end
	end
	return keys
end

-- The daily showcase ------------------------------------------------------------------------------

Catalog.showcaseSize = 4
Catalog.dealPercent = 30 -- the deal of the day: one showcase item this much cheaper

export type Offer = { id: string, price: number, deal: boolean }

-- Sold for Embers: paid, not Robux-only. A faction set is always sold for Embers, a legendary
-- one too (stage 8o): its own price.
function Catalog.forEmbers(item: Item): boolean
	if item.rarity == "free" or item.exclusive then
		return false
	end
	if item.slot == "army" then
		return item.price ~= nil and not item.robuxOnly
	end
	return Catalog.prices[item.rarity] ~= nil
end

-- Sold for Robux (a developer product of its own): the legendary small items, and the faction
-- sets with a Robux price (stage 9o; those not `robuxOnly` are sold for Embers as well).
function Catalog.forRobux(item: Item): boolean
	if item.exclusive then
		return false
	end
	if item.slot == "army" then
		return item.robux ~= nil
	end
	return Catalog.robuxPrices[item.rarity] ~= nil
end

-- The guide price in Robux of an item sold for Robux (nil: not sold for Robux).
function Catalog.robuxPriceOf(item: Item): number?
	if not Catalog.forRobux(item) then
		return nil
	end
	return item.robux or Catalog.robuxPrices[item.rarity]
end

-- The showcase of a UTC day (the same for everyone): 4 different items sold for Embers; the
-- first is the deal of the day.
function Catalog.showcase(day: number): { Offer }
	local rng = Rng.new(day * 7919 % 2147483646 + 1)
	local pool = {}
	for _, item in Catalog.items do
		if Catalog.forEmbers(item) then
			table.insert(pool, item)
		end
	end
	local offers: { Offer } = {}
	while #offers < Catalog.showcaseSize and #pool > 0 do
		local i = rng:int(1, #pool)
		local item = pool[i]
		table.remove(pool, i)
		local deal = #offers == 0
		local price = Catalog.priceOf(item) :: number
		if deal then
			price = math.floor(price * (100 - Catalog.dealPercent) / 100 + 0.5)
		end
		table.insert(offers, { id = item.id, price = price, deal = deal })
	end
	return offers
end

-- The price of an item on a day: the showcase price when it is on the showcase, else the list
-- price; nil for an item not sold for Embers (unknown, free, Robux-only).
function Catalog.priceOn(id: string, day: number): number?
	local item = byId[id]
	if not item or not Catalog.forEmbers(item) then
		return nil
	end
	for _, offer in Catalog.showcase(day) do
		if offer.id == id then
			return offer.price
		end
	end
	return Catalog.priceOf(item)
end

return Catalog
