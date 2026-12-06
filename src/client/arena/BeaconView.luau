--!nonstrict
-- Beacon visuals: capture ring coloured by state, a progress disc, the flag in
-- the owner's colour, and a large tappable marker (BillboardGui button) that sends the
-- selected squads there. Ring colour and the label show the state together on a phone:
-- "Free", "Capturing" + bar, owner, "Contested", and a lock timer on the center.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)

local BeaconView = {}

local FLAT = CFrame.Angles(0, 0, math.rad(90))
local CLOTH = Color3.fromRGB(225, 220, 205)

local folder: Folder
local beacons: { [string]: any } = {}
local pulses: { { part: BasePart, t: number, radius: number } } = {}
local onTarget: (string) -> () = function(_id: string) end

local function disc(radius: number, y: number, transparency: number): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Shape = Enum.PartType.Cylinder
	part.Material = Enum.Material.Neon
	part.Size = Vector3.new(0.12, radius * 2, radius * 2)
	part.Transparency = transparency
	part.Parent = folder
	part:SetAttribute("Y", y)
	return part
end

-- A thin glowing outline of the capture zone (one adornment, no fill).
local function ringOutline(x: number, z: number, radius: number)
	local anchor = Instance.new("Part")
	anchor.Name = "RingAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.CFrame = CFrame.new(x, 0.35, z)
	anchor.Parent = folder
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Name = "Outline"
	ring.Adornee = anchor
	ring.Radius = radius
	ring.InnerRadius = radius - 0.9
	ring.Height = 0.15
	ring.CFrame = CFrame.Angles(math.rad(90), 0, 0) -- the adornment's axis is its Z axis
	ring.AlwaysOnTop = false
	ring.ZIndex = 1
	ring.Transparency = 0.2
	ring.Parent = anchor
	return ring
end

local function anchorOf(id: string): BasePart?
	local arena = Workspace:FindFirstChild("Arena")
	local anchors = arena and arena:FindFirstChild("Anchors")
	return anchors and anchors:FindFirstChild(id)
end

local function makeMarker(id: string, clickable: boolean)
	local billboard = Ui.make("BillboardGui", {
		Name = "Marker_" .. id,
		Size = UDim2.fromOffset(132, 58),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 1000,
		ResetOnSpawn = false,
		Active = clickable,
		ClipsDescendants = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local button = Ui.make(if clickable then "TextButton" else "Frame", {
		Name = "Box",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(10), Ui.padding(4) })
	if clickable then
		button.Text = ""
		button.AutoButtonColor = true
		button.Activated:Connect(function()
			onTarget(id)
		end)
	end
	local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, 0.6)
	stroke.Parent = button
	local title = Ui.label({
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 18),
		FontFace = Ui.fontBold,
		TextSize = 14,
		Parent = button,
	})
	local status = Ui.label({
		Name = "Status",
		Position = UDim2.fromOffset(0, 19),
		Size = UDim2.new(1, 0, 0, 18),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
		Parent = button,
	})
	local barBack = Ui.make("Frame", {
		Position = UDim2.new(0, 4, 1, -8),
		Size = UDim2.new(1, -8, 0, 5),
		BackgroundColor3 = Color3.fromRGB(20, 20, 20),
		BorderSizePixel = 0,
		Visible = false,
		Parent = button,
	}, { Ui.corner(3) })
	local barFill = Ui.make("Frame", {
		Size = UDim2.fromScale(0, 1),
		BorderSizePixel = 0,
		Parent = barBack,
	}, { Ui.corner(3) })
	local points = Ui.label({
		Name = "Points",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 10, 0, -12),
		Size = UDim2.fromOffset(64, 18),
		BackgroundTransparency = 0,
		BackgroundColor3 = Ui.colors.accent,
		TextColor3 = Color3.new(0, 0, 0),
		FontFace = Ui.fontBold,
		TextSize = 12,
		Parent = button,
	}, nil)
	Ui.corner(9).Parent = points
	return {
		billboard = billboard,
		box = button,
		stroke = stroke,
		title = title,
		status = status,
		barBack = barBack,
		barFill = barFill,
		points = points,
	}
end

function BeaconView.start(targetCallback: (string) -> ())
	onTarget = targetCallback
	folder = Instance.new("Folder")
	folder.Name = "FB_Beacons"
	folder.Parent = Workspace
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local entry = {
			id = id,
			node = node,
			ring = ringOutline(node.x, node.z, node.radius),
			inner = disc(node.radius - 1, 0.3, 0.9),
			progress = disc(1, 0.36, 0.35),
			marker = makeMarker(id, true),
		}
		entry.inner.CFrame = CFrame.new(node.x, 0.3, node.z) * FLAT
		entry.inner.Material = Enum.Material.SmoothPlastic
		entry.progress.CFrame = CFrame.new(node.x, -50, node.z) * FLAT
		beacons[id] = entry
	end
end

-- Visible pulse at a target when an order is accepted.
function BeaconView.pulse(id: string, color: Color3)
	local node = MapConfig.nodeById[id]
	if not node then
		return
	end
	local part = disc(4, 0.4, 0.2)
	part.Color = color
	part.CFrame = CFrame.new(node.x, 0.4, node.z) * FLAT
	table.insert(pulses, { part = part, t = 0, radius = math.max(node.radius, 10) })
end

-- Flags wave around their pole; a captured flag is raised from below.
local cloths: { [BasePart]: { orig: CFrame, phase: number } } = {}
local raiseAt: { [string]: number } = {}
local highlightId: string? = nil
local lastHighlightPulse = 0

