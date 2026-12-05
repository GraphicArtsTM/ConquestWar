--!strict
-- Final places. Order: influence, then the number of scoring payouts from the center,
-- then the number of side beacons that paid this seat in the last payout. Seats equal
-- on all three share a place (1, 1, 3, 4).

local Types = require("../Types")

local Ranking = {}

local function better(a: Types.SeatResult, b: Types.SeatResult): boolean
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
	return a.score == b.score
		and a.centerPayouts == b.centerPayouts
		and a.sideBeaconsLastPayout == b.sideBeaconsLastPayout
end

function Ranking.compute(seats: { Types.Seat }, endTick: number): Types.MatchResult
	local rows: { Types.SeatResult } = {}
	for _, seat in seats do
		table.insert(rows, {
			seatId = seat.seatId,
			place = 0,
			score = seat.score,
			centerPayouts = seat.stats.centerPayouts,
			sideBeaconsLastPayout = seat.stats.sideBeaconsLastPayout,
			centerPoints = seat.stats.centerPoints,
			sidePoints = seat.stats.sidePoints,
			captures = seat.stats.captures,
			deliveries = seat.stats.deliveries,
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
