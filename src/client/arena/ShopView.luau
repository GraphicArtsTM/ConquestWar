--!nonstrict
-- The shop (GDD section 9): opened from the Embers counter of the profile strip. Five tabs:
--   * Showcase — today's 4 offers (the first is the deal of the day) and the time to the next;
--   * Emblems, Frames — the whole catalog: buy for Embers, take for an item token (common and
--     rare), put on what is owned;
--   * Titles — put on one of the titles the profile holds (levels, seasons), or none;
--   * Embers — Embers packs for Robux (the first of each pack gives double).
-- Legendary items and packs are developer products: Roblox's own window shows the price and
-- confirms; the server grants them by receipt (StoreService).
-- Only looks: nothing here changes a match. All prices and checks are the server's (the reply of
-- ShopBuy / Equip and then S2C.Profile); the client only shows them.

local AdService = game:GetService("AdService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared:WaitForChild("Catalog"))
local Products = require(Shared:WaitForChild("Products"))
local Boxes = require(Shared:WaitForChild("Boxes"))
local Collection = require(Shared:WaitForChild("Collection"))
local Armies = require(Shared:WaitForChild("Armies"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Page = require(Common:WaitForChild("Page"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)
local CareerView = require(script.Parent.CareerView)
local Looks = require(script.Parent.Looks)
local ArmyStage = require(script.Parent.ArmyStage)

local ShopView = {}

local TABS = { "showcase", "army", "emblem", "frame", "capture", "title", "boxes", "embers" }
local CONTENT_Y = 0 -- stage 8k: the wallet and messages are in the page header
local ZOOM = 1.5 -- the tabs built for the old window, drawn larger on the full-screen page

local gui: ScreenGui
local refs: { [string]: any } = {}
local pages: { [string]: Frame } = {}
local page: any = nil -- the full-screen page (stage 8k)
local tab = "showcase"
local dirty = true
local busy = false
local message: string? = nil
local messageGood = false

local function since(): number
	return os.clock() - (MatchStore.profileAt or os.clock())
end

local function duration(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h, m = seconds // 3600, (seconds % 3600) // 60
	if h >= 48 then
		return Lang.t("time.dh", h // 24, h % 24) -- an event: days, not "503 h"
	elseif h > 0 then
		return Lang.t("time.hm", h, m)
	elseif m > 0 then
		return Lang.t("time.m", m)
	end
	return Lang.t("time.s", seconds)
end

-- The event trail (stage 7r): steps along a bar, the points, the next reward.
local function trailPanel(parent: Instance, trail: { [string]: any }, y: number): number
	local steps = trail.steps or {}
	local last = steps[#steps]
	local top = if last then last.points else 1
	local panel = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, -8, 0, 112),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.3,
		Parent = parent,
	}, { Ui.corner(10) :: Instance, Ui.padding(10) :: Instance })
	Ui.label({
		Size = UDim2.new(1, 0, 0, 22),
		Text = Lang.t("trail.title"),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Ui.colors.panel,
		Parent = panel,
	}, { Ui.corner(7) :: Instance })
	Ui.make("Frame", {
		Size = UDim2.fromScale(math.clamp((trail.points or 0) / top, 0, 1), 1),
		BackgroundColor3 = Ui.colors.accent,
		Parent = bar,
	}, { Ui.corner(7) :: Instance })
	for i, step in steps do
		Ui.label({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(step.points / top, 0, 0.5, 0),
			Size = UDim2.fromOffset(16, 16), -- small: the first steps sit close together
			Text = if i <= (trail.reached or 0) then "✔" else (if step.item then "🌟" else "🎁"),
			TextSize = 11,
			Parent = bar,
		})
	end
	local nextStep = steps[(trail.reached or 0) + 1]
	Ui.label({
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 0, 20),
		Text = if nextStep
			then Lang.t("trail.progress", trail.points or 0, nextStep.points, CareerView.trailRewardText(nextStep))
			else Lang.t("trail.done", trail.points or 0),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	Ui.label({
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 18),
		Text = Lang.t("trail.rules"),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	return y + 120
end

-- The event's weekly tasks (stage 7t): three rows with progress, the keys each, the week's end.
local function tasksPanel(parent: Instance, tasks: { [string]: any }, y: number): number
	local rows = tasks.rows or {}
	local height = 44 + #rows * 24
	local panel = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, -8, 0, height),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.3,
		Parent = parent,
	}, { Ui.corner(10) :: Instance, Ui.padding(10) :: Instance })
	Ui.label({
		Size = UDim2.new(1, 0, 0, 22),
		Text = Lang.t("eventTask.title", tasks.keys or 0, duration((tasks.untilWeek or 0) - since())),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	for i, row in rows do
		local top = 4 + i * 24
		Ui.label({
			Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(0.6, 0, 0, 20),
			Text = (if row.done then "✔ " else "• ") .. Lang.t("eventTask." .. tostring(row.id), row.goal or 0),
			TextSize = 14,
			TextColor3 = if row.done then Ui.colors.textDim else Ui.colors.text,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = panel,
		})
		local bar = Ui.make("Frame", {
			Position = UDim2.new(0.6, 6, 0, top + 5),
			Size = UDim2.new(0.4, -60, 0, 10),
			BackgroundColor3 = Ui.colors.panel,
			Parent = panel,
		}, { Ui.corner(5) :: Instance })
		Ui.make("Frame", {
			Size = UDim2.fromScale(math.clamp((row.value or 0) / math.max(1, row.goal or 1), 0, 1), 1),
			BackgroundColor3 = Ui.colors.accent,
			Parent = bar,
		}, { Ui.corner(5) :: Instance })
		Ui.label({
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, top),
			Size = UDim2.fromOffset(50, 20),
			Text = string.format("%d/%d", row.value or 0, row.goal or 0),
			TextSize = 13,
			TextXAlignment = Enum.TextXAlignment.Right,
			Parent = panel,
		})
	end
	return y + height + 8
end

-- "All together" (stage 7t): everyone's matches toward shared goals; each goal rewards all.
local function communityPanel(parent: Instance, community: { [string]: any }, total: number?, y: number): number
	local steps = community.steps or {}
	local last = steps[#steps]
	local top = if last then last.goal else 1
	local count = total or 0
	local panel = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, -8, 0, 112),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.3,
		Parent = parent,
	}, { Ui.corner(10) :: Instance, Ui.padding(10) :: Instance })
	Ui.label({
		Size = UDim2.new(1, 0, 0, 22),
		Text = Lang.t("community.title"),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	local bar = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 30),
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundColor3 = Ui.colors.panel,
		Parent = panel,
	}, { Ui.corner(7) :: Instance })
	Ui.make("Frame", {
		Size = UDim2.fromScale(math.clamp(count / top, 0, 1), 1),
		BackgroundColor3 = Color3.fromRGB(255, 150, 70),
		Parent = bar,
	}, { Ui.corner(7) :: Instance })
	for i, step in steps do
		Ui.label({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(step.goal / top, 0, 0.5, 0),
			Size = UDim2.fromOffset(16, 16),
			Text = if i <= (community.claimed or 0) then "✔" else (if step.item then "🔥" else "🎁"),
			TextSize = 11,
			Parent = bar,
		})
	end
	-- the goal after the ones this player was given (the count is read every few minutes, so it
	-- can stand a little behind)
	local nextStep = steps[(community.claimed or 0) + 1]
	Ui.label({
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 0, 20),
		Text = if total == nil
			then Lang.t("community.loading")
			elseif nextStep then Lang.t(
				"community.progress",
				math.min(count, nextStep.goal),
				nextStep.goal,
				CareerView.trailRewardText(nextStep)
			)
			else Lang.t("community.done", count),
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	Ui.label({
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 18),
		Text = Lang.t("community.rules"),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	return y + 120
end

local function shopOf(profile)
	return profile and profile.shop or { offers = {}, owned = {}, tokens = 0 }
end

local function owns(profile, id: string): boolean
	return Catalog.isFree(id) or table.find(shopOf(profile).owned or {}, id) ~= nil
end

local function offerOf(profile, id: string)
	for _, offer in shopOf(profile).offers or {} do
		if offer.id == id then
			return offer
		end
	end
	return nil
end

local function priceOf(profile, id: string): number
	local offer = offerOf(profile, id)
	if offer then
		return offer.price
	end
	local item = Catalog.get(id)
	return if item then Catalog.priceOf(item) or 0 else 0
end

local function wearing(profile, slot: string): string?
	local looks = profile and profile.looks or {}
	return looks[slot]
end

local function errorText(reason: string?): string
	local err: string = tostring(reason or "badRequest")
	local own = {
		owned = true,
		embers = true,
		noTokens = true,
		done = true,
		robux = true,
		notReady = true,
		noKey = true,
		shards = true,
		policy = true,
		code = true,
		used = true,
		codeLock = true,
		exclusive = true,
		offerOver = true,
		eventOver = true,
		presentWho = true,
		presentHas = true,
		adsOver = true,
		adNone = true,
	}
	if own[err] then
		return Lang.t("shop.err." .. err)
	end
	return Lang.t("err." .. err)
end

local function request(name: string, payload: { [string]: any }, done: ((any) -> ())?)
	if busy then
		return
	end
	busy = true
	message = nil
	dirty = true
	ClientNet.request(name, payload, function(reply)
		busy = false
		messageGood = reply.ok
		message = if reply.ok then nil else errorText(reply.err)
		if not reply.ok then
			Sfx.play("error")
		end
		if done and reply.ok then
			done(reply)
		end
		dirty = true
	end)
end

-- " · 📖 set completed" for the collection sets a purchase completed (stage 7j).
local function setsText(sets: any): string
	local out = ""
	for _, id in (if type(sets) == "table" then sets else {}) do
		out ..= "  ·  " .. Lang.t("col.completed", Lang.t("col." .. tostring(id)))
	end
	return out
end

local function buy(id: string, token: boolean)
	request(ClientNet.C2S.ShopBuy, { itemId = id, token = token }, function(reply)
		Sfx.play("buy")
		message = Lang.t("shop.bought", Looks.name(id)) .. setsText(reply.result and reply.result.sets)
	end)
end

local function equip(slot: string, id: string?)
	request(ClientNet.C2S.Equip, { slot = slot, id = id })
end

-- Robux: the server checks the product and opens Roblox's own purchase window; what is bought
-- arrives later as S2C.Granted (ShopView.onGranted) with the new profile.
local function buyRobux(key: string)
	request(ClientNet.C2S.BuyProduct, { key = key })
end

-- The Robux price shown on a product: Roblox's real price once read, the catalog's guide until
-- then (the purchase window always shows the real one).
local robuxPrices: { [string]: number } = {}
local asked: { [string]: boolean } = {}
local function robuxPrice(key: string, guide: number): number
	local id = Products.idOf(key)
	if id and not asked[key] then
		asked[key] = true
		task.spawn(function()
			local ok, info = pcall(function()
				return MarketplaceService:GetProductInfo(id, Enum.InfoType.Product)
			end)
			if ok and info and type(info.PriceInRobux) == "number" then
				robuxPrices[key] = info.PriceInRobux
				dirty = true
			end
		end)
	end
	return robuxPrices[key] or guide
end

-- Building blocks ----------------------------------------------------------------------------------

local function text(parent: Instance, props: { [string]: any }): TextLabel
	props.Parent = parent
	props.TextWrapped = false
	props.TextScaled = true
	local label = Ui.label(props)
	Ui.make("UITextSizeConstraint", { MaxTextSize = props.TextSize or 14, MinTextSize = 8, Parent = label })
	return label
end

-- The big sign of a card: the picture when the atlas has it (stage 8b), else the emoji.
local function sign(parent: Instance, key: string, props: { [string]: any }): GuiObject
	local picture = Art.image(key, { Position = props.Position, Size = props.Size, Parent = parent })
	if picture then
		return picture
	end
	return text(parent, props)
end

local function smallButton(parent: Instance, y: number, label: string, color: Color3?, enabled: boolean)
	local button = Ui.button({
		Position = UDim2.new(0, 6, 0, y),
		Size = UDim2.new(1, -12, 0, 28),
		Text = label,
		TextSize = 13,
		TextScaled = true,
		TextWrapped = false, -- stage 8r: one line, shrunk ("Full set" broke over the plate)
		AutoButtonColor = enabled,
		BackgroundColor3 = if enabled then color or Ui.colors.panelLight else Ui.colors.disabled,
		Parent = parent,
	})
	Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 8, Parent = button })
	return button
end

-- The rarity frame around a preview (stage 8g): grey, blue, purple, gold.
local function rarityFrame(parent: Instance, rarity: string, size: number, position: UDim2)
	local image = Art.image("kit_rar_" .. rarity, {
		Name = "Rarity",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = position,
		Size = UDim2.fromOffset(size, size),
		ZIndex = 2,
		Parent = parent,
	})
	if image then
		image.SliceScale = 0.7
	end
	return image
end

-- What the main button of an item does (stage 8k, shared by the cards and the showcase):
-- its text, its look ("gold", "blue", "wood"), whether it can be pressed, and the action.
local function actionFor(profile, id: string): (string, string, boolean, (() -> ())?)
	local item = Catalog.get(id)
	if not item then
		return "", "wood", false, nil
	end
	local slot = item.slot
	if owns(profile, id) then
		local on = (wearing(profile, slot) or Catalog.defaults[slot]) == id
		if on then
			return "✔ " .. Lang.t("shop.wearing"), "wood", false, nil
		end
		return Lang.t("shop.equip"), "blue", not busy, function()
			equip(slot, id)
		end
	end
	if item.exclusive then
		local how = if item.month
			then "shop.exclusiveMonth"
			elseif item.trail then "shop.exclusiveTrail"
			elseif item.source == "gift" then "shop.exclusiveGift"
			elseif item.source == "community" then "shop.exclusiveCommunity"
			elseif item.source == "pass" then "shop.exclusivePass"
			elseif item.event then "shop.exclusiveEvent"
			elseif string.sub(id, 1, 10) == "frame_set_" then "shop.exclusiveSet"
			else "shop.exclusive"
		return Lang.t(how), "wood", false, nil
	end
	if not Catalog.forEmbers(item) then
		local guide = Catalog.robuxPrices[item.rarity] or 0
		if Products.idOf(id) then
			return Lang.t("shop.robux", robuxPrice(id, guide)), "gold", not busy, function()
				buyRobux(id)
			end
		end
		return Lang.t("shop.robuxSoon", guide), "wood", false, nil
	end
	local price = priceOf(profile, id)
	local list = Catalog.priceOf(item) or price
	local label = "🔶 " .. Page.number(price)
	if price < list then
		label ..= "  (" .. Page.number(list) .. ")"
	end
	local canPay = (profile and profile.embers or 0) >= price
	return label,
		"gold",
		not busy,
		function()
			if not canPay then
				messageGood = false
				message = errorText("embers")
				dirty = true
				return
			end
			buy(id, false)
		end
end

-- One item card: preview, name, rarity, price (deal), and the buttons that apply to it.
local function card(parent: Instance, profile, id: string, height: number, offer): Frame?
	local item = Catalog.get(id)
	if not item then
		return nil
	end
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.2,
		Size = UDim2.fromOffset(122, height),
		Parent = parent,
	}, { Ui.corner(10) })
	if offer and offer.deal then
		Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2, Parent = frame })
		text(frame, {
			Position = UDim2.new(0, 4, 0, 2),
			Size = UDim2.new(1, -8, 0, 16),
			Text = Lang.t("shop.deal", Catalog.dealPercent),
			TextSize = 12,
			FontFace = Ui.fontBold,
			TextColor3 = Ui.colors.accent,
		})
	end
	Art.skin(frame, "kit_slot", 14, { textStroke = true })
	-- stage 8r: a frame is its own border: no rarity octagon around it (two frames sat on the face)
	local isFrame = item.slot == "frame"
	local preview = Looks.preview(frame, id, if isFrame then 66 else 56)
	preview.AnchorPoint = Vector2.new(0.5, 0)
	preview.Position = UDim2.new(0.5, 0, 0, if isFrame then 12 else 20)
	if not isFrame then
		rarityFrame(frame, item.rarity, 72, UDim2.new(0.5, 0, 0, 12))
	end
	text(frame, {
		Position = UDim2.new(0, 4, 0, 82),
		Size = UDim2.new(1, -8, 0, 18),
		Text = Looks.name(id),
		TextSize = 14,
		FontFace = Ui.fontBold,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 100),
		Size = UDim2.new(1, -8, 0, 15),
		Text = Looks.rarityText(item.rarity),
		TextSize = 12,
		TextColor3 = Looks.rarityColors[item.rarity],
	})
	local y = height - 34
	local slot = item.slot
	if owns(profile, id) then
		local on = (wearing(profile, slot) or Catalog.defaults[slot]) == id
		local button = smallButton(
			frame,
			y,
			if on then "✔ " .. Lang.t("shop.wearing") else Lang.t("shop.equip"),
			if on then nil else Ui.colors.good,
			not on and not busy
		)
		button.Activated:Connect(function()
			if not on and not busy then
				equip(slot, id)
			end
		end)
		return frame
	end
	if item.exclusive then
		-- only from an offer (the starter pack) or a reward (month calendar, collection set)
		local how = if item.month
			then "shop.exclusiveMonth"
			elseif item.trail then "shop.exclusiveTrail"
			elseif item.source == "gift" then "shop.exclusiveGift"
			elseif item.source == "community" then "shop.exclusiveCommunity"
			elseif item.source == "pass" then "shop.exclusivePass"
			elseif item.event then "shop.exclusiveEvent"
			elseif string.sub(id, 1, 10) == "frame_set_" then "shop.exclusiveSet"
			else "shop.exclusive"
		smallButton(frame, y, Lang.t(how), nil, false)
		return frame
	end
	if not Catalog.forEmbers(item) then
		-- legendary: for Robux only, a developer product each
		local guide = Catalog.robuxPrices[item.rarity] or 0
		if Products.idOf(id) then
			local button = smallButton(frame, y, Lang.t("shop.robux", robuxPrice(id, guide)), Ui.colors.good, not busy)
			button.Activated:Connect(function()
				if not busy then
					buyRobux(id)
				end
			end)
		else
			smallButton(frame, y, Lang.t("shop.robuxSoon", guide), nil, false)
		end
		return frame
	end
	local price = priceOf(profile, id)
	local list = Catalog.priceOf(item) or price
	local priceLabel = "🔶 " .. price
	if price < list then
		priceLabel = "🔶 " .. price .. "  (" .. list .. ")"
	end
	local embers = profile and profile.embers or 0
	local canPay = embers >= price
	local buyButton = smallButton(frame, y, priceLabel, Ui.colors.accent, canPay and not busy)
	buyButton.TextColor3 = if canPay then Ui.colors.panel else Ui.colors.textDim
	buyButton.Activated:Connect(function()
		if busy then
			return
		end
		if not canPay then
			messageGood = false
			message = errorText("embers")
			dirty = true
			return
		end
		buy(id, false)
	end)
	local tokens = shopOf(profile).tokens or 0
	if Catalog.tokenRarities[item.rarity] and tokens > 0 then
		local tokenButton = smallButton(frame, y - 32, "🎟 " .. Lang.t("shop.forToken"), Ui.colors.good, not busy)
		tokenButton.Activated:Connect(function()
			if not busy then
				buy(id, true)
			end
		end)
	end
	return frame
