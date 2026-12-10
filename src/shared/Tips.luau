--!strict
-- A tip after a match (stage 7w): one short piece of advice for the player, chosen from what
-- they did against the others of the same match. Pure: the results screen shows the line of
-- the key it returns ("advice.<id>").

local Tips = {}

type Row = { [string]: any }

local function avgOthers(places: { Row }, seatId: number, field: string): number
	local sum, n = 0, 0
	for _, row in places do
		if row.seatId ~= seatId then
			sum += row[field] or 0
			n += 1
		end
	end
	return if n > 0 then sum / n else 0
end

local function anyOther(places: { Row }, seatId: number, field: string): boolean
	for _, row in places do
		if row.seatId ~= seatId and (row[field] or 0) > 0 then
			return true
		end
	end
	return false
end

-- The tip for `seatId` (nil when the seat is not in the result). The first rule that fits wins:
-- the most useful lesson first.
function Tips.after(places: { Row }, seatId: number?): string?
	local me: Row? = nil
	for _, row in places do
		if row.seatId == seatId then
			me = row
		end
	end
	if not me or not seatId then
		return nil
	end
	if (me.captures or 0) == 0 then
		return "captures" -- beacons are where the points are
	end
	local gathered = avgOthers(places, seatId, "gathered")
	if gathered > 0 and (me.gathered or 0) < gathered * 0.6 then
		return "economy" -- more workers, more of everything
	end
	if (me.deliveries or 0) == 0 and anyOther(places, seatId, "deliveries") then
		return "cargo" -- the cargo from the center went to others
	end
	local kills = avgOthers(places, seatId, "kills")
	if kills > 0 and (me.kills or 0) < kills * 0.5 then
		return "army"
	end
	if not me.alive then
		return "defend"
	end
	if (me.camps or 0) == 0 and anyOther(places, seatId, "camps") then
		return "camps"
	end
	if me.place == 1 then
		return "won"
	end
	return "center"
end

return Tips
