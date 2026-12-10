--!nonstrict
-- Robux purchases (GDD section 9, stage 7b): Embers packs and Robux-only items, each a developer
-- product (Shared/Products). The client asks for a product with C2S.BuyProduct; the server checks
-- it (created, not owned, profile loaded) and opens Roblox's purchase prompt, so the price and
-- the confirmation are always Roblox's own window, opened by the player's own press. Roblox then
-- calls ProcessReceipt: the grant is one profile write keyed by the PurchaseId, so a receipt
-- processed again never pays twice; a failed write answers NotProcessedYet and Roblox retries.
-- Runs on lobby and arena servers alike (the shop is in the menu of both).

local AdService = game:GetService("AdService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared.Protocol)
local Catalog = require(Shared.Catalog)
local Products = require(Shared.Products)

local Net = require(script.Parent.Net)
local ProfileService = require(script.Parent.ProfileService)

local C2S = Protocol.C2S
local S2C = Protocol.S2C

local StoreService = {}

-- Whether the player sits in a running match (set by the bootstrap): no ads mid-battle.
StoreService.inPlay = function(_player: Player): boolean
	return false
end

local showing: { [Player]: boolean } = {} -- an ad is on the player's screen

local function reply(player: Player, requestId: string, ok: boolean, err: string?, kind: string?)
	Net.send(S2C.CommandResult, player, { requestId = requestId, ok = ok, err = err, kind = kind or "product" })
end

-- Why a product cannot be offered to a player now (nil: it can).
local function refusal(player: Player, key: string): string?
	local kind = Catalog.product(key)
	if not kind then
		return "badRequest"
	elseif not Products.idOf(key) then
		return "notReady"
	end
	local owned = ProfileService.owns(player, key)
	if owned == nil then
		return "profile"
	elseif kind == "item" and owned then
		return "owned"
	elseif kind == "pass" and ProfileService.passPremium(player) then
		return "owned" -- this season's premium is on already
	elseif kind == "starter" and (ProfileService.starterLeft(player) or 0) <= 0 then
		return "offerOver" -- bought already, or its week is over
	elseif kind == "present" then
		return "badRequest" -- bought only for a friend (C2S.BuyPresent)
	end
	return nil
end

-- Why a present cannot be bought for `friend` now (nil: it can). Yields (the friends check).
local function presentRefusal(player: Player, key: string, friend: Player?): string?
	local kind, present = Catalog.product(key)
	if kind ~= "present" then
		return "badRequest"
	elseif not Products.idOf(key) then
		return "notReady"
	elseif not friend or friend == player then
		return "presentWho"
	elseif ProfileService.owns(player, key) == nil or ProfileService.owns(friend, key) == nil then
		return "profile" -- both profiles loaded: the friend is a real player of this game
	elseif present.pass and ProfileService.passPremium(friend) then
		return "presentHas" -- the friend has this season's premium already
	end
	local ok, friends = pcall(function()
		return player:IsFriendsWith(friend.UserId)
	end)
	if not ok or not friends then
		return "presentWho"
	end
	return nil
end

local function onReceipt(info)
	local key = Products.keyOf(info.ProductId)
	if not key then
		warn("[FourBanners] receipt of an unknown product " .. tostring(info.ProductId))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local purchaseId = tostring(info.PurchaseId)
	local grant, err
	if info.ProductPurchaseChannel == Enum.ProductPurchaseChannel.AdReward then
		-- the reward of a watched ad (stage 7x), not a purchase of the pack
		grant, err = ProfileService.grantAd(info.PlayerId, "ad:" .. purchaseId)
	elseif Catalog.product(key) == "present" then
		local friendGrant, friendId
		grant, err, friendGrant, friendId = ProfileService.grantPresent(info.PlayerId, key, purchaseId)
		local friend = if friendGrant and friendId then Players:GetPlayerByUserId(friendId) else nil
		if friend then
			Net.send(S2C.Granted, friend, friendGrant)
		end
	else
		grant, err = ProfileService.grantProduct(info.PlayerId, key, purchaseId)
	end
	if grant then
		local player = Players:GetPlayerByUserId(info.PlayerId)
		if player then
			Net.send(S2C.Granted, player, grant)
		end
		return Enum.ProductPurchaseDecision.PurchaseGranted
	elseif err == "done" then
		return Enum.ProductPurchaseDecision.PurchaseGranted -- granted before: just confirm
	end
	warn("[FourBanners] receipt not granted yet (" .. tostring(err) .. "): " .. key)
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

function StoreService.start()
	MarketplaceService.ProcessReceipt = function(info)
		local ok, decision = pcall(onReceipt, info)
		if ok then
			return decision
		end
		warn("[FourBanners] ProcessReceipt failed: " .. tostring(decision))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	Net.on(C2S.BuyProduct, function(player, payload)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if not Net.allow(player) then
			reply(player, requestId, false, "rate")
			return
		end
		local key = Net.str(payload.key, 40)
		local why = if key then refusal(player, key) else "badRequest"
		if why then
			reply(player, requestId, false, why)
			return
		end
		MarketplaceService:PromptProductPurchase(player, Products.idOf(key :: string) :: number)
		reply(player, requestId, true, nil)
	end)
	-- A present for a Roblox friend on this server (stage 7x): the friend is kept in the buyer's
	-- profile first, then Roblox's own purchase window opens.
	Net.on(C2S.BuyPresent, function(player, payload)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if not Net.allow(player) then
			reply(player, requestId, false, "rate", "present")
			return
		end
		local key = Net.str(payload.key, 40)
		local toId = Net.int(payload.to, 1, 2 ^ 53)
		local friend = if toId then Players:GetPlayerByUserId(toId) else nil
		local why = if key then presentRefusal(player, key, friend) else "badRequest"
		if why then
			reply(player, requestId, false, why, "present")
			return
		end
		local f = friend :: Player
		if not ProfileService.choosePresent(player, key :: string, f.UserId, f.DisplayName) then
			reply(player, requestId, false, "profile", "present")
			return
		end
		MarketplaceService:PromptProductPurchase(player, Products.idOf(key :: string) :: number)
		reply(player, requestId, true, nil, "present")
	end)
	-- A rewarded video ad (stage 7x): only between matches, a few a day; Roblox shows it and its
	-- reward comes as a receipt of the ad channel. Unavailable (a private game, no ad to show):
	-- the client never shows the button, and the server answers "adNone".
	Net.on(C2S.WatchAd, function(player, payload)
		local requestId = Net.str(payload.requestId, Protocol.maxRequestIdLength)
		if not requestId then
			return
		end
		if not Net.allow(player) then
			reply(player, requestId, false, "rate", "ad")
			return
		end
		local left = ProfileService.adsLeft(player)
		local productId = Products.idOf(Catalog.adReward.productKey)
		if left == nil then
			reply(player, requestId, false, "profile", "ad")
			return
		elseif left <= 0 then
			reply(player, requestId, false, "adsOver", "ad")
			return
		elseif showing[player] or StoreService.inPlay(player) or not productId then
			reply(player, requestId, false, "adNone", "ad")
			return
		end
		showing[player] = true
		local ok, result = pcall(function()
			local reward = AdService:CreateAdRewardFromDevProductId(productId :: number)
			return AdService:ShowRewardedVideoAdAsync(player, reward)
		end)
		showing[player] = nil
		if ok and result == Enum.ShowAdResult.ShowCompleted then
			reply(player, requestId, true, nil, "ad")
		else
			if not ok then
				warn("[FourBanners] rewarded ad failed: " .. tostring(result))
			end
			reply(player, requestId, false, "adNone", "ad")
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		showing[player] = nil
	end)
end

return StoreService
