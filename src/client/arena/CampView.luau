--!nonstrict
-- Neutral camps: bandits at the old ruin of every sector. Tents, a campfire, a stockade and
-- four armed bandits; a marker with the health bar and the reward (gold or a veteran banner).
-- Tapping the marker (or the camp) sends the selected army to clear it. A cleared camp stands
-- empty and dark with a timer until it comes back.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)

local CampView = {}

local CANVAS = Color3.fromRGB(196, 178, 140)
local HIDE = Color3.fromRGB(120, 92, 62)
local DARKWOOD = Color3.fromRGB(80, 58, 38)
local CLOTH = Color3.fromRGB(110, 70, 60)
local SKIN = Color3.fromRGB(196, 150, 112)
local IRON = Color3.fromRGB(70, 70, 76)
local TAP_RADIUS = 12

local folder: Folder
local camps: { [number]: any } = {}
local onTap: (number) -> () = function(_id: number) end

local function piece(
	model: Instance,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?,
	class: string?
)
	local p = Instance.new(class or "Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Parent = model
	return p
end

-- A ridge tent of two wedges.
local function tent(model: Model, at: CFrame, color: Color3)
	for _, k in { -1, 1 } do
		piece(
			model,
			Vector3.new(4.4, 2.8, 2),
			at * CFrame.new(0, 1.4, k) * (if k > 0 then CFrame.Angles(0, math.pi, 0) else CFrame.identity),
			color,
			Enum.Material.Fabric,
			"WedgePart"
		)
	end
	piece(model, Vector3.new(0.25, 3.2, 0.25), at * CFrame.new(-2.1, 1.6, 0), DARKWOOD)
	piece(model, Vector3.new(0.25, 3.2, 0.25), at * CFrame.new(2.1, 1.6, 0), DARKWOOD)
end

local function bandit(model: Model, at: CFrame)
	local figure = Instance.new("Model")
	figure.Name = "Bandit"
	figure.Parent = model
	local parts = {
		piece(figure, Vector3.new(1.1, 1.5, 0.7), at * CFrame.new(0, 1.65, 0), CLOTH, Enum.Material.Fabric),
		piece(figure, Vector3.new(0.45, 0.9, 0.45), at * CFrame.new(-0.3, 0.45, 0), HIDE),
		piece(figure, Vector3.new(0.45, 0.9, 0.45), at * CFrame.new(0.3, 0.45, 0), HIDE),
		piece(figure, Vector3.new(0.7, 0.7, 0.7), at * CFrame.new(0, 2.75, 0), SKIN),
		piece(figure, Vector3.new(0.8, 0.25, 0.8), at * CFrame.new(0, 3.15, 0), HIDE, Enum.Material.Fabric),
		piece(figure, Vector3.new(0.15, 3.6, 0.15), at * CFrame.new(0.75, 1.8, -0.2), DARKWOOD),
		piece(figure, Vector3.new(0.3, 0.6, 0.12), at * CFrame.new(0.75, 3.8, -0.2), IRON, Enum.Material.Metal),
	}
	local bases = {}
	for i, p in parts do
		bases[i] = at:ToObjectSpace(p.CFrame)
	end
	return { model = figure, parts = parts, bases = bases, at = at, phase = math.random() * 6 }
end

local function build(camp)
	local model = Instance.new("Model")
	model.Name = "Camp" .. camp.id
	model.Parent = folder
	local origin = CFrame.new(camp.x, 0, camp.z)
	local burnt = {}
	-- trodden ground
	local ground = piece(
		model,
		Vector3.new(0.2, 22, 22),
		origin * CFrame.new(0, 0.1, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color3.fromRGB(122, 104, 78),
		Enum.Material.Ground,
		"Part"
	)
	ground.Shape = Enum.PartType.Cylinder
	ground.CastShadow = false
	-- tents around the fire
	for i, angle in { 0.3, 2.4, 4.3 } do
		local cf = origin * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, 7) * CFrame.Angles(0, math.pi / 2, 0)
		tent(model, cf, if i == 2 then HIDE else CANVAS)
	end
	-- campfire
	local fireBase = piece(model, Vector3.new(2, 0.4, 2), origin * CFrame.new(0, 0.2, 0), Color3.fromRGB(60, 56, 52))
	for k = 0, 2 do
		piece(
			model,
			Vector3.new(0.3, 0.3, 1.8),
			origin * CFrame.new(0, 0.5, 0) * CFrame.Angles(0, k * math.pi / 3, math.rad(10)),
			DARKWOOD
		)
	end
	local fire = Instance.new("Fire")
	fire.Size = 3
	fire.Heat = 5
	fire.Parent = fireBase
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 160, 80)
	light.Range = 16
	light.Parent = fireBase
	-- a low stockade on two sides
	for i = 0, 9 do
		local angle = math.pi * 0.9 + i * 0.16
		local stake = piece(
			model,
			Vector3.new(0.5, 2.2 + (i % 3) * 0.3, 0.5),
			origin * CFrame.Angles(0, angle, 0) * CFrame.new(0, 1.1, 10.5),
			DARKWOOD,
			Enum.Material.Wood
		)
		table.insert(burnt, stake)
	end
	-- bandits
	local figures = {}
	for k = 0, 3 do
		local angle = k * math.pi / 2 + 0.6
		local at = origin * CFrame.Angles(0, angle, 0) * CFrame.new(0, 0, 4) * CFrame.Angles(0, math.pi, 0)
		table.insert(figures, bandit(model, at)) -- facing outwards, on guard
	end
	-- marker
	local anchor = piece(model, Vector3.new(0.2, 0.2, 0.2), origin * CFrame.new(0, 9, 0), Color3.new(), nil)
	anchor.Transparency = 1
	local billboard = Ui.make("BillboardGui", {
		Name = "Camp" .. camp.id,
		Adornee = anchor,
		Size = UDim2.fromOffset(120, 44),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 600,
		ResetOnSpawn = false,
		Active = true,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local button = Ui.make("TextButton", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = true,
		Parent = billboard,
	}, { Ui.corner(8), Ui.padding(3) })
	button.Activated:Connect(function()
		onTap(camp.id)
	end)
	local title = Ui.label({
		Size = UDim2.new(1, 0, 0, 16),
		FontFace = Ui.fontBold,
		TextSize = 13,
		Parent = button,
	})
	local reward = Ui.label({
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(1, 0, 0, 14),
		TextSize = 12,
		TextColor3 = Ui.colors.accent,
		Parent = button,
	})
	local barBack = Ui.make("Frame", {
		Position = UDim2.new(0, 2, 1, -6),
		Size = UDim2.new(1, -4, 0, 4),
		BackgroundColor3 = Color3.fromRGB(25, 25, 25),
		BorderSizePixel = 0,
		Parent = button,
	}, { Ui.corner(2) })
	local barFill = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(200, 150, 90),
		BorderSizePixel = 0,
		Parent = barBack,
	}, { Ui.corner(2) })
	return {
		id = camp.id,
		x = camp.x,
		z = camp.z,
		model = model,
		figures = figures,
		stakes = burnt,
		fire = fire,
		light = light,
		billboard = billboard,
		title = title,
		reward = reward,
		barFill = barFill,
		shownAlive = nil,
		shownText = "",
		shownRatio = -1,
		strike = 0,
	}
