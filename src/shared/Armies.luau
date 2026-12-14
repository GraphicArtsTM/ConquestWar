--!strict
-- Faction sets (stage 8i): how a whole army looks — its troops, its general's guard and every
-- building — when its owner wears a set (Catalog slot "army"). Only looks: the side colour stays
-- the main colour of tabards, shields, caparisons, banners, roofs and platforms, so who owns
-- what reads exactly as before. A set changes everything around that colour: the metal and
-- leather of the troops, their helmets, shields and capes, the stone, timber, plaster and roofs
-- of the buildings, the trim and the fires, what crowns the roofs and a light in the air.
-- Pure data (lune tests read it); the client turns names into Enum.Material and Color3.

local Armies = {}

export type Rgb = { number }

export type Troops = {
	metal: Rgb, -- helmets, shield bosses, mail
	metalMat: string,
	steel: Rgb, -- blades and the ram's head
	leather: Rgb, -- belts, quivers, boots
	dark: Rgb, -- trousers, wheels
	wood: Rgb, -- bows, lances, posts
	log: Rgb, -- the ram's log
	mount: Rgb, -- horses
	horseDark: Rgb, -- legs and tails
	armorMat: string, -- the side-coloured body armour
	helm: string, -- crest | plume | horns | crown | spike | wings | bucket | turban | hood
	shield: string, -- kite | round | tower
	cape: boolean,
	accent: Rgb, -- crest, plume, horns, crown, wings
	glow: boolean, -- the accent glows (Neon)
}

export type Buildings = {
	stone: Rgb,
	darkstone: Rgb,
	wood: Rgb,
	darkwood: Rgb,
	plaster: Rgb,
	brick: Rgb,
	straw: Rgb,
	trim: Rgb, -- gilded bars, balls, bands
	trimMat: string,
	glow: Rgb, -- torches, forges, braziers
	iron: Rgb,
	stoneMat: string,
	darkstoneMat: string,
	plasterMat: string,
	woodMat: string,
	roofMat: string,
	roof: Rgb, -- roofs are the side colour pulled this far towards `roof`
	roofMix: number,
	plateMat: string, -- the platform inlay in the side colour
	finial: string, -- none | spire | dome | crown | flame | crystal | moon | sun | tree | horns
	aura: string?, -- embers | snow | leaves | arcane | gold: a slow light in the air
}

-- theme (stage 8m): the set draws its own troops, general and buildings (FactionModels on the
-- client): modern | cyber | elves | egypt | samurai | vikings. Without one it is the medieval look.
export type Style = { id: string, troops: Troops, buildings: Buildings, theme: string? }

local function rgb(r: number, g: number, b: number): Rgb
	return { r, g, b }
end

-- The classic look: exactly the colours the views always had.
local CLASSIC: Style = {
	id = "army_classic",
	troops = {
		metal = rgb(170, 172, 178),
		metalMat = "Metal",
		steel = rgb(196, 200, 208),
		leather = rgb(92, 64, 40),
		dark = rgb(60, 58, 64),
		wood = rgb(116, 82, 52),
		log = rgb(140, 104, 66),
		mount = rgb(126, 92, 62),
		horseDark = rgb(70, 50, 34),
		armorMat = "Metal",
		helm = "crest",
		shield = "kite",
		cape = false,
		accent = rgb(220, 200, 150),
		glow = false,
	},
	buildings = {
		stone = rgb(150, 146, 138),
		darkstone = rgb(110, 106, 100),
		wood = rgb(128, 92, 58),
		darkwood = rgb(92, 64, 40),
		plaster = rgb(226, 214, 190),
		brick = rgb(176, 160, 134),
		straw = rgb(206, 178, 110),
		trim = rgb(214, 176, 72),
		trimMat = "Metal",
		glow = rgb(255, 140, 40),
		iron = rgb(70, 70, 76),
		stoneMat = "Cobblestone",
		darkstoneMat = "Cobblestone",
		plasterMat = "Plaster",
		woodMat = "WoodPlanks",
		roofMat = "ClayRoofTiles",
		roof = rgb(78, 70, 66),
		roofMix = 0.22,
		plateMat = "Slate",
		finial = "none",
		aura = nil,
	},
}

local function derive(id: string, troops: { [string]: any }, buildings: { [string]: any }, theme: string?): Style
	local t = table.clone(CLASSIC.troops) :: any
	for k, value in troops do
		t[k] = value
	end
	local b = table.clone(CLASSIC.buildings) :: any
	for k, value in buildings do
		b[k] = value
	end
	return { id = id, troops = t, buildings = b, theme = theme }