local function animateCloth(cloth: BasePart, color: Color3, hinge: number, raise: number?)
	local info = cloths[cloth]
	if not info then
		info = { orig = cloth.CFrame, phase = math.random() * 6 }
		cloths[cloth] = info
	end
	if cloth.Color ~= color then
		cloth.Color = color
	end
	local drop = if raise then (1 - raise) * 6 else 0
	local pivot = info.orig * CFrame.new(0, -drop, -hinge)
	cloth.CFrame = pivot * CFrame.Angles(0, math.sin(os.clock() * 3 + info.phase) * 0.2, 0) * CFrame.new(0, 0, hinge)
end

local function setFlag(id: string, color: Color3)
	local arena = Workspace:FindFirstChild("Arena")
	if not arena then
		return
	end
	local group = arena:FindFirstChild("Beacons")
	local model = group and group:FindFirstChild(id)
	local flag = model and model:FindFirstChild("Flag")
	if flag then
		local raise = nil
		if raiseAt[id] then
			raise = math.clamp(os.clock() - raiseAt[id], 0, 1)
			if raise >= 1 then
				raiseAt[id] = nil
			end
		end
		animateCloth(flag, color, 2.6, raise)
	end
end

function BeaconView.onEvents(events)
	for _, event in events do
		if event.kind == "capture" and event.node then
			raiseAt[event.node] = os.clock()
		end
	end
end

-- Tutorial: keep pulsing one target so the player knows where to tap.
function BeaconView.highlight(id: string?)
	highlightId = id
end

function BeaconView.update(dt: number)
	local state = MatchStore.state
	local now = os.clock()
	local inMatch = state ~= nil
	for id, entry in beacons do
		local marker = entry.marker
		local anchor = anchorOf(id)
		marker.billboard.Adornee = anchor
		marker.billboard.Enabled = inMatch and anchor ~= nil
		local beacon = MatchStore.beacon(id)
		local node = entry.node
		marker.title.Text = Lang.t(node.nameKey)
		local isCenter = node.kind == "Center"
		marker.points.Text = string.format(
			"+%d ★ +%d💰",
			if isCenter then RulesConfig.centerBeaconPoints else RulesConfig.sideBeaconPoints,
			if isCenter then RulesConfig.centerBeaconGold else RulesConfig.sideBeaconGold
		)
		if not beacon then
			entry.ring.Color3 = Ui.colors.neutral
			setFlag(id, CLOTH)
			continue
		end
		local ownerSeat = MatchStore.seat(beacon.owner)
		local ownerColor = if ownerSeat then Ui.sideColor(ownerSeat.side) else Ui.colors.neutral
		local status = beacon.status
		local ringColor = ownerColor
		local text
		if status == "Locked" then
			local left = (RulesConfig.centerOpenTick - MatchStore.estimateTick()) * RulesConfig.tickSeconds
			text = "🔒 " .. Lang.t("ring.Locked", Lang.formatTime(left))
			ringColor = Color3.fromRGB(120, 120, 130)
		elseif status == "Contested" then
			text = "⚔ " .. Lang.t("ring.Contested")
			local blink = math.sin(now * 10) > 0
			ringColor = if blink then Ui.colors.contested else Color3.new(1, 1, 1)
		elseif status == "Capturing" then
			text = Lang.t("ring.Capturing")
		elseif status == "Owned" and ownerSeat then
			local who = if beacon.owner == MatchStore.mySeat() then Lang.t("hud.you") else ownerSeat.name
			text = Ui.sideSymbol(ownerSeat.side) .. " " .. who
		else
			text = Lang.t("ring.Neutral")
		end
		marker.status.Text = text
		marker.status.TextColor3 = if status == "Contested" then Ui.colors.contested else Ui.colors.textDim
		marker.stroke.Color = ringColor
		marker.stroke.Transparency = if status == "Owned" or status == "Contested" then 0 else 0.6
		entry.ring.Color3 = ringColor
		entry.inner.Color = ringColor
		entry.ring.Transparency = if status == "Owned" or status == "Contested" then 0.1 else 0.45
		entry.inner.Transparency = if status == "Owned" then 0.88 else 0.95
		setFlag(id, if ownerSeat then ownerColor else CLOTH)

		-- Capture progress: growing disc and bar in the challenger's colour.
		-- (also while contested or fading back: a started capture is not lost at once)
		if beacon.progressSeat and (beacon.progress or 0) > 0 and status ~= "Locked" then
			local challenger = MatchStore.seat(beacon.progressSeat)
			local color = Ui.sideColor(challenger and challenger.side)
			local radius = math.max(0.5, node.radius * beacon.progress)
			entry.progress.Size = Vector3.new(0.12, radius * 2, radius * 2)
			entry.progress.Color = color
			entry.progress.CFrame = CFrame.new(node.x, 0.36, node.z) * FLAT
			marker.barBack.Visible = true
			marker.barFill.BackgroundColor3 = color
			marker.barFill.Size = UDim2.fromScale(beacon.progress, 1)
		else
			entry.progress.CFrame = CFrame.new(node.x, -50, node.z) * FLAT
			marker.barBack.Visible = false
		end
	end

	if highlightId and os.clock() - lastHighlightPulse > 0.9 then
		lastHighlightPulse = os.clock()
		BeaconView.pulse(highlightId, Ui.colors.accent)
	end
	for i = #pulses, 1, -1 do
		local pulse = pulses[i]
		pulse.t += dt / 0.6
		if pulse.t >= 1 then
			pulse.part:Destroy()
			table.remove(pulses, i)
		else
			local r = 3 + (pulse.radius - 3) * pulse.t
			pulse.part.Size = Vector3.new(0.12, r * 2, r * 2)
			pulse.part.Transparency = 0.2 + 0.8 * pulse.t
		end
	end
end

return BeaconView