end

-- An Embers pack: the amount (doubled the first time), the Robux button.
local function packCard(parent: Instance, profile, pack, order: number)
	local first = not table.find(shopOf(profile).packsBought or {}, pack.id)
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.2,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	if first then
		Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2, Parent = frame })
		text(frame, {
			Position = UDim2.new(0, 4, 0, 2),
			Size = UDim2.new(1, -8, 0, 16),
			Text = Lang.t("shop.firstDouble"),
			TextSize = 12,
			FontFace = Ui.fontBold,
			TextColor3 = Ui.colors.accent,
		})
	end
	sign(frame, Art.item(pack.id), {
		Position = UDim2.new(0, 4, 0, 18),
		Size = UDim2.new(1, -8, 0, 50),
		Text = "🔶",
		TextSize = 40,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 70),
		Size = UDim2.new(1, -8, 0, 22),
		Text = if first then "🔶 " .. pack.embers * 2 .. "  (" .. pack.embers .. ")" else "🔶 " .. pack.embers,
		TextSize = 18,
		FontFace = Ui.fontBold,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 96),
		Size = UDim2.new(1, -8, 0, 16),
		Text = Lang.t("item." .. pack.id),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
	})
	local y = 182 - 34
	if Products.idOf(pack.id) then
		local button =
			smallButton(frame, y, Lang.t("shop.robux", robuxPrice(pack.id, pack.robux)), Ui.colors.good, not busy)
		button.Activated:Connect(function()
			if not busy then
				buyRobux(pack.id)
			end
		end)
	else
		smallButton(frame, y, Lang.t("shop.robuxSoon", pack.robux), nil, false)
	end
