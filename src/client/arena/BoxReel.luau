--!nonstrict
-- The box opening carousel (stage 9a). The box shakes and bursts, a strip of cards flies past
-- a golden marker, clicking card by card, slows down for a long breath and stops on the prize;
-- the prize card flashes in its rarity's colour, the light behind it turns, and the finds come
-- forward one by one (confetti for an epic, embers too for a legendary). The royal box spins two
-- strips, the second a moment later. A tap on "Skip" (or Space) brings the strip straight to its
-- end. What the box gives the server has decided already; the cards around it follow the box's
-- published odds (Shared/Reel).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Boxes = require(Shared:WaitForChild("Boxes"))
local Reel = require(Shared:WaitForChild("Reel"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Sfx = require(Common:WaitForChild("Sfx"))

local Looks = require(script.Parent.Looks)

local BoxReel = {}

local W, H = 1280, 720
local WINDOW_W, WINDOW_H = 1180, 200
local INTRO = 0.8 -- the box shakes and bursts
local REVEAL_DELAY = 0.7 -- from the last stop to the finds coming forward
local RAYS = 14

local BG = Color3.fromRGB(14, 15, 22)
local GOLD = Color3.fromRGB(255, 206, 96)

local BOX_ICON = { field = "📦", royal = "👑", event = "❄" }
local BOX_KEY = { field = "🗝", royal = "👑", event = "❄" }

local gui: ScreenGui? = nil
local show = nil -- the running show, or nil
local random = Random.new()

-- The odds of a box as one line ("Common 62% · Rare 28% · ...").
function BoxReel.oddsText(kind: string): string
	local parts = {}
	local box = Boxes.boxes[kind]
	for _, rarity in Boxes.rarityOrder do
		local permille = box and box.odds[rarity]
		if permille then
			local pct = permille / 10
			local shown = if pct == math.floor(pct) then tostring(math.floor(pct)) else tostring(pct)
			table.insert(parts, Looks.rarityText(rarity) .. " " .. shown .. "%")
		end
	end
	return table.concat(parts, " · ")
end

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		TextColor3 = Ui.colors.text,
		FontFace = Ui.fontBold,
		TextSize = 16,
		Text = "",
		Parent = parent,
	}
	for k, v in props do
		defaults[k] = v
	end
	return Ui.make("TextLabel", defaults) :: TextLabel
end

local function mix(a: Color3, b: Color3, t: number): Color3
	return a:Lerp(b, t)
end

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local g = Ui.screen("FB_BoxReel", 60, Players.LocalPlayer:WaitForChild("PlayerGui"))
	g.Enabled = false
	gui = g
	return g
end

-- One card of the strip: the item's picture, its name and a bar of its rarity colour.
local function makeCard(parent: Instance, card, index: number): (Frame, UIScale)
	local color = Looks.rarityColors[card.rarity] or Ui.colors.text
	local frame = Ui.make("Frame", {
		Name = "Card" .. index,
		Size = UDim2.fromOffset(Reel.CARD, WINDOW_H - 28),
		Position = UDim2.fromOffset((index - 1) * Reel.PITCH, 14),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Parent = parent,
	}, { Ui.corner(12) }) :: Frame
	Ui.make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(46, 50, 66)),
			ColorSequenceKeypoint.new(0.55, Color3.fromRGB(34, 37, 50)),
			ColorSequenceKeypoint.new(1, mix(Color3.fromRGB(30, 32, 44), color, 0.45)),
		}),
		Parent = frame,
	})
	Ui.make("UIStroke", { Color = color, Thickness = 1.5, Transparency = 0.35, Parent = frame })
	local scale = Ui.make("UIScale", { Parent = frame }) :: UIScale
	local preview = Looks.preview(frame, card.id, 84)
	preview.AnchorPoint = Vector2.new(0.5, 0)
	preview.Position = UDim2.new(0.5, 0, 0, 12)
	label(frame, {
		Name = "Name",
		Position = UDim2.new(0, 8, 0, 100),
		Size = UDim2.new(1, -16, 0, 38),
		Text = Looks.name(card.id),
		TextSize = 14,
		TextWrapped = true,
		TextTruncate = Enum.TextTruncate.AtEnd,
	})
	Ui.make("Frame", {
		Name = "Bar",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -20, 0, 5),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = frame,
	}, { Ui.corner(3) })
	return frame, scale
