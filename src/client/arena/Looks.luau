--!nonstrict
-- How the cosmetics of Shared/Catalog look on screen (GDD section 9): the emblem glyph, the
-- frame ring around a level badge (a colour, or a slowly turning gradient for legendary frames),
-- the item names and the rarity colours. Used by the shop, the profile strip, the rating tab and
-- the scoreboard; the Town Hall banners draw the emblem glyph themselves.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared:WaitForChild("Catalog"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))

local Looks = {}

Looks.rarityColors = {
	free = Color3.fromRGB(190, 190, 190),
	common = Color3.fromRGB(150, 205, 120),
	rare = Color3.fromRGB(100, 160, 240),
	epic = Color3.fromRGB(190, 110, 235),
	legendary = Color3.fromRGB(245, 175, 60),
}

local function color3(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end

function Looks.glyph(emblemId: string?): string
	local item = Catalog.get(emblemId) or Catalog.get(Catalog.defaults.emblem)
	return item and item.glyph or ""
end

function Looks.name(id: string): string
	return Lang.t("item." .. id)
end

function Looks.rarityText(rarity: string): string
	return Lang.t("rarity." .. rarity)
end

-- Gradient rings turn slowly. A strong table (weak Instance keys can drop live rings); rings
-- taken out of the game are forgotten as they are met.
local turning: { [UIGradient]: boolean } = {}
local spinner: RBXScriptConnection? = nil

local function spin()
	if spinner then
		return
	end
	spinner = RunService.RenderStepped:Connect(function()
		local angle = (os.clock() * 60) % 360
		for gradient in turning do
			if gradient:IsDescendantOf(game) then
				gradient.Rotation = angle
			elseif not gradient.Parent or not gradient.Parent.Parent then
				turning[gradient] = nil -- destroyed (or its badge is)
			end
		end
	end)
end

-- Puts the ring of a frame item around `badge` (a round GuiObject). The plain frame is the
-- thin, half-transparent ring every badge had before.
function Looks.applyFrame(badge: GuiObject, frameId: string?)
	local item = Catalog.get(frameId) or Catalog.get(Catalog.defaults.frame)
	-- called every frame by some views: nothing to do when the ring is already this one
	local key = (if item then item.id else "") .. "@" .. math.floor(badge.AbsoluteSize.X)
	if badge:GetAttribute("LookFrame") == key and badge:FindFirstChildOfClass("UIStroke") then
		return
	end
	badge:SetAttribute("LookFrame", key)
	local stroke = badge:FindFirstChildOfClass("UIStroke")
	if not stroke then
		stroke = Instance.new("UIStroke")
		stroke.Parent = badge
	end
	local plain = item == nil or item.rarity == "free"
	stroke.Thickness = if plain then 2 else math.max(3, math.floor(badge.AbsoluteSize.X / 12))
	stroke.Transparency = if plain then 0.5 else 0
	stroke.Color = if item and item.color then color3(item.color) else Color3.new(1, 1, 1)
	local gradient = stroke:FindFirstChildOfClass("UIGradient")
	if item and item.colors then
		if not gradient then
			gradient = Instance.new("UIGradient")
			gradient.Parent = stroke
		end
		local keys = {}
		for i, c in item.colors do
			table.insert(keys, ColorSequenceKeypoint.new((i - 1) / (#item.colors - 1), color3(c)))
		end
		gradient.Color = ColorSequence.new(keys)
		turning[gradient] = true
		spin()
	elseif gradient then
		turning[gradient] = nil
		gradient:Destroy()
	end
end

-- The preview of an item for the shop: a big glyph for an emblem, a ringed disc for a frame.
function Looks.preview(parent: Instance, id: string, size: number): Frame
	local item = Catalog.get(id)
	local holder = Instance.new("Frame")
	holder.Size = UDim2.fromOffset(size, size)
	holder.BackgroundColor3 = Color3.fromRGB(58, 62, 74)
	holder.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = holder
	if item and item.slot == "capture" then
		-- a capture effect (stage 7v): its sign on a disc of its colours, pulsing like a burst
		local fx = item.fx or {}
		local colors = fx.colors or { { 150, 160, 180 } }
		holder.BackgroundColor3 = Color3.new(1, 1, 1)
		local keys = {}
		for i, c in colors do
			table.insert(keys, ColorSequenceKeypoint.new((i - 1) / math.max(1, #colors - 1), color3(c)))
		end
		if #keys == 1 then
			table.insert(keys, ColorSequenceKeypoint.new(1, keys[1].Value))
		end
		local gradient = Instance.new("UIGradient")
		gradient.Color = ColorSequence.new(keys)
		gradient.Rotation = 90
		gradient.Parent = holder
		local label: GuiObject? = Art.image(Art.item(id), {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromScale(0.7, 0.7),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
		if label then
			-- the picture shows the burst itself: a dark disc makes it stand out
			gradient.Enabled = false
			holder.BackgroundColor3 = Color3.fromRGB(34, 38, 52)
		else
			local glyph = Instance.new("TextLabel")
			glyph.BackgroundTransparency = 1
			glyph.AnchorPoint = Vector2.new(0.5, 0.5)
			glyph.Size = UDim2.fromScale(0.7, 0.7)
			glyph.Position = UDim2.fromScale(0.5, 0.5)
			glyph.TextScaled = true
			glyph.Font = Enum.Font.GothamBold
			glyph.TextColor3 = Color3.fromRGB(255, 255, 255)
			glyph.Text = item.glyph or ""
			glyph.Parent = holder
			label = glyph
		end
		local pulse = TweenService:Create(
			label :: GuiObject,
			TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Size = UDim2.fromScale(0.85, 0.85) }
		)
		pulse:Play()(label :: GuiObject).Destroying:Connect(function()
			pulse:Cancel()
		end)
	elseif item and item.slot == "emblem" and Art.has(Art.item(id)) then
		Art.image(Art.item(id), {
			Size = UDim2.fromScale(0.76, 0.76),
			Position = UDim2.fromScale(0.12, 0.12),
			Parent = holder,
		})
	elseif item and item.slot == "emblem" then
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(0.8, 0.8)
		label.Position = UDim2.fromScale(0.1, 0.1)
		label.TextScaled = true
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = Color3.fromRGB(250, 240, 210)
		label.Text = item.glyph or ""
		label.Parent = holder
	else
		holder.BackgroundColor3 = Color3.fromRGB(225, 180, 70)
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.TextScaled = true
		label.Font = Enum.Font.GothamBold
		label.TextColor3 = Color3.fromRGB(20, 20, 24)
		label.Text = "7"
		label.Parent = holder
		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0.22, 0)
		pad.PaddingBottom = UDim.new(0.22, 0)
		pad.Parent = holder
	end
	-- the ring keeps its width with the size the badge is shown at
	local stroke = Instance.new("UIStroke")
	stroke.Parent = holder
	if item and item.slot == "frame" then
		local apply = function()
			Looks.applyFrame(holder, id)
		end
		holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(apply)
		task.defer(apply)
	else
		stroke.Thickness = 2
		stroke.Transparency = 0.6
		stroke.Color = Color3.new(1, 1, 1)
	end
	return holder
end

return Looks
