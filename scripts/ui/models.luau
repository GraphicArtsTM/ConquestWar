--!nocheck
-- Dumps the 3D models of the game's views headless (stage 8m), so a faction set can be looked
-- at without Studio: `lune run scripts/ui/models.luau <out.json> <item> [item...]`, where an
-- item is squad:<Guard|Ranger|Rider|Ram>:<army>, building:<type>:<army>[:level] or
-- hero:<army>. scripts/ui/render3d.js lays the items out in a row and paints them.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Sandbox = require("./sandbox")
Sandbox.mountProject(process.cwd)
local env = Sandbox.env
local Color3 = env.Color3

local out = process.args[1] or "models.json"
local SIDE = Color3.fromRGB(60, 110, 220)

local SquadView = Sandbox.require("Arena.SquadView")
local BuildingView = Sandbox.require("Arena.BuildingView")
local HeroView = Sandbox.require("Arena.HeroView")
local ArmyStage = Sandbox.require("Arena.ArmyStage")
local Instance = env.Instance

local function enumName(value): string
	local s = tostring(value)
	return string.match(s, "([^%.]+)$") or s
end

local items = {}
local camera_ = nil
for i = 2, #process.args do
	local parts = string.split(process.args[i], ":")
	local kind = parts[1]
	local model
	if kind == "squad" then
		model = SquadView.preview(parts[2], parts[3], SIDE)
	elseif kind == "building" then
		model = BuildingView.preview(parts[2], parts[3], SIDE, tonumber(parts[4]) or 1)
	elseif kind == "hero" then
		model = HeroView.preview(parts[2], SIDE)
	elseif kind == "stage" then
		-- stage 8n: a scene of the faction window, seen through its own camera:
		-- stage:<army>:<scene|portrait|hero|buildings|troops>
		local viewport = Instance.new("ViewportFrame")
		local camera = Instance.new("Camera")
		camera.FieldOfView = 40
		camera.Parent = viewport
		viewport.CurrentCamera = camera
		local which = parts[3] or "scene"
		if which == "scene" then
			ArmyStage.scene(viewport, nil, parts[2], SIDE)
			camera.CFrame = ArmyStage.camera(0, true)
		elseif which == "portrait" then
			ArmyStage.portrait(viewport, nil, parts[2], SIDE)
		else
			ArmyStage.tile(viewport, nil, parts[2], SIDE, which)
		end
		local l = ArmyStage.look(parts[2])
		local cf = camera.CFrame
		camera_ = {
			eye = { cf.Position.X, cf.Position.Y, cf.Position.Z },
			look = { cf.LookVector.X, cf.LookVector.Y, cf.LookVector.Z },
			fov = camera.FieldOfView,
			sky = { { l.skyTop.R, l.skyTop.G, l.skyTop.B }, { l.skyLow.R, l.skyLow.G, l.skyLow.B } },
			aspect = tonumber(parts[4]) or (if which == "scene" then 2.6 elseif which == "portrait" then 2.4 else 1.9),
		}
		model = viewport
	end
	local list = {}
	for _, p in model:GetDescendants() do
		if p:IsA("BasePart") and (p.Transparency or 0) < 1 then
			local cf = p.CFrame
			table.insert(list, {
				class = p.ClassName,
				size = { p.Size.X, p.Size.Y, p.Size.Z },
				cf = { cf:GetComponents() },
				color = { p.Color.R, p.Color.G, p.Color.B },
				material = enumName(p.Material),
				shape = if p:IsA("Part") then enumName(p.Shape) else "Block",
				transparency = p.Transparency or 0,
			})
		end
	end
	table.insert(items, { name = process.args[i], parts = list })
end
fs.writeFile(out, serde.encode("json", { items = items, camera = camera_ }))
print(#items .. " models -> " .. out)
