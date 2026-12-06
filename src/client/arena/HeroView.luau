--!nonstrict
-- Heroes are the players' own avatars. This view puts a health bar over each hero's head,
-- swings the avatar's sword arm on every blow (on top of the walk: the hero fights on the
-- move), draws the slash, pops up the damage of your own hero's blows (a heavy third blow
-- in gold), and turns a fallen hero into a pale ghost until it rises again at home.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)
local WorkerView = require(script.Parent.WorkerView)
local BuildingView = require(script.Parent.BuildingView)
local CampView = require(script.Parent.CampView)

local HeroView = {}

type Bar = {
	billboard: BillboardGui,
	fill: Frame,
	label: TextLabel,
	character: Model?,
	ghost: boolean,
}

local bars: { [number]: Bar } = {} -- hero id -> overhead bar
local slashes: { { part: BasePart, t: number, origin: Vector3, dir: Vector3, heavy: boolean } } = {}
local folder: Folder? = nil
local swings: { [number]: { start: number, heavy: boolean } } = {} -- hero id -> current swing
local SWING = 0.34 -- seconds of a blow
local HEAVY_SWING = 0.5
local popups = {} -- damage numbers (pooled billboards)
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
	local billboard = Ui.make("BillboardGui", {
		Name = "FB_HeroBar",
		Size = UDim2.fromOffset(84, 26),
		StudsOffset = Vector3.new(0, 3.2, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 220,
		ResetOnSpawn = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	}) :: BillboardGui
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
		local billboard = Ui.make("BillboardGui", {
			Adornee = anchor,
			Size = UDim2.fromOffset(90, 30),
			AlwaysOnTop = true,
			LightInfluence = 0,
			MaxDistance = 260,
			ResetOnSpawn = false,
			Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
		})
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
				bar.billboard.Adornee = head
				bar.billboard.Enabled = head ~= nil
				local color = Ui.sideColor(seat.side)
				bar.fill.BackgroundColor3 = color
				bar.fill.Size = UDim2.fromScale(math.clamp(hero.hp / math.max(1, hero.maxHp), 0, 1), 1)
				if hero.alive then
					bar.label.Text = "⚔ " .. seat.name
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
	-- Sword arms: on top of whatever the walk animation set this frame.
	local now = os.clock()
	if state then
		for _, seat in state.seats do
			local hero = seat.hero
			local swing = hero and swings[hero.id]
			if swing and not applySwing(characterOf(seat), swing, now) then
				swings[hero.id] = nil
			end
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

return HeroView