end

-- The starter pack card (stage 7h): shown while it is offered, with the days left.
local function starterCard(parent: Instance, profile, order: number)
	local pack = Catalog.starterPack
	local starter = profile.starter or {}
	local left = (starter.left or 0) - since()
	if left <= 0 then
		return
	end
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Color3.fromRGB(70, 50, 100),
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2, Parent = frame })
	text(frame, {
		Position = UDim2.new(0, 4, 0, 2),
		Size = UDim2.new(1, -8, 0, 16),
		Text = Lang.t("starter.name"),
		TextSize = 13,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	local preview = Looks.preview(frame, pack.itemId, 44)
	preview.AnchorPoint = Vector2.new(0.5, 0)
	preview.Position = UDim2.new(0.5, 0, 0, 20)
	text(frame, {
		Position = UDim2.new(0, 4, 0, 66),
		Size = UDim2.new(1, -8, 0, 16),
		Text = Looks.name(pack.itemId) .. " · " .. Looks.rarityText("epic"),
		TextSize = 12,
		TextColor3 = Looks.rarityColors.epic,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 84),
		Size = UDim2.new(1, -8, 0, 18),
		Text = "🔶 " .. pack.embers .. "  ·  " .. Lang.t("starter.boost", pack.boostDays),
		TextSize = 13,
		FontFace = Ui.fontBold,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 106),
		Size = UDim2.new(1, -8, 0, 15),
		Text = Lang.t("starter.left", math.max(1, math.ceil(left / 86400))),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
	})
	local y = 182 - 34
	if Products.idOf(pack.id) then
		local button =
			smallButton(frame, y, Lang.t("shop.robux", robuxPrice(pack.id, pack.robux)), Ui.colors.good, not busy)
		button.Activated:Connect(function()
			if not busy then
				buyRobux(pack.id)
			end
		end)
	else
		smallButton(frame, y, Lang.t("shop.robuxSoon", pack.robux), nil, false)
	end
end

-- The promo code card (stage 7e): what is typed stays across redraws.
local codeText = ""
local function redeem()
	local typed = codeText
	if typed == "" then
		return
	end
	request(ClientNet.C2S.RedeemCode, { code = typed }, function(reply)
		local r = reply.result or {}
		local parts = {}
		if (r.embers or 0) > 0 then
			table.insert(parts, "🔶 " .. r.embers)
		end
		if (r.fieldKeys or 0) > 0 then
			table.insert(parts, "🗝 " .. r.fieldKeys)
		end
		message = Lang.t("shop.codeDone", table.concat(parts, "  "))
		codeText = ""
	end)
end

local function codeCard(parent: Instance, order: number)
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.2,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	text(frame, {
		Position = UDim2.new(0, 4, 0, 8),
		Size = UDim2.new(1, -8, 0, 36),
		Text = "🎟",
		TextSize = 30,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 48),
		Size = UDim2.new(1, -8, 0, 18),
		Text = Lang.t("shop.code"),
		TextSize = 14,
		FontFace = Ui.fontBold,
	})
	local box = Ui.make("TextBox", {
		Position = UDim2.new(0, 6, 0, 96),
		Size = UDim2.new(1, -12, 0, 30),
		BackgroundColor3 = Ui.colors.panel,
		TextColor3 = Ui.colors.text,
		PlaceholderText = Lang.t("shop.codeHint"),
		PlaceholderColor3 = Ui.colors.textDim,
		Text = codeText,
		TextSize = 14,
		FontFace = Ui.fontBold,
		ClearTextOnFocus = false,
		Parent = frame,
	}, { Ui.corner(6) })
	box:GetPropertyChangedSignal("Text"):Connect(function()
		codeText = string.sub(box.Text, 1, 30)
	end)
	box.FocusLost:Connect(function(enter)
		if enter and not busy then
			redeem()
		end
	end)
	local button = smallButton(frame, 182 - 34, Lang.t("shop.codeRedeem"), Ui.colors.good, not busy)
	button.Activated:Connect(function()
		if not busy then
			redeem()
		end
	end)
end

local function clear(container: Instance)
	for _, child in container:GetChildren() do
		if
			not child:IsA("UIGridLayout")
			and not child:IsA("UIListLayout")
			and not child:IsA("UIPadding")
			and not child:IsA("UICorner")
			and child.Name ~= "ArtSkin" -- stage 8t: a panel's kit skin stays (the bundle strip lost it)
		then
			child:Destroy()
		end
	end
end

-- Rewarded ads and presents for a friend (stage 7x) ------------------------------------------------

-- Whether Roblox has an ad to show this player now: checked at most once a minute while the
-- Embers tab is open (a private game, an ineligible device or no ad: no card at all).
local adAvailable = false
local adCheckedAt = -math.huge

local function checkAd()
	if os.clock() - adCheckedAt < 60 then
		return
	end
	adCheckedAt = os.clock()
	task.spawn(function()
		local ok, result = pcall(function()
			return AdService:GetAdAvailabilityNowAsync(Enum.AdFormat.RewardedVideo)
		end)
		local available = ok and result ~= nil and result.AdAvailabilityResult == Enum.AdAvailabilityResult.IsAvailable
		if available ~= adAvailable then
			adAvailable = available
			dirty = true
		end
	end)
end

local function watchAd()
	adAvailable = false -- one availability is good for one ad: check again afterwards
	adCheckedAt = os.clock() - 50
	request(ClientNet.C2S.WatchAd, {})
end

local function adCard(parent: Instance, profile, order: number)
	local left = profile.adsLeft or 0
	if not adAvailable or left <= 0 then
		return
	end
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Color3.fromRGB(40, 70, 60),
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	sign(frame, "pack_handful", {
		Position = UDim2.new(0, 4, 0, 8),
		Size = UDim2.new(1, -8, 0, 36),
		Text = "📺",
		TextSize = 30,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 48),
		Size = UDim2.new(1, -8, 0, 22),
		Text = "+" .. Catalog.adReward.embers .. " 🔶",
		TextSize = 18,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	-- the disclosure: what to do and what it gives, before the press
	text(frame, {
		Position = UDim2.new(0, 4, 0, 74),
		Size = UDim2.new(1, -8, 0, 48),
		Text = Lang.t("shop.adText", Catalog.adReward.embers),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 124),
		Size = UDim2.new(1, -8, 0, 16),
		Text = Lang.t("shop.adLeft", left),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
	})
	local button = smallButton(frame, 182 - 34, "▶ " .. Lang.t("shop.adWatch"), Ui.colors.good, not busy)
	button.Activated:Connect(function()
		if not busy then
			watchAd()
		end
	end)
end

-- Friends on this server, as far as known (IsFriendsWith yields: asked once per player).
local friendOf: { [number]: boolean } = {}
local friendAsked: { [number]: boolean } = {}
local presentKey: string? = nil

local function friendsHere(): { Player }
	local me = Players.LocalPlayer
	local out = {}
	for _, other in Players:GetPlayers() do
		if other ~= me then
			local id = other.UserId
			if not friendAsked[id] then
				friendAsked[id] = true
				task.spawn(function()
					local ok, yes = pcall(function()
						return me:IsFriendsWith(id)
					end)
					friendOf[id] = ok and yes == true
					dirty = true
				end)
			elseif friendOf[id] then
				table.insert(out, other)
			end
		end
	end
	table.sort(out, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return out
end

local function fillPicker()
	local picker = refs.presentPicker
	if not picker then
		return
	end
	picker.frame.Visible = presentKey ~= nil
	if not presentKey then
		return
	end
	local present = select(2, Catalog.product(presentKey))
	picker.title.Text = "🎁 "
		.. Lang.t(
			"shop.presentTo",
			if present and present.pass
				then Lang.t("shop.presentPass")
				else "🔶 " .. tostring(present and present.embers)
		)
	clear(picker.list)
	local friends = friendsHere()
	picker.empty.Text = if #friends == 0 then Lang.t("shop.presentNone") else ""
	for i, friend in friends do
		if i > 8 then
			break
		end
		local button = Ui.button({
			Size = UDim2.new(1, -8, 0, 30),
			Text = friend.DisplayName,
			TextSize = 15,
			LayoutOrder = i,
			ZIndex = 7,
			Parent = picker.list,
		})
		local key = presentKey
		button.Activated:Connect(function()
			presentKey = nil
			if not busy and key then
				request(ClientNet.C2S.BuyPresent, { key = key, to = friend.UserId })
			end
		end)
	end
end

local function presentCard(parent: Instance, present, order: number)
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Color3.fromRGB(80, 50, 70),
		BackgroundTransparency = 0.1,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	sign(frame, if present.pass then "shop_pass" else "shop_present", {
		Position = UDim2.new(0, 4, 0, 8),
		Size = UDim2.new(1, -8, 0, 36),
		Text = "🎁",
		TextSize = 30,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 48),
		Size = UDim2.new(1, -8, 0, 22),
		Text = if present.pass then Lang.t("shop.presentPass") else "🔶 " .. present.embers,
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	-- two lines: the line ran out of the card on one (8w)
	text(frame, {
		Position = UDim2.new(0, 4, 0, 74),
		Size = UDim2.new(1, -8, 0, 48),
		Text = Lang.t("shop.presentText"),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
	}).TextWrapped =
		true
	if Products.idOf(present.id) then
		local button = smallButton(
			frame,
			182 - 34,
			"🎁 " .. Lang.t("shop.robux", robuxPrice(present.id, present.robux)),
			Ui.colors.good,
			not busy
		)
		button.Activated:Connect(function()
			if not busy then
				presentKey = present.id
				fillPicker()
			end
		end)
	else
		smallButton(frame, 182 - 34, Lang.t("shop.robuxSoon", present.robux), nil, false)
	end
end

local function buildPresentPicker(panel: Instance)
	local frame = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.55),
		Size = UDim2.fromOffset(300, 340),
		BackgroundColor3 = Ui.colors.panel,
		Visible = false,
		ZIndex = 6,
		Parent = panel,
	}, { Ui.corner(14) })
	Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2, Parent = frame })
	local title = text(frame, {
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -56, 0, 28),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 7,
	})
	local close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(32, 28),
		Text = "✖",
		TextSize = 14,
		ZIndex = 7,
		Parent = frame,
	})
	close.Activated:Connect(function()
		presentKey = nil
		fillPicker()
	end)
	local list = Ui.make("Frame", {
		Position = UDim2.fromOffset(8, 44),
		Size = UDim2.new(1, -16, 1, -80),
		BackgroundTransparency = 1,
		ZIndex = 7,
		Parent = frame,
	})
	Ui.make("UIListLayout", {
		Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = list,
	})
	local empty = text(frame, {
		Position = UDim2.fromOffset(12, 60),
		Size = UDim2.new(1, -24, 0, 40),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 7,
	})
	local hint = text(frame, {
		Position = UDim2.new(0, 12, 1, -32),
		Size = UDim2.new(1, -24, 0, 24),
		TextSize = 11,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 7,
	})
	refs.presentPicker = { frame = frame, title = title, list = list, empty = empty, hint = hint }
