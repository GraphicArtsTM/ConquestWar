--!nonstrict
-- Flags for Shift-queued waypoints of my squads: a small pole with a number at every point a
-- squad will walk to after its current order. A flag goes away when the squad reaches it, gets
-- a plain order (the queue is dropped) or falls. Only the selected squads' flags are bright.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local GroundHeight = require(script.Parent.GroundHeight)
local Controller = require(script.Parent.Controller)

local QueueView = {}

local HIDDEN = CFrame.new(0, -500, 0)
local REACHED = 8 -- studs: a waypoint this close to its squad is done
local MAX_FLAGS = 40

local folder: Folder
local pool = {} -- { pole, billboard, label }
local used = 0

local function flag(i: number)
	local entry = pool[i]
	if entry then
		return entry
	end
	local pole = Instance.new("Part")
	pole.Anchored = true
	pole.CanCollide = false
	pole.CanQuery = false
	pole.CanTouch = false
	pole.CastShadow = false
	pole.Material = Enum.Material.Neon
	pole.Size = Vector3.new(0.25, 4, 0.25)
	pole.CFrame = HIDDEN
	pole.Parent = folder
	local billboard = Ui.make("BillboardGui", {
		Adornee = pole,
		Size = UDim2.fromOffset(22, 22),
		StudsOffset = Vector3.new(0, 3, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 400,
		ResetOnSpawn = false,
		Enabled = false,
		Parent = Players.LocalPlayer:WaitForChild("PlayerGui"),
	})
	local label = Ui.label({
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.2,
		FontFace = Ui.fontBold,
		TextSize = 13,
		Parent = billboard,
	})
	Ui.corner(11).Parent = label
	entry = { pole = pole, billboard = billboard, label = label }
	pool[i] = entry
	return entry
end

function QueueView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Queue"
	folder.Parent = Workspace
end

function QueueView.clear()
	for i = 1, used do
		pool[i].pole.CFrame = HIDDEN
		pool[i].billboard.Enabled = false
	end
	used = 0
end

function QueueView.update(_dt: number)
	local points = Controller.queuedPoints
	local selected = {}
	for _, squad in Controller.selectedSquads() do
		selected[squad.id] = true
	end
	local seat = MatchStore.seat(MatchStore.mySeat())
	local color = Ui.sideColor(seat and seat.side)
	local n = 0
	for id, list in points do
		local squad = MatchStore.squad(id)
		if not squad then
			points[id] = nil
			continue
		end
		local x, z = MatchStore.squadPose(id)
		x, z = x or squad.x, z or squad.z
		local first = list[1]
		if first and (first.x - x) ^ 2 + (first.z - z) ^ 2 < REACHED * REACHED then
			table.remove(list, 1)
		end
		if #list == 0 then
			points[id] = nil
			continue
		end
		for i, p in list do
			if n >= MAX_FLAGS then
				break
			end
			n += 1
			local entry = flag(n)
			entry.pole.CFrame = CFrame.new(p.x, GroundHeight.at(p.x, p.z) + 2, p.z)
			entry.pole.Color = color
			entry.pole.Transparency = if selected[id] then 0.1 else 0.6
			entry.billboard.Enabled = selected[id] == true
			entry.label.Text = tostring(i)
			entry.label.TextColor3 = color
		end
	end
	for i = n + 1, used do
		pool[i].pole.CFrame = HIDDEN
		pool[i].billboard.Enabled = false
	end
	used = n
end

return QueueView
