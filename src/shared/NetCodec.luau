--!strict
-- Compact network form of NetState. Squads, workers and buildings are packed into
-- buffers (15-20 bytes each) so that a late-game state with ~100 workers and ~80
-- buildings fits easily into 10 updates per second. decode() returns the same tables
-- as MatchSim.toNetState, so the client code never sees the packing.

local Types = require("./Types")
local MapConfig = require("./MapConfig")

local NetCodec = {}

local UNIT_TYPES = { "Guard", "Ranger", "Rider", "Ram" }
local MODES = { "Hold", "MoveTo", "Follow", "ReturnBase", "Attack" }
local WORKER_STATES = { "Idle", "ToRes", "Gather", "ToDrop", "Repair" }
local JOBS = { "Gold", "Wood" }
local BUILDING_TYPES = { "TownHall", "House", "Storehouse", "Barracks", "Stable", "Forge", "Tower", "Palisade" }
local TRAIN_KINDS = { "Worker", "Guard", "Ranger", "Rider", "Ram" }
local RESEARCH = {
	"Axes",
	"Picks",
	"Weapons1",
	"Weapons2",
	"Armor1",
	"Armor2",
	"Masonry",
	"HeroSword1",
	"HeroSword2",
	"HeroArmor1",
	"HeroArmor2",
	"HeroVitality1",
	"HeroVitality2",
}
local TAGS = { "POINT", "CARGO", "BASE", "FOLLOW" } -- 1..4, beacons 5..9, building 10

local function indexOf(list: { string }, value: string?): number
	if value == nil then
		return 0
	end
	return table.find(list, value) or 0
end

local function pos(v: number): number
	return math.clamp(math.floor(v * 10 + 0.5), -32768, 32767)
end

local function dir(v: number): number
	return math.clamp(math.floor(v * 100 + 0.5), -128, 127)
end

local function frac(v: number): number
	return math.clamp(math.floor(v * 255 + 0.5), 0, 255)
end

local SQUAD = 20
local WORKER = 15
local BUILDING = 25

local function encodeTarget(target: string?): (number, number)
	if target == nil then
		return 0, 0
	end
	local i = table.find(TAGS, target)
	if i then
		return i, 0
	end
	local b = table.find(MapConfig.beaconIds, target)
	if b then
		return 4 + b, 0
	end
	local first = string.sub(target, 1, 1)
	if first == "B" or first == "N" then
		local id = tonumber(string.sub(target, 2))
		if id then
			return if first == "B" then 10 else 11, id
		end
	end
	return 0, 0
end

local function decodeTarget(code: number, id: number): string?
	if code == 0 then
		return nil
	elseif code <= 4 then
		return TAGS[code]
	elseif code <= 9 then
		return MapConfig.beaconIds[code - 4]
	end
	return (if code == 11 then "N" else "B") .. id
end