end

-- Boxes and the Forge --------------------------------------------------------------------------------

local BOX_ICON = { field = "🗝", royal = "👑", event = "❄" }
local BOX_PREFIX = { field = "📦 ", royal = "👑📦 ", event = "❄📦 " }
local BOX_KEY_ART = { field = "key_field", royal = "key_royal", event = "key_winter" }

local function oddsText(kind: string): string
	local parts = {}
	for _, rarity in Boxes.rarityOrder do
		local permille = Boxes.boxes[kind].odds[rarity]
		if permille then
			local pct = permille / 10
			local shown = if pct == math.floor(pct) then tostring(math.floor(pct)) else tostring(pct)
			table.insert(parts, Looks.rarityText(rarity) .. " " .. shown .. "%")
		end
	end
	return table.concat(parts, " · ")
end

local function showReveal(opened)
	local reveal = refs.reveal
	for _, child in reveal.list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	for i, pick in opened.picks or {} do
		local cell = Ui.make("Frame", {
			Size = UDim2.fromOffset(150, 180),
			BackgroundColor3 = Ui.colors.panelLight,
			LayoutOrder = i,
			Parent = reveal.list,
		}, { Ui.corner(12) })
		Ui.make("UIStroke", { Color = Looks.rarityColors[pick.rarity] or Ui.colors.text, Thickness = 3, Parent = cell })
		Art.skin(cell, "kit_slot", 16, { textStroke = true })
		local pickFrame = (Catalog.get(pick.id) or {}).slot == "frame"
		local preview = Looks.preview(cell, pick.id, if pickFrame then 82 else 72)
		preview.AnchorPoint = Vector2.new(0.5, 0)
		preview.Position = UDim2.new(0.5, 0, 0, if pickFrame then 8 else 14)
		if not pickFrame then
			rarityFrame(cell, pick.rarity, 90, UDim2.new(0.5, 0, 0, 5))
		end
		text(cell, {
			Position = UDim2.new(0, 6, 0, 94),
			Size = UDim2.new(1, -12, 0, 22),
			Text = Looks.name(pick.id),
			TextSize = 16,
			FontFace = Ui.fontBold,
		})
		text(cell, {
			Position = UDim2.new(0, 6, 0, 118),
			Size = UDim2.new(1, -12, 0, 18),
			Text = Looks.rarityText(pick.rarity),
			TextSize = 14,
			TextColor3 = Looks.rarityColors[pick.rarity],
		})
		text(cell, {
			Position = UDim2.new(0, 6, 0, 142),
			Size = UDim2.new(1, -12, 0, 18),
			Text = if pick.repeated then Lang.t("box.repeat", pick.shards or 0) else Lang.t("box.new"),
			TextSize = 13,
			TextColor3 = if pick.repeated then Ui.colors.textDim else Ui.colors.good,
		})
	end
	reveal.title.Text = Lang.t("box.opened." .. tostring(opened.kind))
	refs.revealHint.Text = Lang.t("box.close")
	reveal.frame.Visible = true
	reveal.until_ = os.clock() + 6
end

local function openBox(kind: string)
	request(ClientNet.C2S.OpenBox, { box = kind }, function(reply)
		if reply.result then
			Sfx.play("box")
			showReveal(reply.result)
			if reply.result.sets then
				message = (string.gsub(setsText(reply.result.sets), "^%s*·%s*", "")) -- without the leading " · "
			end
		end
	end)
end

local function forge(id: string)
	request(ClientNet.C2S.Forge, { itemId = id }, function(reply)
		Sfx.play("buy")
		message = Lang.t("shop.bought", Looks.name(id)) .. setsText(reply.result and reply.result.sets)
	end)
end

