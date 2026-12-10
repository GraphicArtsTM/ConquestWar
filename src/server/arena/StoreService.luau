--!nonstrict
-- Robux purchases (GDD section 9, stage 7b): Embers packs and Robux-only items, each a developer
-- product (Shared/Products). The client asks for a product with C2S.BuyProduct; the server checks
-- it (created, not owned, profile loaded) and opens Roblox's purchase prompt, so the price and
-- the confirmation are always Roblox's own window, opened by the player's own press. Roblox then
-- calls ProcessReceipt: the grant is one profile write keyed by the PurchaseId, so a receipt
-- processed again never pays twice; a failed write answers NotProcessedYet and Roblox retries.
-- Runs on lobby and arena servers alike (the shop is in the menu of both).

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

local function reply(player: Player, requestId: string, ok: boolean, err: string?)
	Net.send(S2C.CommandResult, player, { requestId = requestId, ok = ok, err = err, kind = "product" })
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
	end
	return nil
end

local function onReceipt(info)
	local key = Products.keyOf(info.ProductId)
	if not key then
		warn("[FourBanners] receipt of an unknown product " .. tostring(info.ProductId))
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local grant, err = ProfileService.grantProduct(info.PlayerId, key, tostring(info.PurchaseId))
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
end

return StoreService
