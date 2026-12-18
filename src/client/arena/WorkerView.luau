--!nonstrict
-- Workers as small single figures in the owner's colour with an axe (wood) or a pick
-- (gold). They swing the tool while gathering and carry a log or a gold sack home.
-- Figures are pooled and moved with BulkMoveTo.

local Workspace = game:GetService("Workspace")

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local GroundHeight = require(script.Parent.GroundHeight)

local WorkerView = {}

-- stage 8z: the tool strikes (axe in a trunk, pick in the rock, hammer on a wall): Fx adds
-- chips, sparks and the sound there.
WorkerView.onStrike = nil :: ((Vector3, string) -> ())?

local HIDDEN = CFrame.new(0, -500, 0)
local SKIN = Color3.fromRGB(232, 196, 156)
local DARK = Color3.fromRGB(70, 62, 56)
local WOOD = Color3.fromRGB(120, 86, 54)
local METAL = Color3.fromRGB(176, 178, 184)
local GOLD = Color3.fromRGB(246, 200, 64)

-- Part indices: 1 legs, 2 body (tint), 3 head, 4 cap (tint), 5 handle, 6 tool head, 7 load
local folder: Folder
local pool: { any } = {}
local visuals: { [number]: any } = {}

local function newPart(size: Vector3, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	p.Size = size
	p.Color = color
	if shape then
		p.Shape = shape
	end
	p.CFrame = HIDDEN
	p.Parent = folder
	return p
end

local function acquire(color: Color3)
	local figure = table.remove(pool)
	if not figure then
		figure = {
			parts = {
				newPart(Vector3.new(0.9, 0.7, 0.6), DARK),
				newPart(Vector3.new(1.0, 1.3, 0.7), color),
				newPart(Vector3.new(0.8, 0.8, 0.8), SKIN, Enum.PartType.Ball),
				newPart(Vector3.new(0.9, 0.3, 0.9), color),
				newPart(Vector3.new(0.15, 1.5, 0.15), WOOD),
				newPart(Vector3.new(0.6, 0.35, 0.2), METAL),
				newPart(Vector3.new(0.7, 0.7, 1.6), WOOD),
			},
		}
	end
	figure.parts[2].Color = color
	figure.parts[4].Color = Color3.new(color.R * 0.75, color.G * 0.75, color.B * 0.75)
	return figure
end

local function release(figure)
	local parts, cframes = {}, {}
	for _, part in figure.parts do
		table.insert(parts, part)
		table.insert(cframes, HIDDEN)
	end
	Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	table.insert(pool, figure)
end

local function lerpAngle(a: number, b: number, t: number): number
	local diff = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + diff * t
end

function WorkerView.position(id: number): Vector3?
	local visual = visuals[id]
	if visual then
		return Vector3.new(visual.x, GroundHeight.at(visual.x, visual.z) + 1.5, visual.z)
	end
	return nil
end

function WorkerView.clear()
	for _, visual in visuals do
		release(visual.figure)
	end
	visuals = {}
end

function WorkerView.update(dt: number)
	local state = MatchStore.state
	if not state then
		return
	end
	local now = os.clock()
	local parts, cframes = {}, {}
	local seen = {}
	for _, w in state.workers do
		seen[w.id] = true
		local visual = visuals[w.id]
		if not visual then
			local seat = MatchStore.seat(w.seat)
			visual = {
				id = w.id,
				figure = acquire(Ui.sideColor(seat and seat.side)),
				yaw = math.atan2(-w.fx, -w.fz),
				x = w.x,
				z = w.z,
				born = now,
			}
			visuals[w.id] = visual
		end
		local x, z, fx, fz = MatchStore.workerPose(w.id)
		x, z = x or w.x, z or w.z
		visual.x, visual.z = x, z
		if fx and (fx ~= 0 or fz ~= 0) then
			visual.yaw = lerpAngle(visual.yaw, math.atan2(-fx, -(fz or -1)), math.clamp(dt * 10, 0, 1))
		end
		local rise = math.clamp((now - visual.born) / 0.4, 0, 1)
		local phase = now * 10 + w.id
		local bob = if w.moving then math.abs(math.sin(phase)) * 0.25 else 0
		local base = CFrame.new(x, GroundHeight.at(x, z) + bob + (rise - 1) * 3, z) * CFrame.Angles(0, visual.yaw, 0)
		local swing = 0
		local strike: string? = nil
		if w.state == "Gather" and not w.moving and w.carry <= 0 then
			local wave = math.sin(now * (if w.job == "Wood" then 9 else 11) + w.id)
			swing = wave * 0.9
			-- the blow lands at the bottom of the swing
			if visual.falling and visual.wave and wave > visual.wave then
				strike = if w.job == "Wood" then "chop" else "pick"
			end
			visual.falling = visual.wave ~= nil and wave < visual.wave
			visual.wave = wave
		elseif w.state == "Repair" and not w.moving then
			local wave = math.sin(now * 8 + w.id)
			swing = math.abs(wave) * 1.1 -- hammering
			if visual.wave and (wave >= 0) ~= (visual.wave >= 0) then
				strike = "hammer"
			end
			visual.wave = wave
		else
			visual.wave = nil
		end
		local isGold = w.job == "Gold"
		local p = visual.figure.parts
		p[6].Size = if isGold then Vector3.new(0.9, 0.18, 0.18) else Vector3.new(0.18, 0.45, 0.6)
		local carrying = w.carry > 0
		if carrying and w.moving then
			base *= CFrame.Angles(-0.12, 0, 0) -- stage 8z: bent under the load
		end
		local tool = base * CFrame.new(0.65, 1.6, -0.1) * CFrame.Angles(-0.6 + swing, 0, 0)
		if strike and WorkerView.onStrike and rise >= 1 then
			WorkerView.onStrike((tool * CFrame.new(0, 1.2, -0.6)).Position, strike)
		end
		local list = {
			base * CFrame.new(0, 0.35, 0),
			base * CFrame.new(0, 1.35, 0),
			base * CFrame.new(0, 2.4, 0),
			base * CFrame.new(0, 2.8, 0),
			if carrying then HIDDEN else tool * CFrame.new(0, 0.5, 0),
			if carrying then HIDDEN else tool * CFrame.new(0, 1.2, -0.15),
			if carrying then base * CFrame.new(0, 2.0, 0.6) * CFrame.Angles(0, math.rad(90), 0) else HIDDEN,
		}
		if carrying then
			p[7].Color = if w.job == "Wood" then WOOD else GOLD
			p[7].Size = if w.job == "Wood" then Vector3.new(0.6, 0.6, 1.7) else Vector3.new(0.9, 0.8, 0.9)
		end
		for i, part in p do
			table.insert(parts, part)
			table.insert(cframes, list[i])
		end
	end
	for id, visual in visuals do
		if not seen[id] then
			visual.dyingSince = visual.dyingSince or now
			local t = now - visual.dyingSince
			if t > 0.6 then
				release(visual.figure)
				visuals[id] = nil
			else
				local base = CFrame.new(visual.x, GroundHeight.at(visual.x, visual.z) - t * 2, visual.z)
					* CFrame.Angles(0, visual.yaw, 0)
					* CFrame.Angles(math.min(t * 4, 1.5), 0, 0)
				for i, part in visual.figure.parts do
					table.insert(parts, part)
					table.insert(cframes, if i <= 4 then base * CFrame.new(0, i * 0.6, 0) else HIDDEN)
				end
			end
		end
	end
	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function WorkerView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Workers"
	folder.Parent = Workspace
end

return WorkerView