function NetCodec.encode(state: Types.NetState): { [string]: any }
	local squads = buffer.create(#state.squads * SQUAD)
	local targets: { number } = {}
	for i, s in state.squads do
		local o = (i - 1) * SQUAD
		local code, bid = encodeTarget(s.target)
		buffer.writeu32(squads, o, s.id)
		buffer.writeu8(squads, o + 4, s.seat)
		buffer.writeu8(squads, o + 5, indexOf(UNIT_TYPES, s.unitType))
		buffer.writeu16(squads, o + 6, math.clamp(math.ceil(s.hp), 0, 65535))
		buffer.writeu16(squads, o + 8, math.clamp(math.ceil(s.maxHp), 0, 65535))
		buffer.writei16(squads, o + 10, pos(s.x))
		buffer.writei16(squads, o + 12, pos(s.z))
		buffer.writei8(squads, o + 14, dir(s.fx))
		buffer.writei8(squads, o + 15, dir(s.fz))
		buffer.writeu8(squads, o + 16, indexOf(MODES, s.mode) + (if s.moving then 128 else 0))
		buffer.writeu8(squads, o + 17, code)
		buffer.writeu8(squads, o + 18, math.clamp(s.rank or 0, 0, 255))
		buffer.writeu8(squads, o + 19, math.clamp(s.tier or 0, 0, 255))
		if code == 10 or code == 11 then
			-- Attacked building / camp ids go to a side list, in squad order.
			table.insert(targets, bid)
		end
	end
	local workers = buffer.create(#state.workers * WORKER)
	for i, w in state.workers do
		local o = (i - 1) * WORKER
		buffer.writeu32(workers, o, w.id)
		buffer.writeu8(workers, o + 4, w.seat)
		buffer.writei16(workers, o + 5, pos(w.x))
		buffer.writei16(workers, o + 7, pos(w.z))
		buffer.writei8(workers, o + 9, dir(w.fx))
		buffer.writei8(workers, o + 10, dir(w.fz))
		buffer.writeu8(workers, o + 11, indexOf(WORKER_STATES, w.state))
		buffer.writeu8(workers, o + 12, indexOf(JOBS, w.job))
		buffer.writeu8(workers, o + 13, math.clamp(math.floor(w.carry), 0, 255))
		buffer.writeu8(workers, o + 14, if w.moving then 1 else 0)
	end
	local buildings = buffer.create(#state.buildings * BUILDING)
	for i, b in state.buildings do
		local o = (i - 1) * BUILDING
		buffer.writeu32(buildings, o, b.id)
		buffer.writeu8(buildings, o + 4, b.seat)
		buffer.writeu8(buildings, o + 5, indexOf(BUILDING_TYPES, b.btype))
		buffer.writeu8(buildings, o + 6, b.cx)
		buffer.writeu8(buildings, o + 7, b.cz)
		buffer.writeu16(buildings, o + 8, math.clamp(b.hp, 0, 65535))
		buffer.writeu16(buildings, o + 10, math.clamp(b.maxHp, 0, 65535))
		buffer.writeu8(buildings, o + 12, (if b.built then 1 else 0) + (if b.repair then 2 else 0))
		buffer.writeu8(buildings, o + 13, frac(b.progress))
		buffer.writeu8(buildings, o + 14, indexOf(TRAIN_KINDS, b.queueKind))
		buffer.writeu8(buildings, o + 15, frac(b.queueProgress))
		buffer.writeu8(buildings, o + 16, b.queueLength)
		buffer.writeu8(buildings, o + 17, indexOf(RESEARCH, b.research))
		buffer.writeu8(buildings, o + 18, frac(b.researchProgress))
		buffer.writei16(buildings, o + 19, pos(b.rallyX))
		buffer.writei16(buildings, o + 21, pos(b.rallyZ))
		buffer.writeu8(buildings, o + 23, math.clamp(b.level or 1, 0, 255))
		buffer.writeu8(buildings, o + 24, frac(b.upgradeProgress or 0))
	end
	return {
		matchId = state.matchId,
		tick = state.tick,
		phase = state.phase,
		seats = state.seats,
		beacons = state.beacons,
		mines = state.mines,
		cargo = state.cargo,
		camps = state.camps,
		sq = squads,
		sqt = targets,
		wk = workers,
		bd = buildings,
	}
end

local function decodeSquads(sq: buffer, targets: { number }): { Types.NetSquad }
	local squads: { Types.NetSquad } = {}
	local nextTarget = 1
	for i = 1, buffer.len(sq) // SQUAD do
		local o = (i - 1) * SQUAD
		local modeByte = buffer.readu8(sq, o + 16)
		local code = buffer.readu8(sq, o + 17)
		local bid = 0
		if code == 10 or code == 11 then
			bid = targets[nextTarget] or 0
			nextTarget += 1
		end
		table.insert(squads, {
			id = buffer.readu32(sq, o),
			seat = buffer.readu8(sq, o + 4),
			unitType = UNIT_TYPES[buffer.readu8(sq, o + 5)] :: any,
			hp = buffer.readu16(sq, o + 6),
			maxHp = buffer.readu16(sq, o + 8),
			x = buffer.readi16(sq, o + 10) / 10,
			z = buffer.readi16(sq, o + 12) / 10,
			fx = buffer.readi8(sq, o + 14) / 100,
			fz = buffer.readi8(sq, o + 15) / 100,
			mode = MODES[modeByte % 128] :: any,
			target = decodeTarget(code, bid),
			moving = modeByte >= 128,
			rank = buffer.readu8(sq, o + 18),
			tier = buffer.readu8(sq, o + 19),
		})
	end
	return squads
end

local function decodeWorkers(wk: buffer): { Types.NetWorker }
	local workers: { Types.NetWorker } = {}
	for i = 1, buffer.len(wk) // WORKER do
		local o = (i - 1) * WORKER
		table.insert(workers, {
			id = buffer.readu32(wk, o),
			seat = buffer.readu8(wk, o + 4),
			x = buffer.readi16(wk, o + 5) / 10,
			z = buffer.readi16(wk, o + 7) / 10,
			fx = buffer.readi8(wk, o + 9) / 100,
			fz = buffer.readi8(wk, o + 10) / 100,
			state = WORKER_STATES[buffer.readu8(wk, o + 11)] :: any,
			job = JOBS[buffer.readu8(wk, o + 12)] :: any,
			carry = buffer.readu8(wk, o + 13),
			moving = buffer.readu8(wk, o + 14) == 1,
		})
	end
	return workers
end

local function decodeBuildings(bd: buffer): { Types.NetBuilding }
	local buildings: { Types.NetBuilding } = {}
	for i = 1, buffer.len(bd) // BUILDING do
		local o = (i - 1) * BUILDING
		local queueKind = buffer.readu8(bd, o + 14)
		local research = buffer.readu8(bd, o + 17)
		local flags = buffer.readu8(bd, o + 12)
		table.insert(buildings, {
			id = buffer.readu32(bd, o),
			seat = buffer.readu8(bd, o + 4),
			btype = BUILDING_TYPES[buffer.readu8(bd, o + 5)] :: any,
			cx = buffer.readu8(bd, o + 6),
			cz = buffer.readu8(bd, o + 7),
			hp = buffer.readu16(bd, o + 8),
			maxHp = buffer.readu16(bd, o + 10),
			built = flags % 2 == 1,
			repair = flags >= 2,
			progress = buffer.readu8(bd, o + 13) / 255,
			queueKind = if queueKind > 0 then TRAIN_KINDS[queueKind] :: any else nil,
			queueProgress = buffer.readu8(bd, o + 15) / 255,
			queueLength = buffer.readu8(bd, o + 16),
			research = if research > 0 then RESEARCH[research] :: any else nil,
			researchProgress = buffer.readu8(bd, o + 18) / 255,
			rallyX = buffer.readi16(bd, o + 19) / 10,
			rallyZ = buffer.readi16(bd, o + 21) / 10,
			level = buffer.readu8(bd, o + 23),
			upgradeProgress = buffer.readu8(bd, o + 24) / 255,
		})
	end
	return buildings
end

function NetCodec.decode(packed: { [string]: any }): Types.NetState
	return {
		matchId = packed.matchId,
		tick = packed.tick,
		phase = packed.phase,
		seats = packed.seats,
		squads = decodeSquads(packed.sq, packed.sqt or {}),
		workers = decodeWorkers(packed.wk),
		buildings = decodeBuildings(packed.bd),
		beacons = packed.beacons,
		mines = packed.mines or {},
		cargo = packed.cargo,
		camps = packed.camps or {},
	}
end

-- Delta stream ------------------------------------------------------------------------------------
-- The server sends a keyframe (everything) now and then and, in between, only what changed:
-- squad / worker / building records whose bytes differ from the last packet, the ids that
-- disappeared, and the seats, beacons, mines, cargo and camps only when they changed. Remote
-- events arrive reliably and in order, so a client that holds packet N applies N + 1; one that
-- does not (it just joined) waits for the next keyframe.

local TABLE_FIELDS = { "seats", "beacons", "mines", "cargo", "camps" }

-- A deterministic text of a plain table (sorted keys), to tell whether it changed.
local function signature(value: any): string
	local kind = type(value)
	if kind ~= "table" then
		return tostring(value)
	end
	local keys = {}
	for key in value do
		table.insert(keys, key)
	end
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)
	local parts = table.create(#keys)
	for _, key in keys do
		table.insert(parts, tostring(key) .. "=" .. signature(value[key]))
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

export type EncodeStream = {
	seq: number,
	records: { [string]: { [number]: string } },
	signatures: { [string]: string },
}

function NetCodec.newEncodeStream(): EncodeStream
	return { seq = 0, records = { sq = {}, wk = {}, bd = {} }, signatures = {} }
end

-- Records of `buf` that differ from `prev` (by id), in a new buffer; and the ids now gone.
local function diffRecords(
	buf: buffer,
	size: number,
	targets: { number }?,
	prev: { [number]: string }
): (buffer, { number }, { number }, { [number]: string })
	local now: { [number]: string } = {}
	local changed: { number } = {}
	local outTargets: { number } = {}
	local nextTarget = 1
	for i = 1, buffer.len(buf) // size do
		local o = (i - 1) * size
		local id = buffer.readu32(buf, o)
		local record = buffer.readstring(buf, o, size)
		local extra: number? = nil
		if targets then
			local code = buffer.readu8(buf, o + 17)
			if code == 10 or code == 11 then
				extra = targets[nextTarget] or 0
				nextTarget += 1
				record ..= "#" .. tostring(extra)
			end
		end
		now[id] = record
		if prev[id] ~= record then
			table.insert(changed, o)
			if extra then
				table.insert(outTargets, extra)
			end
		end
	end
	local gone: { number } = {}
	for id in prev do
		if not now[id] then
			table.insert(gone, id)
		end
	end
	table.sort(gone)
	local out = buffer.create(#changed * size)
	for k, o in changed do
		buffer.copy(out, (k - 1) * size, buf, o, size)
	end
	return out, outTargets, gone, now
end

function NetCodec.encodeDelta(stream: EncodeStream, state: Types.NetState, keyframe: boolean): { [string]: any }
	local full = NetCodec.encode(state)
	stream.seq += 1
	local packet: { [string]: any } = {
		matchId = state.matchId,
		tick = state.tick,
		phase = state.phase,
		seq = stream.seq,
	}
	if keyframe then
		for key, value in full do
			packet[key] = value
		end
		packet.kf = true
	else
		packet.base = stream.seq - 1
	end
	local sqOut, sqT, sqGone, sqNow = diffRecords(full.sq, SQUAD, full.sqt, stream.records.sq)
	local wkOut, _, wkGone, wkNow = diffRecords(full.wk, WORKER, nil, stream.records.wk)
	local bdOut, _, bdGone, bdNow = diffRecords(full.bd, BUILDING, nil, stream.records.bd)
	stream.records.sq, stream.records.wk, stream.records.bd = sqNow, wkNow, bdNow
	for _, key in TABLE_FIELDS do
		local sig = signature(full[key])
		if keyframe or sig ~= stream.signatures[key] then
			stream.signatures[key] = sig
			if not keyframe then
				packet[key] = full[key]
				if full[key] == nil then
					packet[key .. "None"] = true
				end
			end
		end
	end
	if not keyframe then
		packet.sq, packet.sqt, packet.sqGone = sqOut, sqT, sqGone
		packet.wk, packet.wkGone = wkOut, wkGone
		packet.bd, packet.bdGone = bdOut, bdGone
	end
	return packet
end

export type DecodeStream = {
	seq: number?,
	squads: { [number]: Types.NetSquad },
	workers: { [number]: Types.NetWorker },
	buildings: { [number]: Types.NetBuilding },
	tables: { [string]: any },
}

function NetCodec.newDecodeStream(): DecodeStream
	return { seq = nil, squads = {}, workers = {}, buildings = {}, tables = {} }
end

local function byId<T>(map: { [number]: T }): { T }
	local list: { any } = {}
	for _, item in map do
		table.insert(list, item)
	end
	table.sort(list, function(a, b)
		return a.id < b.id
	end)
	return list
end

-- The full state after this packet, or nil while waiting for a keyframe.
function NetCodec.decodeDelta(stream: DecodeStream, packet: { [string]: any }): Types.NetState?
	if packet.kf then
		local state = NetCodec.decode(packet)
		stream.seq = packet.seq
		table.clear(stream.squads)
		table.clear(stream.workers)
		table.clear(stream.buildings)
		for _, s in state.squads do
			stream.squads[s.id] = s
		end
		for _, w in state.workers do
			stream.workers[w.id] = w
		end
		for _, b in state.buildings do
			stream.buildings[b.id] = b
		end
		for _, key in TABLE_FIELDS do
			stream.tables[key] = packet[key]
		end
		return state
	end
	if stream.seq == nil or packet.base ~= stream.seq then
		return nil
	end
	stream.seq = packet.seq
	for _, s in decodeSquads(packet.sq, packet.sqt or {}) do
		stream.squads[s.id] = s
	end
	for _, id in packet.sqGone or {} do
		stream.squads[id] = nil
	end
	for _, w in decodeWorkers(packet.wk) do
		stream.workers[w.id] = w
	end
	for _, id in packet.wkGone or {} do
		stream.workers[id] = nil
	end
	for _, b in decodeBuildings(packet.bd) do
		stream.buildings[b.id] = b
	end
	for _, id in packet.bdGone or {} do
		stream.buildings[id] = nil
	end
	for _, key in TABLE_FIELDS do
		if packet[key] ~= nil then
			stream.tables[key] = packet[key]
		elseif packet[key .. "None"] then
			stream.tables[key] = nil
		end
	end
	return {
		matchId = packet.matchId,
		tick = packet.tick,
		phase = packet.phase,
		seats = stream.tables.seats,
		squads = byId(stream.squads),
		workers = byId(stream.workers),
		buildings = byId(stream.buildings),
		beacons = stream.tables.beacons,
		mines = stream.tables.mines or {},
		cargo = stream.tables.cargo,
		camps = stream.tables.camps or {},
	}
end

-- Tree cells as a buffer of u16 (cell index - 1 fits: 128 * 128 = 16384).
function NetCodec.encodeCells(cells: { number }): buffer
	local b = buffer.create(#cells * 2)
	for i, cell in cells do
		buffer.writeu16(b, (i - 1) * 2, cell - 1)
	end
	return b
end

function NetCodec.decodeCells(b: buffer): { number }
	local cells = {}
	for i = 1, buffer.len(b) // 2 do
		table.insert(cells, buffer.readu16(b, (i - 1) * 2) + 1)
	end
	return cells
end

return NetCodec