end

-- A strip under a window, with the marker over it. Returns the reel's state.
local function makeReel(zone: Frame, kind: string, pick, y: number, spin: number, eventId: string?, now: number?)
	local window = Ui.make("Frame", {
		Name = "Reel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(W / 2, y),
		Size = UDim2.fromOffset(WINDOW_W, WINDOW_H),
		BackgroundColor3 = BG,
		BackgroundTransparency = 0.05,
		ClipsDescendants = true,
		ZIndex = 3,
		Parent = zone,
	}, { Ui.corner(16) }) :: Frame
	local stroke = Ui.make("UIStroke", { Color = Color3.fromRGB(150, 116, 60), Thickness = 2, Parent = window })
	local strip = Ui.make("Frame", {
		Name = "Strip",
		Size = UDim2.fromOffset(Reel.LENGTH * Reel.PITCH, WINDOW_H),
		Position = UDim2.fromOffset(WINDOW_W / 2 - Reel.CARD / 2, 0),
		BackgroundTransparency = 1,
		Parent = window,
	}) :: Frame
	local cards = {}
	local list = Reel.strip(kind, pick, function(n)
		return random:NextInteger(1, n)
	end, eventId, now)
	for i, card in list do
		local frame, scale = makeCard(strip, card, i)
		cards[i] = { frame = frame, scale = scale }
	end
	-- the sides fade into the dark: the eye stays on the middle
	for side = 0, 1 do
		local fade = Ui.make("Frame", {
			Name = "Fade",
			AnchorPoint = Vector2.new(side, 0),
			Position = UDim2.fromScale(side, 0),
			Size = UDim2.new(0, 340, 1, 0),
			BackgroundColor3 = BG,
			BorderSizePixel = 0,
			ZIndex = 4,
			Parent = window,
		})
		Ui.make("UIGradient", {
			Rotation = if side == 0 then 0 else 180,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.5, 0.35),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = fade,
		})
	end
	-- the marker: a golden line with a diamond above and below the window
	local marker = Ui.make("Frame", {
		Name = "Marker",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(W / 2, y),
		Size = UDim2.fromOffset(4, WINDOW_H + 18),
		BackgroundColor3 = GOLD,
		BorderSizePixel = 0,
		ZIndex = 6,
		Parent = zone,
	}, { Ui.corner(2) }) :: Frame
	Ui.make("UIStroke", { Color = Color3.fromRGB(90, 56, 20), Thickness = 1, Transparency = 0.3, Parent = marker })
	local markerScale = Ui.make("UIScale", { Parent = marker }) :: UIScale
	for _, dy in { -1, 1 } do
		local diamond = Ui.make("Frame", {
			Name = "Tip",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, if dy < 0 then 0 else 1, 0),
			Size = UDim2.fromOffset(18, 18),
			Rotation = 45,
			BackgroundColor3 = GOLD,
			BorderSizePixel = 0,
			ZIndex = 6,
			Parent = marker,
		}, { Ui.corner(3) })
		Ui.make("UIStroke", { Color = Color3.fromRGB(90, 56, 20), Thickness = 1.5, Parent = diamond })
	end
	return {
		window = window,
		stroke = stroke,
		strip = strip,
		cards = cards,
		marker = marker,
		markerScale = markerScale,
		pick = pick,
		spin = spin,
		landing = Reel.landing(function(n)
			return random:NextInteger(1, n)
		end),
		skip = 0,
		lastCard = 1,
		landed = false,
		y = y,
	}
end

-- The light behind the prize: long soft spokes slowly turning.
local function makeRays(zone: Frame, y: number)
	local holder = Ui.make("Frame", {
		Name = "Rays",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(W / 2, y),
		Size = UDim2.fromOffset(0, 0),
		BackgroundTransparency = 1,
		ZIndex = 1,
		Parent = zone,
	}) :: Frame
	local bars = {}
	for i = 1, RAYS do
		local bar = Ui.make("Frame", {
			Name = "Ray",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(1500, if i % 2 == 0 then 46 else 26),
			BackgroundColor3 = GOLD,
			BackgroundTransparency = 0.9,
			BorderSizePixel = 0,
			ZIndex = 1,
			Parent = holder,
		})
		Ui.make("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = bar,
		})
		table.insert(bars, bar)
	end
	local glow = Ui.make("Frame", {
		Name = "Glow",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(560, 560),
		BackgroundColor3 = GOLD,
		BackgroundTransparency = 0.93,
		BorderSizePixel = 0,
		ZIndex = 1,
		Parent = holder,
	}, { Ui.corner(280) })
	return { holder = holder, bars = bars, glow = glow, level = 0.9, target = 0.9 }
