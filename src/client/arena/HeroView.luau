--!nonstrict
-- Heroes are the players' own avatars; bots' heroes (and the hero of a player who left) are
-- knights drawn from blocks. This view puts a health bar over each hero's head with what it
-- is doing (a smart hero's task icon, 🎮 for a hero its player drives),
-- swings the avatar's sword arm on every blow (on top of the walk: the hero fights on the
-- move), draws the slash, pops up the damage of your own hero's blows (a heavy third blow
-- in gold), and turns a fallen hero into a pale ghost until it rises again at home.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))
local Armies = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Armies"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local WorkerView = require(script.Parent.WorkerView)
local BuildingView = require(script.Parent.BuildingView)
local CampView = require(script.Parent.CampView)
local GroundHeight = require(script.Parent.GroundHeight)
local FactionModels = require(script.Parent.FactionModels)

local HeroView = {}

type Bar = {
	billboard: BillboardGui,
	fill: Frame,
	label: TextLabel,
	character: Model?,
	ghost: boolean,
}

local bars: { [number]: Bar } = {} -- hero id -> overhead bar
local npcs: { [number]: any } = {} -- hero id -> drawn knight (heroes without an avatar)
local slashes: { { part: BasePart, t: number, origin: Vector3, dir: Vector3, heavy: boolean } } = {}
local folder: Folder? = nil
local swings: { [number]: { start: number, heavy: boolean } } = {} -- hero id -> current swing
local SWING = 0.34 -- seconds of a blow
local HEAVY_SWING = 0.5
local popups = {} -- damage numbers (pooled billboards)
local npcParts: { BasePart } = {}
local npcFrames: { CFrame } = {}
-- What a smart hero is doing, over its head.
local TASK_ICON = {
	Army = "🚩",
	Defend = "🛡",
	Fight = "⚔",
	Heal = "❤",
	Beacon = "🏳",
	Guard = "🏰",
}
local popupPool = {}

local function characterOf(seat): Model?
	local player = if seat.userId then Players:GetPlayerByUserId(seat.userId) else nil
	if not player and seat.seatId == MatchStore.mySeat() then
		player = Players.LocalPlayer
	end
	return player and player.Character
end

local function heroById(id: number?)
	local state = MatchStore.state
	if not id or not state then
		return nil, nil
	end
	for _, seat in state.seats do
		if seat.hero and seat.hero.id == id then
			return seat.hero, seat
		end
	end
	return nil, nil
end

-- World position of a hero (the avatar if it is around, else the last known point).
function HeroView.position(id: number?): Vector3?
	local hero, seat = heroById(id)
	if not hero then
		return nil
	end
	local npc = npcs[hero.id]
	if npc then
		return npc.root.Position
	end
	local character = characterOf(seat)
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position
	end
	return Vector3.new(hero.x, 3, hero.z)
end

function HeroView.isHero(id: number?): boolean
	return heroById(id) ~= nil
end

local function newBar(): Bar
	local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
		Name = "FB_HeroBar",
		Size = UDim2.fromOffset(84, 26),
		StudsOffset = Vector3.new(0, 3.2, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 220,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})) :: BillboardGui
	local label = Ui.label({
		Size = UDim2.new(1, 0, 0, 14),
		FontFace = Ui.fontBold,
		TextSize = 12,
		TextStrokeTransparency = 0.4,
		Parent = billboard,
	})
	local back = Ui.make("Frame", {
		Position = UDim2.fromOffset(6, 16),
		Size = UDim2.new(1, -12, 0, 7),
		BackgroundColor3 = Color3.fromRGB(30, 30, 30),
		BorderSizePixel = 0,
		Parent = billboard,
	})
	Ui.corner(3).Parent = back
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BorderSizePixel = 0,
		Parent = back,
	}) :: Frame
	Ui.corner(3).Parent = fill
	return { billboard = billboard, fill = fill, label = label, character = nil, ghost = false }
end