-- The bundle of the week (stage 7k): the missing parts of this week's collection set.
local function buyBundle(setId: string)
	request(ClientNet.C2S.BuyBundle, { setId = setId }, function(reply)
		Sfx.play("buy")
		local result = reply.result or {}
		message = Lang.t("bundle.bought", Lang.t("col." .. setId), #(result.items or {})) .. setsText(result.sets)
	end)
end

local function fillBundle(profile)
	local strip = refs.bundle
	clear(strip)
	local bundle = profile.bundle
	strip.Visible = bundle ~= nil
	if not bundle then
		return
	end
	-- two lines on parchment: the set's name, then what is missing and the price (stage 8t: the
	-- one long line with emoji shrank to an unreadable size)
	local name = Lang.t("col." .. tostring(bundle.id))
	local textW = if bundle.missing > 0 then -222 else -70
	sign(strip, "icon_chest", {
		Position = UDim2.fromOffset(6, 2),
		Size = UDim2.fromOffset(40, 40),
		Text = "📦",
		TextSize = 28,
	})
	local title = Page.ink(strip, {
		Position = UDim2.fromOffset(54, 0),
		Size = UDim2.new(1, textW, 0, 22),
		Text = Lang.t("bundle.title", name),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, 19)
	title.TextColor3 = Ui.colors.ink
	local detail = Page.ink(strip, {
		Position = UDim2.fromOffset(54, 21),
		Size = UDim2.new(1, textW, 0, 20),
		Text = if bundle.missing > 0
			then Lang.t("bundle.detail", bundle.missing, #(bundle.items or {}), Collection.bundlePercent)
			else Lang.t("bundle.complete"),
		TextXAlignment = Enum.TextXAlignment.Left,
		FontFace = Ui.fontBold,
	}, 16)
	detail.TextColor3 = Color3.fromRGB(90, 60, 30)
	if bundle.missing > 0 then
		local canPay = (profile.embers or 0) >= bundle.price
		local button = Ui.kitButton(if canPay then "gold" else "wood", {
			Text = Lang.t("bundle.buy") .. "  🔶 " .. Page.number(bundle.price),
			AutoButtonColor = canPay and not busy,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -2, 0.5, 0),
			Size = UDim2.fromOffset(160, 42),
			FontFace = Page.fontHeavy,
			TextSize = 20,
			Parent = strip,
		}, 12)
		Page.fit(button, 20, 12)
		button.Activated:Connect(function()
			if busy then
				return
			end
			if not canPay then
				messageGood = false
				message = errorText("embers")
				dirty = true
				return
			end
			buyBundle(tostring(bundle.id))
		end)
	end
end

local function boxCard(parent: Instance, profile, kind: string, position: UDim2)
	local box = Boxes.boxes[kind]
	local keys = (profile.keys or {})[box.key] or 0
	local pity = (shopOf(profile).pity or {})[kind] or 0
	local frame = Ui.make("Frame", {
		Position = position,
		Size = UDim2.new(0.5, -6, 0, 186),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.2,
		Parent = parent,
	}, { Ui.corner(10), Ui.padding(8) })
	-- the key that opens this box, in the corner (stage 8b)
	local keyArt = Art.image(BOX_KEY_ART[kind], {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(40, 40),
		Parent = frame,
	})
	text(frame, {
		Size = UDim2.new(1, if keyArt then -44 else 0, 0, 24),
		Text = BOX_PREFIX[kind] .. Lang.t("box.name." .. kind),
		TextSize = 17,
		FontFace = Ui.fontBold,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	text(frame, {
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 18),
		Text = Lang.t("box.keys." .. kind, keys) .. "  ·  " .. Lang.t("box.picks", box.picks),
		TextSize = 14,
		TextColor3 = Ui.colors.accent,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local odds = Ui.label({
		Position = UDim2.fromOffset(0, 48),
		Size = UDim2.new(1, 0, 0, 52),
		Text = oddsText(kind),
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Ui.colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = frame,
	})
	odds.TextScaled = false
	text(frame, {
		Position = UDim2.fromOffset(0, 102),
		Size = UDim2.new(1, 0, 0, 18),
		Text = if box.event
			then Lang.t(
				"box.eventLeft",
				duration(((profile.event or {}).left or 0) - since()),
				(profile.event or {}).matchKeys or 0,
				(profile.event or {}).perDay or 0
			)
			else Lang.t("box.pity", Boxes.untilPity(kind, pity)),
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = Looks.rarityColors.legendary,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local can = keys > 0 and not busy
	local button = Ui.button({
		Position = UDim2.new(0, 0, 1, -36),
		Size = UDim2.new(1, 0, 0, 34),
		Text = Lang.t("box.open", BOX_ICON[kind]),
		TextSize = 15,
		BackgroundColor3 = if can then Ui.colors.accent else Ui.colors.disabled,
		TextColor3 = if can then Ui.colors.panel else Ui.colors.textDim,
		AutoButtonColor = can,
		Parent = frame,
	})
	button.Activated:Connect(function()
		if busy then
			return
		end
		if keys <= 0 then
			messageGood = false
			message = Lang.t("shop.err.noKey")
			dirty = true
			return
		end
		openBox(kind)
	end)
end

local FORGE_COLUMNS = 6

local function forgeCard(parent: Instance, profile, id: string, order: number)
	local item = Catalog.get(id) :: any
	local price = Boxes.forgePrice(id, workspace:GetServerTimeNow()) or 0
	-- stage 8t: the same slot card as the other tabs (it was a flat brown box)
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = 0.2,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(10) })
	Art.skin(frame, "kit_slot", 14, { textStroke = true })
	local isFrame = item.slot == "frame"
	local preview = Looks.preview(frame, id, if isFrame then 60 else 52)
	preview.AnchorPoint = Vector2.new(0.5, 0)
	preview.Position = UDim2.new(0.5, 0, 0, if isFrame then 8 else 14)
	if not isFrame then
		rarityFrame(frame, item.rarity, 66, UDim2.new(0.5, 0, 0, 7))
	end
	text(frame, {
		Position = UDim2.new(0, 4, 0, 74),
		Size = UDim2.new(1, -8, 0, 18),
		Text = Looks.name(id),
		TextSize = 14,
		FontFace = Ui.fontBold,
	})
	text(frame, {
		Position = UDim2.new(0, 4, 0, 92),
		Size = UDim2.new(1, -8, 0, 15),
		Text = if item.month then Lang.t("forge.month") else Looks.rarityText(item.rarity),
		TextSize = 12,
		TextColor3 = Looks.rarityColors[item.rarity],
	})
	local can = (shopOf(profile).shards or 0) >= price
	local button = smallButton(frame, 150 - 34, "💠 " .. price, Ui.colors.good, can and not busy)
	button.Activated:Connect(function()
		if busy then
			return
		end
		if not can then
			messageGood = false
			message = Lang.t("shop.err.shards")
			dirty = true
			return
		end
		forge(id)
	end)
end

local function fillBoxes(profile)
	local scroll = refs.boxes
	clear(scroll)
	local y = 0
	if profile.boxesAllowed then
		local row = Ui.make("Frame", {
			Size = UDim2.new(1, -8, 0, 186),
			BackgroundTransparency = 1,
			Parent = scroll,
		})
		boxCard(row, profile, "field", UDim2.fromOffset(0, 0))
		boxCard(row, profile, "royal", UDim2.new(0.5, 6, 0, 0))
		y = 194
		if profile.event then
			-- the event box (stage 7l): only while the event runs
			row.Size = UDim2.new(1, -8, 0, 186 + 194)
			boxCard(row, profile, "event", UDim2.fromOffset(0, 194))
			text(row, {
				Position = UDim2.new(0.5, 6, 0, 194),
				Size = UDim2.new(0.5, -6, 0, 186),
				Text = Lang.t("event.note." .. tostring(profile.event.id)),
				TextSize = 13,
				TextWrapped = true,
				TextColor3 = Ui.colors.textDim,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
			})
			y += 194
			local trail = profile.event.trail
			if trail then
				y = trailPanel(scroll, trail, y)
			end
			if profile.event.tasks then
				y = tasksPanel(scroll, profile.event.tasks, y)
			end
			if profile.event.community then
				y = communityPanel(scroll, profile.event.community, profile.event.communityTotal, y)
			end
		end
		text(scroll, {
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, -8, 0, 16),
			Text = Lang.t("box.rules"),
			TextSize = 12,
			TextColor3 = Ui.colors.textDim,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		y += 22
	else
		text(scroll, {
			Size = UDim2.new(1, -8, 0, 36),
			Text = Lang.t("box.restricted"),
			TextSize = 13,
			TextColor3 = Ui.colors.textDim,
		})
		y = 42
	end
	text(scroll, {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, -8, 0, 22),
		Text = Lang.t("forge.title", shopOf(profile).shards or 0),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	y += 26
	local grid = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, y),
		Size = UDim2.new(1, -8, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = scroll,
	})
	-- the cards share the row's width (six of them left a strip empty on the right)
	Ui.make("UIGridLayout", {
		CellSize = UDim2.new(1 / FORGE_COLUMNS, -6, 0, 150),
		CellPadding = UDim2.fromOffset(6, 6),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	local count = 0
	local now = workspace:GetServerTimeNow()
	for i, item in Catalog.items do
		if Boxes.forgePrice(item.id, now) and not owns(profile, item.id) then
			count += 1
			local rarity = table.find(Catalog.rarityOrder, item.rarity) or 0
			forgeCard(grid, profile, item.id, rarity * 100 + i)
		end
	end
	if count == 0 then
		local done = text(grid, {
			Size = UDim2.fromOffset(300, 30),
			Text = Lang.t("forge.all"),
			TextSize = 13,
			TextColor3 = Ui.colors.good,
		})
		done.LayoutOrder = 0
	end
end

-- Tabs ---------------------------------------------------------------------------------------------

-- The showcase (stage 8k, concept 02): the featured faction set on the left in a gold frame
-- with its little army turning, the day's offers on the right (the first one wide), and at the
-- bottom the time to the next showcase and the bundle of the week.
local FEATURE_W = 560
local OFFERS_X = 580

-- A framed card of the page: a dark inside, the rarity frame drawn over its edge.
local function framedCard(parent: Instance, rarity: string, props: { [string]: any }): Frame
	local frame = Ui.make("Frame", {
		BackgroundColor3 = Color3.fromRGB(30, 24, 30),
		BorderSizePixel = 0,
		Parent = parent,
	}, { Ui.corner(16) }) :: Frame
	for k, v in props do
		(frame :: any)[k] = v
	end
	Art.skin(frame, "kit_card", 22)
	local key = "kit_rar_" .. (if rarity == "free" then "common" else rarity)
	local border = Art.image(key, {
		Name = "Border",
		Size = UDim2.fromScale(1, 1),
		ZIndex = frame.ZIndex + 3,
		Parent = frame,
	})
	if border then
		border.SliceScale = 1.1
	else
		Ui.make("UIStroke", { Color = Looks.rarityColors[rarity] or Ui.colors.accent, Thickness = 3, Parent = frame })
	end
	return frame
end

-- A viewport with a sky frame behind it, in a parent; returns both and the camera.
local function stageView(parent: Instance, props: { [string]: any }, corner: number): (ViewportFrame, Frame, Camera)
	local sky = Ui.make("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Parent = parent,
	}, { Ui.corner(corner) }) :: Frame
	for k, v in props do
		(sky :: any)[k] = v
	end
	local viewport = Ui.make("ViewportFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = sky.ZIndex,
		Parent = sky,
	}) :: ViewportFrame
	local camera = Instance.new("Camera")
	camera.FieldOfView = 40
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	return viewport, sky, camera
end

-- The set's key art over a stage (stage 8o), hidden until a set with art is shown.
local function artOver(sky: GuiObject, corner: number): ImageLabel
	return Ui.make("ImageLabel", {
		Name = "Art",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Crop,
		Visible = false,
		ZIndex = sky.ZIndex + 1,
		Parent = sky,
	}, { Ui.corner(corner) }) :: ImageLabel
end

local function buildShowcase(pageFrame: Frame)
	-- featured faction set
	local feature = framedCard(pageFrame, "legendary", {
		Name = "Feature",
		Size = UDim2.fromOffset(FEATURE_W, 496),
	})
	local viewport, sky, camera = stageView(feature, {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.new(1, -24, 1, -24),
		ZIndex = 2,
	}, 12)
	refs.featureSky = sky
	refs.featureViewport, refs.featureCamera = viewport, camera
	refs.featureArt = artOver(sky, 12)
	-- a dark band behind the title so it reads over the sky
	local band = Ui.make("Frame", {
		Position = UDim2.fromOffset(12, 12),
		Size = UDim2.new(1, -24, 0, 150),
		BackgroundColor3 = Color3.fromRGB(20, 14, 10),
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = feature,
	}, { Ui.corner(12) })
	Ui.make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new(0.35, 1),
		Parent = band,
	})
	refs.featureName = Page.heading(feature, {
		Position = UDim2.fromOffset(24, 22),
		Size = UDim2.new(1, -48, 0, 58),
		ZIndex = 5,
	}, 46, 3)
	local ribbon = Ui.panel("kit_caption", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 86),
		Size = UDim2.fromOffset(340, 46),
		ZIndex = 5,
		Parent = feature,
	}, 14)
	refs.featureKind = Page.ink(ribbon, {
		Position = UDim2.fromOffset(18, 6),
		Size = UDim2.new(1, -36, 1, -12),
		ZIndex = 6,
	}, 24)
	refs.featureAction = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -22),
		Size = UDim2.fromOffset(400, 84),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = feature,
	})
	-- offers
	refs.offers = Ui.make("Frame", {
		Name = "Offers",
		Position = UDim2.fromOffset(OFFERS_X, 0),
		Size = UDim2.new(1, -OFFERS_X, 0, 496),
		BackgroundTransparency = 1,
		Parent = pageFrame,
	})
	-- bottom line: the timer on parchment, the bundle of the week
	local timerStrip = Ui.panel("kit_caption", {
		Position = UDim2.fromOffset(0, 506),
		Size = UDim2.fromOffset(FEATURE_W, 50),
		Parent = pageFrame,
	}, 14)
	refs.timer = Page.ink(timerStrip, {
		Position = UDim2.fromOffset(18, 8),
		Size = UDim2.new(1, -36, 1, -16),
		FontFace = Ui.fontBold,
	}, 20)
	refs.bundle = Ui.panel("kit_caption", {
		Position = UDim2.fromOffset(OFFERS_X, 506),
		Size = UDim2.new(1, -OFFERS_X, 0, 50),
		Visible = false,
		Parent = pageFrame,
	}, 14)
	Ui.padding(4).Parent = refs.bundle
	refs.showcaseNote = Page.heading(pageFrame, {
		Position = UDim2.fromOffset(OFFERS_X, 506),
		Size = UDim2.new(1, -OFFERS_X, 0, 50),
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.textDim,
	}, 18, 1.5)
end

-- The main button of a card on the page: gold for a price (with the ember picture), blue to
-- put on, plain wood when nothing can be done.
local function actionButton(parent: Instance, profile, id: string, size: UDim2, textSize: number): TextButton
	local label, kind, enabled, act = actionFor(profile, id)
	local button = Ui.kitButton(kind, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = size,
		Text = label,
		FontFace = Page.fontHeavy,
		AutoButtonColor = enabled,
		ZIndex = 6,
		Parent = parent,
	}, 16)
	Page.fit(button, textSize, 9)
	Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, 10),
		PaddingRight = UDim.new(0, 10),
		PaddingTop = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 6),
		Parent = button,
	})
	if not enabled then
		button.TextTransparency = 0.2
	end
	button.Activated:Connect(function()
		if enabled and act and not busy then
			act()
		end
	end)
	return button
