--!strict
-- Deterministic xorshift32 generator: the same seed gives the same match on any machine,
-- independent of Roblox's Random (which is not available to the headless tests).

local Rng = {}
Rng.__index = Rng

export type Rng = {
	state: number,
	nextU32: (self: Rng) -> number,
	nextFloat: (self: Rng) -> number,
	int: (self: Rng, lo: number, hi: number) -> number,
}

local function nextU32(self: Rng): number
	local x = self.state
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self.state = x
	return x
end

local function nextFloat(self: Rng): number
	return nextU32(self) / 4294967296
end

local function int(self: Rng, lo: number, hi: number): number
	return lo + math.floor(nextFloat(self) * (hi - lo + 1))
end

function Rng.new(seed: number): Rng
	local s = bit32.band(math.floor(math.abs(seed)), 0xFFFFFFFF)
	if s == 0 then
		s = 0x9E3779B9
	end
	local rng: Rng = {
		state = s,
		nextU32 = nextU32,
		nextFloat = nextFloat,
		int = int,
	}
	-- Warm up so that close seeds diverge quickly.
	for _ = 1, 4 do
		nextU32(rng)
	end
	return rng
end

-- Fisher-Yates on a copy.
function Rng.shuffled<T>(rng: Rng, list: { T }): { T }
	local copy = table.clone(list)
	for i = #copy, 2, -1 do
		local j = rng:int(1, i)
		copy[i], copy[j] = copy[j], copy[i]
	end
	return copy
end

return Rng
