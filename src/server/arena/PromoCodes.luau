--!strict
-- Promo codes (GDD section 9, stage 7e). Server only: the list is never sent to clients, so a
-- code is known only from where it was announced. Each gives its reward once per account
-- (Profile.redeemCode). `from` / `to` are optional unix seconds of when the code works.
-- Rewards stay small and cosmetic-only: Embers or a Field key; never Robux items, never a
-- Royal key (GDD: keys are never sold, codes are free).

export type Code = {
	embers: number?,
	fieldKeys: number?,
	from: number?,
	to: number?,
}

local PromoCodes: { [string]: Code } = {
	-- the launch code (announced with the release)
	FOURBANNERS = { embers = 100 },
	-- the battle pass season start
	PASS1 = { fieldKeys = 1 },
}

return PromoCodes