end

function CampView.start(tapCallback: (number) -> ())
	onTap = tapCallback
	folder = Instance.new("Folder")
	folder.Name = "FB_Camps"
	folder.Parent = Workspace
end

function CampView.clear()
	for _, visual in camps do
		visual.model:Destroy()
		visual.billboard:Destroy()
	end
	camps = {}
end

-- The camp under a tap (alive ones only), for the world input.
function CampView.at(x: number, z: number): number?
	local state = MatchStore.state
	for _, camp in (state and state.camps) or {} do
		if camp.alive and (camp.x - x) ^ 2 + (camp.z - z) ^ 2 <= TAP_RADIUS * TAP_RADIUS then
			return camp.id
		end
	end
	return nil
end

-- Where a camp's spears strike from (arrows and the hit flash use it).
function CampView.position(id: number?): Vector3?
	local visual = id and camps[id]
	if visual then
		return Vector3.new(visual.x, 3, visual.z)
	end
	return nil
end

function CampView.onEvents(events)
	for _, event in events do
		if event.kind == "attack" and event.a and camps[event.a] then
			camps[event.a].strike = 0.3
		end
	end
end

function CampView.update(dt: number)
	local state = MatchStore.state
	if not state or not state.camps then
		if next(camps) then
			CampView.clear()
		end
		return
	end
	local now = os.clock()
	for _, camp in state.camps do
		local visual = camps[camp.id] or build(camp)
		camps[camp.id] = visual
		if visual.shownAlive ~= camp.alive then
			visual.shownAlive = camp.alive
			visual.fire.Enabled = camp.alive
			visual.light.Enabled = camp.alive
			for _, stake in visual.stakes do
				stake.Color = if camp.alive then DARKWOOD else Color3.fromRGB(40, 34, 30) -- charred
			end
			for _, figure in visual.figures do
				for _, p in figure.parts do
					p.Transparency = if camp.alive then 0 else 1
				end
			end
		end
		local text
		if camp.alive then
			text = if camp.kind == "Gold" then "💰 " .. RulesConfig.camp.gold else "⭐ " .. Lang.t("camp.banner")
		else
			local left = math.max(0, (camp.respawnTick - MatchStore.estimateTick()) * RulesConfig.tickSeconds)
			text = "⏳ " .. Lang.formatTime(left)
		end
		if text ~= visual.shownText then
			visual.shownText = text
			visual.reward.Text = text
			visual.title.Text = "⚔ " .. Lang.t("camp.title")
		end
		local ratio = if camp.alive then math.clamp(camp.hp / math.max(1, camp.maxHp), 0, 1) else 0
		if ratio ~= visual.shownRatio then
			visual.shownRatio = ratio
			visual.barFill.Size = UDim2.fromScale(ratio, 1)
		end
		-- bandits sway on guard; when the camp strikes they lunge a little
		if camp.alive then
			visual.strike = math.max(0, visual.strike - dt)
			local list, cframes = {}, {}
			for _, figure in visual.figures do
				local sway = math.sin(now * 1.6 + figure.phase) * 0.08
				local lunge = if visual.strike > 0 then math.sin(visual.strike / 0.3 * math.pi) * 0.8 else 0
				local at = figure.at * CFrame.new(0, 0, -lunge) * CFrame.Angles(0, sway, 0)
				for i, p in figure.parts do
					table.insert(list, p)
					table.insert(cframes, at * figure.bases[i])
				end
			end
			Workspace:BulkMoveTo(list, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		end
	end
end

return CampView
