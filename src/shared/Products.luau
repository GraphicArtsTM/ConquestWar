--!strict
-- Roblox developer products of the experience (stage 7b): product key (a Catalog pack or a
-- Robux-only item) -> developer product id. 0: not created yet; its button shows "soon" and the
-- server never prompts it. The ids come from the Creator Hub (Monetization -> Developer
-- Products) of universe PlaceConfig.universeId.

local Products = {}

Products.ids = {
	pack_handful = 0,
	pack_campfire = 0,
	pack_bonfire = 0,
	pack_signal = 0,
	pack_beacon = 0,
	pack_eternal = 0,
	emblem_dragon = 0,
	emblem_trident = 0,
	frame_aurora = 0,
	frame_ember = 0,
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