end

-- One offer of the showcase: the preview, the name and the price button; the deal of the day
-- wears a red ribbon.
local function offerCard(parent: Instance, profile, offer, position: UDim2, size: UDim2, wide: boolean)
	local item = Catalog.get(offer.id)
	if not item then
		return
	end
	local frame = framedCard(parent, item.rarity, { Position = position, Size = size })
	local h = size.Y.Offset
	local w = size.X.Offset
	local previewSize = if wide then h - 70 else math.min(w - 70, h - 130)
	local preview = Looks.preview(frame, offer.id, previewSize)
	preview.ZIndex = 3
	if wide then
		preview.AnchorPoint = Vector2.new(0, 0.5)
		preview.Position = UDim2.new(0, 34, 0.5, 0)
	else
		preview.AnchorPoint = Vector2.new(0.5, 0)
		preview.Position = UDim2.new(0.5, 0, 0, 36)
	end
	for _, child in preview:GetDescendants() do
		if child:IsA("GuiObject") then
			child.ZIndex = 4
		end
	end
	local nameProps = if wide
		then {
			Position = UDim2.fromOffset(previewSize + 60, 40),
			Size = UDim2.new(1, -(previewSize + 84), 0, 64),
			ZIndex = 5,
			Text = Looks.name(offer.id),
		}
		else {
			Position = UDim2.new(0, 14, 1, -96),
			Size = UDim2.new(1, -28, 0, 32),
			ZIndex = 5,
			Text = Looks.name(offer.id),
		}
	local nameLabel = Page.heading(frame, nameProps, if wide then 44 else 24, 2.5)
	-- one line: "Ashen Order" broke into two and ran over the rarity
	Page.oneLine(nameLabel, w - (if wide then previewSize + 84 else 28), if wide then 44 else 24, 12)
	local rarity = Page.heading(frame, {
		Position = if wide then UDim2.fromOffset(previewSize + 60, 104) else UDim2.new(0, 14, 1, -66),
		Size = if wide then UDim2.new(1, -(previewSize + 84), 0, 26) else UDim2.new(1, -28, 0, 18),
		Text = Looks.rarityText(item.rarity),
		TextColor3 = Looks.rarityColors[item.rarity] or Ui.colors.text,
		FontFace = Ui.fontBold,
		ZIndex = 5,
	}, if wide then 22 else 16, 1.5)
	rarity.TextTransparency = 0
	local holder = Ui.make("Frame", {
		BackgroundTransparency = 1,
		Position = if wide then UDim2.fromOffset(previewSize + 60, h - 96) else UDim2.new(0, 14, 1, -46),
		Size = if wide then UDim2.new(1, -(previewSize + 84), 0, 66) else UDim2.new(1, -28, 0, 40),
		ZIndex = 5,
		Parent = frame,
	})
	actionButton(holder, profile, offer.id, UDim2.fromScale(1, 1), if wide then 30 else 18)
	if offer.deal then
		local ribbon = Ui.panel("kit_ribbon_red", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 0, 4),
			Size = UDim2.fromOffset(math.min(w - 40, 300), 42),
			BackgroundColor3 = Color3.fromRGB(190, 40, 40),
			ZIndex = 7,
			Parent = frame,
		}, 12)
		Page.heading(ribbon, {
			Position = UDim2.fromOffset(28, 5),
			Size = UDim2.new(1, -56, 1, -12),
			Text = Lang.t("shop.dealDay", Catalog.dealPercent),
			ZIndex = 8,
		}, 20, 1.5)
	end
end

-- The featured faction set: the first set not owned yet (else the one worn).
local function featuredSet(profile): string?
	for _, id in Armies.order do
		if id ~= Catalog.defaults.army and not owns(profile, id) and Catalog.get(id) then
			return id
		end
	end
	return wearing(profile, "army") or Catalog.defaults.army
end

local function buildGrid(page: Frame, slot: string)
	local scroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.new(1, 0, 1, -CONTENT_Y),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	})
	Ui.make("UIGridLayout", {
		CellSize = UDim2.fromOffset(122, 182),
		CellPadding = UDim2.fromOffset(12, 10),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = scroll,
	})
	refs[slot] = scroll
end

local function buildTitles(page: Frame)
	local scroll = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.new(1, 0, 1, -CONTENT_Y),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = page,
	})
	Ui.make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = scroll })
	refs.titles = scroll
end

local function titleRow(parent: Instance, order: number, label: string, on: boolean, onPick: () -> ())
	local row = Ui.make("Frame", {
		Size = UDim2.new(1, -10, 0, 34),
		BackgroundColor3 = Ui.colors.panelLight,
		BackgroundTransparency = if on then 0 else 0.4,
		LayoutOrder = order,
		Parent = parent,
	}, { Ui.corner(8) })
	text(row, {
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -150, 1, 0),
		Text = label,
		TextSize = 14,
		FontFace = if on then Ui.fontBold else Ui.font,
		TextColor3 = if on then Ui.colors.accent else Ui.colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	local button = Ui.button({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(130, 28),
		Text = if on then "✔ " .. Lang.t("shop.wearing") else Lang.t("shop.equip"),
		TextSize = 13,
		BackgroundColor3 = if on or busy then Ui.colors.disabled else Ui.colors.good,
		AutoButtonColor = not on,
		Parent = row,
	})
	button.Activated:Connect(function()
		if not on and not busy then
			onPick()
		end
	end)
end

-- Faction sets (stage 8n: the window of the concept) ----------------------------------------------
-- On the left the sets as big cards — each a little picture of its general before its Town Hall,
-- the picked one blue with a gold edge. On the right the picked set: its name on a plaque, a
-- ribbon with its rarity, a wide scene in the set's own land (the general in front, the Town
-- Hall between two towers, the troops beside), three parchment tiles — general, buildings,
-- troops — and the big button to buy it for embers or to wear it.

local armyPick: string? = nil
local armyShown: string? = nil
-- stage 8r: every set has its key art now; the 3D stage stays only for a set without one
local armyArt = true
local armyScene3d: string? = nil -- the set whose 3D stage is built in the scene
local armyTiles3d: string? = nil -- and in the tiles
local armyAngle = 0
local CARD_W = 372 -- the column of set cards
local CARD_H = 128

local function buildArmy(pageFrame: Frame)
	-- the cards
	local list = Ui.make("ScrollingFrame", {
		Size = UDim2.new(0, CARD_W + 14, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = pageFrame,
	})
	Ui.make("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	Ui.make("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2), Parent = list })
	refs.armyList = list
	refs.armyCards = {}
	for i, id in Armies.order do
		local item = Catalog.get(id)
		if not item then
			continue
		end
		local card = Ui.make("TextButton", {
			Name = id,
			Size = UDim2.fromOffset(CARD_W, CARD_H),
			BackgroundColor3 = Color3.fromRGB(40, 32, 30),
			AutoButtonColor = false,
			Text = "",
			LayoutOrder = i,
			Parent = list,
		}, { Ui.corner(14) })
		local skin = Art.skin(card, "kit_card", 16)
		local viewport, sky = stageView(card, {
			Position = UDim2.fromOffset(8, 8),
			Size = UDim2.new(1, -16, 1, -16),
			ZIndex = 2,
		}, 10)
		-- a dark band under the name, so it reads over the land
		local band = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 8, 1, -8),
			Size = UDim2.new(1, -16, 0, 54),
			BackgroundColor3 = Color3.fromRGB(16, 12, 10),
			BorderSizePixel = 0,
			ZIndex = 3,
			Parent = card,
		}, { Ui.corner(10) })
		Ui.make("UIGradient", { Rotation = -90, Transparency = NumberSequence.new(0.15, 1), Parent = band })
		local name = Page.heading(card, {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 18, 1, -30),
			Size = UDim2.new(1, -36, 0, 32),
			Text = Looks.name(id),
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 5,
		}, 26, 2.5)
		Page.oneLine(name, CARD_W - 90, 26, 14)
		local state = text(card, {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 18, 1, -12),
			Size = UDim2.new(1, -36, 0, 18),
			TextSize = 15,
			FontFace = Ui.fontBold,
			TextXAlignment = Enum.TextXAlignment.Left,
			ZIndex = 5,
		})
		Ui.outline(state, nil, 1.4)
		local gem = Ui.make("Frame", {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 14),
			Size = UDim2.fromOffset(34, 34),
			BackgroundColor3 = Looks.rarityColors[item.rarity] or Ui.colors.accent,
			ZIndex = 5,
			Parent = card,
		}, { Ui.corner(17) })
		Ui.make("UIStroke", { Color = Color3.fromRGB(30, 20, 12), Thickness = 2, Parent = gem })
		text(gem, { Size = UDim2.fromScale(1, 1), Text = item.glyph or "", TextSize = 18, ZIndex = 6 })
		local edge = Ui.make("UIStroke", {
			Color = Ui.colors.accent,
			Thickness = 4,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = card,
		}) :: UIStroke
		Anim.hover(card, 0.02)
		card.Activated:Connect(function()
			Sfx.play("click")
			armyPick = id
			dirty = true
		end)
		-- the picture is drawn the first time the tab opens (13 little scenes: not at lobby load)
		refs.armyCards[id] = {
			art = artOver(sky, 10),
			card = card,
			skin = skin,
			name = name,
			state = state,
			edge = edge,
			band = band,
			view = viewport,
			sky = sky,
		}
	end

	-- the picked set
	local x = CARD_W + 24
	local panel = Ui.make("Frame", {
		Name = "Set",
		Position = UDim2.fromOffset(x, 0),
		Size = UDim2.new(1, -x, 1, 0),
		BackgroundColor3 = Color3.fromRGB(30, 24, 30),
		BorderSizePixel = 0,
		Parent = pageFrame,
	}, { Ui.corner(16) })
	Art.skin(panel, "kit_card", 22)
	refs.armyPanel = panel
	refs.armyBorder = Art.image("kit_rar_epic", {
		Name = "Border",
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Parent = panel,
	})
	if refs.armyBorder then
		refs.armyBorder.SliceScale = 1.1
	end
	local viewport, sky, camera = stageView(panel, {
		Position = UDim2.fromOffset(14, 14),
		Size = UDim2.new(1, -28, 0, 318),
		ZIndex = 2,
	}, 12)
	refs.armyViewport, refs.armySky, refs.armyCamera = viewport, sky, camera
	refs.armyArt = artOver(sky, 12)
	-- the plaque with the name, with laurel twigs, and the rarity ribbon under it
	local plaque = Ui.panel("kit_plaque", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 22),
		Size = UDim2.fromOffset(470, 62),
		ZIndex = 5,
		Parent = panel,
	}, 14)
	refs.armyName = Page.heading(plaque, {
		Position = UDim2.fromOffset(56, 6),
		Size = UDim2.new(1, -112, 1, -12),
		ZIndex = 6,
	}, 36, 2.5)
	Page.oneLine(refs.armyName, 470 - 112, 34, 14)
	for _, side_ in { -1, 1 } do
		text(plaque, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(if side_ < 0 then 0 else 1, side_ * -30, 0.5, 0),
			Size = UDim2.fromOffset(36, 36),
			Text = "🌿",
			TextSize = 26,
			Rotation = if side_ < 0 then -20 else 20,
			ZIndex = 6,
		})
	end
	local ribbon = Ui.panel("kit_ribbon_red", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 88),
		Size = UDim2.fromOffset(330, 40),
		ZIndex = 5,
		Parent = panel,
	}, 12)
	refs.armyRibbon = ribbon
	refs.armyRarity = Page.heading(ribbon, {
		Position = UDim2.fromOffset(26, 4),
		Size = UDim2.new(1, -52, 1, -8),
		ZIndex = 6,
	}, 22, 2)
	-- the three tiles
	refs.armyTiles = {}
	local tilesY = 342
	for i, kind in { "hero", "buildings", "troops" } do
		local tile = Ui.panel("kit_parch", {
			-- three equal tiles between 14 px margins with 10 px gaps
			Position = UDim2.new((i - 1) / 3, 14 - (i - 1) * 6, 0, tilesY),
			Size = UDim2.new(1 / 3, -16, 0, 132),
			ZIndex = 3,
			Parent = panel,
		}, 12)
		local tileView, tileSky, tileCamera = stageView(tile, {
			Position = UDim2.fromOffset(10, 10),
			Size = UDim2.new(1, -20, 1, -48),
			ZIndex = 4,
		}, 8)
		local label = Page.ink(tile, {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 10, 1, -6),
			Size = UDim2.new(1, -20, 0, 30),
			Text = Lang.t("shop.armyTile." .. kind),
			ZIndex = 5,
		}, 22)
		-- the key art fills the tile, its name on a parchment band over the picture's foot
		local art = artOver(tile, 8)
		art.Position = UDim2.fromOffset(8, 8)
		art.Size = UDim2.new(1, -16, 1, -16)
		art.ZIndex = 4
		local band = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 8, 1, -8),
			Size = UDim2.new(1, -16, 0, 32),
			BackgroundColor3 = Color3.fromRGB(240, 226, 190),
			BackgroundTransparency = 0.08,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 5,
			Parent = tile,
		}, { Ui.corner(8) })
		label.ZIndex = 6
		refs.armyTiles[kind] = {
			view = tileView,
			sky = tileSky,
			camera = tileCamera,
			label = label,
			art = art,
			band = band,
		}
	end
	-- what the set is, and the button
	refs.armyDesc = text(panel, {
		Position = UDim2.fromOffset(22, 484),
		Size = UDim2.new(1, -430, 0, 64),
		TextSize = 16,
		FontFace = Ui.fontBold,
		TextWrapped = true,
		TextColor3 = Ui.colors.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		ZIndex = 5,
	})
	Ui.outline(refs.armyDesc, nil, 1.2)
	refs.armyAction = Ui.make("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -18, 0, 482),
		Size = UDim2.fromOffset(380, 68),
		BackgroundTransparency = 1,
		ZIndex = 5,
		Parent = panel,
	})
