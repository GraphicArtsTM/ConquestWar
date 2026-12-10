--!strict
-- Events and bonuses without Robux (GDD section 9, "Offers and events", stage 7e). Pure date
-- rules and amounts; Shared/Profile applies them, the server checks Roblox Premium.
--   * Double xp weekend: the first full weekend of every month (UTC Saturday and Sunday):
--     x2 player xp for matches, and with it x2 pass xp.
--   * Return: a visit after 14+ days away gives a Royal key and x1.5 match xp for 7 days.
--   * Roblox Premium: +10% of a match's own Embers (not of quests), rounded up.
--   * Promo codes: Latin letters and digits, once per account (the list is on the server).
--   * Invite a friend: a Roblox friend who joins from the invite (new: at most 3 days old,
--     below level 5) and reaches level 5 gives both a Royal key; up to 10 friends per player.
-- The xp bonuses never stack: a match takes the largest one.

local Events = {}

Events.doubleFactor = 2
Events.returnDays = 14
Events.returnBoostDays = 7
Events.returnFactor = 1.5
-- +10% match xp for a match played together with the lobby party mate (stage 7p); on top of
-- any other bonus, as it rewards playing with a friend, not the calendar
Events.friendFactor = 1.1
Events.returnRoyalKeys = 1
Events.premiumShare = 0.1
Events.codesSize = 100 -- the redeemed codes kept in a profile
Events.inviteLevel = 5
Events.inviteRoyalKeys = 1
Events.inviteMax = 10 -- friends rewarded per inviter
Events.inviteNewDays = 3 -- an invite counts only for a profile this new
Events.invitePrefix = "inv:" -- the launch data of an invite: "inv:<inviter user id>"
-- the month calendar (stage 7j): daily rewards claimed on this many days of a calendar month
Events.monthDays = 20
Events.monthEmbers = 150
Events.monthRoyalKeys = 1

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

-- The calendar month of `now` (UTC) as one number: year * 12 + month - 1.
function Events.monthOf(now: number): number
	local t = os.date("!*t", math.floor(now)) :: any
	return t.year * 12 + t.month - 1
end

-- Items of the month (stage 7k): the month calendar of a month gives that month's emblem
-- (Catalog, `month` 1..12); Embers instead when it is owned already. After its first month
-- (counted from the launch month) the item can be forged.
Events.launchMonth = 2026 * 12 + 11 -- December 2026
Events.monthOwnedEmbers = 200

function Events.monthItemOf(key: number): string
	return string.format("emblem_month%02d", key % 12 + 1)
end

-- The first month key (from the launch) whose calendar gave the item of month `m` (1..12).
function Events.monthItemFirst(m: number): number
	local key = Events.launchMonth
	while key % 12 ~= m - 1 do
		key += 1
	end
	return key
end

-- Whether the item of month `m` is past its first month at `now` (and so can be forged).
function Events.monthItemPast(m: number, now: number): boolean
	return Events.monthOf(now) > Events.monthItemFirst(m)
end

-- Events (GDD section 9, stage 7l): 2–3 weeks, a few times a year. During one, the login reward
-- and public matches give event keys (Events.eventKeysPerDay from matches a day); the event box
-- opens only with them and only during the event, and holds the event's exclusive items. Event
-- keys left after the end turn into shards (Events.eventKeyShards each).
export type Event = { id: string, from: number, to: number }

Events.events = {
	-- the whole winter (stage 7s): 2026-12-19 .. the end of February 2027 (to = 2027-03-01 UTC)
	{ id = "winter", from = 1797638400, to = 1803859200 },
} :: { Event }
Events.eventKeysPerDay = 2
Events.eventKeyShards = 10

-- The next event that starts within `days` after `now` (and has not started), or nil: the menu
-- shows it a while before (stage 7r).
function Events.nextEvent(now: number, days: number): Event?
	local best: Event? = nil
	for _, event in Events.events do
		if event.from > now and event.from - now <= days * 86400 then
			if not best or event.from < best.from then
				best = event
			end
		end
	end
	return best
