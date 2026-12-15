--!nonstrict
-- How the cosmetics of Shared/Catalog look on screen (GDD section 9): the emblem glyph, the
-- frame ring around a level badge (a colour, or a slowly turning gradient for legendary frames),
-- the item names and the rarity colours. Used by the shop, the profile strip, the rating tab and
-- the scoreboard; the Town Hall banners draw the emblem glyph themselves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared:WaitForChild("Catalog"))
local ArtConfig = require(Shared:WaitForChild("ArtConfig"))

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

-- Living frames (stage 8l) ------------------------------------------------------------------------
-- The ring of a portrait as the shop sells it, drawn with round frames so it keeps its look at
-- any scale: a metal or coloured band under the face (its gradient turns), a glint running
-- over it, and with the rarity a pulsing glow, a gem on top and sparks circling the face.
--   free      — the gold ring of the interface (Page.portrait's PlainRing), still;
--   common    — a metal band with a slow glint;
--   rare      — the band turns slowly, the glint is quicker, a faint glow;
--   epic      — colours flow round, the glow breathes, a gem and two sparks;
--   legendary — faster, a stronger glow, four sparks and a shimmering gem.
-- `holder` is the portrait's square; its face must sit two ZIndex steps above it.

local TIERS = { free = 0, common = 1, rare = 2, epic = 3, legendary = 4 }
local TIER_SPIN = { 0, 6, 24, 50, 90 } -- degrees a second, by tier + 1
local GLINT_EVERY = { 0, 4.5, 3.2, 2.6, 2 }

type RingState = {
	holder: GuiObject,
	tier: number,
	band: UIGradient,
	glint: UIGradient?,
	glows: { Frame },
	sparks: { Frame },
	gem: Frame?,
	phase: number,
}
local rings: { [GuiObject]: RingState } = {}
local ringLoop: RBXScriptConnection? = nil

local function mix(a: Color3, b: Color3, t: number): Color3
	return a:Lerp(b, t)
end

-- The colours of the band: a metal shading of one colour, or the item's own colours round.
local function bandColors(item): ColorSequence
	local white, black = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
	if item.colors and #item.colors > 1 then
		local keys = {}
		local n = #item.colors
		for i = 1, n + 1 do
			local c = color3(item.colors[((i - 1) % n) + 1])
			table.insert(keys, ColorSequenceKeypoint.new((i - 1) / n, c))
		end
		return ColorSequence.new(keys)
	end
	local base = if item.color then color3(item.color) else Color3.fromRGB(245, 200, 70)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, mix(base, white, 0.6)),
		ColorSequenceKeypoint.new(0.3, base),
		ColorSequenceKeypoint.new(0.55, mix(base, black, 0.5)),
		ColorSequenceKeypoint.new(0.8, base),
		ColorSequenceKeypoint.new(1, mix(base, white, 0.6)),
	})
end

-- The colour of the glow and the gem: the brightest of the item's colours.
local function accent(item): Color3
	if item.colors then
		local best, bestV = Color3.new(1, 1, 1), -1
		for _, c in item.colors do
			local col = color3(c)
			local _, sat, v = col:ToHSV()
			if v + sat > bestV then
				best, bestV = col, v + sat
			end
		end
		return best
	end
	return if item.color then color3(item.color) else Color3.new(1, 1, 1)
end

local function disc(
	parent: Instance,
	scale: number,
	color: Color3,
	transparency: number,
	z: number,
	name: string
): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromScale(scale, scale)
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = f
	f.Parent = parent
	return f
end

local function diamond(parent: Instance, scale: number, color: Color3, z: number, name: string): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Size = UDim2.fromScale(scale, scale)
	f.Rotation = 45
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = z
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.18, 0)
	corner.Parent = f
	f.Parent = parent
	return f
end

