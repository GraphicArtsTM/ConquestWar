--!strict
-- Final places. Seats still standing come first, ordered by influence, then center
-- payouts, then side beacons in the last payout (equal on all three -> shared place).
-- Eliminated seats follow: whoever lasted longer places higher.
-- Team modes (2 v 2): a team is ranked as one side (influence summed, standing while one of
-- its seats stands, eliminated when its last seat fell) and every seat gets its team's place.

local Types = require("../Types")

local Ranking = {}

local function better(a: Types.SeatResult, b: Types.SeatResult): boolean
	if a.alive ~= b.alive then
		return a.alive
	end
	if not a.alive then
		local ta, tb = a.eliminatedTick or 0, b.eliminatedTick or 0
		if ta ~= tb then
			return ta > tb
		end
	end
	if a.score ~= b.score then
		return a.score > b.score
	end
	if a.centerPayouts ~= b.centerPayouts then
		return a.centerPayouts > b.centerPayouts
	end
	if a.sideBeaconsLastPayout ~= b.sideBeaconsLastPayout then
		return a.sideBeaconsLastPayout > b.sideBeaconsLastPayout
	end
	return false
end

local function tied(a: Types.SeatResult, b: Types.SeatResult): boolean
	return not better(a, b) and not better(b, a)
end

function Ranking.compute(seats: { Types.Seat }, endTick: number, teams: boolean?): Types.MatchResult
	local rows: { Types.SeatResult } = {}
	for _, seat in seats do
		table.insert(rows, {
			seatId = seat.seatId,
			team = seat.team,
			place = 0,
			score = seat.score,
			alive = seat.alive,
			eliminatedTick = seat.eliminatedTick,
			centerPayouts = seat.stats.centerPayouts,
			sideBeaconsLastPayout = seat.stats.sideBeaconsLastPayout,
			centerPoints = seat.stats.centerPoints,
			sidePoints = seat.stats.sidePoints,
			captures = seat.stats.captures,
			deliveries = seat.stats.deliveries,
			gathered = seat.stats.gathered,
			kills = seat.stats.kills,
			razed = seat.stats.razed,
			built = seat.stats.built,
			goldGathered = seat.stats.goldGathered,
			heroKills = seat.stats.heroKills,
			townHalls = seat.stats.townHalls,
			camps = seat.stats.camps,
			upgrades3 = seat.stats.upgrades3,
			heroManualTicks = seat.stats.heroManualTicks,
			mode = seat.mode,
			userId = seat.userId,
			name = seat.name,
			side = seat.side,
		})
	end
	if teams then
		return Ranking.teamResult(rows, endTick)
	end
	table.sort(rows, function(a, b)
		if better(a, b) then
			return true
		end
		if better(b, a) then
			return false
		end
		return a.seatId < b.seatId -- display order only, places stay shared
	end)
	for i, row in rows do
		if i > 1 and tied(rows[i - 1], row) then
			row.place = rows[i - 1].place
		else
			row.place = i
		end
	end
	return { endTick = endTick, places = rows }
end

-- Team table: one summary row per team ranked with the same rules, then every seat row
-- takes its team's place. Seats are listed team by team (best team first).
function Ranking.teamResult(rows: { Types.SeatResult }, endTick: number): Types.MatchResult
	local byTeam: { [number]: Types.SeatResult } = {}
	local teamRows: { Types.SeatResult } = {}
	for _, row in rows do
		local t = byTeam[row.team]
		if not t then
			t = table.clone(row)
			t.score, t.centerPayouts, t.sideBeaconsLastPayout = 0, 0, 0
			t.alive = false
			t.eliminatedTick = 0
			byTeam[row.team] = t
			table.insert(teamRows, t)
		end
		t.score += row.score
		t.centerPayouts += row.centerPayouts
		t.sideBeaconsLastPayout += row.sideBeaconsLastPayout
		t.alive = t.alive or row.alive
		t.eliminatedTick = math.max(t.eliminatedTick or 0, row.eliminatedTick or endTick)
		t.seatId = math.min(t.seatId, row.seatId)
	end
	table.sort(teamRows, function(a, b)
		if better(a, b) then
			return true
		end
		if better(b, a) then
			return false
		end
		return a.seatId < b.seatId
	end)
	local placeOf: { [number]: number } = {}
	local order: { [number]: number } = {}
	for i, t in teamRows do
		if i > 1 and tied(teamRows[i - 1], t) then
			t.place = teamRows[i - 1].place
		else
			t.place = i
		end
		placeOf[t.team] = t.place
		order[t.team] = i
	end
	for _, row in rows do
		row.place = placeOf[row.team]
	end
	table.sort(rows, function(a, b)
		if order[a.team] ~= order[b.team] then
			return order[a.team] < order[b.team]
		end
		if a.score ~= b.score then
			return a.score > b.score
		end
		return a.seatId < b.seatId
	end)
	return { endTick = endTick, places = rows }
end

return Ranking
