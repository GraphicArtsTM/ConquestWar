--!strict
-- Event decoration (stage 7l): light snow around the camera while the winter event runs, in
-- the lobby and in matches. Purely visual and soft: it never hides units or markers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Events = require(Shared:WaitForChild("Events"))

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

function Weather.start()
	local snowing = false
	local nextCheck = 0
	RunService.RenderStepped:Connect(function()
		local clock = os.clock()
		if clock >= nextCheck then
			nextCheck = clock + CHECK_SECONDS
			local settings = (MatchStore.profile or {}).settings or {}
			snowing = season() == "winter" and settings.snow ~= false -- the setting (stage 7m)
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
