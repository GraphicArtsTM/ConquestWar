--!strict
-- Road graph queries: access rules, shortest paths (precomputed per seat) and nearest nodes.
-- Pure Luau, used by the server simulation, the bots and the client route preview.

local MapConfig = require("../MapConfig")

local Graph = {}

local INF = math.huge
local nodes = MapConfig.nodes
local count = #nodes
local indexById: { [string]: number } = {}
for i, node in nodes do
	indexById[node.id] = i
end

-- A camp and the edges leading into it can only be used by the owner of that camp.
function Graph.isNodeAllowed(nodeId: string, seat: number): boolean
	local node = MapConfig.nodeById[nodeId]
	if not node then
		return false
	end
	return node.kind ~= "Base" or node.seat == seat
end

type Table = {
	dist: { { number } },
	nextHop: { { number } },
}

-- Floyd-Warshall per seat: 13 nodes, computed once at load.
local tables: { [number]: Table } = {}
for seat = 1, 4 do
	local dist: { { number } } = {}
	local nextHop: { { number } } = {}
	for i = 1, count do
		dist[i] = table.create(count, INF)
		nextHop[i] = table.create(count, 0)
		dist[i][i] = 0
		nextHop[i][i] = i
	end
	for _, edge in MapConfig.edges do
		if Graph.isNodeAllowed(edge.a, seat) and Graph.isNodeAllowed(edge.b, seat) then
			local a, b = indexById[edge.a], indexById[edge.b]
			dist[a][b] = edge.length
			dist[b][a] = edge.length
			nextHop[a][b] = b
			nextHop[b][a] = a
		end
	end
	for k = 1, count do
		for i = 1, count do
			local dik = dist[i][k]
			if dik < INF then
				for j = 1, count do
					local candidate = dik + dist[k][j]
					-- Strictly shorter only: keeps the result stable for equal routes.
					if candidate < dist[i][j] - 1e-9 then
						dist[i][j] = candidate
						nextHop[i][j] = nextHop[i][k]
					end
				end
			end
		end
	end
	tables[seat] = { dist = dist, nextHop = nextHop }
end

function Graph.distance(fromId: string, toId: string, seat: number): number
	local a, b = indexById[fromId], indexById[toId]
	if not a or not b then
		return INF
	end
	return tables[seat].dist[a][b]
end

-- Node ids from `fromId` to `toId` inclusive, or nil when unreachable for this seat.
function Graph.path(fromId: string, toId: string, seat: number): { string }?
	local a, b = indexById[fromId], indexById[toId]
	if not a or not b then
		return nil
	end
	local t = tables[seat]
	if t.dist[a][b] == INF then
		return nil
	end
	local result = { fromId }
	local current = a
	local guard = 0
	while current ~= b do
		current = t.nextHop[current][b]
		table.insert(result, nodes[current].id)
		guard += 1
		if guard > count then
			return nil
		end
	end
	return result
end

function Graph.nearestNode(x: number, z: number, seat: number): string
	local bestId = MapConfig.baseIdBySeat[seat]
	local bestD = INF
	for _, node in nodes do
		if Graph.isNodeAllowed(node.id, seat) then
			local d = (node.x - x) ^ 2 + (node.z - z) ^ 2
			if d < bestD then
				bestD = d
				bestId = node.id
			end
		end
	end
	return bestId
end

-- Closest point on a road segment.
function Graph.projectOnSegment(
	px: number,
	pz: number,
	ax: number,
	az: number,
	bx: number,
	bz: number
): (number, number, number)
	local abx, abz = bx - ax, bz - az
	local len2 = abx * abx + abz * abz
	local t = if len2 > 0 then math.clamp(((px - ax) * abx + (pz - az) * abz) / len2, 0, 1) else 0
	local qx, qz = ax + abx * t, az + abz * t
	return qx, qz, math.sqrt((px - qx) ^ 2 + (pz - qz) ^ 2)
end

-- Nearest point on any road the seat may use (seat = nil: any road). Returns the edge
-- end ids, the projected point and its distance from (px, pz).
function Graph.nearestEdgePoint(px: number, pz: number, seat: number?): (string, string, number, number, number)
	local bestA, bestB = "C", "C"
	local bestX, bestZ, bestD = 0, 0, INF
	for _, edge in MapConfig.edges do
		local allowed = seat == nil or (Graph.isNodeAllowed(edge.a, seat) and Graph.isNodeAllowed(edge.b, seat))
		if allowed then
			local a, b = MapConfig.nodeById[edge.a], MapConfig.nodeById[edge.b]
			local qx, qz, d = Graph.projectOnSegment(px, pz, a.x, a.z, b.x, b.z)
			if d < bestD - 1e-9 then
				bestA, bestB, bestX, bestZ, bestD = edge.a, edge.b, qx, qz, d
			end
		end
	end
	return bestA, bestB, bestX, bestZ, bestD
end

function Graph.dist2D(ax: number, az: number, bx: number, bz: number): number
	local dx, dz = ax - bx, az - bz
	return math.sqrt(dx * dx + dz * dz)
end

return Graph