local function setGhost(character: Model?, ghost: boolean)
	if not character then
		return
	end
	for _, part in character:GetDescendants() do
		if part:IsA("BasePart") then
			part.LocalTransparencyModifier = if ghost then 0.65 else 0
		end
	end
end

-- The sword arm (and for a heavy blow the waist) on top of the walk animation: wind up,
-- cut down across, recover. Works for R15 and R6 avatars; missing joints are skipped.
local function swingJoints(character: Model)
	local arm = character:FindFirstChild("RightUpperArm")
	local torso = character:FindFirstChild("UpperTorso")
	if arm then
		return arm:FindFirstChild("RightShoulder"), torso and torso:FindFirstChild("Waist"), false
	end
	local r6 = character:FindFirstChild("Torso")
	return r6 and r6:FindFirstChild("Right Shoulder"), nil, true
end

local function swingPose(t: number, heavy: boolean): (number, number)
	-- returns (arm raise in radians, waist twist)
	local lift = if heavy then 2.7 else 2.2
	local cut = if heavy then -0.7 else -0.4
	local raise
	if t < 0.35 then
		local k = t / 0.35
		raise = lift * (1 - (1 - k) * (1 - k))
	elseif t < 0.7 then
		local k = (t - 0.35) / 0.35
		raise = lift + (cut - lift) * (k * k)
	else
		local k = (t - 0.7) / 0.3
		raise = cut * (1 - k)
	end
	local twist = 0
	if heavy then
		twist = if t < 0.35
			then 0.6 * (t / 0.35)
			elseif t < 0.7 then 0.6 - 1.2 * ((t - 0.35) / 0.35)
			else -0.6 * (1 - (t - 0.7) / 0.3)
	end
	return raise, twist
end

local function applySwing(character: Model?, swing, now: number): boolean
	if not character then
		return false
	end
	local t = (now - swing.start) / (if swing.heavy then HEAVY_SWING else SWING)
	if t >= 1 then
		return false
	end
	local shoulder, waist, isR6 = swingJoints(character)
	local raise, twist = swingPose(t, swing.heavy)
	if shoulder and shoulder:IsA("Motor6D") then
		local extra = if isR6 then CFrame.Angles(0, 0, raise) else CFrame.Angles(raise, 0, -0.25 * raise)
		shoulder.Transform = shoulder.Transform * extra
	end
	if waist and waist:IsA("Motor6D") and twist ~= 0 then
		waist.Transform = waist.Transform * CFrame.Angles(0, twist, 0)
	end
	return true
end

-- A floating damage number over what your hero hit.
local function popup(at: Vector3, amount: number, heavy: boolean)
	local entry = table.remove(popupPool)
	if not entry then
		local anchor = Instance.new("Part")
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.Parent = folder
		local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
			Adornee = anchor,
			Size = UDim2.fromOffset(90, 30),
			AlwaysOnTop = true,
			LightInfluence = 0,
			MaxDistance = 260,
			ResetOnSpawn = false,
			Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		}))
		local label = Ui.label({
			Size = UDim2.fromScale(1, 1),
			FontFace = Ui.fontBold,
			TextStrokeTransparency = 0.3,
			Parent = billboard,
		})
		entry = { anchor = anchor, billboard = billboard, label = label }
	end
	entry.t = 0
	entry.at = at + Vector3.new(math.random() - 0.5, 0, math.random() - 0.5)
	entry.heavy = heavy
	entry.label.Text = (if heavy then "💥 " else "") .. tostring(math.floor(amount + 0.5))
	entry.label.TextSize = if heavy then 24 else 17
	entry.label.TextColor3 = if heavy then Color3.fromRGB(255, 210, 80) else Color3.fromRGB(255, 255, 255)
	entry.billboard.Enabled = true
	table.insert(popups, entry)
end

