--!strict
-- The box opening carousel (stage 9a), its pure part: the strip of cards and how it moves.
-- The server has already decided what the box gives (Profile.openBox); the carousel only shows
-- it. The cards around the prize are drawn by the box's own published odds (the same odds the
-- box shows before it is opened), never arranged to tease: no "almost a legendary" next to the
-- prize. The strip spins fast, slows down on a long ease-out curve, stops a little off the
-- centre of the prize card and then glides onto its centre.

local Boxes = require("./Boxes")

local Reel = {}

export type Card = { id: string, rarity: string }

Reel.CARD = 150 -- card width
Reel.GAP = 12 -- between two cards
Reel.PITCH = Reel.CARD + Reel.GAP
Reel.LENGTH = 56 -- cards on a strip
Reel.STOP = 47 -- the prize card
Reel.SPIN = 5.5 -- seconds of spinning
Reel.SETTLE = 0.45 -- seconds of the glide onto the centre
Reel.STAGGER = 0.85 -- a second reel (the royal box) stops this much later

-- The items a card of `rarity` can show for this box (the event box: the event's items).
local function poolOf(box: Boxes.Box, rarity: string, eventId: string?, now: number?): { string }
	if box.event then
		return Boxes.eventItemsOf(eventId or "", rarity, now)
	end
	return Boxes.itemsOf(rarity)
end

-- A strip of Reel.LENGTH cards with the prize at Reel.STOP. `roll(n)` gives 1..n.
function Reel.strip(kind: string, prize: Card, roll: (number) -> number, eventId: string?, now: number?): { Card }
	local box = Boxes.boxes[kind] or Boxes.boxes.field
	local cards: { Card } = {}
	for i = 1, Reel.LENGTH do
		if i == Reel.STOP then
			table.insert(cards, { id = prize.id, rarity = prize.rarity })
			continue
		end
		local rarity = Boxes.rollRarity(box, roll, false)
		local pool = poolOf(box, rarity, eventId, now)
		if #pool == 0 then
			rarity = prize.rarity
			pool = poolOf(box, rarity, eventId, now)
		end
		if #pool == 0 then
			table.insert(cards, { id = prize.id, rarity = prize.rarity })
			continue
		end
		local id = pool[roll(#pool)]
		-- two same cards side by side look like a stutter: one more draw
		local last = cards[#cards]
		if last and last.id == id and #pool > 1 then
			id = pool[roll(#pool)]
		end
		table.insert(cards, { id = id, rarity = rarity })
	end
	return cards
end

-- The distance the strip travels until the prize card's centre is under the marker.
function Reel.distance(): number
	return (Reel.STOP - 1) * Reel.PITCH
end

-- Where the spin stops first: up to 40% of a card off the centre, either way (a stop on the
-- very centre every time looks fake). `roll(n)` gives 1..n.
function Reel.landing(roll: (number) -> number): number
	return ((roll(1001) - 1) / 1000 - 0.5) * 0.8 * Reel.CARD
end

-- Ease-out: fast at first, a long slow end (quintic).
function Reel.ease(u: number): number
	u = math.clamp(u, 0, 1)
	return 1 - (1 - u) ^ 5
end

local function smooth(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * (3 - 2 * u)
end

-- How far the strip has moved after `t` seconds of a spin of `spin` seconds that lands
-- `landing` px off the prize's centre and then glides onto it.
function Reel.offsetAt(t: number, landing: number, spin: number?): number
	local s = spin or Reel.SPIN
	local d = Reel.distance()
	if t <= 0 then
		return 0
	elseif t < s then
		return (d + landing) * Reel.ease(t / s)
	elseif t < s + Reel.SETTLE then
		return d + landing * (1 - smooth((t - s) / Reel.SETTLE))
	end
	return d
end

-- The card under the marker at an offset (1-based): a new one means a tick of the reel.
function Reel.cardAt(offset: number): number
	return math.floor((offset + Reel.PITCH / 2) / Reel.PITCH) + 1
end

-- Is the reel done (spun and settled)?
function Reel.done(t: number, spin: number?): boolean
	return t >= (spin or Reel.SPIN) + Reel.SETTLE
end

-- The sound of a prize, by its rarity.
Reel.prizeSound = {
	common = "pop",
	rare = "reward",
	epic = "upgrade",
	legendary = "victory",
} :: { [string]: string }

-- The best rarity among the picks (the reveal is coloured by it).
function Reel.best(picks: { Card }): string
	local best, rank = "common", 0
	for _, pick in picks do
		local r = table.find(Boxes.rarityOrder, pick.rarity) or 0
		if r > rank then
			best, rank = pick.rarity, r
		end
	end
	return best
end

return Reel
