--!nonstrict
-- The sound of the world under the music (stage 9b): loops of the ambience sheet whose levels
-- follow what is around the camera. A meadow with birds (a winter wind on Frost Vale), running
-- water near rivers, fords and the sea, and the din of a battle near the view, which grows
-- with the fighting there and drowns the birds. Silent outside a match and in the training.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AudioConfig = require(Shared:WaitForChild("AudioConfig"))
local MapConfig = require(Shared:WaitForChild("MapConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Sfx = require(Common:WaitForChild("Sfx"))

local MatchStore = require(script.Parent.MatchStore)
local SquadView = require(script.Parent.SquadView)

local Ambience = {}

local BATTLE_REACH = 150 -- studs from the view's focus a blow is heard in the din
local BATTLE_FADE = 1.6 -- seconds for the din to settle when the fighting stops
local WATER_REACH = 70 -- studs around the focus looked at for water
local RATE = 0.8 -- level change per second (the loops glide, they never jump)

local battle = 0 -- 0..1: blows near the view, decaying
local water = 0
local waterAt = 0
local levels: { [string]: number } = {}
local sounds: { [string]: Sound } = {}

-- Share of water cells within WATER_REACH of a point (every other cell: cheap).
local function waterNear(world, x: number, z: number): number
	if not world or not world.terrain then
		return 0
	end
	local cx, cz = MapConfig.cellOf(x, z)
	local r = math.ceil(WATER_REACH / world.cell)
	local wet, all = 0, 0
	for dz = -r, r, 2 do
		for dx = -r, r, 2 do
			if dx * dx + dz * dz <= r * r then
				local nx, nz = cx + dx, cz + dz
				all += 1
				if MapConfig.inGrid(nx, nz) then
					local i = MapConfig.index(nx, nz)
					-- frozen water is quiet: only open water and fords babble
					if (world.terrain[i] == 3 or world.slow[i]) and not (world.ice and world.ice[i]) then
						wet += 1
					end
				end
			end
		end
	end
	return if all > 0 then wet / all * 2.5 else 0 -- a river across the view is a lot of sound
end

local function onEvents(events)
	local camera = Workspace.CurrentCamera
	if not camera then
		return
	end
	local focus = camera.Focus.Position
	for _, event in events do
		if event.kind == "attack" and event.a then
			local visual = SquadView.visual(event.a)
			if visual then
				local d = Vector3.new(visual.x - focus.X, 0, visual.z - focus.Z).Magnitude
				if d < BATTLE_REACH then
					battle = math.min(1, battle + 0.07 * (1 - d / BATTLE_REACH))
				end
			end
		end
	end
end

-- How hard the fighting near the view is, 0..1 (the match music gives way to it, stage 9d).
function Ambience.fight(): number
	return battle
end

function Ambience.start()
	MatchStore.eventsReceived:connect(onEvents)
end

function Ambience.update(dt: number)
	local state = MatchStore.state
	local live = state ~= nil and MatchStore.world ~= nil and not MatchStore.isTutorial()
	local camera = Workspace.CurrentCamera
	battle *= math.exp(-dt / BATTLE_FADE)
	local targets
	if live and camera then
		local focus = camera.Focus.Position
		local now = os.clock()
		if now - waterAt > 0.3 then
			waterAt = now
			water = waterNear(MatchStore.world, focus.X, focus.Z)
		end
		local away = (camera.CFrame.Position - focus).Magnitude
		local zoom = math.clamp((away - 60) / 190, 0, 1)
		targets = AudioConfig.ambienceLevels(MatchStore.world.map, water, battle, zoom)
	else
		targets = {}
	end
	for _, region in AudioConfig.ambience.loops do
		local target = targets[region] or 0
		local level = levels[region] or 0
		if level < target then
			level = math.min(target, level + RATE * dt * 0.5)
		else
			level = math.max(target, level - RATE * dt)
		end
		levels[region] = level
		-- a loop is made only once it is wanted (and the sheet has loaded)
		local sound = sounds[region]
		if not sound and level > 0 then
			sound = Sfx.loop(region)
			sounds[region] = sound
		end
		if sound then
			sound.Volume = level
		end
	end
end

return Ambience