local function animateRing(state: RingState, now: number)
	local tier = state.tier
	state.band.Rotation = (now * TIER_SPIN[tier + 1] + state.phase * 360) % 360
	local glint = state.glint
	if glint then
		-- the bright band crosses the ring in 0.8 s, then rests until the next glint
		local every = GLINT_EVERY[tier + 1]
		local t = ((now + state.phase * every) % every) / 0.8
		glint.Offset = Vector2.new(if t <= 1 then -1.2 + 2.4 * t else 2, 0)
	end
	local breath = 0.5 + 0.5 * math.sin(now * (if tier >= 4 then 3.2 else 2.2) + state.phase * 6)
	for i, glow in state.glows do
		local rest = ({ 0.55, 0.74, 0.88 })[i] or 0.9
		glow.BackgroundTransparency = math.clamp(rest - breath * (if tier >= 4 then 0.22 else 0.14), 0, 1)
	end
	local count = #state.sparks
	for i, spark in state.sparks do
		local angle = math.rad((now * (if tier >= 4 then 70 else 45)) + (i - 1) * 360 / count + state.phase * 360)
		spark.Position = UDim2.fromScale(0.5 + 0.47 * math.cos(angle), 0.5 + 0.47 * math.sin(angle))
		local twinkle = 0.5 + 0.5 * math.sin(now * 7 + i * 1.7)
		spark.Size = UDim2.fromScale(0.05 + 0.05 * twinkle, 0.05 + 0.05 * twinkle)
		spark.BackgroundTransparency = 0.35 - 0.35 * twinkle
		spark.Rotation = 45 + now * 120
	end
	local gem = state.gem
	if gem then
		local shimmer = 0.5 + 0.5 * math.sin(now * 4 + state.phase * 5)
		local stroke = gem:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Transparency = 0.6 - 0.6 * shimmer
		end
	end
end

local function startRingLoop()
	if ringLoop then
		return
	end
	ringLoop = RunService.RenderStepped:Connect(function()
		local now = os.clock()
		for holder, state in rings do
			if not holder.Parent then
				rings[holder] = nil -- taken out (or destroyed)
			elseif holder.Visible then
				animateRing(state, now)
			end
		end
	end)
end

-- Puts (or changes) the living ring of the frame item `frameId` around a portrait.
function Looks.ring(holder: GuiObject, frameId: string?)
	local item = Catalog.get(frameId) or Catalog.get(Catalog.defaults.frame)
	local id = if item then item.id else ""
	if holder:GetAttribute("RingFrame") == id then
		return
	end
	holder:SetAttribute("RingFrame", id)
	for _, name in { "RingBack", "RingFront" } do
		local old = holder:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end
	rings[holder] = nil
	local tier = if item then TIERS[item.rarity] or 1 else 0
	local plain = holder:FindFirstChild("PlainRing") :: GuiObject?
	if plain then
		plain.Visible = tier == 0
	end
	-- a shop frame is a thicker band: the face steps in a little
	local face = holder:FindFirstChild("Face") :: GuiObject?
	if face then
		local faceSize = if tier == 0 then (face:GetAttribute("PlainSize") or face.Size.X.Scale) else 0.8
		if face:GetAttribute("PlainSize") == nil then
			face:SetAttribute("PlainSize", face.Size.X.Scale)
		end
		face.Size = UDim2.fromScale(faceSize, faceSize)
	end
	if tier == 0 or not item then
		return
	end
	local z = holder.ZIndex
	local back = Instance.new("Frame")
	back.Name = "RingBack"
	back.BackgroundTransparency = 1
	back.Size = UDim2.fromScale(1, 1)
	back.ZIndex = z
	back.Parent = holder
	local glowColor = accent(item)
	local glows = {}
	if tier >= 2 then
		local sizes = if tier >= 3 then { 1.1, 1.2, 1.32 } else { 1.1 }
		for i = #sizes, 1, -1 do
			glows[i] = disc(back, sizes[i], glowColor, 0.8, z, "Glow")
		end
	end
	disc(back, 1.03, Color3.fromRGB(38, 24, 12), 0, z, "Edge")
	local band = Instance.new("UIGradient")
	band.Color = bandColors(item)
	band.Parent = disc(back, 0.99, Color3.new(1, 1, 1), 0, z, "Band")
	local glint: UIGradient? = nil
	local shine = disc(back, 0.99, Color3.new(1, 1, 1), 0, z, "Glint")
	local g = Instance.new("UIGradient")
	g.Rotation = 35
	g.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.42, 1),
		NumberSequenceKeypoint.new(0.5, if tier >= 3 then 0.15 else 0.35),
		NumberSequenceKeypoint.new(0.58, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	g.Offset = Vector2.new(2, 0)
	g.Parent = shine
	glint = g
	disc(back, 0.83, Color3.fromRGB(38, 24, 12), 0, z, "Rim")
	local front = Instance.new("Frame")
	front.Name = "RingFront"
	front.BackgroundTransparency = 1
	front.Size = UDim2.fromScale(1, 1)
	front.ZIndex = z + 4
	front.Parent = holder
	local gem: Frame? = nil
	local sparks = {}
	if tier >= 3 then
		local setting = diamond(front, 0.2, Color3.fromRGB(70, 44, 20), z + 4, "GemSetting")
		setting.Position = UDim2.fromScale(0.5, 0.035)
		local stone = diamond(front, 0.13, glowColor, z + 4, "Gem")
		stone.Position = UDim2.fromScale(0.5, 0.035)
		local light = Instance.new("UIGradient")
		light.Rotation = -45
		light.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 150))
		light.Parent = stone
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.new(1, 1, 1)
		stroke.Thickness = 2
		stroke.Parent = stone
		gem = stone
		for i = 1, (if tier >= 4 then 4 else 2) do
			sparks[i] = diamond(front, 0.07, Color3.fromRGB(255, 250, 225), z + 4, "Spark")
		end
	end
	local state: RingState = {
		holder = holder,
		tier = tier,
		band = band,
		glint = glint,
		glows = glows,
		sparks = sparks,
		gem = gem,
		phase = math.random(),
	}
	rings[holder] = state
	animateRing(state, os.clock())
	startRingLoop()