end
Events.teaserDays = 14

-- The event trail (stage 7r): every qualified public match during the event gives trail points
-- (a win more); reaching a step gives its reward once. Keys only by play, as always.
export type TrailStep = { points: number, eventKeys: number?, embers: number?, item: string? }
Events.trailPoints = { match = 1, win = 3 }
-- Stage 7s: the winter runs ten weeks, so the trail goes on past the star to the veteran frame.
Events.trails = {
	winter = {
		{ points = 5, eventKeys = 1 },
		{ points = 15, embers = 60 },
		{ points = 30, eventKeys = 2 },
		{ points = 45, embers = 120 },
		{ points = 60, item = "emblem_winter_star" },
		{ points = 80, eventKeys = 2 },
		{ points = 100, embers = 150 },
		{ points = 130, eventKeys = 3 },
		{ points = 160, embers = 200 },
		{ points = 200, item = "frame_winter_veteran" },
	},
} :: { [string]: { TrailStep } }
Events.trailOwnedEmbers = 200 -- the trail item owned already (cannot be): Embers instead

-- Gifts of a day (stage 7s): given once to everyone who comes (or plays) in the window. The New
-- Year window is 48 hours around 1 January (UTC), so every time zone has its whole New Year's Day.
export type Gift = { id: string, from: number, to: number, eventKeys: number?, embers: number?, item: string? }
Events.gifts = {
	-- the first three days of the winter (stage 7t): the pioneer frame for those who came at once
	{ id = "winter_first", from = 1797638400, to = 1797897600, item = "frame_winter_first" },
	{ id = "newyear2027", from = 1798718400, to = 1798891200, eventKeys = 2, embers = 100 },
} :: { Gift }
Events.giftOwnedEmbers = 100 -- a gift item owned already: Embers instead

-- Weekly event tasks (stage 7t): during the event, three tasks a week (UTC weeks), each done one
-- gives Events.eventTaskKeys event keys. Counted from qualified public matches only.
export type EventTask = { id: string, stat: string, goal: number }
Events.eventTasks = {
	winter = {
		{ id = "matches", stat = "matches", goal = 10 },
		{ id = "wins", stat = "wins", goal = 3 },
		{ id = "captures", stat = "captures", goal = 15 },
	},
} :: { [string]: { EventTask } }
Events.eventTaskKeys = 1

-- "All together" (stage 7t): every qualified public match of everyone during the event adds one
-- to a shared count (server stats); each goal reached gives every player its reward once.
export type CommunityStep = { goal: number, eventKeys: number?, embers: number?, item: string? }
Events.community = {
	winter = {
		{ goal = 500, eventKeys = 1 },
		{ goal = 1500, embers = 100 },
		{ goal = 3000, eventKeys = 2 },
		{ goal = 6000, item = "emblem_winter_bonfire" },
	},
} :: { [string]: { CommunityStep } }

-- The key of an event's shared count in the server stats.
function Events.communityKey(eventId: string): string
	return "community:" .. eventId
end
Events.giftShownSeconds = 86400 -- the menu shows a gift this long after it came

-- The event running at `now`, or nil.
function Events.eventAt(now: number): Event?
	for _, event in Events.events do
		if now >= event.from and now < event.to then
			return event
		end
	end
	return nil
end

-- The inviter's user id in an invite's launch data, or nil.
function Events.inviterOf(launchData: any): number?
	if type(launchData) ~= "string" or string.sub(launchData, 1, #Events.invitePrefix) ~= Events.invitePrefix then
		return nil
	end
	local id = tonumber(string.sub(launchData, #Events.invitePrefix + 1, #Events.invitePrefix + 20))
	if not id or id <= 0 or id % 1 ~= 0 then
		return nil
	end
	return id
end

return Events