local function slash(from: Vector3, to: Vector3, heavy: boolean?)
	if not folder then
		return
	end
	local dir = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	if dir.Magnitude < 0.01 then
		dir = Vector3.new(0, 0, -1)
	end
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = Color3.fromRGB(255, 245, 210)
	part.Size = if heavy then Vector3.new(0.25, 0.9, 6) else Vector3.new(0.15, 0.5, 4)
	if heavy then
		part.Color = Color3.fromRGB(255, 215, 120)
	end
	part.Parent = folder
	table.insert(slashes, { part = part, t = 0, origin = from, dir = dir.Unit, heavy = heavy == true })
end

-- Heroes without an avatar (bots, a player who left the server): a knight built from blocks
-- that walks after the hero's position, swings its legs and its sword arm.
local GOLD = Color3.fromRGB(214, 176, 72)
local STEEL = Color3.fromRGB(200, 204, 212)
local DARK = Color3.fromRGB(58, 52, 50)
local SKIN = Color3.fromRGB(232, 196, 156)
local METAL = Enum.Material.Metal
local NPC_DESIGN = {
	{
		size = Vector3.new(0.6, 1.7, 0.7),
		at = CFrame.new(-0.42, 0.85, 0),
		color = DARK,
		role = "legL",
		joint = Vector3.new(-0.42, 1.7, 0),
	},
	{
		size = Vector3.new(0.6, 1.7, 0.7),
		at = CFrame.new(0.42, 0.85, 0),
		color = DARK,
		role = "legR",
		joint = Vector3.new(0.42, 1.7, 0),
	},
	{ size = Vector3.new(1.8, 2.0, 1.0), at = CFrame.new(0, 2.7, 0), tint = 0.75, material = METAL },
	{ size = Vector3.new(1.4, 1.6, 0.1), at = CFrame.new(0, 2.6, -0.52), tint = 1.15 },
	{ size = Vector3.new(1.9, 0.3, 1.1), at = CFrame.new(0, 1.8, 0), color = GOLD, material = METAL },
	{ size = Vector3.new(1.7, 2.8, 0.15), at = CFrame.new(0, 2.5, 0.62) * CFrame.Angles(0.12, 0, 0), tint = 0.55 },
	{ size = Vector3.new(1.1, 1.1, 1.1), at = CFrame.new(0, 4.25, 0), color = SKIN, ball = true, head = true },
	{ size = Vector3.new(1.25, 0.6, 1.25), at = CFrame.new(0, 4.65, 0), color = GOLD, material = METAL },
	{ size = Vector3.new(0.22, 0.8, 1.2), at = CFrame.new(0, 5.15, 0.05), tint = 1.3 },
	{
		size = Vector3.new(0.5, 1.7, 0.55),
		at = CFrame.new(1.15, 2.75, 0),
		tint = 0.75,
		role = "arm",
		joint = Vector3.new(1.15, 3.5, 0),
	},
	{
		size = Vector3.new(0.22, 2.8, 0.4),
		at = CFrame.new(1.15, 1.2, -0.1),
		color = STEEL,
		material = METAL,
		role = "arm",
		joint = Vector3.new(1.15, 3.5, 0),
	},
	{ size = Vector3.new(1.7, 2.1, 0.3), at = CFrame.new(-1.15, 2.6, -0.55), tint = 1.0 },
	{ size = Vector3.new(0.5, 0.5, 0.2), at = CFrame.new(-1.15, 2.7, -0.75), color = GOLD, material = METAL },
}

-- Stage 8n: the knight's left arm under the shield, pauldrons, a cross guard on the sword and
-- a gold collar on the cape.
for _, extra in
	{
		{ size = Vector3.new(0.5, 1.6, 0.55), at = CFrame.new(-1.12, 2.85, -0.1), tint = 0.75 },
		{ size = Vector3.new(0.95, 0.55, 1.15), at = CFrame.new(-1.0, 3.62, 0), tint = 1.1, material = METAL },
		{
			size = Vector3.new(0.95, 0.55, 1.15),
			at = CFrame.new(1.0, 3.62, 0),
			tint = 1.1,
			material = METAL,
			role = "arm",
			joint = Vector3.new(1.15, 3.5, 0),
		},
		{
			size = Vector3.new(0.9, 0.16, 0.34),
			at = CFrame.new(1.15, 1.62, -0.1),
			color = GOLD,
			material = METAL,
			role = "arm",
			joint = Vector3.new(1.15, 3.5, 0),
		},
		{ size = Vector3.new(1.9, 0.3, 0.4), at = CFrame.new(0, 3.75, 0.5), color = GOLD, material = METAL },
		{ size = Vector3.new(0.5, 0.36, 0.08), at = CFrame.new(0, 1.8, -0.57), color = GOLD, material = METAL },
	}
