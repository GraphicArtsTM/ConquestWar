--!nonstrict
-- Crystal cargo visuals. On the ground: a spinning crystal, the 12-stud pickup circle and
-- a progress disc in the colour of the side that is picking it up. Carried: a tall glowing
-- crystal column above the carrier's formation. A marker with the remaining time is a
-- tappable order target (or selects the card when it is your own carrier).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)

local CargoView = {}

local FLAT = CFrame.Angles(0, 0, math.rad(90))
local HIDDEN = CFrame.new(0, -500, 0)
local CRYSTAL = Color3.fromRGB(120, 230, 255)

local folder: Folder
local crystal: Part
local column: Part
local beam: Part
local ring: Part
local progress: Part
local anchor: Part
local marker
local onTap: () -> () = function() end

local function part(props): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.CFrame = HIDDEN
	for key, value in props do
		p[key] = value
	end
	p.Parent = folder
	return p
end

function CargoView.start(tapCallback: () -> ())
	onTap = tapCallback
	folder = Instance.new("Folder")
	folder.Name = "FB_Cargo"
	folder.Parent = Workspace
	crystal =
		part({ Size = Vector3.new(2.6, 2.6, 2.6), Material = Enum.Material.Neon, Color = CRYSTAL, Transparency = 0.1 })
	local light = Instance.new("PointLight")
	light.Color = CRYSTAL
	light.Range = 18
	light.Brightness = 3
	light.Parent = crystal
	column =
		part({ Size = Vector3.new(1.6, 6, 1.6), Material = Enum.Material.Neon, Color = CRYSTAL, Transparency = 0.05 })
	local columnLight = light:Clone()
	columnLight.Parent = column
	beam = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(30, 0.5, 0.5),
		Material = Enum.Material.Neon,
		Color = CRYSTAL,
		Transparency = 0.5,
	})
	ring = part({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.12, RulesConfig.cargoPickupRadius * 2, RulesConfig.cargoPickupRadius * 2),
		Material = Enum.Material.Neon,
		Color = CRYSTAL,
		Transparency = 0.7,
	})
	progress = part({ Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.12, 2, 2), Material = Enum.Material.Neon })
	anchor = part({ Size = Vector3.new(0.2, 0.2, 0.2), Transparency = 1 })

	local billboard = Ui.make("BillboardGui", {
		Name = "Marker_Cargo",
		Adornee = anchor,
		Size = UDim2.fromOffset(120, 48),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 1000,
		ResetOnSpawn = false,
		Active = true,
		Enabled = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local button = Ui.button({
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(20, 70, 90),
		TextSize = 15,
		Parent = billboard,
	})
	button.Activated:Connect(function()
		onTap()
	end)
	marker = { billboard = billboard, button = button, stroke = button:FindFirstChildOfClass("UIStroke") }
end

-- World position of the cargo as drawn (follows the interpolated formation when carried).
function CargoView.position(): Vector3?
	local state = MatchStore.state
	local cargo = state and state.cargo
	if not cargo then
		return nil
	end
	if cargo.carrier then
		local visual = SquadView.visual(cargo.carrier)
		if visual then
			return Vector3.new(visual.x, 0, visual.z)
		end
	end
	return Vector3.new(cargo.x, 0, cargo.z)
end

function CargoView.update(_dt: number)
	local state = MatchStore.state
	local cargo = state and state.phase == "Running" and state.cargo
	if not cargo then
		for _, p in { crystal, column, beam, ring, progress, anchor } do
			p.CFrame = HIDDEN
		end
		marker.billboard.Enabled = false
		return
	end
	local now = os.clock()
	local pos = CargoView.position() :: Vector3
	local secondsLeft = math.max(0, (cargo.expireTick - MatchStore.estimateTick()) * RulesConfig.tickSeconds)
	local mine = false
	local carrierSeat = nil
	if cargo.carrier then
		for _, squad in state.squads do
			if squad.id == cargo.carrier then
				carrierSeat = MatchStore.seat(squad.seat)
				mine = squad.seat == MatchStore.mySeat()
			end
		end
	end
	-- Blink in the last 10 seconds.
	local fading = secondsLeft < 10 and math.sin(now * 12) > 0
	if cargo.carrier then
		crystal.CFrame = HIDDEN
		ring.CFrame = HIDDEN
		progress.CFrame = HIDDEN
		column.CFrame = CFrame.new(pos.X, 10 + math.sin(now * 3) * 0.3, pos.Z) * CFrame.Angles(0, now * 1.5, 0)
		column.Transparency = if fading then 0.6 else 0.05
		beam.CFrame = CFrame.new(pos.X, 28, pos.Z) * CFrame.Angles(0, 0, math.rad(90))
	else
		column.CFrame = HIDDEN
		crystal.CFrame = CFrame.new(pos.X, 3 + math.sin(now * 2.5) * 0.4, pos.Z)
			* CFrame.Angles(math.rad(45), now * 1.2, math.rad(45))
		crystal.Transparency = if fading then 0.6 else 0.1
		beam.CFrame = CFrame.new(pos.X, 18, pos.Z) * CFrame.Angles(0, 0, math.rad(90))
		ring.CFrame = CFrame.new(pos.X, 0.38, pos.Z) * FLAT
		local locked = MatchStore.estimateTick() < cargo.lockedUntil
		ring.Transparency = if locked then 0.85 else 0.6
		if cargo.pickupSeat and cargo.pickupProgress > 0 then
			local seat = MatchStore.seat(cargo.pickupSeat)
			local r = math.max(0.5, RulesConfig.cargoPickupRadius * cargo.pickupProgress)
			progress.Size = Vector3.new(0.12, r * 2, r * 2)
			progress.Color = Ui.sideColor(seat and seat.side)
			progress.CFrame = CFrame.new(pos.X, 0.42, pos.Z) * FLAT
		else
			progress.CFrame = HIDDEN
		end
	end
	anchor.CFrame = CFrame.new(pos.X, if cargo.carrier then 17 else 22, pos.Z)
	marker.billboard.Enabled = true
	local timeText = Lang.formatTime(secondsLeft)
	if cargo.carrier then
		local who = if mine then Lang.t("hud.you") else (if carrierSeat then Ui.sideSymbol(carrierSeat.side) else "")
		marker.button.Text = string.format("💎 %s %s\n%s", who, Lang.t("cargo.carrying"), timeText)
		marker.stroke.Color = Ui.sideColor(carrierSeat and carrierSeat.side)
		marker.stroke.Transparency = 0
	else
		marker.button.Text = string.format("💎 %s  %s", Lang.t("cargo.label"), timeText)
		marker.stroke.Color = CRYSTAL
		marker.stroke.Transparency = 0.3
	end
end

-- Info for the input layer: id of my carrier squad (tap selects it), or nil.
function CargoView.myCarrier(): number?
	local state = MatchStore.state
	local cargo = state and state.cargo
	if not cargo or not cargo.carrier then
		return nil
	end
	for _, squad in state.squads do
		if squad.id == cargo.carrier and squad.seat == MatchStore.mySeat() then
			return squad.id
		end
	end
	return nil
end

return CargoView