end

-- The scene and the tiles of a set: its key art, or its 3D stage (built only when first shown).
local function stageArmy(id: string)
	local side = Ui.sideColor(1)
	local hasArt = ArmyStage.art(id) ~= nil
	local painted = hasArt and armyArt
	if painted then
		ArmyStage.showArt(refs.armyArt, id, "scene")
	else
		refs.armyArt.Visible = false
		if armyScene3d ~= id then
			ArmyStage.scene(refs.armyViewport, refs.armySky, id, side)
			armyScene3d = id
		end
	end
	refs.armyViewport.Visible = not painted
	for kind, tile in refs.armyTiles do
		tile.band.Visible = painted
		tile.sky.Visible = not painted
		if painted then
			ArmyStage.showArt(tile.art, id, kind)
		else
			tile.art.Visible = false
			if armyTiles3d ~= id then
				ArmyStage.tile(tile.view, tile.sky, id, side, kind)
			end
		end
		tile.view.Visible = not painted
	end
	if not painted then
		armyTiles3d = id
	end
	armyShown = id
end

local function fillArmy(profile)
	local wearingId = wearing(profile, "army") or Catalog.defaults.army
	armyPick = armyPick or wearingId
	for id, card in refs.armyCards do
		if not card.drawn then
			card.drawn = true
			-- the band of the set's key art, else a little 3D scene
			card.view.Visible = not ArmyStage.showArt(card.art, id, "card")
			if card.view.Visible then
				ArmyStage.portrait(card.view, card.sky, id, Ui.sideColor(1))
			end
		end
		local item = Catalog.get(id)
		local picked = id == armyPick
		if card.skin then
			Art.reskin(card.skin, if picked then "kit_panel_blue" else "kit_card")
		end
		card.card.BackgroundColor3 = if picked then Color3.fromRGB(44, 78, 150) else Color3.fromRGB(40, 32, 30)
		card.edge.Enabled = picked
		card.band.BackgroundColor3 = if picked then Color3.fromRGB(26, 52, 120) else Color3.fromRGB(16, 12, 10)
		card.name.Text = Looks.name(id)
		card.state.Text = if id == wearingId
			then "✔ " .. Lang.t("shop.wearing")
			elseif owns(profile, id) then Lang.t("shop.owned")
			else "🔶 " .. Page.number(priceOf(profile, id))
		card.state.TextColor3 = if id == wearingId
			then Ui.colors.good
			elseif owns(profile, id) then Ui.colors.text
			else Ui.colors.accent
		if item and item.rarity then
			card.state.Text ..= "   ·   " .. Looks.rarityText(item.rarity)
		end
	end
	local id = armyPick :: string
	local item = Catalog.get(id)
	if not item then
		return
	end
	if armyShown ~= id then
		stageArmy(id)
	end
	refs.armyName.Text = Looks.name(id)
	refs.armyRarity.Text = Lang.t("shop.setKind", Looks.rarityText(item.rarity))
	local ribbonSkin = refs.armyRibbon:FindFirstChild("ArtSkin")
	if ribbonSkin then
		Art.reskin(ribbonSkin :: any, if item.rarity == "legendary" then "kit_ribbon_red" else "kit_ribbon")
	end
	if refs.armyBorder then
		Art.reskin(refs.armyBorder, "kit_rar_" .. (if item.rarity == "free" then "common" else item.rarity))
		refs.armyBorder.SliceScale = 1.1
	end
	refs.armyDesc.Text = Lang.t("army.desc." .. id)
	for kind, tile in refs.armyTiles do
		tile.label.Text = Lang.t("shop.armyTile." .. kind)
	end
	clear(refs.armyAction)
	actionButton(refs.armyAction, profile, id, UDim2.fromScale(1, 1), 30)
end

-- The scenes sway slowly while they are open.
local function turnArmy(dt: number)
	armyAngle += dt
	if refs.armyCamera then
		(refs.armyCamera :: Camera).CFrame = ArmyStage.camera(armyAngle, true)
	end
	if refs.featureCamera then
		(refs.featureCamera :: Camera).CFrame = ArmyStage.camera(armyAngle, false)
	end
end

-- Filling ------------------------------------------------------------------------------------------