end

local function tintRays(rays, color: Color3, level: number)
	rays.target = level
	for _, bar in rays.bars do
		bar.BackgroundColor3 = color
	end
	rays.glow.BackgroundColor3 = color
end

local function close()
	local s = show
	if not s then
		return
	end
	show = nil
	if s.conn then
		s.conn:Disconnect()
	end
	if s.keys then
		s.keys:Disconnect()
	end
	if s.root then
		s.root:Destroy()
	end
	if gui then
		gui.Enabled = false
	end
	Sfx.play("close")
	if s.onClose then
		s.onClose()
	end
end

-- Brings every reel still spinning to the end of its spin.
local function skip(s)
	if s.phase ~= "spin" and s.phase ~= "intro" then
		return
	end
	if s.phase == "intro" then
		s.time = INTRO
	end
	local t = s.time - INTRO
	for _, reel in s.reels do
		if not reel.landed then
			reel.skip = math.max(reel.skip, reel.spin - 0.12 - t)
		end
	end
	if s.skipButton then
		s.skipButton.Visible = false
	end
end

-- One find, large: picture, name, rarity, new or a repeat (shards).
local function findCard(parent: Instance, pick, x: number, delay: number)
	local color = Looks.rarityColors[pick.rarity] or Ui.colors.text
	local card = Ui.make("Frame", {
		Name = "Find",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(x, 350),
		Size = UDim2.fromOffset(270, 330),
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 12,
		Parent = parent,
	}, { Ui.corner(18) }) :: Frame
	Ui.make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, mix(Color3.fromRGB(40, 42, 58), color, 0.38)),
			ColorSequenceKeypoint.new(0.6, Color3.fromRGB(30, 32, 44)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(22, 24, 34)),
		}),
		Parent = card,
	})
	Ui.make("UIStroke", { Color = color, Thickness = 3, Parent = card })
	local preview = Looks.preview(card, pick.id, 140)
	preview.AnchorPoint = Vector2.new(0.5, 0)
	preview.Position = UDim2.new(0.5, 0, 0, 26)
	preview.ZIndex = 13
	label(card, {
		Name = "Name",
		Position = UDim2.new(0, 14, 0, 182),
		Size = UDim2.new(1, -28, 0, 56),
		Text = Looks.name(pick.id),
		TextSize = 24,
		TextWrapped = true,
		FontFace = Ui.fontTitle,
		ZIndex = 13,
	})
	label(card, {
		Name = "Rarity",
		Position = UDim2.new(0, 14, 0, 240),
		Size = UDim2.new(1, -28, 0, 24),
		Text = Looks.rarityText(pick.rarity),
		TextSize = 19,
		TextColor3 = color,
		ZIndex = 13,
	})
	local status = label(card, {
		Name = "Status",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 276),
		Size = UDim2.fromOffset(200, 32),
		Text = if pick.repeated then Lang.t("box.repeat", pick.shards or 0) else Lang.t("box.new"),
		TextSize = 17,
		TextColor3 = if pick.repeated then Ui.colors.textDim else Color3.fromRGB(20, 40, 18),
		BackgroundTransparency = if pick.repeated then 1 else 0,
		BackgroundColor3 = Ui.colors.good,
		ZIndex = 13,
	})
	if not pick.repeated then
		Ui.corner(16).Parent = status
	end
	if pick.rarity == "epic" or pick.rarity == "legendary" then
		Anim.shine(card, if pick.rarity == "legendary" then 1.4 else 2.4, 18)
	end
	card.Visible = false
	task.delay(delay, function()
		if card.Parent then
			card.Visible = true
			Anim.popIn(card, 0, 0.4)
			Sfx.play(Reel.prizeSound[pick.rarity] or "pop")
		end
	end)
	return card
end

