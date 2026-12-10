--!strict
-- Events and bonuses without Robux (GDD section 9, "Offers and events", stage 7e). Pure date
-- rules and amounts; Shared/Profile applies them, the server checks Roblox Premium.
--   * Double xp weekend: the first full weekend of every month (UTC Saturday and Sunday):
--     x2 player xp for matches, and with it x2 pass xp.
--   * Return: a login after 14+ days away gives a Royal key and x1.5 match xp for 7 days.
--   * Roblox Premium: +10% of a match's own Embers (not of quests), rounded up.
--   * Promo codes: Latin letters and digits, once per account (the list is on the server).
-- The xp bonuses never stack: a match takes the largest one.

local Events = {}

Events.doubleFactor = 2
Events.returnDays = 14
Events.returnBoostDays = 7
Events.returnFactor = 1.5
Events.returnRoyalKeys = 1
Events.premiumShare = 0.1
Events.codesSize = 100 -- the redeemed codes kept in a profile

local DAY = 86400

-- Whether `now` (unix seconds) is in the double xp weekend of its month.
function Events.doubleXp(now: number): boolean
	local t = os.date("!*t", math.floor(now)) :: any
	local wday, mday = t.wday, t.day -- wday: 1 Sunday .. 7 Saturday
	return (wday == 7 and mday <= 7) or (wday == 1 and mday >= 2 and mday <= 8)
end

-- The end of the double xp weekend `now` is in (the next 00:00 UTC Monday), or nil.
function Events.doubleUntil(now: number): number?
	if not Events.doubleXp(now) then
		return nil
	end
	local day = math.floor(now / DAY)
	local t = os.date("!*t", math.floor(now)) :: any
	local daysLeft = if t.wday == 7 then 2 else 1
	return (day + daysLeft) * DAY
end

-- The Roblox Premium bonus of a match's own Embers.
function Events.premiumBonus(embers: number): number
	if embers <= 0 then
		return 0
	end
	return math.ceil(embers * Events.premiumShare)
end

-- A typed code made comparable: spaces and dashes dropped, upper case. nil when it cannot be a
-- code (other characters, too short or too long).
function Events.normalizeCode(text: string): string?
	local code = string.upper((string.gsub(text, "[%s%-]", "")))
	if #code < 3 or #code > 20 or string.find(code, "[^A-Z0-9]") then
		return nil
	end
	return code
end

return Events
