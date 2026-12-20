--!strict
-- Roblox developer products of the experience (stage 7b): product key (a Catalog pack or a
-- Robux-only item) -> developer product id. 0: not created yet; its button shows "soon" and the
-- server never prompts it. The ids come from the Creator Hub (Monetization -> Developer
-- Products) of universe PlaceConfig.universeId; created through Open Cloud on 2026-12-10.

local Products = {}

Products.ids = {
	pack_handful = 3742218505,
	pack_campfire = 3742218552,
	pack_bonfire = 3742218560,
	pack_signal = 3742218574,
	pack_beacon = 3742218583,
	pack_eternal = 3742218594,
	emblem_dragon = 3742218600,
	emblem_trident = 3742218611,
	frame_aurora = 3742218623,
	frame_ember = 3742218633,
	pass_premium = 3742311585,
	starter_pack = 3742321489,
	present_pass = 3742606149, -- presents for a friend (stage 7x), created on 2026-12-10
	present_embers = 3742606156,
	-- faction sets for Robux (stage 9o), created on 2026-12-20; also sold for Embers
	army_ash = 3748662950,
	army_frost = 3748662952,
	army_modern = 3748662956,
	army_samurai = 3748662958,
	army_cyber = 3748662961,
	army_viking = 3748662964,
} :: { [string]: number }

local byProductId: { [number]: string } = {}
for key, id in Products.ids do
	if id > 0 then
		byProductId[id] = key
	end
end

-- The developer product id of a key, or nil when it is not created.
function Products.idOf(key: string): number?
	local id = Products.ids[key]
	return if id and id > 0 then id else nil
end

-- The key of a developer product id (ProcessReceipt), or nil.
function Products.keyOf(productId: number): string?
	return byProductId[productId]
end

return Products
