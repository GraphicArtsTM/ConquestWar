--!strict
-- Light snow around the camera: in the lobby while the winter event runs (stage 7l: event
-- decoration), on the battlefield only on a winter map (stage 7u: the Frost Vale), so the
-- other maps look the same all year. The desert canyon (stage 9m) gets a warm light, a sandy
-- haze and a few motes of dust drifting on the wind instead. Purely visual and soft: it never
-- hides units or markers.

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
local dustPart: Part? = nil
local dust: ParticleEmitter? = nil

-- Motes of warm dust drifting sideways across the view (the desert canyon).
local function buildDust(): (Part, ParticleEmitter)
	local p = Instance.new("Part")
	p.Name = "DesertDust"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.new(180, 30, 180)
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	e.Color = ColorSequence.new(Color3.fromRGB(246, 222, 180))
	e.LightEmission = 0.15
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.45) })
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.25, 0.55),
		NumberSequenceKeypoint.new(0.75, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Lifetime = NumberRange.new(5, 8)
	e.Rate = 26
	e.Speed = NumberRange.new(5, 9)
	e.SpreadAngle = Vector2.new(25, 10)
	e.EmissionDirection = Enum.NormalId.Right
	e.Acceleration = Vector3.new(0.6, 0.2, 0.4)
	e.RotSpeed = NumberRange.new(-30, 30)
	e.Parent = p
	p.Parent = workspace
	return p, e
end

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

-- The light of the map: colder on a winter map (stage 7u: a blue tint and a paler haze),
-- warmer in the desert (stage 9m: a golden tint, a sandy haze); the server's light comes back
-- on the other maps. Only this client's Lighting changes.
local THEMES = {
	cold = { tint = Color3.fromRGB(238, 244, 255), saturation = -0.04, air = Color3.fromRGB(214, 226, 240) },
	warm = { tint = Color3.fromRGB(255, 240, 220), saturation = 0.06, air = Color3.fromRGB(232, 204, 164) },
}
local theme: string? = "?"
local saved: { [string]: any } = {}
local function setTheme(name: string?)
	if theme == name then
		return
	end
	theme = name
	local tint = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	local air = Lighting:FindFirstChildOfClass("Atmosphere")
	if tint and saved.tint == nil then
		saved.tint, saved.saturation = tint.TintColor, tint.Saturation
	end
	if air and saved.air == nil then
		saved.air, saved.haze = air.Color, air.Haze
	end
	local look = if name then THEMES[name] else nil
	if tint and saved.tint then
		tint.TintColor = if look then look.tint else saved.tint
		tint.Saturation = if look then look.saturation else saved.saturation
	end
	if air and saved.air then
		air.Color = if look then look.air else saved.air
		air.Haze = if name == "warm" then math.max(saved.haze, 1.4) else saved.haze
	end
end

function Weather.start()
	local snowing = false
	local dusty = false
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
			local desertMap = MatchStore.world ~= nil and MapConfig.current.desert == true
			setTheme(if winterMap then "cold" elseif desertMap then "warm" else nil)
			if snowing and not part then
				part, emitter = build()
			end
			if emitter then
				emitter.Enabled = snowing
			end
			-- the same setting turns the weather of every map on and off
			dusty = desertMap and settings.snow ~= false
			if dusty and not dustPart then
				dustPart, dust = buildDust()
			end
			if dust then
				dust.Enabled = dusty
			end
		end
		local camera = workspace.CurrentCamera
		if snowing and part and camera then
			-- above the point the camera looks at, so the snow falls through the view
			local focus = camera.Focus.Position
			part.CFrame = CFrame.new(focus.X, focus.Y + 45, focus.Z)
		end
		if dusty and dustPart and camera then
			local focus = camera.Focus.Position
			dustPart.CFrame = CFrame.new(focus.X - 40, focus.Y + 10, focus.Z)
		end
	end)
end

return Weather
