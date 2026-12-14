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

local function enumName(value): string
	local s = tostring(value)
	return string.match(s, "([^%.]+)$") or s
end

local items = {}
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
fs.writeFile(out, serde.encode("json", { items = items }))
print(#items .. " models -> " .. out)
