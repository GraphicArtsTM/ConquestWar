--!strict
-- Where a building may stand. One function for the server, the bots and the client's
-- placement preview, so the green/red ghost never disagrees with the server.
-- `buildings` may be simulation buildings or NetBuildings: only seat, btype, cx, cz,
-- built (and alive, when present) are read.

local Types = require("../Types")
local RulesConfig = require("../RulesConfig")
local MapConfig = require("../MapConfig")

type World = Types.World

local Placement = {}

local W = MapConfig.gridSize

export type BuildingLike = {
	seat: number,
	btype: Types.BuildingType,
	cx: number,
	cz: number,
	built: boolean,
	alive: boolean?,
}

local function center(b: BuildingLike): (number, number)
	return MapConfig.rectCenter(b.cx, b.cz, RulesConfig.buildings[b.btype].size)
end

-- Returns ok, error key ("bounds" | "blocked" | "beacon" | "zone" | "enemyNear" | "limit" | "requires").
-- The ground alone: inside the map, every cell free, clear of the beacons' rings (no zone, no
-- count, no owner rules). The training places its enemy watchtower with this (stage 9s).
function Placement.free(world: World, btype: Types.BuildingType, cx: number, cz: number): (boolean, string?)
	local stats = RulesConfig.buildings[btype]
	if not stats then
		return false, "badRequest"
	end
	local size = stats.size
	if cx < 1 or cz < 1 or cx + size > W - 1 or cz + size > W - 1 then
		return false, "bounds"
	end
	for z = cz, cz + size - 1 do
		for x = cx, cx + size - 1 do
			local i = MapConfig.index(x, z)
			if world.terrain[i] ~= 0 or world.occ[i] ~= 0 or world.slow[i] then
				return false, "blocked"
			end
		end
	end
	local x, z = MapConfig.rectCenter(cx, cz, size)
	local halfSpan = size * MapConfig.cellSize / 2
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local d = math.sqrt((node.x - x) ^ 2 + (node.z - z) ^ 2)
		if d < node.radius + halfSpan + 2 then
			return false, "beacon"
		end
	end
	return true, nil
end

function Placement.check(
	world: World,
	buildings: { BuildingLike },
	seatId: number,
	btype: Types.BuildingType,
	cx: number,
	cz: number
): (boolean, string?)
	local stats = RulesConfig.buildings[btype]
	if not stats or not stats.buildable then
		return false, "badRequest"
	end
	local free, why = Placement.free(world, btype, cx, cz)
	if not free then
		return false, why
	end
	local x, z = MapConfig.rectCenter(cx, cz, stats.size)
	local count = 0
	local hasRequired = stats.requires == nil
	local inZone = false
	for _, b in buildings do
		if b.alive ~= false then
			if b.seat == seatId then
				if b.btype == btype then
					count += 1
				end
				if b.built then
					if b.btype == stats.requires then
						hasRequired = true
					end
					local zone = RulesConfig.buildings[b.btype].zone
					if zone > 0 then
						local bx, bz = center(b)
						if (bx - x) ^ 2 + (bz - z) ^ 2 <= zone * zone then
							inZone = true
						end
					end
				end
			elseif btype == "Storehouse" then
				local bx, bz = center(b)
				local gap = RulesConfig.storehouseEnemyGap
				if (bx - x) ^ 2 + (bz - z) ^ 2 < gap * gap then
					return false, "enemyNear"
				end
			end
		end
	end
	if stats.limit and count >= stats.limit then
		return false, "limit"
	end
	if not hasRequired then
		return false, "requires"
	end
	if btype ~= "Storehouse" and not inZone then
		return false, "zone"
	end
	return true, nil
end

-- Spiral search for a valid spot near (x, z), used by the bots.
function Placement.findSpot(
	world: World,
	buildings: { BuildingLike },
	seatId: number,
	btype: Types.BuildingType,
	x: number,
	z: number,
	maxRadius: number
): (number?, number?)
	local size = RulesConfig.buildings[btype].size
	local ccx, ccz = MapConfig.cellOf(x, z)
	ccx -= size // 2
	ccz -= size // 2
	-- Leave a one-cell lane around bigger buildings so camps do not wall themselves in.
	local margin = if size >= 2 then 1 else 0
	for r = 0, maxRadius do
		for dz = -r, r do
			for dx = -r, r do
				if math.abs(dx) == r or math.abs(dz) == r then
					local cx, cz = ccx + dx, ccz + dz
					local ok = Placement.check(world, buildings, seatId, btype, cx, cz)
					if ok and margin > 0 then
						for mz = cz - margin, cz + size - 1 + margin do
							for mx = cx - margin, cx + size - 1 + margin do
								if
									(mx < cx or mx >= cx + size or mz < cz or mz >= cz + size)
									and MapConfig.inGrid(mx, mz)
								then
									local i = MapConfig.index(mx, mz)
									if world.occ[i] > 0 then
										ok = false
									end
								end
							end
						end
					end
					if ok then
						return cx, cz
					end
				end
			end
		end
	end
	return nil, nil
end

return Placement
