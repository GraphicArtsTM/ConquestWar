--!strict
-- Final places. Seats still standing come first, ordered by influence, then center
-- payouts, then side beacons in the last payout (equal on all three -> shared place).
-- Eliminated seats follow: whoever lasted longer places higher.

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

function Ranking.compute(seats: { Types.Seat }, endTick: number): Types.MatchResult
	local rows: { Types.SeatResult } = {}
	for _, seat in seats do
		table.insert(rows, {
			seatId = seat.seatId,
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
			mode = seat.mode,
			userId = seat.userId,
			name = seat.name,
			side = seat.side,
		})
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

return Ranking