end

-- The local player's head picture, fetched once for every frame preview.
local headshotUrl: string? = nil
local headshotTried = false
local headshotBusy = false
local function headshot(): string?
	while headshotBusy do
		task.wait() -- another preview is fetching it
	end
	if not headshotTried then
		headshotTried = true
		headshotBusy = true
		local player = Players.LocalPlayer
		if player then
			local ok, url = pcall(function()
				return Players:GetUserThumbnailAsync(
					player.UserId,
					Enum.ThumbnailType.HeadShot,
					Enum.ThumbnailSize.Size150x150
				)
			end)
			if ok then
				headshotUrl = url
			end
		end
		headshotBusy = false
	end
	return headshotUrl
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
		pulse:Play()
		-- stage 8k: written on one line, the next statement was read as a call of what Play() returns
		-- and threw "attempt to call a nil value", so capture previews never built
		local pulsing = label :: GuiObject
		pulsing.Destroying:Connect(function()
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
	elseif item and item.slot == "army" then
		-- a faction set (stage 8t): the general from the set's key art, cropped square around
		-- the hero part (it fell through to the frame branch and showed the player's face)
		local art = ArtConfig.factions[id]
		if art then
			local hero = (art :: any).hero or { 0, 0, art.w, art.h }
			local side = math.min(art.h, math.max(hero[4], 260))
			local x = math.clamp(hero[1] + hero[3] / 2 - side / 2, 0, art.w - side)
			local y = math.clamp(hero[2] + hero[4] / 2 - side / 2, 0, art.h - side)
			local image = Instance.new("ImageLabel")
			image.Name = "Art"
			image.BackgroundTransparency = 1
			image.Size = UDim2.fromScale(1, 1)
			image.Image = "rbxassetid://" .. art.image
			image.ImageRectOffset = Vector2.new(x, y)
			image.ImageRectSize = Vector2.new(side, side)
			image.ScaleType = Enum.ScaleType.Crop
			local round = Instance.new("UICorner")
			round.CornerRadius = UDim.new(0.5, 0)
			round.Parent = image
			image.Parent = holder
		else
			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.Size = UDim2.fromScale(0.8, 0.8)
			label.Position = UDim2.fromScale(0.1, 0.1)
			label.TextScaled = true
			label.Font = Enum.Font.GothamBold
			label.TextColor3 = Color3.fromRGB(250, 240, 210)
			label.Text = item.glyph or ""
			label.Parent = holder
		end
	else
		-- a frame (stage 8j): the player's own face in the ring, as on the profile badge (it
		-- was a gold disc with a "7" on it)
		-- stage 8l: the same living ring as on the profile card
		holder.BackgroundTransparency = 1
		local face = Instance.new("ImageLabel")
		face.Name = "Face"
		face.BackgroundColor3 = Color3.fromRGB(34, 38, 52)
		face.AnchorPoint = Vector2.new(0.5, 0.5)
		face.Size = UDim2.fromScale(0.86, 0.86)
		face.Position = UDim2.fromScale(0.5, 0.5)
		face.ZIndex = holder.ZIndex + 2
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(0.5, 0)
		round.Parent = face
		face.Parent = holder
		task.spawn(function()
			local url = headshot()
			if url and face.Parent then
				face.Image = url
			end
		end)
	end
	if item and item.slot == "frame" then
		if (TIERS[item.rarity] or 1) == 0 then
			-- the plain frame: the thin ring every badge has
			local stroke = Instance.new("UIStroke")
			stroke.Thickness = 2
			stroke.Color = Color3.fromRGB(245, 215, 140)
			stroke.Parent = holder
		end
		Looks.ring(holder, id)
	else
		local stroke = Instance.new("UIStroke")
		stroke.Parent = holder
		stroke.Thickness = 2
		stroke.Transparency = 0.6
		stroke.Color = Color3.new(1, 1, 1)
	end
	return holder
end

return Looks