do
	table.insert(NPC_DESIGN, extra)
end

-- Themed sets' generals (stage 8m): the same limbs (legL, legR, arm), their own shapes.
local THEMED = FactionModels.heroes({ GOLD = GOLD, STEEL = STEEL, DARK = DARK, SKIN = SKIN })

-- Stage 8n: every general gets eyes, boots and a hand on the sword arm (in the head's colour).
local EYE = Color3.fromRGB(28, 24, 22)
local BOOT = Color3.fromRGB(56, 40, 28)
local function detail(design: { any })
	local skin = SKIN
	for _, spec in design do
		if spec.head then
			skin = spec.color or SKIN
		end
	end
	local extra = {}
	local handed = false
	for _, spec in design do
		local size = spec.size
		if spec.head and spec.ball then
			local r = size.X / 2
			for _, side in { -1, 1 } do
				table.insert(extra, {
					size = Vector3.new(0.14, 0.2, 0.06),
					at = spec.at * CFrame.new(side * r * 0.38, r * 0.12, -r * 0.92),
					color = EYE,
				})
			end
		elseif (spec.role == "legL" or spec.role == "legR") and size.Y > 1 then
			table.insert(extra, {
				size = Vector3.new(size.X + 0.1, 0.45, size.Z + 0.25),
				at = spec.at * CFrame.new(0, -size.Y / 2 + 0.22, -0.12),
				color = if spec.color
					then Color3.new(spec.color.R * 0.6, spec.color.G * 0.6, spec.color.B * 0.6)
					elseif spec.tint then nil
					else BOOT,
				tint = if spec.tint and not spec.color then spec.tint * 0.6 else nil,
				material = spec.material,
				role = spec.role,
				joint = spec.joint,
			})
		elseif spec.role == "arm" and not handed and size.X >= 0.35 and size.X <= 0.8 and size.Y >= 1.2 then
			handed = true
			table.insert(extra, {
				size = Vector3.new(0.5, 0.5, 0.5),
				at = spec.at * CFrame.new(0, -size.Y / 2 - 0.08, 0),
				color = skin,
				ball = true,
				role = "arm",
				joint = spec.joint,
			})
		end
	end
	for _, e in extra do
		table.insert(design, e)
	end
end
detail(NPC_DESIGN)
for _, design in THEMED do
	detail(design)
end

type Npc = {
	parts: { BasePart },
	head: BasePart,
	root: Part,
	x: number,
	z: number,
	yaw: number,
	phase: number,
	walk: number,
	faceX: number?,
	faceZ: number?,
	faceUntil: number,
	ghost: boolean,
	army: string, -- the faction set the knight wears (stage 8i)
	design: { any }, -- its parts' design (a themed set draws its own general, stage 8m)
}

local function shade(color: Color3, k: number): Color3
	return Color3.new(math.min(1, color.R * k), math.min(1, color.G * k), math.min(1, color.B * k))
end

-- A faction set's light around a hero (stage 8i), on the part given.
local AURA_COLORS = {
	embers = { Color3.fromRGB(255, 210, 110), Color3.fromRGB(255, 80, 20) },
	snow = { Color3.fromRGB(255, 255, 255), Color3.fromRGB(190, 230, 255) },
	leaves = { Color3.fromRGB(150, 200, 80), Color3.fromRGB(230, 170, 60) },
	arcane = { Color3.fromRGB(220, 190, 255), Color3.fromRGB(140, 80, 255) },
	gold = { Color3.fromRGB(255, 240, 170), Color3.fromRGB(255, 200, 80) },
}
local function heroAura(part: BasePart, army: string?): ParticleEmitter?
	local old = part:FindFirstChild("SetAura")
	if old then
		old:Destroy()
	end
	local kind = Armies.style(army).buildings.aura
	local colors = if kind then AURA_COLORS[kind] else nil
	if not colors then
		return nil
	end
	local e = Instance.new("ParticleEmitter")
	e.Name = "SetAura"
	e.Color = ColorSequence.new(colors[1], colors[2])
	e.LightEmission = if kind == "leaves" then 0 else 1
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	e.Lifetime = NumberRange.new(0.8, 1.4)
	e.Rate = 6
	e.Speed = NumberRange.new(0.6, 1.6)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Acceleration = Vector3.new(0, if kind == "snow" or kind == "leaves" then -1 else 1.5, 0)
	e.Parent = part
	return e
end

-- The knight's design under a set: a themed set (stage 8m) draws its own general.
local function designOf(army: string?)
	local theme = Armies.style(army).theme
	return (if theme then THEMED[theme] else nil) or NPC_DESIGN
end

-- The parts of a drawn general in `color`, wearing the set, in `parent`.
local function buildNpcParts(design, color: Color3, army: string?, parent: Instance?): ({ BasePart }, BasePart?)
	local style = Armies.style(army)
	local t = style.troops
	local classic = style.id == "army_classic"
	local function c3(c: { number }): Color3
		return Color3.fromRGB(c[1], c[2], c[3])
	end
	-- the knight wears the set: its gold turns to the set's accent, steel and cloth follow
	local swap = {
		[GOLD:ToHex()] = c3(t.accent),
		[STEEL:ToHex()] = c3(t.steel),
		[DARK:ToHex()] = c3(t.dark),
	}
	local parts = {}
	local head
	for i, spec in design do
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.Size = spec.size
		p.Material = spec.material or Enum.Material.SmoothPlastic
		p.Color = if spec.tint then shade(color, spec.tint) else spec.color
		if not classic and spec.color and swap[spec.color:ToHex()] then
			p.Color = swap[spec.color:ToHex()]
			if spec.color == GOLD and t.glow then
				p.Material = Enum.Material.Neon
			end
		end
		if spec.ball then
			p.Shape = Enum.PartType.Ball
		elseif spec.cyl then
			p.Shape = Enum.PartType.Cylinder
		end
		if spec.size.Magnitude < 1 then
			p.CastShadow = false
		end
		p.Parent = parent or folder
		parts[i] = p
		if spec.head then
			head = p
		end
	end
	return parts, head
end

local function newNpc(hero, color: Color3, army: string?): Npc
	local style = Armies.style(army)
	local design = designOf(army)
	local parts, head = buildNpcParts(design, color, army)
	-- an invisible anchor for the bar and for "where is this hero"
	local root = Instance.new("Part")
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Transparency = 1
	root.Size = Vector3.new(0.2, 0.2, 0.2)
	root.Parent = folder
	heroAura(root, army)
	return {
		parts = parts,
		head = head,
		root = root,
		x = hero.x,
		z = hero.z,
		yaw = 0,
		phase = 0,
		walk = 0,
		faceX = nil,
		faceZ = nil,
		faceUntil = 0,
		ghost = false,
		army = style.id,
		design = design,
	}
end

local function destroyNpc(npc: Npc)
	for _, p in npc.parts do
		p:Destroy()
	end
	npc.root:Destroy()
end

local function lerpAngle(a: number, b: number, t: number): number
	local diff = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + diff * t
end

local function placeNpc(npc: Npc, hero, swing, now: number, dt: number, list: { BasePart }, cframes: { CFrame })
	local dx, dz = hero.x - npc.x, hero.z - npc.z
	local d = math.sqrt(dx * dx + dz * dz)
	local moved = 0
	if d > 30 then
		npc.x, npc.z = hero.x, hero.z -- rose again at home
	elseif d > 0.05 then
		local step = math.min(d, (RulesConfig.hero.autoSpeed + d * 2) * dt)
		npc.x += dx / d * step
		npc.z += dz / d * step
		moved = step
	end
	local want = npc.yaw
	if npc.faceX and now < npc.faceUntil then
		local fx, fz = npc.faceX - npc.x, npc.faceZ - npc.z
		if fx * fx + fz * fz > 0.01 then
			want = math.atan2(-fx, -fz)
		end
	elseif moved > 0.01 then
		want = math.atan2(-dx, -dz)
	end
	npc.yaw = lerpAngle(npc.yaw, want, math.clamp(dt * 10, 0, 1))
	local speed = if dt > 0 then moved / dt else 0
	npc.walk += (math.clamp(speed / 8, 0, 1) - npc.walk) * math.clamp(dt * 10, 0, 1)
	npc.phase += moved * 1.2
	local leg = math.sin(npc.phase) * 0.7 * npc.walk
	local idle = 1 - npc.walk
	-- stage 8n: at rest the sword arm drifts and the chest breathes; walking, the body sways
	-- with the stride and leans into it; a blow turns the shoulders and bends the body forward
	local arm = -math.sin(npc.phase) * 0.35 * npc.walk + math.sin(now * 1.2) * 0.06 * idle
	local twist, lean = 0, -0.08 * npc.walk
	if swing then
		local t = (now - swing.start) / (if swing.heavy then HEAVY_SWING else SWING)
		if t < 1 then
			local raise, turn = swingPose(t, swing.heavy)
			arm = raise
			twist = (turn or 0) * 0.6
			lean -= (if swing.heavy then 0.22 else 0.12) * math.sin(math.clamp(t, 0, 1) * math.pi)
		end
	end
	local ground = GroundHeight.at(npc.x, npc.z)
	local bob = math.abs(math.sin(npc.phase)) * 0.15 * npc.walk + math.sin(now * 2.2) * 0.04 * idle
	local roll = math.sin(npc.phase) * 0.05 * npc.walk
	local root = CFrame.new(npc.x, ground + bob, npc.z)
		* CFrame.Angles(0, npc.yaw + twist, 0)
		* CFrame.Angles(lean, 0, roll)
	for i, spec in npc.design do
		local cf
		if spec.role then
			local angle = if spec.role == "legL" then leg elseif spec.role == "legR" then -leg else arm
			cf = root * CFrame.new(spec.joint) * CFrame.Angles(angle, 0, 0) * CFrame.new(-spec.joint) * spec.at
		else
			cf = root * spec.at
		end
		table.insert(list, npc.parts[i])
		table.insert(cframes, cf)
	end
	table.insert(list, npc.root)
	table.insert(cframes, root * CFrame.new(0, 3, 0))
	local ghost = not hero.alive
	if ghost ~= npc.ghost then
		npc.ghost = ghost
		for _, p in npc.parts do
			p.Transparency = if ghost then 0.65 else 0
		end
	end
end

-- Every hero but mine is a drawn knight: other players' avatars are hidden on this screen
-- for the match, so a person and a bot look the same (GDD section 6, "Боты как игроки").
local function needsNpc(seat): boolean
	return seat.seatId ~= MatchStore.mySeat()
end

-- Other players' avatars in the match: hidden here (parts, decals and the name plate).
local hiddenChars: { [Model]: boolean } = {}
local rehideAt = 0

local function hideCharacter(character: Model, hide: boolean)
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			d.LocalTransparencyModifier = if hide then 1 else 0
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = if hide
			then Enum.HumanoidDisplayDistanceType.None
			else Enum.HumanoidDisplayDistanceType.Viewer
	end
	hiddenChars[character] = if hide then true else nil
end

function HeroView.onEvents(events)
	for _, event in events do
		if (event.kind == "attack" or event.kind == "hitBuilding") and HeroView.isHero(event.a) then
			local from = HeroView.position(event.a)
			local to = HeroView.position(event.b)
				or WorkerView.position(event.b)
				or BuildingView.position(event.b)
				or CampView.position(event.b)
			local squad = if to then nil else SquadView.visual(event.b)
			if squad then
				to = Vector3.new(squad.x, 2, squad.z)
			end
			local heavy = event.text == "heavy"
			local mine = false
			local _, seat = heroById(event.a)
			if seat then
				mine = seat.seatId == MatchStore.mySeat()
			end
			-- the main blow swings the arm (cleave hits of the same blow do not restart it)
			local current = swings[event.a]
			if not current or os.clock() - current.start > 0.15 then
				swings[event.a] = { start = os.clock(), heavy = heavy }
			end
			local npc = npcs[event.a]
			if npc and to then
				npc.faceX, npc.faceZ, npc.faceUntil = to.X, to.Z, os.clock() + 1
			end
			if from then
				slash(from, to or from + Vector3.new(0, 0, -2), heavy)
			end
			if mine and to and event.amount then
				popup(to + Vector3.new(0, 3, 0), event.amount, heavy)
			end
		end
	end
end

function HeroView.update(dt: number)
	local state = MatchStore.state
	local seen = {}
	local keepHidden: { [Model]: boolean } = {}
	local clock = os.clock()
	local rehide = clock >= rehideAt -- now and then again: a sword or hat may be added later
	if rehide then
		rehideAt = clock + 1
	end
	if state then
		local tick = MatchStore.estimateTick()
		for _, seat in state.seats do
			local hero = seat.hero
			if hero then
				seen[hero.id] = true
				local bar = bars[hero.id]
				if not bar then
					bar = newBar()
					bars[hero.id] = bar
				end
				local character = characterOf(seat)
				local head = character
					and (character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart"))
				local npc = npcs[hero.id]
				if character and seat.seatId ~= MatchStore.mySeat() then
					keepHidden[character] = true
					if not hiddenChars[character] or rehide then
						hideCharacter(character, true)
					end
				end
				local army = Armies.style(MatchStore.seatLook(seat.seatId).army).id
				if needsNpc(seat) then
					if npc and npc.army ~= army then
						destroyNpc(npc) -- the looks came: the knight changes into the set
						npc = nil
					end
					if not npc then
						npc = newNpc(hero, Ui.sideColor(seat.side), army)
						npcs[hero.id] = npc
					end
					character = nil
					head = npc.head
				elseif npc then
					destroyNpc(npc)
					npcs[hero.id] = nil
				end
				-- my own avatar wears the set's light too (stage 8i)
				if character and seat.seatId == MatchStore.mySeat() then
					local rootPart = character:FindFirstChild("HumanoidRootPart")
					if rootPart and rootPart:GetAttribute("SetAura") ~= army then
						rootPart:SetAttribute("SetAura", army)
						heroAura(rootPart :: BasePart, army)
					end
				end
				bar.billboard.Adornee = head
				bar.billboard.Enabled = head ~= nil
				local color = Ui.sideColor(seat.side)
				bar.fill.BackgroundColor3 = color
				bar.fill.Size = UDim2.fromScale(math.clamp(hero.hp / math.max(1, hero.maxHp), 0, 1), 1)
				if hero.alive then
					-- Only my own hero shows what it is doing / that I drive it: on the others
					-- the icon would tell people (who drive by hand) from bots.
					local mine = seat.seatId == MatchStore.mySeat()
					local icon = if not mine
						then ""
						elseif hero.auto then (TASK_ICON[hero.task or ""] or "🤖") .. " "
						else "🎮 "
					-- the hero's mastery (stage 7i): a badge, never strength
					local mastery = MatchStore.masteryLevel(seat.seatId, "Hero")
					bar.label.Text = icon .. seat.name .. (if mastery > 0 then " ◆" .. mastery else "")
					bar.label.TextColor3 = color
				else
					local left = math.max(0, math.ceil((hero.respawnTick - tick) / RulesConfig.ticksPerSecond))
					bar.label.Text = Lang.t("hero.respawn", left)
					bar.label.TextColor3 = Color3.fromRGB(230, 230, 230)
				end
				local ghost = not hero.alive
				if ghost ~= bar.ghost or character ~= bar.character then
					if bar.character and bar.character ~= character then
						setGhost(bar.character, false)
					end
					setGhost(character, ghost)
					bar.ghost = ghost
					bar.character = character
				end
			end
		end
	end
	for id, bar in bars do
		if not seen[id] then
			setGhost(bar.character, false)
			bar.billboard:Destroy()
			bars[id] = nil
		end
	end
	for id, npc in npcs do
		if not seen[id] then
			destroyNpc(npc)
			npcs[id] = nil
		end
	end
	for character in hiddenChars do
		if not keepHidden[character] then
			hideCharacter(character, false)
		end
	end
	-- Sword arms: on top of whatever the walk animation set this frame.
	local now = os.clock()
	if state then
		for _, seat in state.seats do
			local hero = seat.hero
			local swing = hero and swings[hero.id]
			local npc = hero and npcs[hero.id]
			if npc then
				placeNpc(npc, hero, swing, now, dt, npcParts, npcFrames)
				if swing and now - swing.start > HEAVY_SWING then
					swings[hero.id] = nil
				end
			elseif swing and not applySwing(characterOf(seat), swing, now) then
				swings[hero.id] = nil
			end
		end
		if #npcParts > 0 then
			Workspace:BulkMoveTo(npcParts, npcFrames, Enum.BulkMoveMode.FireCFrameChanged)
			table.clear(npcParts)
			table.clear(npcFrames)
		end
	end
	-- Slashes: a short bright arc in front of the hero (wider and slower for a heavy blow).
	for i = #slashes, 1, -1 do
		local s = slashes[i]
		s.t += dt
		local life = if s.heavy then 0.28 else 0.18
		if s.t > life then
			s.part:Destroy()
			table.remove(slashes, i)
		else
			local a = (s.t / life - 0.5) * math.rad(if s.heavy then 200 else 140)
			local base = CFrame.lookAt(s.origin, s.origin + s.dir)
			s.part.CFrame = base * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, if s.heavy then -3 else -2.4)
			s.part.Transparency = s.t / life
		end
	end
	-- Damage numbers rise and fade.
	for i = #popups, 1, -1 do
		local p = popups[i]
		p.t += dt
		if p.t > 0.9 then
			p.billboard.Enabled = false
			table.remove(popups, i)
			table.insert(popupPool, p)
		else
			p.anchor.CFrame = CFrame.new(p.at + Vector3.new(0, p.t * 3, 0))
			p.label.TextTransparency = math.max(0, (p.t - 0.5) / 0.4)
			p.label.TextStrokeTransparency = 0.3 + 0.7 * math.max(0, (p.t - 0.5) / 0.4)
		end
	end
end

function HeroView.clear()
	for _, npc in npcs do
		destroyNpc(npc)
	end
	npcs = {}
	for _, bar in bars do
		setGhost(bar.character, false)
		bar.billboard:Destroy()
	end
	bars = {}
	for _, s in slashes do
		s.part:Destroy()
	end
	slashes = {}
	swings = {}
	for _, p in popups do
		p.billboard.Enabled = false
		table.insert(popupPool, p)
	end
	popups = {}
end

function HeroView.start()
	local f = Instance.new("Folder")
	f.Name = "FB_Heroes"
	f.Parent = Workspace
	folder = f
end

-- A drawn general for a picture (the shop's preview of a set, the 3D check of stage 8m): a
-- Model at rest in `color`, facing -Z with its feet at the origin.
function HeroView.preview(army: string, color: Color3): Model
	local model = Instance.new("Model")
	model.Name = "Hero"
	local design = designOf(army)
	local parts = buildNpcParts(design, color, army, model)
	for i, spec in design do
		parts[i].CFrame = spec.at
	end
	model.WorldPivot = CFrame.identity
	return model
end

return HeroView
