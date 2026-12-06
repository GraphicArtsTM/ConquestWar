--!nonstrict
-- Heroes are the players' own avatars. This view puts a health bar over each hero's head,
-- draws a sword slash when a hero strikes, and turns a fallen hero into a pale ghost until
-- it rises again at home.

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

local HeroView = {}

type Bar = {
	billboard: BillboardGui,
	fill: Frame,
	label: TextLabel,
	character: Model?,
	ghost: boolean,
}

local bars: { [number]: Bar } = {} -- hero id -> overhead bar
local slashes: { { part: BasePart, t: number, origin: Vector3, dir: Vector3 } } = {}
local folder: Folder? = nil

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

local function slash(from: Vector3, to: Vector3)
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
	part.Size = Vector3.new(0.15, 0.5, 4)
	part.Parent = folder
	table.insert(slashes, { part = part, t = 0, origin = from, dir = dir.Unit })
end

function HeroView.onEvents(events)
	for _, event in events do
		if (event.kind == "attack" or event.kind == "hitBuilding") and HeroView.isHero(event.a) then
			local from = HeroView.position(event.a)
			local to = HeroView.position(event.b) or WorkerView.position(event.b) or BuildingView.position(event.b)
			local squad = if to then nil else SquadView.visual(event.b)
			if squad then
				to = Vector3.new(squad.x, 2, squad.z)
			end
			if from then
				slash(from, to or from + Vector3.new(0, 0, -2))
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
	-- Slashes: a short bright arc in front of the hero.
	for i = #slashes, 1, -1 do
		local s = slashes[i]
		s.t += dt
		if s.t > 0.18 then
			s.part:Destroy()
			table.remove(slashes, i)
		else
			local a = (s.t / 0.18 - 0.5) * math.rad(140)
			local base = CFrame.lookAt(s.origin, s.origin + s.dir)
			s.part.CFrame = base * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -2.4)
			s.part.Transparency = s.t / 0.18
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
end

function HeroView.start()
	local f = Instance.new("Folder")
	f.Name = "FB_Heroes"
	f.Parent = Workspace
	folder = f
end

return HeroView