end

Armies.styles = {
	army_classic = CLASSIC,
	-- Iron Legion: blackened plate, closed helms and tower shields; grey granite and slate.
	army_iron = derive("army_iron", {
		metal = rgb(96, 100, 108),
		metalMat = "DiamondPlate",
		steel = rgb(160, 166, 176),
		leather = rgb(52, 48, 46),
		dark = rgb(38, 38, 42),
		wood = rgb(72, 58, 46),
		log = rgb(84, 68, 54),
		mount = rgb(70, 66, 64),
		horseDark = rgb(34, 32, 32),
		helm = "bucket",
		shield = "tower",
		accent = rgb(130, 134, 142),
	}, {
		stone = rgb(104, 106, 112),
		darkstone = rgb(70, 72, 78),
		wood = rgb(86, 70, 56),
		darkwood = rgb(54, 46, 40),
		plaster = rgb(132, 134, 140),
		brick = rgb(120, 116, 112),
		trim = rgb(160, 164, 172),
		glow = rgb(255, 170, 80),
		iron = rgb(44, 44, 50),
		stoneMat = "Slate",
		darkstoneMat = "Basalt",
		plasterMat = "Concrete",
		roofMat = "Slate",
		roof = rgb(58, 60, 66),
		roofMix = 0.35,
		plateMat = "DiamondPlate",
		finial = "spire",
	}),
	-- Forest Elves (stage 8m: a theme): leaf crowns, glaives, longbows, stags; tree halls.
	army_forest = derive("army_forest", {
		metal = rgb(150, 118, 70),
		steel = rgb(196, 190, 160),
		leather = rgb(88, 70, 40),
		dark = rgb(64, 58, 40),
		wood = rgb(98, 74, 44),
		mount = rgb(118, 94, 62),
		horseDark = rgb(70, 54, 34),
		armorMat = "Leather",
		helm = "hood",
		cape = true,
		accent = rgb(120, 170, 74),
	}, {
		stone = rgb(122, 130, 106),
		darkstone = rgb(86, 96, 74),
		wood = rgb(124, 88, 52),
		darkwood = rgb(80, 58, 36),
		plaster = rgb(146, 108, 66),
		trim = rgb(226, 196, 104),
		glow = rgb(255, 210, 120),
		stoneMat = "Cobblestone",
		darkstoneMat = "Rock",
		plasterMat = "Wood",
		woodMat = "Wood",
		roofMat = "Grass",
		roof = rgb(88, 128, 58),
		roofMix = 0.45,
		plateMat = "Grass",
		finial = "none",
		aura = "leaves",
	}, "elves"),
	-- Pharaoh's Egypt (stage 8m: a theme): nemes, khopesh, chariots; pyramids and obelisks.
	army_dune = derive("army_dune", {
		metal = rgb(204, 164, 84),
		metalMat = "Foil",
		steel = rgb(224, 214, 184),
		leather = rgb(150, 110, 64),
		dark = rgb(122, 92, 60),
		wood = rgb(150, 110, 64),
		log = rgb(170, 128, 80),
		mount = rgb(198, 172, 132),
		horseDark = rgb(150, 120, 80),
		helm = "turban",
		shield = "round",
		cape = true,
		accent = rgb(242, 238, 222),
	}, {
		stone = rgb(214, 186, 138),
		darkstone = rgb(178, 148, 104),
		wood = rgb(150, 108, 66),
		darkwood = rgb(110, 78, 46),
		plaster = rgb(238, 224, 198),
		brick = rgb(206, 170, 120),
		trim = rgb(234, 192, 80),
		trimMat = "Foil",
		glow = rgb(255, 190, 90),
		stoneMat = "Sandstone",
		darkstoneMat = "Sandstone",
		plasterMat = "Limestone",
		roof = rgb(204, 120, 70),
		roofMix = 0.4,
		plateMat = "Sandstone",
		finial = "none",
		aura = "gold",
	}, "egypt"),
	-- Northern Host: horned helms, round shields and furs; dark rock and shingled halls.
	army_north = derive("army_north", {
		metal = rgb(140, 140, 146),
		steel = rgb(204, 208, 214),
		leather = rgb(112, 82, 52),
		dark = rgb(82, 64, 48),
		wood = rgb(104, 72, 44),
		mount = rgb(112, 88, 66),
		horseDark = rgb(60, 44, 30),
		helm = "horns",
		shield = "round",
		cape = true,
		accent = rgb(238, 228, 204),
	}, {
		stone = rgb(132, 134, 138),
		darkstone = rgb(92, 94, 98),
		wood = rgb(112, 80, 50),
		darkwood = rgb(70, 50, 32),
		plaster = rgb(132, 98, 62),
		trim = rgb(192, 192, 198),
		glow = rgb(255, 150, 60),
		stoneMat = "Rock",
		darkstoneMat = "Slate",
		plasterMat = "WoodPlanks",
		roofMat = "WoodPlanks",
		roof = rgb(96, 70, 46),
		roofMix = 0.35,
		finial = "horns",
		aura = "snow",
	}),
	-- Royal Guard: polished silver, plumes and capes, white horses; marble and gold.
	army_royal = derive("army_royal", {
		metal = rgb(222, 226, 234),
		metalMat = "Foil",
		steel = rgb(236, 240, 246),
		leather = rgb(72, 42, 32),
		dark = rgb(40, 40, 58),
		wood = rgb(92, 62, 40),
		mount = rgb(238, 238, 236),
		horseDark = rgb(198, 194, 188),
		helm = "plume",
		cape = true,
		accent = rgb(246, 206, 90),
	}, {
		stone = rgb(232, 230, 224),
		darkstone = rgb(196, 192, 186),
		wood = rgb(112, 74, 46),
		darkwood = rgb(80, 50, 30),
		plaster = rgb(246, 242, 232),
		brick = rgb(220, 214, 204),
		trim = rgb(246, 202, 72),
		trimMat = "Foil",
		glow = rgb(255, 220, 140),
		stoneMat = "Marble",
		darkstoneMat = "Marble",
		plasterMat = "SmoothPlastic",
		roofMat = "Slate",
		roof = rgb(60, 56, 84),
		roofMix = 0.12,
		plateMat = "Marble",
		finial = "crown",
		aura = "gold",
	}),
	-- Ashen Order: black steel with glowing horns; basalt halls and burning fires.
	army_ash = derive("army_ash", {
		metal = rgb(44, 40, 40),
		steel = rgb(96, 90, 86),
		leather = rgb(42, 32, 28),
		dark = rgb(28, 24, 24),
		wood = rgb(52, 38, 32),
		log = rgb(60, 44, 36),
		mount = rgb(36, 32, 32),
		horseDark = rgb(20, 18, 18),
		helm = "horns",
		shield = "tower",
		cape = true,
		accent = rgb(255, 112, 34),
		glow = true,
	}, {
		stone = rgb(66, 60, 58),
		darkstone = rgb(42, 38, 38),
		wood = rgb(62, 46, 38),
		darkwood = rgb(38, 30, 26),
		plaster = rgb(92, 82, 78),
		brick = rgb(80, 66, 60),
		trim = rgb(232, 104, 40),
		trimMat = "Foil",
		glow = rgb(255, 96, 28),
		iron = rgb(30, 28, 28),
		stoneMat = "Basalt",
		darkstoneMat = "Basalt",
		plasterMat = "Slate",
		roofMat = "Slate",
		roof = rgb(40, 34, 34),
		roofMix = 0.45,
		plateMat = "CrackedLava",
		finial = "flame",
		aura = "embers",
	}),
	-- Frost Crown: pale steel with glowing ice spikes; glacier walls and snowy roofs.
	army_frost = derive("army_frost", {
		metal = rgb(200, 226, 246),
		metalMat = "Foil",
		steel = rgb(224, 242, 255),
		leather = rgb(72, 82, 112),
		dark = rgb(52, 62, 88),
		wood = rgb(160, 188, 208),
		log = rgb(176, 198, 214),
		mount = rgb(232, 238, 246),
		horseDark = rgb(170, 180, 200),
		helm = "spike",
		cape = true,
		accent = rgb(140, 222, 255),
		glow = true,
	}, {
		stone = rgb(202, 216, 228),
		darkstone = rgb(152, 172, 192),
		wood = rgb(132, 142, 162),
		darkwood = rgb(92, 102, 122),
		plaster = rgb(232, 242, 250),
		brick = rgb(190, 206, 220),
		trim = rgb(172, 230, 255),
		trimMat = "Glass",
		glow = rgb(140, 222, 255),
		stoneMat = "Glacier",
		darkstoneMat = "Slate",
		roofMat = "Snow",
		roof = rgb(226, 238, 248),
		roofMix = 0.4,
		plateMat = "Ice",
		finial = "crystal",
		aura = "snow",
	}),
	-- Moon Coven: violet steel, winged helms; dusk-stone towers and arcane light.
	army_moon = derive("army_moon", {
		metal = rgb(96, 84, 128),
		metalMat = "Foil",
		steel = rgb(204, 194, 234),
		leather = rgb(52, 42, 62),
		dark = rgb(36, 30, 46),
		wood = rgb(72, 58, 86),
		mount = rgb(62, 58, 72),
		horseDark = rgb(30, 26, 36),
		helm = "wings",
		shield = "round",
		cape = true,
		accent = rgb(202, 172, 255),
		glow = true,
	}, {
		stone = rgb(98, 92, 118),
		darkstone = rgb(68, 62, 86),
		wood = rgb(82, 66, 92),
		darkwood = rgb(56, 44, 64),
		plaster = rgb(152, 142, 178),
		brick = rgb(120, 110, 146),
		trim = rgb(204, 184, 255),
		trimMat = "Foil",
		glow = rgb(172, 120, 255),
		stoneMat = "Slate",
		darkstoneMat = "Basalt",
		roofMat = "Slate",
		roof = rgb(50, 44, 70),
		roofMix = 0.35,
		plateMat = "Glass",
		finial = "moon",
		aura = "arcane",
	}),
	-- Dawn Order: golden armour and sun crowns; limestone, white plaster and gilded roofs.
	army_sun = derive("army_sun", {
		metal = rgb(240, 208, 128),
		metalMat = "Foil",
		steel = rgb(255, 246, 222),
		leather = rgb(170, 120, 70),
		dark = rgb(150, 110, 70),
		wood = rgb(190, 150, 90),
		log = rgb(200, 160, 100),
		mount = rgb(238, 222, 192),
		horseDark = rgb(200, 170, 120),
		helm = "crown",
		cape = true,
		accent = rgb(255, 222, 112),
		glow = true,
	}, {
		stone = rgb(240, 228, 200),
		darkstone = rgb(210, 190, 150),
		wood = rgb(172, 122, 72),
		darkwood = rgb(132, 92, 52),
		plaster = rgb(255, 248, 232),
		brick = rgb(236, 214, 170),
		trim = rgb(255, 212, 90),
		trimMat = "Foil",
		glow = rgb(255, 230, 150),
		stoneMat = "Limestone",
		darkstoneMat = "Sandstone",
		plasterMat = "SmoothPlastic",
		roof = rgb(232, 190, 90),
		roofMix = 0.3,
		plateMat = "Marble",
		finial = "sun",
		aura = "gold",
	}),
	-- Modern Army (stage 8m): helmets, plate carriers, rifles, jeeps and tanks; a concrete base.
	army_modern = derive("army_modern", {
		metal = rgb(84, 92, 56),
		metalMat = "SmoothPlastic",
		steel = rgb(60, 62, 66),
		leather = rgb(70, 64, 48),
		dark = rgb(62, 66, 48),
		wood = rgb(84, 70, 52),
		mount = rgb(84, 92, 56),
		horseDark = rgb(40, 40, 40),
		armorMat = "Fabric",
		accent = rgb(232, 190, 40),
	}, {
		stone = rgb(158, 156, 150),
		darkstone = rgb(104, 104, 100),
		wood = rgb(120, 100, 70),
		darkwood = rgb(70, 66, 56),
		plaster = rgb(110, 116, 78),
		brick = rgb(170, 154, 112),
		straw = rgb(150, 138, 98),
		trim = rgb(232, 190, 40),
		trimMat = "SmoothPlastic",
		glow = rgb(255, 236, 180),
		iron = rgb(54, 56, 60),
		stoneMat = "Concrete",
		darkstoneMat = "Concrete",
		plasterMat = "Fabric",
		roofMat = "CorrodedMetal",
		roof = rgb(84, 92, 56),
		roofMix = 0.45,
		plateMat = "Asphalt",
		finial = "none",
	}, "modern"),
	-- Cyber Legion (stage 8m): black armour, chrome and light, energy blades, hover bikes;
	-- glass towers in neon.
	army_cyber = derive("army_cyber", {
		metal = rgb(188, 196, 212),
		metalMat = "Foil",
		steel = rgb(210, 220, 236),
		leather = rgb(38, 40, 52),
		dark = rgb(22, 24, 32),
		wood = rgb(38, 40, 52),
		log = rgb(60, 64, 80),
		mount = rgb(30, 32, 40),
		horseDark = rgb(20, 22, 30),
		armorMat = "Foil",
		accent = rgb(70, 230, 255),
		glow = true,
	}, {
		stone = rgb(40, 42, 54),
		darkstone = rgb(24, 26, 34),
		wood = rgb(60, 64, 80),
		darkwood = rgb(30, 32, 42),
		plaster = rgb(188, 196, 212),
		brick = rgb(56, 60, 76),
		straw = rgb(90, 96, 120),
		trim = rgb(70, 230, 255),
		trimMat = "Neon",
		glow = rgb(70, 230, 255),
		iron = rgb(30, 32, 42),
		stoneMat = "SmoothPlastic",
		darkstoneMat = "Metal",
		plasterMat = "Foil",
		woodMat = "Metal",
		roofMat = "Glass",
		roof = rgb(30, 34, 48),
		roofMix = 0.4,
		plateMat = "Glass",
		finial = "none",
		aura = "arcane",
	}, "cyber"),
	-- Samurai (stage 8m): lacquered armour, horned kabuto, katanas and banners; castle keeps
	-- on stone bases, white walls and dark tiles.
	army_samurai = derive("army_samurai", {
		metal = rgb(34, 28, 30),
		steel = rgb(214, 218, 226),
		leather = rgb(62, 42, 32),
		dark = rgb(34, 28, 30),
		wood = rgb(96, 62, 44),
		mount = rgb(34, 28, 30),
		horseDark = rgb(20, 16, 16),
		armorMat = "SmoothPlastic",
		accent = rgb(232, 186, 66),
	}, {
		stone = rgb(130, 128, 122),
		darkstone = rgb(92, 90, 86),
		wood = rgb(96, 62, 44),
		darkwood = rgb(62, 42, 32),
		plaster = rgb(238, 234, 224),
		brick = rgb(150, 146, 138),
		straw = rgb(210, 182, 112),
		trim = rgb(232, 186, 66),
		glow = rgb(255, 170, 90),
		iron = rgb(40, 38, 40),
		stoneMat = "Cobblestone",
		darkstoneMat = "Slate",
		plasterMat = "Plaster",
		roofMat = "Slate",
		roof = rgb(70, 72, 80),
		roofMix = 0.55,
		plateMat = "Slate",
		finial = "none",
		aura = "leaves",
	}, "samurai"),
	-- Viking Clan (8o): nasal helms, braided beards, furs, round painted shields, axes and
	-- spears; longhouses with dragon heads and snowy roofs, a palisade, a fjord.
	army_viking = derive("army_viking", {
		metal = rgb(120, 118, 116),
		steel = rgb(206, 210, 216),
		leather = rgb(110, 76, 46),
		dark = rgb(70, 52, 36),
		wood = rgb(112, 78, 46),
		mount = rgb(132, 98, 64),
		horseDark = rgb(70, 50, 32),
		helm = "spike",
		shield = "round",
		cape = true,
		accent = rgb(226, 182, 74),
	}, {
		stone = rgb(128, 130, 134),
		darkstone = rgb(88, 90, 94),
		wood = rgb(116, 82, 50),
		darkwood = rgb(70, 50, 32),
		plaster = rgb(128, 94, 60),
		trim = rgb(226, 182, 74),
		glow = rgb(255, 150, 60),
		stoneMat = "Rock",
		darkstoneMat = "Slate",
		plasterMat = "WoodPlanks",
		roofMat = "WoodPlanks",
		roof = rgb(92, 66, 42),
		roofMix = 0.4,
		finial = "none",
		aura = "snow",
	}, "vikings"),
} :: { [string]: Style }

Armies.order = {
	-- by rarity: free, common, rare, legendary (the shop lists them in this order)
	"army_classic",
	"army_iron",
	"army_north",
	"army_royal",
	"army_ash",
	"army_frost",
	"army_moon",
	"army_sun",
	"army_modern",
	"army_forest",
	"army_samurai",
	"army_dune",
	"army_cyber",
	"army_viking",
}

Armies.themes = { "modern", "cyber", "elves", "egypt", "samurai", "vikings" }

Armies.helms = { "crest", "plume", "horns", "crown", "spike", "wings", "bucket", "turban", "hood" }
Armies.shields = { "kite", "round", "tower" }
Armies.finials = { "none", "spire", "dome", "crown", "flame", "crystal", "moon", "sun", "tree", "horns" }
Armies.auras = { "embers", "snow", "leaves", "arcane", "gold" }

-- The style of a set id; anything unknown (or nil) is the classic look.
function Armies.style(id: string?): Style
	return (if id then Armies.styles[id] else nil) or CLASSIC
end

return Armies