local function reveal(s)
	s.phase = "reveal"
	local best = Reel.best(s.opened.picks or {})
	local color = Looks.rarityColors[best] or GOLD
	if s.skipButton then
		s.skipButton.Visible = false
	end
	-- the strips step back, the finds come forward
	local scrim = Ui.make("Frame", {
		Name = "Scrim",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(6, 6, 10),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 10,
		Parent = s.zone,
	})
	Anim.tween(scrim, 0.35, { BackgroundTransparency = 0.12 })
	for _, name in { "BoxTitle", "Odds" } do
		local head = s.zone:FindFirstChild(name)
		if head then
			head.Visible = false
		end
	end
	s.rays.holder.Position = UDim2.fromOffset(W / 2, 350)
	s.rays.holder.ZIndex = 11
	for _, bar in s.rays.bars do
		bar.ZIndex = 11
	end
	s.rays.glow.ZIndex = 11
	s.rays.holder.Parent = s.zone
	tintRays(s.rays, color, if best == "legendary" then 0.55 elseif best == "epic" then 0.68 else 0.8)
	local title = label(s.zone, {
		Name = "FindTitle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(W / 2, 92),
		Size = UDim2.fromOffset(900, 64),
		Text = Lang.t("reel.title." .. best),
		TextSize = if best == "legendary" then 56 else 46,
		FontFace = Ui.fontTitle,
		TextColor3 = color,
		ZIndex = 14,
	})
	Ui.outline(title, Color3.fromRGB(20, 12, 6), 3)
	Anim.popIn(title, 0, 0.5)
	local picks = s.opened.picks or {}
	local span = 310
	for i, pick in picks do
		local x = W / 2 + (i - (#picks + 1) / 2) * span
		findCard(s.zone, pick, x, 0.15 + (i - 1) * 0.35)
	end
	-- shards and the guarantee, under the finds
	local lines = {}
	if (s.opened.shards or 0) > 0 then
		table.insert(lines, Lang.t("reel.shards", s.opened.shards))
	end
	if (s.opened.untilPity or 0) > 0 then
		table.insert(lines, Lang.t("box.pity", s.opened.untilPity))
	end
	label(s.zone, {
		Name = "Info",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(W / 2, 530),
		Size = UDim2.fromOffset(900, 24),
		Text = table.concat(lines, "   ·   "),
		TextSize = 17,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 14,
	})
	-- take it, or open another
	local keysLeft = s.keysLeft or 0
	local again = s.again ~= nil and keysLeft > 0
	local take = Ui.kitButton("gold", {
		Name = "Take",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(if again then W / 2 - 150 else W / 2, 572),
		Size = UDim2.fromOffset(270, 64),
		Text = Lang.t("reel.take"),
		TextSize = 24,
		ZIndex = 14,
		Parent = s.zone,
	})
	take.Activated:Connect(close)
	Anim.popIn(take, 0.5 + #picks * 0.3, 0.6)
	if again then
		local more = Ui.kitButton("wood", {
			Name = "Again",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromOffset(W / 2 + 150, 572),
			Size = UDim2.fromOffset(270, 64),
			Text = Lang.t("reel.again", (BOX_KEY[s.kind] or "🗝") .. " " .. keysLeft),
			TextSize = 20,
			ZIndex = 14,
			Parent = s.zone,
		})
		more.Activated:Connect(function()
			local fn = s.again
			s.onClose = nil
			close()
			fn()
		end)
		Anim.popIn(more, 0.6 + #picks * 0.3, 0.6)
	end
	if best == "epic" or best == "legendary" then
		Anim.confetti(s.zone, if best == "legendary" then 3.2 else 2, if best == "legendary" then 120 else 70)
	end
	if best == "legendary" then
		Anim.embers(s.zone, function()
			return show == s
		end, 40)
	end
end

local function land(s, reel)
	reel.landed = true
	local prize = reel.cards[Reel.STOP]
	local color = Looks.rarityColors[reel.pick.rarity] or GOLD
	reel.stroke.Color = color
	reel.stroke.Thickness = 3
	-- the prize card flashes white and keeps a glow of its colour
	local flash = Ui.make("Frame", {
		Name = "Flash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = prize.frame,
	}, { Ui.corner(12) })
	Anim.tween(flash, 0.5, { BackgroundTransparency = 1 })
	local ring = Ui.make("UIStroke", { Color = color, Thickness = 4, Parent = prize.frame })
	ring.Name = "Won"
	Anim.bump(prize.frame, 0.16)
	Anim.bump(reel.marker, 0.25)
	tintRays(s.rays, color, 0.8)
	Sfx.play(if reel.pick.rarity == "legendary" or reel.pick.rarity == "epic" then "rankUp" else "place")
end

local function step(s, dt: number)
	s.time += dt
	local t = s.time
	-- the box: shakes harder and harder, then bursts
	if s.phase == "intro" then
		local u = math.clamp(t / INTRO, 0, 1)
		s.chest.Rotation = math.sin(t * 46) * 10 * u
		s.chestScale.Scale = 1 + 0.25 * u
		if t >= INTRO then
			s.phase = "spin"
			s.chest.Visible = false
			Sfx.play("pop")
			local burst = Ui.make("Frame", {
				Name = "Burst",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(W / 2, s.centerY),
				Size = UDim2.fromOffset(160, 160),
				BackgroundColor3 = Color3.new(1, 1, 1),
				BackgroundTransparency = 0.2,
				ZIndex = 9,
				Parent = s.zone,
			}, { Ui.corner(80) })
			Anim.tween(burst, 0.45, { Size = UDim2.fromOffset(900, 900), BackgroundTransparency = 1 })
			task.delay(0.5, function()
				burst:Destroy()
			end)
			for _, reel in s.reels do
				reel.window.Visible = true
				reel.marker.Visible = true
				Anim.popIn(reel.window, 0, 0.85)
			end
			s.skipButton.Visible = true
		end
	end
	-- the light turns
	local rays = s.rays
	rays.level += (rays.target - rays.level) * math.min(1, dt * 4)
	for i, bar in rays.bars do
		bar.Rotation = (i - 1) * (180 / #rays.bars) + t * 9
		bar.BackgroundTransparency = rays.level
	end
	rays.glow.BackgroundTransparency = math.min(0.97, 0.45 + rays.level * 0.55)
	if s.phase == "intro" then
		return
	end
	local rt = t - INTRO
	local allLanded = true
	for _, reel in s.reels do
		local rtime = rt + reel.skip
		local offset = Reel.offsetAt(rtime, reel.landing, reel.spin)
		reel.strip.Position = UDim2.fromOffset(WINDOW_W / 2 - Reel.CARD / 2 - offset, 0)
		-- the card under the marker swells a little
		local under = Reel.cardAt(offset)
		for i = math.max(1, under - 4), math.min(#reel.cards, under + 4) do
			local dx = math.abs((i - 1) * Reel.PITCH - offset)
			local k = 1 + 0.07 * math.max(0, 1 - dx / Reel.PITCH)
			local scale = reel.cards[i].scale
			if math.abs(scale.Scale - k) > 0.002 then
				scale.Scale = k
			end
		end
		if under ~= reel.lastCard then
			reel.lastCard = under
			if not reel.landed then
				Sfx.play("reelTick")
				reel.markerScale.Scale = 1.12
			end
		end
		reel.markerScale.Scale += (1 - reel.markerScale.Scale) * math.min(1, dt * 14)
		if not reel.landed and Reel.done(rtime, reel.spin) then
			land(s, reel)
		end
		allLanded = allLanded and reel.landed
	end
	if s.phase == "spin" and allLanded then
		s.phase = "landed"
		s.landedAt = t
		if s.skipButton then
			s.skipButton.Visible = false
		end
	elseif s.phase == "landed" and t - s.landedAt >= REVEAL_DELAY then
		reveal(s)
	end
end

-- Plays the opening of `opened` (Profile.openBox's result: kind, picks, shards, untilPity).
-- opts: eventId and now (the event box's items), keysLeft (keys of this box after it),
-- again (opens another), onClose.
function BoxReel.play(opened, opts)
	opts = opts or {}
	close()
	local g = ensureGui()
	local root = Ui.make("Frame", {
		Name = "Root",
		Position = UDim2.fromOffset(0, -80),
		Size = UDim2.new(1, 0, 1, 80),
		BackgroundTransparency = 1,
		Parent = g,
	}) :: Frame
	-- the dark hall: a deep shade with a lighter middle
	local shade = Ui.make("TextButton", {
		Name = "Shade",
		BackgroundColor3 = Color3.fromRGB(8, 8, 12),
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Parent = root,
	})
	Ui.fill(shade :: TextButton, g) -- stage 9g: to the screen's edges, past the safe area
	Ui.make("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.5, 0.04),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Parent = shade,
	})
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 40),
		Size = UDim2.fromOffset(W, H),
		BackgroundTransparency = 1,
		Parent = root,
	}) :: Frame
	local zoneOf = Ui.fitCanvas(g, canvas, W, H)
	local zone = zoneOf(0.5, 0.5, "Show")
	local kind = tostring(opened.kind or "field")
	local picks = opened.picks or {}
	local count = math.max(1, #picks)
	local centerY = 360
	-- the title: which box, and its odds
	label(zone, {
		Name = "BoxTitle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(W / 2, 36),
		Size = UDim2.fromOffset(900, 46),
		Text = Lang.t("box.opened." .. kind),
		TextSize = 36,
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
		ZIndex = 3,
	})
	label(zone, {
		Name = "Odds",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(W / 2, 84),
		Size = UDim2.fromOffset(1000, 22),
		Text = Lang.t("reel.odds", BoxReel.oddsText(kind)),
		TextSize = 15,
		FontFace = Ui.font,
		TextColor3 = Ui.colors.textDim,
		ZIndex = 3,
	})
	local rays = makeRays(zone, centerY)
	-- the box itself, shaking before it bursts
	local chest = Art.image("icon_chest", {
		Name = "Chest",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(W / 2, centerY),
		Size = UDim2.fromOffset(190, 165),
		BackgroundTransparency = 1,
		ZIndex = 8,
		Parent = zone,
	})
	if not chest then
		chest = label(zone, {
			Name = "Chest",
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(W / 2, centerY),
			Size = UDim2.fromOffset(190, 165),
			Text = BOX_ICON[kind] or "📦",
			TextSize = 120,
			ZIndex = 8,
		})
	end
	local chestScale = Ui.make("UIScale", { Parent = chest }) :: UIScale
	-- the reels (one per item: the royal box has two), stopping one after another
	local reels = {}
	local gap = WINDOW_H + 52 -- room for both markers' diamonds between two reels
	for i = 1, count do
		local pick = picks[i] or { id = "", rarity = "common" }
		local y = centerY + (i - (count + 1) / 2) * gap
		local reel = makeReel(zone, kind, pick, y, Reel.SPIN + (i - 1) * Reel.STAGGER, opts.eventId, opts.now)
		reel.window.Visible = false
		reel.marker.Visible = false
		table.insert(reels, reel)
	end
	local skipButton = Ui.kitButton("wood", {
		Name = "Skip",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(W / 2, centerY + count * gap / 2 + 28),
		Size = UDim2.fromOffset(200, 48),
		Text = Lang.t("reel.skip"),
		TextSize = 18,
		Visible = false,
		ZIndex = 8,
		Parent = zone,
	})
	local s = {
		opened = opened,
		kind = kind,
		root = root,
		zone = zone,
		rays = rays,
		chest = chest,
		chestScale = chestScale,
		reels = reels,
		skipButton = skipButton,
		centerY = centerY,
		time = 0,
		phase = "intro",
		keysLeft = opts.keysLeft,
		again = opts.again,
		onClose = opts.onClose,
	}
	skipButton.Activated:Connect(function()
		skip(s)
	end)
	shade.Activated:Connect(function()
		if s.phase == "reveal" then
			return -- the finds close with their own buttons
		end
		skip(s)
	end)
	s.keys = UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return then
			if s.phase == "reveal" then
				close()
			else
				skip(s)
			end
		elseif input.KeyCode == Enum.KeyCode.Escape and s.phase == "reveal" then
			close()
		end
	end)
	show = s
	g.Enabled = true
	Sfx.play("open")
	s.conn = RunService.RenderStepped:Connect(function(dt)
		if show == s then
			step(s, math.min(dt, 0.1))
		end
	end)
	return s
end

function BoxReel.isOpen(): boolean
	return show ~= nil
end

function BoxReel.close()
	close()
end

-- For the preview tool and tests: moves the running show on by `seconds`.
function BoxReel.advance(seconds: number)
	local s = show
	while s and show == s and seconds > 0 do
		local dt = math.min(seconds, 1 / 60)
		seconds -= dt
		step(s, dt)
	end
end

return BoxReel
