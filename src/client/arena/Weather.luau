--!strict
-- Light snow around the camera: in the lobby while the winter event runs (stage 7l: event
-- decoration), on the battlefield only on a winter map (stage 7u: the Frost Vale), so the
-- other maps look the same all year. Purely visual and soft: it never hides units or markers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Events = require(Shared:WaitForChild("Events"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local MatchStore = require(script.Parent.MatchStore)

local Weather = {}

local CHECK_SECONDS = 2

local part: Part? = nil
local emitter: ParticleEmitter? = nil

local function build(): (Part, ParticleEmitter)
	local p = Instance.new("Part")
	p.Name = "EventSnow"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.new(160, 1, 160)
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = ColorSequence.new(Color3.fromRGB(245, 250, 255))
	e.LightEmission = 0.3
	e.Size = NumberSequence.new(0.35)
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.15, 0.35),
		NumberSequenceKeypoint.new(0.85, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Lifetime = NumberRange.new(6, 9)
	e.Rate = 90
	e.Speed = NumberRange.new(6, 9)
	e.SpreadAngle = Vector2.new(12, 12)
	e.EmissionDirection = Enum.NormalId.Bottom
	e.Acceleration = Vector3.new(1.5, 0, 0.5)
	e.RotSpeed = NumberRange.new(-40, 40)
	e.Parent = p
	p.Parent = workspace
	return p, e
end

local function season(): string?
	local event = Events.eventAt(workspace:GetServerTimeNow())
	return if event then event.id else nil
end

-- A colder light on a winter map (stage 7u): a blue tint and a paler haze; the server's light
-- comes back on the other maps. Only this client's Lighting changes.
local cold: boolean? = nil
local warm: { [string]: any } = {}
local function setCold(on: boolean)
	if cold == on then
		return
	end
	cold = on
	local tint = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	local air = Lighting:FindFirstChildOfClass("Atmosphere")
	if on then
		if tint then
			warm.tint, warm.saturation = tint.TintColor, tint.Saturation
			tint.TintColor = Color3.fromRGB(238, 244, 255)
			tint.Saturation = -0.04
		end
		if air then
			warm.air = air.Color
			air.Color = Color3.fromRGB(214, 226, 240)
		end
	else
		if tint and warm.tint then
			tint.TintColor, tint.Saturation = warm.tint, warm.saturation
		end
		if air and warm.air then
			air.Color = warm.air
		end
	end
end

function Weather.start()
	local snowing = false
	local nextCheck = 0
	RunService.RenderStepped:Connect(function()
		local clock = os.clock()
		if clock >= nextCheck then
			nextCheck = clock + CHECK_SECONDS
			local settings = (MatchStore.profile or {}).settings or {}
			-- a battlefield is shown: its map decides; otherwise (the lobby) the event does
			local winterMap = MatchStore.world ~= nil and MapConfig.current.winter == true
			local wanted = if MatchStore.world ~= nil then winterMap else season() == "winter"
			snowing = wanted and settings.snow ~= false -- the setting (stage 7m)
			setCold(winterMap)
			if snowing and not part then
				part, emitter = build()
			end
			if emitter then
				emitter.Enabled = snowing
			end
		end
		local camera = workspace.CurrentCamera
		if snowing and part and camera then
			-- above the point the camera looks at, so the snow falls through the view
			local focus = camera.Focus.Position
			part.CFrame = CFrame.new(focus.X, focus.Y + 45, focus.Z)
		end
	end)
end

return Weather
