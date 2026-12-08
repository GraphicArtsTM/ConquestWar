--!strict
-- Believable nicknames for bots (GDD section 6, "Боты как игроки"). The generator mixes the
-- styles real Roblox players use: words with numbers, CamelCase, a name with a birth year,
-- one underscore, "itz" / "NotA" prefixes and so on.
-- Every name keeps Roblox username rules: 3..20 characters, letters, digits and at most one
-- underscore, never at the start or the end.
-- Generated names can still match a real account by chance, so the server checks each one
-- (Players:GetUserIdFromNameAsync) before a bot may wear it: see MatchService.

local Rng = require("./Sim/Rng")

local BotNames = {}

local FIRST = {
	"Alex",
	"Mila",
	"Daniil",
	"Sofia",
	"Artem",
	"Liam",
	"Emma",
	"Max",
	"Nika",
	"Timur",
	"Lena",
	"Oliver",
	"Kira",
	"Egor",
	"Zara",
	"Leo",
	"Ivan",
	"Mark",
	"Polina",
	"Ryan",
	"Dasha",
	"Noah",
	"Alisa",
	"Kirill",
	"Mia",
	"Gleb",
	"Ava",
	"Rustam",
	"Ella",
	"Sasha",
	"Vova",
	"Lucas",
	"Amir",
	"Yana",
	"Ethan",
	"Vika",
	"Denis",
	"Chloe",
	"Misha",
	"Aruzhan",
}

local WORDS = {
	"wolf",
	"shadow",
	"frost",
	"pixel",
	"ninja",
	"dragon",
	"storm",
	"blaze",
	"toast",
	"potato",
	"banana",
	"cookie",
	"knight",
	"panda",
	"tiger",
	"ghost",
	"rocket",
	"turbo",
	"noob",
	"cat",
	"fox",
	"star",
	"moon",
	"nova",
	"byte",
	"lava",
	"ice",
	"crystal",
	"berry",
	"mango",
	"hero",
	"comet",
	"raven",
	"bear",
	"cloud",
	"spark",
	"nugget",
	"waffle",
	"bunny",
	"dino",
	"sword",
	"arrow",
	"castle",
	"banner",
	"pickle",
	"taco",
	"llama",
	"otter",
	"falcon",
	"shark",
}

local ADJ = {
	"lucky",
	"sneaky",
	"epic",
	"cool",
	"silent",
	"crazy",
	"happy",
	"fluffy",
	"dark",
	"tiny",
	"mega",
	"super",
	"lazy",
	"angry",
	"golden",
	"icy",
	"rapid",
	"brave",
	"sleepy",
	"wild",
}

local SUFFIX = { "Gamer", "Plays", "TV", "Pro", "XD", "Official", "HD", "Builder", "Master" }

local function cap(word: string): string
	return string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2)
end

local function pick<T>(rng: Rng.Rng, list: { T }): T
	return list[rng:int(1, #list)]
end

local function digits(rng: Rng.Rng): string
	local roll = rng:nextFloat()
	if roll < 0.35 then
		return tostring(rng:int(1, 99))
	elseif roll < 0.6 then
		return tostring(rng:int(100, 999))
	elseif roll < 0.8 then
		return tostring(rng:int(2008, 2016)) -- a birth year
	else
		return tostring(rng:int(1000, 9999))
	end
end

-- One raw nickname in a random style.
local function raw(rng: Rng.Rng): string
	local style = rng:int(1, 12)
	if style == 1 then
		return pick(rng, WORDS) .. pick(rng, WORDS) .. digits(rng) -- frostbyte27
	elseif style == 2 then
		return cap(pick(rng, FIRST)) .. cap(pick(rng, WORDS)) -- MilaKnight
	elseif style == 3 then
		return cap(pick(rng, ADJ)) .. cap(pick(rng, WORDS)) .. digits(rng) -- CoolBanana404
	elseif style == 4 then
		return string.lower(pick(rng, FIRST)) .. digits(rng) -- daniil2011
	elseif style == 5 then
		return string.lower(pick(rng, FIRST)) .. "_" .. digits(rng) -- sofia_2012
	elseif style == 6 then
		return "xX" .. cap(pick(rng, WORDS)) .. "Xx" -- xXWolfyXx
	elseif style == 7 then
		return pick(rng, WORDS) .. "_" .. pick(rng, WORDS) -- potato_king
	elseif style == 8 then
		return "NotA" .. cap(pick(rng, WORDS)) .. tostring(rng:int(1, 99)) -- NotAPotato44
	elseif style == 9 then
		return cap(pick(rng, FIRST)) .. pick(rng, SUFFIX) -- AlexGamer
	elseif style == 10 then
		return "itz" .. cap(pick(rng, FIRST)) -- itzMaxim
	elseif style == 11 then
		return cap(pick(rng, WORDS)) .. "_" .. cap(pick(rng, FIRST)) -- Shadow_Lena
	else
		return string.lower(pick(rng, ADJ)) .. string.lower(pick(rng, FIRST)) .. tostring(rng:int(1, 999)) -- tinykira12
	end
end

-- Roblox username rules.
function BotNames.isValid(name: string): boolean
	local n = #name
	if n < 3 or n > 20 then
		return false
	end
	if not string.match(name, "^[%w_]+$") then
		return false
	end
	local _, underscores = string.gsub(name, "_", "")
	if underscores > 1 then
		return false
	end
	return string.sub(name, 1, 1) ~= "_" and string.sub(name, -1) ~= "_"
end

-- One valid nickname that is not in `taken` (case-insensitive).
function BotNames.one(rng: Rng.Rng, taken: { [string]: boolean }?): string
	for _ = 1, 50 do
		local name = raw(rng)
		if BotNames.isValid(name) and not (taken and taken[string.lower(name)]) then
			return name
		end
	end
	-- Practically unreachable: a long random tail is always free and valid.
	return "player" .. tostring(rng:int(100000, 999999))
end

-- `count` different nicknames, none of them in `taken`. The names are added to `taken`.
function BotNames.generate(rng: Rng.Rng, count: number, taken: { [string]: boolean }?): { string }
	local used: { [string]: boolean } = taken or {}
	local out: { string } = {}
	for _ = 1, count do
		local name = BotNames.one(rng, used)
		used[string.lower(name)] = true
		table.insert(out, name)
	end
	return out
end

return BotNames
