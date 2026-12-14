--!strict
-- How a Robux receipt is granted (stages 7b, 7x, 8a): the whole decision, with every storage
-- write passed in, so it is tested against failing writes (tests/run.luau). StoreService feeds
-- it Roblox's ProcessReceipt; ProfileService gives the writes.
--
--   * an ad reward (the ad channel): its fixed Embers, keyed by "ad:" .. PurchaseId;
--   * a present with a friend chosen: the friend bound to the PurchaseId (stage 8p), the
--     friend's write (keyed by the PurchaseId, so a retry never gives twice), then the buyer's
--     side closed; no friend chosen: the buyer gets it;
--   * anything else: the buyer's grant, keyed by the PurchaseId.
-- "granted" only once every write it needs is stored; otherwise "retry" (Roblox asks again).

local Receipts = {}

export type Deps = {
	Profile: any, -- Shared/Profile (its pure grant functions)
	keyOf: (productId: number) -> string?, -- Shared/Products
	kindOf: (key: string) -> string?, -- Catalog.product
	isAd: (info: any) -> boolean, -- the receipt came from a watched ad
	-- one atomic profile write: transform returns a result or false (nothing to write);
	-- (ok, data, result). `sku` names the product for analytics.
	update: (userId: number, transform: (any) -> any, sku: string) -> (boolean, any, any),
	read: (userId: number) -> (boolean, any), -- the stored profile (no write)
	nameOf: (userId: number) -> string,
	now: () -> number,
}

export type Outcome = {
	decision: string, -- "granted" | "retry"
	grant: any?, -- the buyer's grant (nil when granted before)
	friendGrant: any?, -- a present that reached a friend just now
	friendId: number?,
	reason: string?,
}

local function write(d: Deps, userId: number, sku: string, apply: (any) -> (any, string?)): (boolean, any, string?)
	local reason: string? = nil
	local ok, _, result = d.update(userId, function(data)
		local r, why = apply(data)
		reason = why
		return r or false
	end, sku)
	return ok, result, reason
end

function Receipts.process(info: any, d: Deps): Outcome
	local key = d.keyOf(info.ProductId)
	if not key then
		return { decision = "retry", reason = "unknown" }
	end
	local purchaseId = tostring(info.PurchaseId)
	local buyer = info.PlayerId
	local P = d.Profile
	if d.isAd(info) then
		local ok, grant, why = write(d, buyer, "ad", function(data)
			return P.grantAd(data, "ad:" .. purchaseId, d.now())
		end)
		if not ok then
			return { decision = "retry", reason = "profile" }
		end
		return { decision = if grant or why == "done" then "granted" else "retry", grant = grant, reason = why }
	end
	if d.kindOf(key) == "present" then
		-- stage 8p: the friend is bound to this PurchaseId in the buyer's profile first (one
		-- atomic write), so another choice or purchase meanwhile never changes who gets it
		local okBind, choice, why = write(d, buyer, key, function(data)
			return P.bindPresent(data, key, purchaseId)
		end)
		if not okBind then
			return { decision = "retry", reason = "profile" }
		end
		if why == "done" then
			return { decision = "granted", reason = "done" }
		end
		if choice then
			local to, toName = choice.to, choice.name
			local from = d.nameOf(buyer)
			local okFriend, given, whyFriend = write(d, to, key, function(friendData)
				return P.receivePresent(friendData, key, purchaseId, from, d.now())
			end)
			if not okFriend or (not given and whyFriend ~= "done") then
				return { decision = "retry", reason = whyFriend or "profile" }
			end
			local okBuyer, grant = write(d, buyer, key, function(buyerData)
				return P.presentSent(buyerData, key, purchaseId, toName or "?")
			end)
			if not okBuyer then
				return { decision = "retry", reason = "profile", friendGrant = given, friendId = to }
			end
			return { decision = "granted", grant = grant, friendGrant = given, friendId = to }
		end
	end
	local ok, grant, why = write(d, buyer, key, function(data)
		return P.grantProduct(data, key, purchaseId, d.now())
	end)
	if not ok then
		return { decision = "retry", reason = "profile" }
	end
	return { decision = if grant or why == "done" then "granted" else "retry", grant = grant, reason = why }
end

return Receipts