local function fill(profile)
	page.title.Text = Lang.t(if tab == "army" then "shop.armyTitle" else "menu.shopCard")
	page.retext()
	page.setTab(tab)
	for id, frame in pages do
		frame.Visible = id == tab and profile ~= nil and profile.loaded == true
	end
	if not profile or not profile.loaded then
		refs.wallet.Text = Lang.t(if profile and profile.failed then "profile.failed" else "profile.loading")
		refs.message.Text = ""
		return
	end
	local shop = shopOf(profile)
	local keys = profile.keys or {}
	page.setWallet(profile.embers or 0, (keys.field or 0) + (keys.royal or 0) + (keys.event or 0))
	refs.wallet.Text = if (shop.tokens or 0) > 0 then Lang.t("shop.tokens", shop.tokens) else ""
	refs.message.Text = message or (if (shop.tokens or 0) > 0 then Lang.t("shop.tokenHint") else "")
	refs.message.TextColor3 = if message and not messageGood
		then Ui.colors.bad
		elseif message then Ui.colors.good
		else Ui.colors.textDim
	if tab == "showcase" then
		clear(refs.offers)
		local offers = shop.offers or {}
		local width = Page.W - 2 * Page.MARGIN - OFFERS_X
		if offers[1] then
			offerCard(refs.offers, profile, offers[1], UDim2.fromOffset(0, 0), UDim2.fromOffset(width, 236), true)
		end
		local rest = #offers - 1
		if rest > 0 then
			local w = math.floor((width - 12 * (rest - 1)) / rest)
			for i = 2, #offers do
				offerCard(
					refs.offers,
					profile,
					offers[i],
					UDim2.fromOffset((i - 2) * (w + 12), 248),
					UDim2.fromOffset(w, 248),
					false
				)
			end
		end
		local fid = featuredSet(profile)
		clear(refs.featureAction)
		if fid then
			if refs.featureShown ~= fid then
				-- the set's key art when it has one, else its 3D stage
				local painted = ArmyStage.showArt(refs.featureArt, fid, "feature")
				refs.featureViewport.Visible = not painted
				if not painted then
					ArmyStage.scene(refs.featureViewport, refs.featureSky, fid, Ui.sideColor(1))
				end
				refs.featureShown = fid
			end
			local item = Catalog.get(fid)
			refs.featureName.Text = Looks.name(fid)
			refs.featureKind.Text = Lang.t("shop.setKind", Looks.rarityText(item and item.rarity or "epic"))
			actionButton(refs.featureAction, profile, fid, UDim2.fromScale(1, 1), 40)
		end
		refs.showcaseNote.Text = if ((profile.starter or {}).left or 0) - since() > 0
			then Lang.t("starter.hint")
			else Lang.t("shop.note")
		fillBundle(profile)
		refs.showcaseNote.Visible = not refs.bundle.Visible
	elseif tab == "emblem" or tab == "frame" or tab == "capture" then
		local scroll = refs[tab]
		clear(scroll)
		local monthItem = (profile.month or {}).item
		for i, item in Catalog.items do
			-- items of the month: owned ones and the current month's only (others in the Forge)
			local shown = (item.month == nil or item.id == monthItem or owns(profile, item.id))
				and (item.event == nil or owns(profile, item.id) or (profile.event or {}).id == item.event)
				-- the event's second wave shows from its date (stage 7s)
				and (item.after == nil or owns(profile, item.id) or workspace:GetServerTimeNow() >= item.after)
			if item.slot == tab and shown then
				local cardFrame = card(scroll, profile, item.id, 182, offerOf(profile, item.id))
				if cardFrame then
					-- owned first, then by rarity and catalog order
					local rarity = table.find(Catalog.rarityOrder, item.rarity) or 0
					cardFrame.LayoutOrder = (if owns(profile, item.id) then 0 else 1000) + rarity * 100 + i
				end
			end
		end
	elseif tab == "army" then
		fillArmy(profile)
	elseif tab == "boxes" then
		fillBoxes(profile)
	elseif tab == "embers" then
		clear(refs.embers)
		checkAd()
		adCard(refs.embers, profile, -1) -- free first, when Roblox has an ad (stage 7x)
		starterCard(refs.embers, profile, 0)
		for i, pack in Catalog.packs do
			packCard(refs.embers, profile, pack, i)
		end
		for i, present in Catalog.presents do
			presentCard(refs.embers, present, #Catalog.packs + i)
		end
		codeCard(refs.embers, #Catalog.packs + #Catalog.presents + 1)
	else
		clear(refs.titles)
		local current = wearing(profile, "title")
		titleRow(refs.titles, 0, Lang.t("shop.noTitle"), current == nil, function()
			equip("title", nil)
		end)
		local titles = profile.titles or {}
		for i, id in titles do
			titleRow(refs.titles, i, "🏅 " .. CareerView.titleText(id), current == id, function()
				equip("title", id)
			end)
		end
		if #titles == 0 then
			local note = text(refs.titles, {
				Size = UDim2.new(1, -10, 0, 40),
				Text = Lang.t("shop.noTitles"),
				TextSize = 13,
				TextColor3 = Ui.colors.textDim,
			})
			note.LayoutOrder = 1
		end
	end
end

local function tickTimer(profile)
	if tab == "showcase" and profile and profile.loaded and refs.timer then
		local left = (shopOf(profile).untilNext or 0) - since()
		local event = profile.event
		refs.timer.Text = Lang.t("shop.next", duration(left))
			.. (
				if event
					then "   ·   " .. Lang.t(
						"event.banner." .. tostring(event.id),
						duration((event.left or 0) - since())
					)
					else ""
			)
	end
end

-- Lifecycle ----------------------------------------------------------------------------------------

function ShopView.start()
	page = Page.new({
		name = "FB_Shop",
		order = 15,
		parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		title = Lang.t("menu.shopCard"),
		tabs = TABS,
		tabText = function(id)
			return Page.plain(Lang.t("shop.tab." .. id))
		end,
		onTab = function(id)
			tab = id
			message = nil
			dirty = true
		end,
		onBack = function()
			ShopView.close()
		end,
		wallet = "keys",
		onEmbers = function()
			tab = "embers"
			dirty = true
		end,
		onKeys = function()
			tab = "boxes"
			dirty = true
		end,
	})
	gui = page.gui
	local panel = page.content
	for _, id in TABS do
		local frame = Ui.make("Frame", {
			Name = id,
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Visible = false,
			Parent = panel,
		}) :: Frame
		pages[id] = frame
	end
	-- the item tokens and the last message: in the header between the title and the wallet
	refs.wallet = text(page.root, {
		Position = UDim2.fromOffset(540, 10),
		Size = UDim2.fromOffset(340, 24),
		TextSize = 18,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	Ui.outline(refs.wallet, nil, 1.5)
	refs.message = text(page.root, {
		Position = UDim2.fromOffset(540, 38),
		Size = UDim2.fromOffset(340, 34),
		TextSize = 17,
		FontFace = Ui.fontBold,
	})
	refs.message.TextWrapped = true
	Ui.outline(refs.message, nil, 1.5)
	-- the tabs made for the old window are drawn larger (stage 8k)
	local zoomed = {}
	for _, id in { "emblem", "frame", "capture", "title", "boxes", "embers" } do
		zoomed[id] = Page.zoom(pages[id], ZOOM)
	end
	buildShowcase(pages.showcase)
	buildArmy(pages.army) -- stage 8n: drawn at full size
	buildGrid(zoomed.emblem, "emblem")
	buildGrid(zoomed.frame, "frame")
	buildGrid(zoomed.capture, "capture")
	buildGrid(zoomed.embers, "embers")
	refs.boxes = Ui.make("ScrollingFrame", {
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.new(1, 0, 1, -CONTENT_Y),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Parent = zoomed.boxes,
	})
	local revealFrame = Ui.make("TextButton", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.55),
		Size = UDim2.fromOffset(420, 280),
		BackgroundColor3 = Ui.colors.panel,
		Text = "",
		AutoButtonColor = false,
		Visible = false,
		ZIndex = 5,
		Parent = panel,
	}, { Ui.corner(16) })
	Ui.make("UIScale", { Scale = 1.4, Parent = revealFrame })
	Ui.make("UIStroke", { Color = Ui.colors.accent, Thickness = 2, Parent = revealFrame })
	local revealTitle = text(revealFrame, {
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 20,
		FontFace = Ui.fontBold,
		TextColor3 = Ui.colors.accent,
	})
	local revealList = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 0, 190),
		BackgroundTransparency = 1,
		Parent = revealFrame,
	})
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 14),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = revealList,
	})
	refs.revealHint = text(revealFrame, {
		Position = UDim2.new(0, 0, 1, -30),
		Size = UDim2.new(1, 0, 0, 18),
		TextSize = 12,
		TextColor3 = Ui.colors.textDim,
	})
	refs.reveal = { frame = revealFrame, title = revealTitle, list = revealList, until_ = 0 }
	revealFrame.Activated:Connect(function()
		revealFrame.Visible = false
	end)
	buildTitles(zoomed.title)
	buildPresentPicker(panel)
	MatchStore.profileChanged:connect(function()
		dirty = true
	end)
	Lang.changed:connect(function()
		dirty = true
	end)
end

-- Opens the shop on a tab ("showcase" | "emblem" | "frame" | "title").
function ShopView.open(which: string?, pick: string?)
	if CareerView.isOpen() then
		CareerView.close()
	end
	page.show() -- stage 8k: a full-screen page
	tab = if which and table.find(TABS, which) then which else "showcase"
	if tab == "army" and pick and Catalog.get(pick) then
		armyPick = pick -- stage 8n: open the faction window at a set
		-- stage 8o: and scroll the list of sets to its card
		local at = table.find(Armies.order, pick)
		if refs.armyList and at then
			refs.armyList.CanvasPosition = Vector2.new(0, math.max(0, (at - 3) * (CARD_H + 10)))
		end
	end
	message = nil
	dirty = true
	ClientNet.send(ClientNet.C2S.RequestProfile, {})
end

-- A Robux purchase was granted (S2C.Granted): say what came.
function ShopView.onGranted(grant)
	if type(grant) ~= "table" then
		return
	end
	messageGood = true
	if grant.ad then
		message = Lang.t("shop.adGranted", grant.embers or 0) -- stage 7x
	elseif grant.sentTo then
		message = Lang.t("shop.presentSent", tostring(grant.sentTo))
	elseif grant.present then
		message = Lang.t("shop.presentGot", tostring(grant.from or "?"))
			.. "  ·  "
			.. (if grant.pass then Lang.t("pass.premiumOn") else "🔶 " .. tostring(grant.embers or 0))
	elseif grant.starter then
		message = Lang.t("starter.granted")
	elseif grant.pass then
		message = Lang.t("pass.premiumOn")
	elseif grant.itemId then
		message = Lang.t("shop.bought", Looks.name(grant.itemId))
	elseif grant.compensated then
		message = Lang.t("shop.compensated", grant.embers or 0)
	elseif grant.doubled then
		message = Lang.t("shop.grantedDouble", grant.embers or 0)
	else
		message = Lang.t("shop.granted", grant.embers or 0)
	end
	message = (message or "") .. setsText(grant.sets)
	dirty = true
end

function ShopView.close()
	gui.Enabled = false
end

function ShopView.isOpen(): boolean
	return gui ~= nil and gui.Enabled
end

local lastTimer = 0
local askedAt = -math.huge

-- Called every frame by the menu: the shop lives only while the menu is shown.
function ShopView.update(menuVisible: boolean)
	if not gui or not gui.Enabled then
		return
	end
	if not menuVisible then
		ShopView.close()
		return
	end
	local profile = MatchStore.profile
	local clock = os.clock()
	if tab == "army" or tab == "showcase" then
		turnArmy(math.min(0.1, clock - (refs.armyClock or clock)))
	end
	refs.armyClock = clock
	local reveal = refs.reveal
	if reveal and reveal.frame.Visible and os.clock() > reveal.until_ then
		reveal.frame.Visible = false
	end
	if os.clock() - lastTimer >= 1 then
		lastTimer = os.clock()
		tickTimer(profile)
		-- a new day: a new showcase (asked at most every 20 s)
		local left = profile and profile.loaded and (shopOf(profile).untilNext or 1) - since()
		if left and left <= 0 and os.clock() - askedAt > 20 then
			askedAt = os.clock()
			ClientNet.send(ClientNet.C2S.RequestProfile, {})
		end
	end
	if dirty then
		dirty = false
		fill(profile)
		tickTimer(profile)
		if presentKey and tab ~= "embers" then
			presentKey = nil
		end
		fillPicker()
		if refs.presentPicker then
			refs.presentPicker.hint.Text = Lang.t("shop.presentHint")
		end
	end
end

return ShopView
