--!nonstrict
-- Themed faction sets (stage 8m): a set with a `theme` draws its own troops, its own general
-- and its own buildings, not the medieval ones in other colours. Five themes: a modern army,
-- a cyber legion, forest elves, the pharaoh's Egypt, samurai and (8o) a viking clan.
--
-- Every design keeps the limbs (roles) of the medieval one it replaces, so the same animations
-- drive it: legL/legR walk, `weapon` swings about the right shoulder, `shield` blocks, `bow`
-- aims, `draw` pulls back (a rifle's recoil), `nock` shows only while shooting (an arrow, a
-- muzzle flash, a laser), h1..h4 gallop (a horse's legs, a car's wheels, a hover pad), `lance`
-- dips for a charge (a lance, a mounted gun), `log` thrusts (a ram, a tank's gun).
--
-- The side colour stays the main colour of what reads from above: vests, shoulder plates,
-- shields, banners, roofs, stripes. The views pass in their own builders and fixed colours
-- (kits), so a themed design is the same data as theirs and goes through the same code.

local FactionModels = {}

local V = Vector3.new
local A = CFrame.Angles
local BALL = Enum.PartType.Ball
local CYL = Enum.PartType.Cylinder
local M = Enum.Material

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

FactionModels.themes = { "modern", "cyber", "elves", "egypt", "samurai", "vikings" }

-- Colours of the themes. None equals a medieval fixed colour, so a set's palette does not
-- repaint them: a themed design looks the way it is written here.
local C = {
	-- modern army
	olive = rgb(84, 92, 56),
	camo = rgb(104, 104, 72),
	khaki = rgb(160, 146, 104),
	black = rgb(30, 31, 34),
	gun = rgb(50, 52, 57),
	tyre = rgb(26, 26, 28),
	visor = rgb(120, 170, 200),
	flash = rgb(255, 214, 120),
	concrete = rgb(158, 156, 150),
	concreteDark = rgb(112, 112, 108),
	sandbag = rgb(170, 154, 112),
	glassBlue = rgb(52, 70, 86),
	hazard = rgb(232, 190, 40),
	red = rgb(220, 40, 36),
	-- cyber
	night = rgb(20, 22, 30),
	carbon = rgb(38, 40, 52),
	chrome = rgb(188, 196, 212),
	cyan = rgb(70, 230, 255),
	magenta = rgb(255, 70, 200),
	-- elves
	leaf = rgb(86, 148, 70),
	leafDark = rgb(56, 108, 52),
	leafLight = rgb(150, 196, 86),
	bark = rgb(104, 80, 58),
	barkDark = rgb(72, 56, 42),
	moonstone = rgb(226, 232, 222),
	elfGold = rgb(226, 196, 104),
	elfSkin = rgb(240, 214, 186),
	stag = rgb(170, 120, 74),
	stagLight = rgb(236, 222, 196),
	-- egypt
	sand = rgb(222, 194, 140),
	sandDark = rgb(184, 152, 104),
	limestone = rgb(240, 230, 204),
	linen = rgb(242, 236, 220),
	gold = rgb(232, 186, 66),
	lapis = rgb(38, 66, 150),
	bronzeSkin = rgb(178, 124, 84),
	mud = rgb(170, 128, 86),
	palm = rgb(70, 132, 60),
	trunk = rgb(122, 94, 62),
	camel = rgb(196, 160, 110),
	-- samurai
	lacquer = rgb(34, 28, 30),
	vermilion = rgb(196, 52, 38),
	whiteWall = rgb(238, 234, 224),
	tile = rgb(70, 72, 80),
	cedar = rgb(96, 62, 44),
	cedarDark = rgb(62, 42, 32),
	stoneGrey = rgb(130, 128, 122),
	brass = rgb(206, 168, 80),
	paper = rgb(246, 238, 214),
	straw = rgb(210, 182, 112),
	-- vikings
	fur = rgb(122, 98, 74),
	furLight = rgb(178, 156, 126),
	furDark = rgb(80, 62, 46),
	ginger = rgb(196, 104, 48),
	wool = rgb(62, 82, 118),
	woolBrown = rgb(118, 86, 58),
	longWood = rgb(124, 90, 58),
	longWoodDark = rgb(76, 54, 36),
	vgold = rgb(218, 172, 72),
	horse = rgb(156, 116, 74),
	horseLight = rgb(196, 168, 128),
	hide = rgb(182, 154, 116),
	runeStone = rgb(116, 120, 124),
	snow = rgb(236, 242, 248),
	pine = rgb(46, 84, 60),
	iron = rgb(58, 58, 62),
}
FactionModels.colors = C

-- Troops -----------------------------------------------------------------------------------
-- Figures face -Z, +X is the right hand, about 4 studs tall (riders 5) before SquadView
-- stretches the legs and scales them up, exactly like its own designs.

local LEG_L = V(-0.3, 1.0, 0)
local LEG_R = V(0.3, 1.0, 0)
local ARM = V(0.84, 2.6, 0) -- the weapon arm's shoulder
local SHIELD = V(-0.78, 2.6, 0)
local BOW = V(-0.62, 2.55, 0)
local ZERO = V(0, 0, 0)

function FactionModels.squads(kit)
	local SKIN = kit.SKIN
	local out = {}
	local list
	local function p(sx: number, sy: number, sz: number, x: number, y: number, z: number, e, rot: CFrame?)
		local s = { size = V(sx, sy, sz), offset = CFrame.new(x, y, z) * (rot or CFrame.identity) }
		if e then
			for k, v in e do
				s[k] = v
			end
		end
		table.insert(list, s)
	end
	local function with(e, more)
		local r = table.clone(e)
		for k, v in more do
			r[k] = v
		end
		return r
	end
	local function legs(color: Color3, boot: Color3, mat)
		for _, side in { { -0.3, "legL", LEG_L }, { 0.3, "legR", LEG_R } } do
			p(0.45, 1.0, 0.5, side[1], 0.5, 0, { color = color, material = mat, role = side[2], joint = side[3] })
			p(0.5, 0.3, 0.64, side[1], 0.15, -0.06, { color = boot, role = side[2], joint = side[3] })
		end
	end
	-- a weapon arm: a sleeve from the shoulder, the hand at its end (weapons hang below 1.45)
	local function arm(e)
		p(0.38, 1.2, 0.4, 0.84, 2.05, 0, with(e, { role = "weapon", joint = ARM }))
	end
	local W = { role = "weapon", joint = ARM }
	local S = { role = "shield", joint = SHIELD }
	local B = { role = "bow", joint = BOW }
	local D = { role = "draw", joint = ZERO }
	local function bowArms(sleeve)
		p(0.34, 1.0, 0.36, -0.62, 2.35, -0.45, with(sleeve, B), A(1.35, 0, 0))
		p(0.34, 1.0, 0.36, 0.2, 2.35, -0.45, with(sleeve, D), A(1.45, 0, 0.35))
	end
	-- a rifle held at the shoulder (on the `bow` arm: it aims with it), a flash at the muzzle
	local function rifle(body: Color3, barrel: Color3, flash: Color3, long: number, e)
		local x = -0.22
		p(0.22, 0.34, 1.8, x, 2.5, -0.75, with(e or {}, with(B, { color = body, material = M.Metal })))
		p(0.12, 0.12, long, x, 2.56, -1.65 - long / 2, with(B, { color = barrel, material = M.Metal }))
		p(0.16, 0.48, 0.26, x, 2.18, -0.55, with(B, { color = barrel }))
		p(0.16, 0.16, 0.6, x, 2.76, -0.7, with(B, { color = barrel }))
		p(0.2, 0.36, 0.55, x, 2.42, 0.35, with(B, { color = body }))
		p(0.42, 0.42, 0.42, x, 2.56, -1.95 - long, { color = flash, material = M.Neon, role = "nock", joint = ZERO })
	end
	local function horseLegs(color: Color3, hoof: Color3, w: number?)
		local k = 0
		for _, z in { -1.2, 1.2 } do
			for _, x in { -0.45, 0.45 } do
				k += 1
				local e = { color = color, role = "h" .. k, joint = V(x, 1.6, z) }
				p(w or 0.34, 1.6, 0.4, x, 0.8, z, e)
				p((w or 0.34) + 0.06, 0.25, 0.46, x, 0.12, z, with(e, { color = hoof }))
			end
		end
	end
	-- four wheels on h1..h4: each turns about its own axle, so its swing does not show
	local function wheels(x: number, z: number, d: number, w: number, color: Color3, hub: Color3)
		local k = 0
		for _, sz in { -1, 1 } do
			for _, sx in { -1, 1 } do
				k += 1
				local at = V(sx * x, d / 2, sz * z)
				local e = { color = color, shape = CYL, role = "h" .. k, joint = at }
				p(w, d, d, at.X, at.Y, at.Z, e)
				p(w + 0.06, d * 0.45, d * 0.45, at.X, at.Y, at.Z, with(e, { color = hub, material = M.Metal }))
			end
		end
	end

	-- MODERN ARMY: helmets and plate carriers in the side colour, camo trousers, rifles,
	-- a jeep with a mounted gun and a tank.
	out.modern = {}
	list = {}
	legs(C.camo, C.black)
	p(1.3, 1.5, 0.8, 0, 1.75, 0, { color = C.olive, material = M.Fabric })
	p(1.36, 1.15, 0.9, 0, 1.85, -0.02, { tint = 0.72, material = M.Fabric }) -- plate carrier
	p(0.9, 0.5, 0.2, 0, 1.55, -0.5, { color = C.olive }) -- pouches
	p(1.36, 0.2, 0.86, 0, 1.12, 0, { color = C.black })
	p(1.7, 0.3, 0.95, 0, 2.42, 0, { tint = 1.05 }) -- shoulders: the side seen from above
	p(0.9, 0.9, 0.9, 0, 2.95, 0, { color = SKIN, shape = BALL })
	p(1.08, 0.62, 1.1, 0, 3.3, 0.02, { color = C.olive, shape = BALL }) -- helmet
	p(1.12, 0.12, 1.14, 0, 3.08, 0.02, { color = C.olive })
	p(0.7, 0.16, 0.1, 0, 3.0, -0.46, { color = C.black }) -- goggles strap
	p(0.32, 0.18, 0.12, 0, 3.52, -0.5, { color = C.gun }) -- night sight mount
	arm({ color = C.olive, material = M.Fabric })
	p(0.12, 1.1, 0.34, 0.84, 0.95, -0.05, with(W, { color = C.black, material = M.Metal })) -- machete
	p(0.16, 0.35, 0.22, 0.84, 1.55, -0.05, with(W, { color = C.gun }))
	p(1.4, 2.2, 0.16, -0.78, 1.95, -0.62, with(S, { color = C.black, material = M.Metal })) -- riot shield
	p(0.8, 0.22, 0.1, -0.78, 2.55, -0.72, with(S, { color = C.visor, material = M.Glass }))
	p(1.42, 0.24, 0.12, -0.78, 1.5, -0.72, with(S, { tint = 1.15 }))
	p(0.9, 0.9, 0.5, 0, 2.0, 0.55, { color = C.olive }) -- pack
	out.modern.Guard = list

	list = {}
	legs(C.camo, C.black)
	p(1.1, 1.5, 0.7, 0, 1.75, 0, { color = C.olive, material = M.Fabric })
	p(1.16, 1.1, 0.8, 0, 1.85, -0.02, { tint = 0.72, material = M.Fabric })
	p(1.14, 0.2, 0.74, 0, 1.12, 0, { color = C.black })
	p(1.4, 0.28, 0.9, 0, 2.42, 0, { tint = 1.05 })
	p(0.85, 0.85, 0.85, 0, 2.9, 0, { color = SKIN, shape = BALL })
	p(1.0, 0.58, 1.02, 0, 3.24, 0.02, { color = C.olive, shape = BALL })
	p(1.04, 0.12, 1.06, 0, 3.02, 0.02, { color = C.olive })
	p(0.8, 1.0, 0.45, 0, 2.0, 0.5, { color = C.olive }) -- pack
	p(0.1, 1.2, 0.1, 0.3, 3.0, 0.6, { color = C.black }) -- radio antenna
	bowArms({ color = C.olive, material = M.Fabric })
	rifle(C.gun, C.black, C.flash, 0.9)
	out.modern.Ranger = list

	list = {}
	wheels(1.2, 1.4, 1.3, 0.5, C.tyre, C.gun)
	p(2.3, 0.7, 4.2, 0, 1.35, 0, { tint = 0.6, material = M.Metal }) -- body
	p(2.2, 0.55, 1.4, 0, 1.95, -1.35, { tint = 0.66, material = M.Metal }) -- bonnet
	p(2.5, 0.35, 1.1, 0, 1.45, -1.4, { color = C.olive }) -- front fenders
	p(2.5, 0.35, 1.1, 0, 1.45, 1.45, { color = C.olive })
	p(2.2, 0.3, 0.2, 0, 1.35, -2.15, { color = C.black }) -- bumper
	p(0.3, 0.2, 0.1, -0.7, 1.75, -2.12, { color = C.flash, material = M.Neon })
	p(0.3, 0.2, 0.1, 0.7, 1.75, -2.12, { color = C.flash, material = M.Neon })
	p(2.1, 0.8, 0.1, 0, 2.55, -0.6, { color = C.visor, material = M.Glass }) -- windscreen
	p(2.2, 0.12, 0.14, 0, 2.98, -0.6, { color = C.black })
	p(0.12, 1.3, 0.12, -1.05, 2.4, 0.9, { color = C.black }) -- roll bar
	p(0.12, 1.3, 0.12, 1.05, 2.4, 0.9, { color = C.black })
	p(2.2, 0.12, 0.12, 0, 3.05, 0.9, { color = C.black })
	p(1.0, 1.1, 0.7, 0, 2.85, 0.4, { tint = 0.72, material = M.Fabric }) -- gunner
	p(0.8, 0.8, 0.8, 0, 3.8, 0.4, { color = SKIN, shape = BALL })
	p(0.95, 0.55, 0.95, 0, 4.1, 0.42, { color = C.olive, shape = BALL })
	local G = { role = "lance", joint = V(0, 3.45, 0.1) }
	p(0.5, 0.4, 0.3, 0, 3.4, 0.1, with(G, { color = C.gun, material = M.Metal })) -- the gun on its ring
	p(0.34, 0.4, 1.4, 0, 3.55, -0.65, with(G, { color = C.gun, material = M.Metal }))
	p(0.14, 0.14, 1.6, 0, 3.6, -2.1, with(G, { color = C.black, material = M.Metal }))
	p(1.1, 0.7, 0.1, 0, 3.6, -0.2, with(G, { tint = 0.9, material = M.Metal })) -- gun shield
	p(0.06, 2.2, 0.06, -0.95, 3.1, 1.9, { color = C.black }) -- whip antenna with a pennant
	p(0.05, 0.4, 0.6, -0.95, 4.0, 2.2, { tint = 1.25 })
	p(0.9, 0.5, 0.6, 0.5, 2.0, 1.75, { color = C.olive }) -- jerrycans
	out.modern.Rider = list

	list = {}
	for _, sx in { -1, 1 } do
		p(0.95, 1.2, 6.2, sx * 1.75, 0.7, 0, { color = C.tyre, material = M.Metal }) -- tracks
		for k = -2, 2 do
			p(1.0, 0.8, 0.8, sx * 1.75, 0.55, k * 1.2, { color = C.gun, shape = CYL })
		end
		p(1.1, 0.16, 6.3, sx * 1.75, 1.38, 0, { color = C.olive }) -- track guards
	end
	p(2.7, 1.1, 5.6, 0, 1.75, 0.1, { color = C.olive, material = M.Metal }) -- hull
	p(2.6, 0.5, 1.2, 0, 1.6, -2.85, { color = C.olive, material = M.Metal }, A(0.5, 0, 0)) -- glacis
	p(2.9, 0.3, 4.6, 0, 2.38, 0.4, { tint = 0.62, material = M.Metal }) -- deck in the side colour
	p(2.4, 1.0, 2.6, 0, 2.9, 0.5, { tint = 0.7, material = M.Metal }) -- turret
	p(1.9, 0.5, 1.6, 0, 3.6, 0.6, { tint = 0.6, material = M.Metal })
	p(0.6, 0.3, 0.6, 0.5, 3.95, 0.9, { color = C.gun, shape = CYL }, A(0, 0, math.rad(90))) -- hatch
	p(0.9, 0.9, 0.6, 0, 2.9, -0.95, { color = C.gun, material = M.Metal }) -- mantlet
	local L = { role = "log", joint = ZERO }
	p(
		4.4,
		0.36,
		0.36,
		0,
		2.95,
		-3.2,
		with(L, { color = C.gun, material = M.Metal, shape = CYL }),
		A(0, math.rad(90), 0)
	)
	p(
		0.8,
		0.55,
		0.55,
		0,
		2.95,
		-5.3,
		with(L, { color = C.black, material = M.Metal, shape = CYL }),
		A(0, math.rad(90), 0)
	)
	p(0.06, 2.0, 0.06, -0.8, 4.6, 1.6, { color = C.black })
	p(0.05, 0.4, 0.6, -0.8, 5.4, 1.9, { tint = 1.25 })
	p(1.2, 0.6, 0.7, 0, 2.5, 2.8, { color = C.olive }) -- stowage box
	out.modern.Ram = list

	-- CYBER LEGION: black armour, chrome, light strips in the side colour, visors and blades
	-- of the set's glow, hover bikes and a hover tank.
	local NEON_SIDE = { tint = 1.15, material = M.Neon }
	out.cyber = {}
	list = {}
	legs(C.carbon, C.chrome, M.Metal)
	p(0.12, 0.9, 0.1, -0.3, 0.55, -0.26, with(NEON_SIDE, { role = "legL", joint = LEG_L }))
	p(0.12, 0.9, 0.1, 0.3, 0.55, -0.26, with(NEON_SIDE, { role = "legR", joint = LEG_R }))
	p(1.3, 1.5, 0.8, 0, 1.75, 0, { color = C.night, material = M.Metal })
	p(1.1, 0.9, 0.12, 0, 2.0, -0.44, { tint = 0.75, material = M.Metal }) -- chest plate
	p(0.12, 1.0, 0.13, 0, 1.65, -0.46, NEON_SIDE)
	p(1.36, 0.16, 0.86, 0, 1.12, 0, { color = C.chrome, material = M.Metal })
	p(1.8, 0.4, 1.0, 0, 2.42, 0, { tint = 0.85, material = M.Metal }) -- shoulder plates
	p(1.82, 0.08, 1.02, 0, 2.64, 0, NEON_SIDE)
	p(0.92, 1.0, 0.96, 0, 3.05, 0, { color = C.night, material = M.Metal }) -- helmet
	p(0.8, 0.2, 0.1, 0, 3.12, -0.5, { accent = true, material = M.Neon }) -- visor
	p(0.1, 0.5, 0.8, 0, 3.6, 0.05, { color = C.chrome, material = M.Metal }) -- fin
	arm({ color = C.night, material = M.Metal })
	p(0.24, 0.4, 0.24, 0.84, 1.3, -0.05, with(W, { color = C.chrome, material = M.Metal })) -- hilt
	p(0.1, 2.0, 0.26, 0.84, 0.1, -0.05, with(W, { accent = true, material = M.Neon })) -- energy blade
	p(0.25, 0.9, 0.4, -0.78, 2.0, -0.35, with(S, { color = C.chrome, material = M.Metal })) -- emitter
	p(
		0.08,
		1.5,
		1.5,
		-0.78,
		2.0,
		-0.62,
		with(S, { tint = 0.95, material = M.Neon, shape = CYL }),
		A(0, math.rad(90), 0)
	)
	p(0.1, 1.65, 1.65, -0.78, 2.0, -0.58, with(S, { color = C.carbon, shape = CYL }), A(0, math.rad(90), 0))
	out.cyber.Guard = list

	list = {}
	legs(C.carbon, C.chrome, M.Metal)
	p(1.1, 1.5, 0.7, 0, 1.75, 0, { color = C.night, material = M.Metal })
	p(0.95, 0.8, 0.12, 0, 2.0, -0.38, { tint = 0.75, material = M.Metal })
	p(1.14, 0.16, 0.74, 0, 1.12, 0, { color = C.chrome, material = M.Metal })
	p(1.5, 0.34, 0.9, 0, 2.42, 0, { tint = 0.85, material = M.Metal })
	p(1.52, 0.08, 0.92, 0, 2.62, 0, NEON_SIDE)
	p(0.86, 0.95, 0.9, 0, 3.0, 0, { color = C.night, material = M.Metal })
	p(0.74, 0.18, 0.1, 0, 3.05, -0.47, { accent = true, material = M.Neon })
	p(0.5, 0.4, 0.12, 0, 3.5, 0.3, { color = C.chrome, material = M.Metal }) -- antenna fins
	p(0.8, 0.9, 0.4, 0, 2.0, 0.48, { color = C.carbon, material = M.Metal }) -- power pack
	p(0.5, 0.12, 0.42, 0, 2.3, 0.5, NEON_SIDE)
	bowArms({ color = C.night, material = M.Metal })
	rifle(C.chrome, C.night, C.cyan, 1.0)
	p(0.08, 0.08, 1.0, -0.22, 2.4, -1.35, with(B, { accent = true, material = M.Neon })) -- coil
	-- the shot: a beam of the set's glow instead of a flash
	for _, s in list do
		if s.role == "nock" then
			s.size = V(0.16, 0.16, 2.6)
			s.offset = s.offset * CFrame.new(0, 0, -1.1)
			s.color = nil
			s.accent = true
		end
	end
	out.cyber.Ranger = list

	list = {}
	-- hover pads on h1..h4 bob as the bike flies
	local k = 0
	for _, z in { -1.3, 1.3 } do
		for _, x in { -0.55, 0.55 } do
			k += 1
			local e = { role = "h" .. k, joint = V(x, 1.0, z) }
			p(0.5, 0.5, 0.9, x, 1.0, z, with(e, { color = C.carbon, material = M.Metal }))
			p(0.42, 0.1, 0.8, x, 0.72, z, with(e, { accent = true, material = M.Neon }))
		end
	end
	p(1.3, 0.9, 3.9, 0, 1.75, 0, { color = C.night, material = M.Metal }) -- body
	p(1.4, 0.5, 2.6, 0, 2.2, -0.3, { tint = 0.75, material = M.Metal }) -- fairing in the side colour
	p(1.0, 0.6, 1.3, 0, 2.15, -2.1, { color = C.chrome, material = M.Metal }, A(-0.3, 0, 0)) -- nose
	p(0.9, 0.12, 0.12, 0, 2.05, -2.75, { accent = true, material = M.Neon }) -- headlight
	p(1.42, 0.1, 3.0, 0, 1.4, 0, NEON_SIDE) -- underglow strip
	p(1.0, 0.7, 0.4, 0, 2.15, 2.0, { color = C.chrome, material = M.Metal }) -- thruster
	p(0.8, 0.5, 0.12, 0, 2.15, 2.22, { accent = true, material = M.Neon })
	p(1.0, 1.3, 0.75, 0, 3.15, 0.35, { color = C.night, material = M.Metal }) -- rider
	p(1.4, 0.32, 0.8, 0, 3.75, 0.35, { tint = 0.85, material = M.Metal })
	p(0.86, 0.95, 0.9, 0, 4.3, 0.35, { color = C.night, material = M.Metal })
	p(0.74, 0.18, 0.1, 0, 4.35, -0.12, { accent = true, material = M.Neon })
	local Ln = { role = "lance", joint = V(0.75, 3.4, 0.4) }
	p(0.24, 0.24, 1.0, 0.75, 3.4, -0.2, with(Ln, { color = C.chrome, material = M.Metal }))
	p(0.14, 0.14, 4.4, 0.75, 3.5, -2.9, with(Ln, { accent = true, material = M.Neon })) -- energy lance
	out.cyber.Rider = list

	list = {}
	for _, x in { -1.6, 1.6 } do
		for _, z in { -2.0, 2.0 } do
			p(1.2, 0.5, 1.6, x, 0.55, z, { color = C.carbon, material = M.Metal })
			p(1.0, 0.12, 1.4, x, 0.25, z, { accent = true, material = M.Neon }) -- hover glow
		end
	end
	p(3.6, 1.2, 5.8, 0, 1.4, 0, { color = C.night, material = M.Metal }) -- hull
	p(3.0, 0.8, 1.4, 0, 1.6, -3.0, { color = C.night, material = M.Metal }, A(0.45, 0, 0))
	p(3.7, 0.12, 5.9, 0, 1.0, 0, NEON_SIDE)
	p(3.0, 0.4, 4.4, 0, 2.2, 0.3, { tint = 0.7, material = M.Metal }) -- deck
	p(2.2, 1.0, 2.4, 0, 2.9, 0.5, { color = C.carbon, material = M.Metal }) -- turret
	p(2.3, 0.1, 2.5, 0, 3.2, 0.5, NEON_SIDE)
	p(1.2, 0.3, 1.2, 0, 3.55, 0.6, { color = C.chrome, material = M.Metal })
	local Lc = { role = "log", joint = ZERO }
	p(
		3.8,
		0.5,
		0.5,
		0,
		2.9,
		-2.6,
		with(Lc, { color = C.chrome, material = M.Metal, shape = CYL }),
		A(0, math.rad(90), 0)
	)
	for z = 0, 2 do
		p(
			0.3,
			0.72,
			0.72,
			0,
			2.9,
			-1.8 - z * 1.0,
			with(Lc, { accent = true, material = M.Neon, shape = CYL }),
			A(0, math.rad(90), 0)
		)
	end
	p(0.9, 0.9, 0.9, 0, 2.9, -4.6, with(Lc, { accent = true, material = M.Neon, shape = BALL })) -- plasma head
	out.cyber.Ram = list

	-- FOREST ELVES: slim figures with pointed ears and leaf crowns, leaf shields, glaives,
	-- tall longbows, riders on stags with antlers, a living-wood ram under a canopy.
	out.elves = {}
	local function ears(y: number, w: number, z: number?)
		for _, sx in { -1, 1 } do
			p(
				0.1,
				0.16,
				0.42,
				sx * (w / 2 + 0.04),
				y + 0.08,
				(z or 0) + 0.12,
				{ color = C.elfSkin },
				A(0.6, sx * 0.5, sx * 0.3)
			)
		end
	end
	local function leafCrown(y: number, w: number, z: number?)
		p(w + 0.06, 0.1, w + 0.06, 0, y, z or 0, { accent = true, shape = CYL }, A(0, 0, math.rad(90)))
		for i = 0, 4 do
			local a = (i - 2) * 0.42
			p(
				0.14,
				0.42,
				0.06,
				math.sin(a) * w * 0.52,
				y + 0.2,
				(z or 0) - math.cos(a) * w * 0.52,
				{ accent = true },
				A(-0.3, -a, 0)
			)
		end
	end
	list = {}
	legs(C.leafDark, C.bark)
	p(1.15, 1.5, 0.7, 0, 1.75, 0, { tint = 0.7, material = M.Fabric }) -- tunic
	p(0.12, 1.5, 0.1, 0, 1.75, -0.36, { accent = true }) -- gold seam
	p(1.2, 0.18, 0.76, 0, 1.12, 0, { color = C.bark })
	p(1.5, 0.3, 0.85, 0, 2.42, 0, { color = C.leaf, material = M.Fabric }) -- leaf mantle
	p(0.85, 0.85, 0.85, 0, 2.95, 0, { color = C.elfSkin, shape = BALL })
	p(0.92, 0.7, 0.5, 0, 3.05, 0.22, { color = C.elfGold, shape = BALL }) -- long hair
	p(0.5, 1.0, 0.25, 0, 2.5, 0.42, { color = C.elfGold })
	ears(2.95, 0.85)
	leafCrown(3.32, 0.82)
	p(1.05, 1.9, 0.1, 0, 1.85, 0.42, { color = C.leaf, material = M.Fabric }, A(0.08, 0, 0)) -- cloak
	arm({ tint = 0.7, material = M.Fabric })
	p(0.12, 2.6, 0.12, 0.84, 1.2, -0.05, with(W, { color = C.barkDark })) -- glaive shaft
	p(0.08, 1.0, 0.36, 0.84, -0.25, -0.18, with(W, { color = C.moonstone, material = M.Metal }), A(0.25, 0, 0))
	p(1.3, 1.3, 0.16, -0.78, 1.95, -0.6, with(S, { tint = 1.0 }), A(0, 0, math.rad(45))) -- leaf shield
	p(0.08, 1.7, 0.18, -0.78, 1.95, -0.7, with(S, { accent = true }))
	p(0.3, 0.3, 0.12, -0.78, 1.95, -0.72, with(S, { color = C.leafLight, shape = BALL }))
	out.elves.Guard = list

	list = {}
	legs(C.leafDark, C.bark)
	p(1.0, 1.5, 0.66, 0, 1.75, 0, { tint = 0.7, material = M.Fabric })
	p(1.04, 0.18, 0.7, 0, 1.12, 0, { color = C.bark })
	p(1.4, 0.28, 0.85, 0, 2.42, 0, { color = C.leaf, material = M.Fabric })
	p(0.82, 0.82, 0.82, 0, 2.9, 0, { color = C.elfSkin, shape = BALL })
	p(0.98, 0.82, 0.98, 0, 3.12, 0.1, { color = C.leaf, material = M.Fabric }) -- leaf hood
	p(0.12, 0.5, 0.5, 0, 3.5, 0.3, { accent = true }, A(-0.5, 0, 0))
	ears(2.9, 0.92)
	p(0.36, 1.3, 0.36, 0.3, 2.2, 0.5, { color = C.bark }, A(0.25, 0, -0.2)) -- quiver
	p(0.3, 0.3, 0.3, 0.42, 2.95, 0.62, { color = C.leafLight }, A(0.25, 0, -0.2)) -- fletchings
	bowArms({ tint = 0.7, material = M.Fabric })
	p(0.14, 2.0, 0.2, -0.62, 3.25, -1.05, with(B, { color = C.barkDark, material = M.Wood }), A(0.3, 0, 0)) -- longbow
	p(0.14, 2.0, 0.2, -0.62, 1.45, -1.05, with(B, { color = C.barkDark, material = M.Wood }), A(-0.3, 0, 0))
	p(0.18, 0.3, 0.24, -0.62, 4.2, -0.78, with(B, { accent = true }))
	p(0.18, 0.3, 0.24, -0.62, 0.5, -0.78, with(B, { accent = true }))
	p(0.05, 3.4, 0.05, -0.62, 2.35, -0.7, { color = C.paper, role = "draw", joint = ZERO })
	p(0.08, 0.08, 1.9, -0.55, 2.35, -1.3, { color = C.leafLight, role = "nock", joint = ZERO })
	out.elves.Ranger = list

	list = {}
	p(1.2, 1.2, 3.0, 0, 2.3, 0, { color = C.stag }) -- stag body
	p(1.0, 0.6, 1.4, 0, 1.85, -0.5, { color = C.stagLight }) -- pale belly
	p(0.6, 1.6, 0.7, 0, 3.15, -1.5, { color = C.stag }, A(-0.35, 0, 0)) -- neck
	p(0.55, 0.55, 1.1, 0, 3.9, -2.05, { color = C.stag }, A(0.4, 0, 0)) -- head
	p(0.4, 0.3, 0.3, 0, 3.7, -2.55, { color = C.barkDark })
	for _, sx in { -1, 1 } do -- antlers
		p(0.12, 1.2, 0.12, sx * 0.3, 4.7, -1.85, { color = C.stagLight }, A(0.2, 0, -sx * 0.45))
		p(0.1, 0.7, 0.1, sx * 0.62, 5.25, -1.95, { color = C.stagLight }, A(-0.4, 0, -sx * 0.1))
		p(0.1, 0.6, 0.1, sx * 0.48, 5.1, -1.55, { color = C.stagLight }, A(0.6, 0, -sx * 0.3))
		p(0.1, 0.5, 0.1, sx * 0.85, 4.95, -1.85, { color = C.stagLight }, A(0, 0, -sx * 1.0))
	end
	p(0.25, 0.5, 0.25, 0, 2.7, 1.55, { color = C.stagLight }, A(0.6, 0, 0)) -- tail
	horseLegs(C.stag, C.barkDark, 0.26)
	p(1.3, 0.5, 1.6, 0, 2.95, 0.15, { tint = 0.85, material = M.Fabric }) -- saddle cloth
	p(1.32, 0.1, 1.62, 0, 3.22, 0.15, { accent = true })
	p(0.95, 1.4, 0.7, 0, 3.75, 0.25, { tint = 0.7, material = M.Fabric }) -- elf rider
	p(1.3, 0.28, 0.8, 0, 4.42, 0.25, { color = C.leaf, material = M.Fabric })
	p(0.78, 0.78, 0.78, 0, 4.85, 0.25, { color = C.elfSkin, shape = BALL })
	p(0.85, 0.65, 0.5, 0, 4.95, 0.45, { color = C.elfGold, shape = BALL })
	ears(4.85, 0.78, 0.25)
	leafCrown(5.2, 0.76, 0.25)
	p(1.0, 1.6, 0.1, 0, 3.9, 0.7, { color = C.leaf, material = M.Fabric }, A(0.3, 0, 0))
	local Le = { role = "lance", joint = V(0.75, 3.8, 0.4) }
	p(0.16, 0.16, 5.0, 0.75, 3.9, -1.4, with(Le, { color = C.barkDark }))
	p(0.1, 0.36, 0.9, 0.75, 3.9, -4.3, with(Le, { color = C.moonstone, material = M.Metal }))
	p(0.05, 0.5, 0.7, 0.75, 4.2, -3.5, with(Le, { tint = 1.25 }))
	out.elves.Rider = list

	list = {}
	for _, sx in { -1, 1 } do -- root runners instead of wheels
		p(0.9, 0.8, 6.4, sx * 1.8, 0.45, 0, { color = C.barkDark, material = M.Wood })
		p(0.6, 0.6, 1.6, sx * 1.8, 0.4, -3.4, { color = C.barkDark, material = M.Wood }, A(0.5, 0, 0))
	end
	p(3.6, 0.6, 5.6, 0, 1.2, 0, { color = C.bark, material = M.Wood })
	for _, x in { -1.6, 1.6 } do -- curved branch frame
		for _, z in { -2.0, 2.2 } do
			p(0.35, 3.0, 0.35, x, 2.9, z, { color = C.bark, material = M.Wood }, A(0, 0, x > 0 and -0.12 or 0.12))
		end
	end
	p(4.4, 0.4, 5.6, 0, 4.4, 0.1, { tint = 0.8, material = M.Fabric }) -- canopy cloth
	for _, at in { { -1.4, -1.8 }, { 1.4, -1.6 }, { -1.2, 1.6 }, { 1.5, 1.9 }, { 0, 0.1 } } do
		p(1.9, 1.9, 1.9, at[1], 4.85, at[2], { color = C.leaf, shape = BALL, material = M.Grass })
	end
	local Lw = { role = "log", joint = ZERO }
	p(7.2, 1.1, 1.1, 0, 2.5, -0.8, with(Lw, { color = C.bark, shape = CYL, material = M.Wood }), A(0, math.rad(90), 0))
	p(1.5, 1.5, 1.5, 0, 2.6, -4.5, with(Lw, { color = C.barkDark, shape = BALL, material = M.Wood })) -- carved head
	for _, sx in { -1, 1 } do
		p(0.2, 1.4, 0.2, sx * 0.55, 3.6, -4.5, with(Lw, { accent = true }), A(0.3, 0, -sx * 0.5))
	end
	p(0.3, 0.3, 0.2, 0, 2.8, -5.25, with(Lw, { color = C.leafLight, material = M.Neon }))
	out.elves.Ram = list

	-- EGYPT: striped nemes headdresses, broad collars, linen kilts, khopesh swords, tall
	-- round-topped shields, composite bows, chariots, a sphinx-headed ram on a sledge.
	out.egypt = {}
	local function nemes(y: number, w: number, z: number?)
		local zz = z or 0
		p(w + 0.1, 0.5, w + 0.08, 0, y + 0.12, zz, { tint = 0.9, material = M.Fabric })
		for i = 0, 1 do
			p(w + 0.14, 0.08, w + 0.12, 0, y + 0.0 + i * 0.22, zz, { color = C.gold })
		end
		for _, sx in { -1, 1 } do -- lappets falling to the chest
			p(0.24, 0.8, 0.14, sx * (w / 2 - 0.02), y - 0.55, zz - w * 0.32, { tint = 0.9, material = M.Fabric })
			p(0.26, 0.08, 0.16, sx * (w / 2 - 0.02), y - 0.45, zz - w * 0.32, { color = C.gold })
		end
		p(w * 0.8, 0.7, 0.24, 0, y - 0.35, zz + w * 0.45, { tint = 0.9, material = M.Fabric }) -- back tail
		p(0.12, 0.26, 0.1, 0, y + 0.3, zz - w / 2 - 0.04, { color = C.gold }) -- uraeus
	end
	local function collar(y: number, w: number, d: number)
		p(w, 0.16, d, 0, y, 0, { color = C.gold, material = M.Metal })
		p(w * 0.9, 0.14, 0.08, 0, y - 0.12, -d / 2, { color = C.lapis })
	end
	list = {}
	legs(C.bronzeSkin, C.gold)
	p(1.3, 1.0, 0.8, 0, 2.0, 0, { color = C.bronzeSkin }) -- bare chest
	p(1.4, 0.75, 0.86, 0, 1.25, 0, { color = C.linen, material = M.Fabric }) -- kilt
	p(0.5, 0.65, 0.1, 0, 1.15, -0.45, { tint = 1.0 }) -- kilt apron in the side colour
	p(1.44, 0.16, 0.9, 0, 1.6, 0, { tint = 0.8 })
	collar(2.42, 1.5, 0.95)
	p(0.9, 0.9, 0.9, 0, 2.95, 0, { color = C.bronzeSkin, shape = BALL })
	nemes(3.15, 0.92)
	arm({ color = C.bronzeSkin })
	p(0.3, 0.12, 0.3, 0.84, 1.42, -0.05, with(W, { color = C.gold })) -- bracer
	p(0.14, 0.75, 0.2, 0.84, 1.0, -0.05, with(W, { color = C.lacquer })) -- khopesh grip
	p(0.1, 0.8, 0.3, 0.84, 0.3, -0.12, with(W, { color = C.brass, material = M.Metal }))
	p(0.1, 0.5, 0.32, 0.84, -0.15, -0.35, with(W, { color = C.brass, material = M.Metal }), A(-0.9, 0, 0)) -- the hook
	p(1.3, 1.8, 0.22, -0.78, 1.75, -0.6, with(S, { tint = 1.0 })) -- tall shield, round top
	p(0.22, 1.3, 1.3, -0.78, 2.65, -0.6, with(S, { tint = 1.0, shape = CYL }), A(0, math.rad(90), 0))
	p(1.0, 1.0, 0.1, -0.78, 1.95, -0.72, with(S, { color = C.linen, material = M.Fabric })) -- hide patch
	p(0.3, 0.3, 0.12, -0.78, 1.95, -0.78, with(S, { color = C.gold, shape = BALL }))
	out.egypt.Guard = list

	list = {}
	legs(C.bronzeSkin, C.gold)
	p(1.1, 1.0, 0.7, 0, 2.0, 0, { color = C.bronzeSkin })
	p(1.2, 0.75, 0.76, 0, 1.25, 0, { color = C.linen, material = M.Fabric })
	p(0.45, 0.65, 0.1, 0, 1.15, -0.4, { tint = 1.0 })
	p(1.24, 0.16, 0.8, 0, 1.6, 0, { tint = 0.8 })
	collar(2.42, 1.3, 0.85)
	p(0.85, 0.85, 0.85, 0, 2.9, 0, { color = C.bronzeSkin, shape = BALL })
	nemes(3.1, 0.86)
	p(0.4, 1.3, 0.4, 0.3, 2.1, 0.45, { tint = 0.8 }, A(0.25, 0, -0.2)) -- quiver
	bowArms({ color = C.bronzeSkin })
	-- composite bow: angled limbs with recurved tips
	p(0.14, 1.2, 0.2, -0.62, 2.95, -1.0, with(B, { color = C.cedar, material = M.Wood }), A(0.5, 0, 0))
	p(0.14, 1.2, 0.2, -0.62, 1.75, -1.0, with(B, { color = C.cedar, material = M.Wood }), A(-0.5, 0, 0))
	p(0.14, 0.5, 0.2, -0.62, 3.6, -1.15, with(B, { color = C.gold }), A(-0.5, 0, 0))
	p(0.14, 0.5, 0.2, -0.62, 1.1, -1.15, with(B, { color = C.gold }), A(0.5, 0, 0))
	p(0.05, 2.6, 0.05, -0.62, 2.35, -0.72, { color = C.linen, role = "draw", joint = ZERO })
	p(0.08, 0.08, 1.7, -0.55, 2.35, -1.3, { color = C.linen, role = "nock", joint = ZERO })
	out.egypt.Ranger = list

	list = {}
	-- a horse (forward) pulling a two-wheeled chariot with the warrior standing in it
	p(1.2, 1.1, 2.4, 0, 2.2, -1.6, { color = C.limestone }) -- white horse
	p(0.6, 1.4, 0.8, 0, 3.0, -2.9, { color = C.limestone }, A(-0.5, 0, 0))
	p(0.5, 0.55, 1.1, 0, 3.6, -3.45, { color = C.limestone }, A(0.35, 0, 0))
	p(0.2, 0.7, 0.2, 0, 4.2, -3.0, { tint = 1.2 }) -- plume
	p(1.3, 0.7, 1.6, 0, 2.4, -1.6, { tint = 0.9, material = M.Fabric }) -- caparison
	local k2 = 0
	for _, z in { -2.5, -0.7 } do
		for _, x in { -0.4, 0.4 } do
			k2 += 1
			local e = { color = C.limestone, role = "h" .. k2, joint = V(x, 1.6, z) }
			p(0.28, 1.6, 0.34, x, 0.8, z, e)
		end
	end
	p(0.14, 0.14, 2.4, 0, 2.2, -0.1, { color = C.cedar }) -- pole
	for _, sx in { -1, 1 } do -- spoked wheels
		p(0.2, 1.8, 1.8, sx * 1.05, 0.9, 1.3, { color = C.cedar, shape = CYL })
		p(0.24, 0.5, 0.5, sx * 1.05, 0.9, 1.3, { color = C.gold, shape = CYL })
	end
	p(2.2, 0.16, 0.16, 0, 0.9, 1.3, { color = C.cedarDark }) -- axle
	p(1.7, 0.2, 1.3, 0, 1.6, 1.25, { color = C.cedar }) -- chariot floor
	p(1.7, 1.0, 0.12, 0, 2.15, 0.65, { tint = 0.85 }) -- front screen in the side colour
	p(0.12, 1.0, 1.1, -0.82, 2.15, 1.2, { tint = 0.85 })
	p(0.12, 1.0, 1.1, 0.82, 2.15, 1.2, { tint = 0.85 })
	p(1.72, 0.12, 0.14, 0, 2.7, 0.65, { color = C.gold })
	p(0.9, 1.2, 0.7, 0, 2.6, 1.3, { color = C.bronzeSkin }) -- charioteer
	p(1.0, 0.5, 0.74, 0, 2.05, 1.3, { color = C.linen, material = M.Fabric })
	collar(3.25, 1.2, 0.8)
	list[#list].offset += V(0, 0, 1.3)
	list[#list - 1].offset += V(0, 0, 1.3)
	p(0.8, 0.8, 0.8, 0, 3.7, 1.3, { color = C.bronzeSkin, shape = BALL })
	nemes(3.9, 0.82, 1.3)
	local Lg = { role = "lance", joint = V(0.6, 3.1, 1.2) }
	p(0.14, 0.14, 4.6, 0.6, 3.2, -0.6, with(Lg, { color = C.cedar }))
	p(0.12, 0.3, 0.7, 0.6, 3.2, -3.1, with(Lg, { color = C.brass, material = M.Metal }))
	out.egypt.Rider = list

	list = {}
	p(3.8, 0.4, 6.4, 0, 0.5, 0, { color = C.cedar, material = M.Wood }) -- sledge
	for _, z in { -2.4, 0, 2.4 } do -- rollers
		p(4.2, 0.6, 0.6, 0, 0.3, z, { color = C.trunk, shape = CYL, material = M.Wood })
	end
	p(3.4, 0.6, 5.6, 0, 1.0, 0, { color = C.sandDark, material = M.Sandstone })
	for _, x in { -1.5, 1.5 } do
		for _, z in { -2.2, 2.2 } do
			p(0.4, 3.0, 0.4, x, 2.6, z, { color = C.gold, material = M.Metal, shape = CYL }, A(0, 0, math.rad(90)))
		end
	end
	p(4.0, 0.3, 5.4, 0, 4.2, 0, { color = C.linen, material = M.Fabric }) -- linen awning, striped
	for _, z in { -2, -0.7, 0.6, 1.9 } do
		p(4.04, 0.32, 0.5, 0, 4.2, z, { tint = 0.95, material = M.Fabric })
	end
	local Ls = { role = "log", joint = ZERO }
	p(7.0, 1.1, 1.1, 0, 2.4, -0.6, with(Ls, { color = C.trunk, shape = CYL, material = M.Wood }), A(0, math.rad(90), 0))
	p(1.5, 1.4, 1.5, 0, 2.6, -4.3, with(Ls, { color = C.gold, material = M.Metal })) -- sphinx head
	p(1.9, 1.0, 1.0, 0, 2.5, -3.9, with(Ls, { color = C.lapis })) -- its nemes
	p(1.1, 0.25, 0.2, 0, 3.0, -5.07, with(Ls, { color = C.lapis }))
	p(0.3, 0.6, 0.3, 0, 1.7, -5.0, with(Ls, { color = C.gold })) -- beard
	out.egypt.Ram = list

	-- SAMURAI: lacquered armour, big square shoulder plates in the side colour, horned
	-- kabuto, katanas, sashimono banners on the back, tall yumi bows, armoured horses.
	out.samurai = {}
	local function kabuto(y: number, w: number, z: number?, big: boolean?)
		local zz = z or 0
		p(w + 0.1, 0.5, w + 0.1, 0, y, zz, { color = C.lacquer, shape = BALL })
		p(w + 0.5, 0.12, w + 0.4, 0, y - 0.2, zz + 0.1, { color = C.lacquer }, A(0.15, 0, 0)) -- neck guard
		p(w + 0.6, 0.1, w + 0.5, 0, y - 0.35, zz + 0.15, { tint = 0.7 }, A(0.25, 0, 0))
		local s = if big then 1.5 else 1
		for _, sx in { -1, 1 } do -- the golden horns (kuwagata)
			p(0.1, 0.7 * s, 0.1, sx * 0.24 * s, y + 0.45 * s, zz - w / 2, { accent = true }, A(0, 0, -sx * 0.45))
		end
		p(0.36, 0.3, 0.06, 0, y - 0.12, zz - w / 2 - 0.08, { accent = true })
	end
	local function sashimono(x: number, y: number, z: number)
		p(0.08, 2.4, 0.08, x, y, z, { color = C.cedarDark })
		p(0.06, 1.5, 0.75, x, y + 0.4, z - 0.42, { tint = 1.15, material = M.Fabric })
		p(0.07, 0.3, 0.3, x, y + 0.6, z - 0.42, { color = C.paper, shape = BALL })
	end
	list = {}
	legs(C.lacquer, C.cedarDark)
	p(1.3, 1.5, 0.8, 0, 1.75, 0, { tint = 0.6, material = M.Metal }) -- do (lamellar)
	for _, y in { 1.35, 1.75, 2.15 } do
		p(1.34, 0.07, 0.84, 0, y, 0, { color = C.lacquer })
	end
	p(1.5, 0.6, 0.9, 0, 0.95, 0, { tint = 0.55, material = M.Fabric }) -- kusazuri skirt
	for _, sx in { -1, 1 } do -- sode: big square shoulder plates
		p(0.18, 0.9, 0.9, sx * 0.82, 2.15, 0, { tint = 0.9 }, A(0, 0, sx * 0.25))
	end
	p(0.88, 0.88, 0.88, 0, 2.95, 0, { color = SKIN, shape = BALL })
	p(0.7, 0.32, 0.14, 0, 2.8, -0.42, { color = C.vermilion }) -- menpo mask
	kabuto(3.3, 0.94)
	sashimono(0, 3.2, 0.5)
	arm({ tint = 0.6, material = M.Metal })
	p(0.14, 0.5, 0.16, 0.84, 1.25, -0.05, with(W, { color = C.lacquer })) -- tsuka
	p(0.3, 0.06, 0.3, 0.84, 1.0, -0.05, with(W, { color = C.brass, shape = CYL }), A(0, 0, math.rad(90)))
	p(0.08, 1.9, 0.18, 0.84, 0.0, -0.1, with(W, { color = kit.STEEL, material = M.Metal }), A(-0.08, 0, 0)) -- katana
	p(0.14, 0.9, 0.16, -0.65, 1.3, 0.2, { color = C.lacquer }, A(-0.9, 0, 0)) -- the scabbard at the hip
	out.samurai.Guard = list

	list = {}
	legs(C.lacquer, C.cedarDark)
	p(1.1, 1.5, 0.7, 0, 1.75, 0, { tint = 0.6, material = M.Metal })
	for _, y in { 1.45, 1.95 } do
		p(1.14, 0.07, 0.74, 0, y, 0, { color = C.lacquer })
	end
	p(1.3, 0.55, 0.8, 0, 0.98, 0, { tint = 0.55, material = M.Fabric })
	p(0.85, 0.85, 0.85, 0, 2.9, 0, { color = SKIN, shape = BALL })
	for i = 0, 3 do -- jingasa: a flat cone of discs
		local d = 1.9 - i * 0.45
		p(
			0.1,
			d,
			d,
			0,
			3.3 + i * 0.1,
			0,
			{ color = if i == 0 then C.lacquer else C.vermilion, shape = CYL },
			A(0, 0, math.rad(90))
		)
	end
	p(0.5, 0.5, 0.5, 0, 3.0, 0.5, { color = C.lacquer }) -- ebira quiver
	p(0.3, 0.6, 0.3, 0.1, 3.5, 0.55, { color = C.paper })
	sashimono(0.25, 3.0, 0.6)
	bowArms({ tint = 0.6, material = M.Metal })
	-- yumi: very tall, the grip below the middle
	p(0.14, 2.6, 0.2, -0.62, 3.55, -1.05, with(B, { color = C.lacquer, material = M.Wood }), A(0.22, 0, 0))
	p(0.14, 1.4, 0.2, -0.62, 1.65, -1.05, with(B, { color = C.lacquer, material = M.Wood }), A(-0.3, 0, 0))
	p(0.16, 0.2, 0.22, -0.62, 2.35, -1.2, with(B, { color = C.vermilion }))
	p(0.05, 3.9, 0.05, -0.62, 2.75, -0.75, { color = C.paper, role = "draw", joint = ZERO })
	p(0.08, 0.08, 1.9, -0.55, 2.35, -1.3, { color = C.paper, role = "nock", joint = ZERO })
	out.samurai.Ranger = list

	list = {}
	p(1.4, 1.3, 3.2, 0, 2.2, 0, { color = C.lacquer }) -- black horse
	p(0.7, 1.6, 0.9, 0, 3.0, -1.6, { color = C.lacquer }, A(-0.5, 0, 0))
	p(0.6, 0.65, 1.35, 0, 3.65, -2.25, { color = C.lacquer }, A(0.35, 0, 0))
	p(0.66, 0.4, 0.6, 0, 3.95, -2.0, { color = C.vermilion }, A(0.35, 0, 0)) -- horse mask
	horseLegs(C.lacquer, C.cedarDark)
	p(1.56, 0.9, 2.4, 0, 2.05, 0.1, { tint = 0.75, material = M.Fabric }) -- caparison
	for _, z in { -0.9, 0.1, 1.1 } do -- red tassels
		p(1.62, 0.5, 0.18, 0, 1.6, z, { color = C.vermilion, material = M.Fabric })
	end
	p(1.0, 1.4, 0.75, 0, 3.55, 0.25, { tint = 0.6, material = M.Metal })
	for _, sx in { -1, 1 } do
		p(0.16, 0.8, 0.8, sx * 0.66, 3.85, 0.25, { tint = 0.9 }, A(0, 0, sx * 0.25))
	end
	p(0.8, 0.8, 0.8, 0, 4.6, 0.25, { color = SKIN, shape = BALL })
	p(0.62, 0.28, 0.12, 0, 4.45, -0.15, { color = C.vermilion })
	kabuto(4.95, 0.84, 0.25)
	sashimono(0, 5.0, 0.8)
	local Ly = { role = "lance", joint = V(0.75, 3.6, 0.4) }
	p(0.16, 0.16, 5.4, 0.75, 3.7, -1.5, with(Ly, { color = C.vermilion })) -- yari
	p(0.1, 0.24, 1.0, 0.75, 3.7, -4.6, with(Ly, { color = kit.STEEL, material = M.Metal }))
	out.samurai.Rider = list

	list = {}
	p(3.6, 1.0, 6.0, 0, 1.3, 0, { color = C.cedar, material = M.WoodPlanks })
	for _, x in { -2.0, 2.0 } do
		for _, z in { -1.8, 1.8 } do
			p(0.6, 1.6, 1.6, x, 0.8, z, { color = C.cedarDark, shape = CYL })
			p(0.66, 0.5, 0.5, x, 0.8, z, { color = C.brass, shape = CYL })
		end
	end
	for _, x in { -1.7, 1.7 } do
		for _, z in { -2.4, 2.4 } do
			p(0.35, 2.4, 0.35, x, 3.0, z, { color = C.vermilion })
		end
	end
	-- a pagoda roof: two slopes, eaves turned up at the ends
	p(4.6, 0.3, 3.4, 0, 4.55, -1.2, { tint = 0.55, material = M.Slate }, A(-0.35, 0, 0))
	p(4.6, 0.3, 3.4, 0, 4.55, 1.6, { tint = 0.55, material = M.Slate }, A(0.35, 0, 0))
	p(4.9, 0.35, 0.4, 0, 5.15, 0.2, { color = C.lacquer })
	for _, sx in { -1, 1 } do
		p(0.4, 0.5, 0.4, sx * 2.45, 5.35, 0.2, { accent = true })
	end
	local Lk = { role = "log", joint = ZERO }
	p(7.4, 1.1, 1.1, 0, 2.6, -0.8, with(Lk, { color = C.cedar, shape = CYL, material = M.Wood }), A(0, math.rad(90), 0))
	p(1.3, 1.3, 1.0, 0, 2.6, -4.5, with(Lk, { color = C.brass, material = M.Metal })) -- bronze head
	for _, sx in { -1, 1 } do
		p(0.15, 0.8, 0.15, sx * 0.45, 3.4, -4.6, with(Lk, { accent = true }), A(0.3, 0, -sx * 0.4))
	end
	p(0.3, 2.6, 0.08, 0, 4.0, 2.8, { color = C.cedarDark })
	p(0.08, 1.6, 0.8, 0, 4.6, 2.4, { tint = 1.15, material = M.Fabric }) -- nobori banner
	out.samurai.Ram = list

	-- VIKINGS: nasal helms with gold bands, ginger braided beards, fur mantles, round painted
	-- shields with a golden knot in the side colour, bearded axes, spears, shaggy horses.
	out.vikings = {}
	local function nasal(y: number, w: number, z: number?)
		local zz = z or 0
		-- (wider than 1 stud: SquadView draws eyes only on head-sized balls)
		p(w + 0.2, w * 0.68, w + 0.2, 0, y, zz, { color = kit.STEEL, material = M.Metal, shape = BALL })
		p(
			0.12,
			w + 0.18,
			w + 0.18,
			0,
			y - 0.12,
			zz,
			{ color = C.vgold, material = M.Metal, shape = CYL },
			A(0, 0, math.rad(90))
		)
		p(0.12, 0.18, w, 0, y + w * 0.3, zz, { color = C.vgold, material = M.Metal })
		p(0.12, 0.42, 0.1, 0, y - 0.38, zz - w / 2 - 0.04, { color = kit.STEEL, material = M.Metal })
	end
	local function beard(y: number, z: number, s: number?)
		local k = s or 1
		p(0.68 * k, 0.5 * k, 0.32, 0, y, z, { color = C.ginger })
		p(0.6 * k, 0.12, 0.1, 0, y + 0.2 * k, z - 0.14, { color = C.ginger })
		for _, sx in { -1, 1 } do -- braids with gold beads
			p(0.15, 0.42 * k, 0.15, sx * 0.16 * k, y - 0.38 * k, z - 0.04, { color = C.ginger })
			p(0.18, 0.1, 0.18, sx * 0.16 * k, y - 0.58 * k, z - 0.04, { color = C.vgold, material = M.Metal })
		end
	end
	-- a round shield facing -Z: planks in the side colour, a wooden rim, a gold boss and knot
	local function roundShield(x: number, y: number, z: number, d: number, e)
		local face = A(0, math.rad(90), 0)
		p(0.16, d, d, x, y, z, with(e, { tint = 1.0, shape = CYL, material = M.Wood }), face)
		p(0.12, d + 0.12, d + 0.12, x, y, z + 0.06, with(e, { color = C.longWoodDark, shape = CYL }), face)
		for _, r in { 0.785, -0.785 } do
			p(0.1, d * 0.8, 0.06, x, y, z - 0.1, with(e, { color = C.vgold }), A(0, 0, r))
		end
		p(d * 0.28, d * 0.28, d * 0.28, x, y, z - 0.12, with(e, { color = C.vgold, material = M.Metal, shape = BALL }))
	end
	list = {}
	legs(C.woolBrown, C.furDark)
	p(1.3, 1.5, 0.8, 0, 1.75, 0, { color = C.wool, material = M.Fabric }) -- blue tunic
	p(1.36, 1.0, 0.86, 0, 1.95, 0, { tint = 0.72, material = M.Fabric }) -- the side's tabard
	p(1.4, 0.55, 0.9, 0, 1.0, 0, { color = C.wool, material = M.Fabric })
	p(1.4, 0.2, 0.9, 0, 1.3, 0, { color = C.longWoodDark })
	p(0.28, 0.24, 0.1, 0, 1.3, -0.46, { color = C.vgold, material = M.Metal })
	p(1.65, 0.45, 1.0, 0, 2.45, 0.05, { color = C.fur, material = M.Fabric }) -- fur mantle
	p(1.3, 1.5, 0.14, 0, 1.85, 0.5, { color = C.fur, material = M.Fabric }, A(0.08, 0, 0))
	p(0.88, 0.88, 0.88, 0, 2.95, 0, { color = SKIN, shape = BALL })
	beard(2.62, -0.34)
	nasal(3.28, 0.9)
	arm({ color = C.wool, material = M.Fabric })
	p(0.13, 1.6, 0.13, 0.84, 0.85, -0.05, with(W, { color = C.longWood, material = M.Wood })) -- axe haft
	p(0.08, 0.62, 0.5, 0.84, 0.3, -0.32, with(W, { color = kit.STEEL, material = M.Metal })) -- bearded head
	p(0.09, 0.2, 0.3, 0.84, 0.0, -0.5, with(W, { color = kit.STEEL, material = M.Metal }))
	roundShield(-0.84, 2.0, -0.55, 1.6, S)
	out.vikings.Guard = list

	list = {}
	legs(C.woolBrown, C.furDark)
	p(1.1, 1.5, 0.7, 0, 1.75, 0, { color = C.wool, material = M.Fabric })
	p(1.16, 0.9, 0.76, 0, 2.0, 0, { tint = 0.72, material = M.Fabric })
	p(1.3, 0.55, 0.8, 0, 0.98, 0, { color = C.woolBrown, material = M.Fabric })
	p(1.2, 0.2, 0.8, 0, 1.3, 0, { color = C.longWoodDark })
	p(0.85, 0.85, 0.85, 0, 2.9, 0, { color = SKIN, shape = BALL })
	beard(2.58, -0.32, 0.9)
	p(1.08, 0.72, 1.08, 0, 3.22, 0.08, { color = C.fur, material = M.Fabric, shape = BALL }) -- fur hood
	p(1.5, 0.4, 0.95, 0, 2.45, 0.08, { color = C.furLight, material = M.Fabric })
	p(0.4, 1.3, 0.4, 0.3, 2.35, 0.5, { color = C.longWoodDark }, A(0, 0, 0.3)) -- quiver
	for _, dx in { -0.08, 0.08 } do
		p(0.08, 0.3, 0.2, 0.55 + dx, 3.05, 0.5, { color = C.linen }, A(0, 0, 0.3))
	end
	bowArms({ color = C.wool, material = M.Fabric })
	p(0.14, 1.7, 0.2, -0.62, 3.15, -1.05, with(B, { color = C.longWood, material = M.Wood }), A(0.25, 0, 0))
	p(0.14, 1.7, 0.2, -0.62, 1.65, -1.05, with(B, { color = C.longWood, material = M.Wood }), A(-0.25, 0, 0))
	p(0.18, 0.3, 0.24, -0.62, 2.4, -1.15, with(B, { color = C.furDark }))
	p(0.05, 3.1, 0.05, -0.62, 2.4, -0.8, { color = C.linen, role = "draw", joint = ZERO })
	p(0.08, 0.08, 1.7, -0.55, 2.4, -1.3, { color = C.longWood, role = "nock", joint = ZERO })
	out.vikings.Ranger = list

	list = {}
	p(1.5, 1.35, 3.0, 0, 2.2, 0, { color = C.horse }) -- a shaggy northern horse
	p(1.56, 0.5, 2.6, 0, 1.6, 0, { color = C.horseLight })
	p(0.75, 1.5, 0.95, 0, 3.0, -1.5, { color = C.horse }, A(-0.5, 0, 0))
	p(0.62, 0.66, 1.3, 0, 3.62, -2.2, { color = C.horse }, A(0.35, 0, 0))
	p(0.3, 1.5, 0.5, 0, 3.4, -1.3, { color = C.furDark }, A(-0.5, 0, 0)) -- mane
	p(0.66, 0.3, 0.4, 0, 3.95, -1.95, { color = C.furDark })
	p(0.36, 1.4, 0.44, 0, 2.15, 1.7, { color = C.furDark }, A(0.45, 0, 0)) -- tail
	horseLegs(C.horse, C.furDark, 0.4)
	p(1.6, 0.5, 1.6, 0, 2.95, 0.2, { tint = 0.75, material = M.Fabric }) -- saddle cloth
	p(1.0, 1.3, 0.7, 0, 3.55, 0.25, { color = C.wool, material = M.Fabric })
	p(1.04, 0.8, 0.74, 0, 3.7, 0.25, { tint = 0.72, material = M.Fabric })
	p(1.4, 0.38, 0.9, 0, 4.1, 0.3, { color = C.fur, material = M.Fabric })
	p(0.8, 0.8, 0.8, 0, 4.55, 0.25, { color = SKIN, shape = BALL })
	beard(4.25, -0.06, 0.85)
	nasal(4.86, 0.82, 0.25)
	local Ly = { role = "lance", joint = V(0.75, 3.6, 0.4) }
	p(0.14, 0.14, 5.0, 0.75, 3.7, -1.3, with(Ly, { color = C.longWood, material = M.Wood })) -- spear
	p(0.1, 0.3, 0.9, 0.75, 3.7, -4.2, with(Ly, { color = kit.STEEL, material = M.Metal }))
	p(0.14, 1.3, 1.3, -0.78, 3.4, 0.4, { tint = 1.0, shape = CYL, material = M.Wood }) -- shield on the side
	p(0.36, 0.36, 0.36, -0.88, 3.4, 0.4, { color = C.vgold, material = M.Metal, shape = BALL })
	out.vikings.Rider = list

	list = {}
	p(3.6, 0.8, 6.0, 0, 1.2, 0, { color = C.longWood, material = M.WoodPlanks })
	for _, x in { -2.0, 2.0 } do
		for _, z in { -1.8, 1.8 } do
			p(0.5, 1.6, 1.6, x, 0.8, z, { color = C.longWoodDark, shape = CYL })
			p(0.56, 0.5, 0.5, x, 0.8, z, { color = C.iron, shape = CYL, material = M.Metal })
		end
	end
	for _, x in { -1.6, 1.6 } do
		for _, z in { -2.4, 2.4 } do
			p(0.35, 2.8, 0.35, x, 3.0, z, { color = C.longWoodDark })
		end
	end
	-- a roof of hides in the side colour along the ram, a ridge beam
	p(2.4, 0.25, 6.2, -1.0, 4.6, 0, { tint = 0.75, material = M.Fabric }, A(0, 0, 0.5))
	p(2.4, 0.25, 6.2, 1.0, 4.6, 0, { tint = 0.75, material = M.Fabric }, A(0, 0, -0.5))
	p(0.3, 0.3, 6.6, 0, 5.15, 0, { color = C.longWoodDark })
	for _, sx in { -1, 1 } do -- shields hung along the sides
		for _, z in { -1.8, 0, 1.8 } do
			p(0.14, 1.2, 1.2, sx * 2.0, 2.3, z, { tint = 1.0, shape = CYL, material = M.Wood })
			p(0.32, 0.32, 0.32, sx * 2.1, 2.3, z, { color = C.vgold, material = M.Metal, shape = BALL })
		end
	end
	local Lv = { role = "log", joint = ZERO }
	p(
		7.2,
		1.0,
		1.0,
		0,
		2.6,
		-0.8,
		with(Lv, { color = C.longWood, shape = CYL, material = M.Wood }),
		A(0, math.rad(90), 0)
	)
	p(1.1, 1.2, 1.4, 0, 2.8, -4.6, with(Lv, { color = C.longWoodDark, material = M.Wood })) -- dragon head
	p(0.8, 0.6, 1.1, 0, 2.6, -5.7, with(Lv, { color = C.longWoodDark, material = M.Wood }))
	p(0.7, 0.2, 0.9, 0, 2.2, -5.5, with(Lv, { color = C.iron, material = M.Metal }))
	for _, sx in { -1, 1 } do
		p(0.2, 0.2, 0.2, sx * 0.5, 3.05, -5.0, with(Lv, { color = C.vgold, material = M.Metal }))
		p(0.14, 0.8, 0.14, sx * 0.3, 3.6, -4.2, with(Lv, { color = C.vgold }), A(0.6, 0, -sx * 0.3))
	end
	p(
		1.08,
		1.08,
		0.3,
		0,
		2.6,
		-3.6,
		with(Lv, { color = C.iron, shape = CYL, material = M.Metal }),
		A(0, math.rad(90), 0)
	)
	p(0.3, 2.8, 0.3, 0, 4.2, 2.8, { color = C.longWoodDark })
	p(0.08, 1.4, 1.0, 0, 4.9, 2.3, { tint = 1.15, material = M.Fabric }) -- a raven banner
	out.vikings.Ram = list

	return out
end

-- Generals ---------------------------------------------------------------------------------
-- HeroView's format: size, at, color, tint, material, ball, cyl, head, role (legL, legR, arm),
-- joint. About 5.5 studs tall, facing -Z, the weapon arm on the right.

function FactionModels.heroes(kit)
	local out = {}
	local list
	local function p(sx, sy, sz, x, y, z, e, rot)
		local s = { size = V(sx, sy, sz), at = CFrame.new(x, y, z) * (rot or CFrame.identity) }
		if e then
			for k, v in e do
				s[k] = v
			end
		end
		table.insert(list, s)
	end
	local LJ, RJ, AJ = V(-0.42, 1.7, 0), V(0.42, 1.7, 0), V(1.15, 3.5, 0)
	local function legs(color, boot, mat)
		p(0.6, 1.7, 0.7, -0.42, 0.85, 0, { color = color, material = mat, role = "legL", joint = LJ })
		p(0.6, 1.7, 0.7, 0.42, 0.85, 0, { color = color, material = mat, role = "legR", joint = RJ })
		p(0.66, 0.4, 0.84, -0.42, 0.2, -0.06, { color = boot, role = "legL", joint = LJ })
		p(0.66, 0.4, 0.84, 0.42, 0.2, -0.06, { color = boot, role = "legR", joint = RJ })
	end
	local function arm(e)
		local s = { role = "arm", joint = AJ }
		for k, v in e do
			s[k] = v
		end
		p(0.5, 1.7, 0.55, 1.15, 2.75, 0, s)
	end
	local W = function(e)
		local s = { role = "arm", joint = AJ }
		for k, v in e do
			s[k] = v
		end
		return s
	end

	-- modern: a field commander with a beret, sunglasses, a long coat and a heavy rifle
	list = {}
	legs(C.camo, C.black)
	p(1.8, 2.0, 1.0, 0, 2.7, 0, { color = C.olive, material = M.Fabric })
	p(1.86, 1.4, 1.08, 0, 2.9, -0.02, { tint = 0.7, material = M.Fabric }) -- vest
	p(1.9, 1.2, 1.1, 0, 1.6, 0.05, { color = C.olive, material = M.Fabric }) -- coat skirt
	p(1.9, 0.25, 1.1, 0, 2.0, 0, { color = C.black })
	p(2.3, 0.4, 1.2, 0, 3.7, 0, { tint = 1.05 }) -- epaulettes
	p(0.3, 0.3, 0.1, -0.5, 3.3, -0.56, { color = kit.GOLD, material = M.Metal }) -- medals
	p(0.3, 0.3, 0.1, -0.1, 3.3, -0.56, { color = C.red })
	p(1.1, 1.1, 1.1, 0, 4.25, 0, { color = kit.SKIN, ball = true, head = true })
	p(0.9, 0.2, 0.12, 0, 4.35, -0.54, { color = C.black }) -- sunglasses
	p(1.3, 0.35, 1.3, 0.1, 4.75, 0.05, { tint = 0.9, material = M.Fabric }, A(0, 0, -0.18)) -- beret
	p(0.25, 0.25, 0.08, -0.25, 4.8, -0.62, { color = kit.GOLD })
	p(1.7, 2.8, 0.15, 0, 2.5, 0.62, { color = C.olive, material = M.Fabric }, A(0.1, 0, 0)) -- coat back
	arm({ color = C.olive, material = M.Fabric })
	p(0.3, 0.6, 2.4, 1.15, 1.9, -0.6, W({ color = C.gun, material = M.Metal })) -- rifle
	p(0.16, 0.16, 1.4, 1.15, 1.95, -2.4, W({ color = C.black, material = M.Metal }))
	p(0.22, 0.7, 0.3, 1.15, 1.45, -0.4, W({ color = C.black }))
	p(0.22, 0.22, 0.8, 1.15, 2.3, -0.7, W({ color = C.black }))
	out.modern = list

	-- cyber: a tall chrome commander with a glowing visor, light lines and a great blade
	list = {}
	legs(C.carbon, C.chrome, M.Metal)
	p(0.14, 1.4, 0.1, -0.42, 0.95, -0.36, { tint = 1.15, material = M.Neon, role = "legL", joint = LJ })
	p(0.14, 1.4, 0.1, 0.42, 0.95, -0.36, { tint = 1.15, material = M.Neon, role = "legR", joint = RJ })
	p(1.8, 2.0, 1.0, 0, 2.7, 0, { color = C.night, material = M.Metal })
	p(1.5, 1.2, 0.14, 0, 3.0, -0.54, { tint = 0.8, material = M.Metal })
	p(0.16, 1.4, 0.16, 0, 2.6, -0.6, { tint = 1.15, material = M.Neon })
	p(2.5, 0.55, 1.3, 0, 3.75, 0, { color = C.chrome, material = M.Metal }) -- shoulder plates
	p(2.52, 0.1, 1.32, 0, 4.03, 0, { tint = 1.15, material = M.Neon })
	p(1.9, 0.25, 1.1, 0, 1.8, 0, { color = C.chrome, material = M.Metal })
	p(1.1, 1.1, 1.1, 0, 4.25, 0, { color = C.night, material = M.Metal, head = true })
	p(0.95, 0.22, 0.12, 0, 4.3, -0.56, { color = kit.GOLD, material = M.Neon }) -- visor: the set's accent
	p(0.14, 0.8, 1.2, 0, 4.95, 0.1, { color = C.chrome, material = M.Metal }) -- crest fin
	p(1.6, 2.9, 0.12, 0, 2.5, 0.66, { tint = 0.5, material = M.Fabric }, A(0.12, 0, 0)) -- cape
	arm({ color = C.night, material = M.Metal })
	p(0.3, 0.6, 0.4, 1.15, 1.7, -0.1, W({ color = C.chrome, material = M.Metal }))
	p(0.14, 3.0, 0.4, 1.15, 0.0, -0.1, W({ color = kit.GOLD, material = M.Neon })) -- energy blade
	p(0.3, 1.8, 1.8, -1.25, 2.7, -0.45, { tint = 0.95, material = M.Neon, cyl = true }, A(0, math.rad(90), 0))
	p(0.3, 2.0, 2.0, -1.2, 2.7, -0.35, { color = C.carbon, cyl = true }, A(0, math.rad(90), 0))
	out.cyber = list

	-- elves: an elf lord in a long cloak, a leaf crown and a moonsilver glaive
	list = {}
	legs(C.leafDark, C.bark)
	p(1.6, 2.0, 0.9, 0, 2.7, 0, { tint = 0.7, material = M.Fabric })
	p(1.7, 1.6, 1.0, 0, 1.6, 0, { tint = 0.6, material = M.Fabric }) -- long robe
	p(0.16, 2.6, 0.12, 0, 2.3, -0.5, { color = kit.GOLD })
	p(2.1, 0.4, 1.1, 0, 3.7, 0, { color = C.leaf, material = M.Fabric })
	p(1.05, 1.05, 1.05, 0, 4.25, 0, { color = C.elfSkin, ball = true, head = true })
	p(1.1, 1.0, 0.6, 0, 4.25, 0.32, { color = C.elfGold, ball = true })
	p(0.7, 1.4, 0.3, 0, 3.4, 0.55, { color = C.elfGold })
	for _, sx in { -1, 1 } do
		p(0.12, 0.2, 0.6, sx * 0.58, 4.35, 0.15, { color = C.elfSkin }, A(0.6, sx * 0.5, sx * 0.3))
	end
	p(1.15, 0.12, 1.15, 0, 4.72, 0, { color = kit.GOLD, cyl = true }, A(0, 0, math.rad(90)))
	for i = 0, 4 do
		local a = (i - 2) * 0.42
		p(0.18, 0.7, 0.08, math.sin(a) * 0.6, 5.0, -math.cos(a) * 0.6, { color = kit.GOLD }, A(-0.3, -a, 0))
	end
	p(1.8, 3.6, 0.12, 0, 2.3, 0.62, { color = C.leaf, material = M.Fabric }, A(0.1, 0, 0))
	arm({ tint = 0.7, material = M.Fabric })
	p(0.16, 4.0, 0.16, 1.15, 1.2, -0.1, W({ color = C.barkDark }))
	p(0.1, 1.5, 0.5, 1.15, -1.3, -0.3, W({ color = C.moonstone, material = M.Metal }), A(0.25, 0, 0))
	p(0.22, 0.22, 0.22, 1.15, 3.2, -0.1, W({ color = C.leafLight, material = M.Neon }))
	out.elves = list

	-- egypt: a pharaoh with the striped nemes, a gold collar, a cape and a great khopesh
	list = {}
	legs(C.bronzeSkin, kit.GOLD)
	p(1.8, 1.4, 1.0, 0, 3.0, 0, { color = C.bronzeSkin })
	p(1.9, 1.2, 1.1, 0, 1.85, 0, { color = C.linen, material = M.Fabric })
	p(0.7, 1.1, 0.12, 0, 1.7, -0.58, { tint = 1.0 })
	p(1.96, 0.25, 1.14, 0, 2.4, 0, { color = kit.GOLD, material = M.Metal })
	p(2.2, 0.25, 1.3, 0, 3.6, 0, { color = kit.GOLD, material = M.Metal }) -- broad collar
	p(2.0, 0.2, 0.1, 0, 3.42, -0.62, { color = C.lapis })
	p(1.1, 1.1, 1.1, 0, 4.25, 0, { color = C.bronzeSkin, ball = true, head = true })
	p(1.25, 0.7, 1.2, 0, 4.6, 0.02, { tint = 0.9, material = M.Fabric }) -- nemes
	for _, y in { 4.4, 4.7 } do
		p(1.3, 0.1, 1.24, 0, y, 0.02, { color = kit.GOLD })
	end
	for _, sx in { -1, 1 } do
		p(0.3, 1.1, 0.18, sx * 0.6, 3.75, -0.35, { tint = 0.9, material = M.Fabric })
	end
	p(1.0, 1.0, 0.3, 0, 3.9, 0.62, { tint = 0.9, material = M.Fabric })
	p(0.16, 0.4, 0.12, 0, 5.05, -0.6, { color = kit.GOLD }) -- uraeus
	p(0.25, 0.55, 0.2, 0, 3.55, -0.5, { color = C.lapis }) -- the false beard
	p(1.7, 3.0, 0.12, 0, 2.5, 0.65, { tint = 0.55, material = M.Fabric }, A(0.1, 0, 0))
	arm({ color = C.bronzeSkin })
	p(0.6, 0.3, 0.6, 1.15, 2.1, 0, W({ color = kit.GOLD }))
	p(0.18, 1.0, 0.3, 1.15, 1.5, -0.1, W({ color = C.lacquer }))
	p(0.14, 1.4, 0.5, 1.15, 0.4, -0.2, W({ color = kit.GOLD, material = M.Metal }))
	p(0.14, 1.0, 0.5, 1.15, -0.3, -0.75, W({ color = kit.GOLD, material = M.Metal }), A(-0.9, 0, 0))
	out.egypt = list

	-- samurai: a daimyo in lacquered armour with a great horned kabuto, jinbaori and nodachi
	list = {}
	legs(C.lacquer, C.cedarDark)
	p(1.8, 2.0, 1.0, 0, 2.7, 0, { tint = 0.6, material = M.Metal })
	for _, y in { 2.2, 2.7, 3.2 } do
		p(1.84, 0.1, 1.04, 0, y, 0, { color = C.lacquer })
	end
	p(2.0, 0.9, 1.2, 0, 1.5, 0, { tint = 0.5, material = M.Fabric })
	for _, sx in { -1, 1 } do
		p(0.2, 1.3, 1.2, sx * 1.12, 3.3, 0, { tint = 0.9 }, A(0, 0, sx * 0.25))
	end
	p(1.1, 1.1, 1.1, 0, 4.25, 0, { color = kit.SKIN, ball = true, head = true })
	p(0.9, 0.4, 0.16, 0, 4.05, -0.55, { color = C.vermilion }) -- menpo
	p(1.3, 0.7, 1.3, 0, 4.7, 0, { color = C.lacquer, ball = true })
	p(1.9, 0.14, 1.7, 0, 4.4, 0.15, { color = C.lacquer }, A(0.2, 0, 0))
	for _, sx in { -1, 1 } do
		p(0.14, 1.3, 0.14, sx * 0.4, 5.4, -0.6, { color = kit.GOLD }, A(0, 0, -sx * 0.5))
	end
	p(0.5, 0.5, 0.1, 0, 4.85, -0.68, { color = kit.GOLD })
	p(1.9, 2.6, 0.12, 0, 2.7, 0.64, { tint = 1.0, material = M.Fabric }, A(0.08, 0, 0)) -- jinbaori
	p(0.6, 0.6, 0.1, 0, 3.0, 0.72, { color = C.paper, ball = true })
	arm({ tint = 0.6, material = M.Metal })
	p(0.2, 0.8, 0.24, 1.15, 1.55, -0.1, W({ color = C.lacquer }))
	p(0.5, 0.08, 0.5, 1.15, 1.15, -0.1, W({ color = C.brass, cyl = true }), A(0, 0, math.rad(90)))
	p(0.12, 3.0, 0.26, 1.15, -0.4, -0.2, W({ color = kit.STEEL, material = M.Metal }), A(-0.08, 0, 0))
	out.samurai = list

	-- vikings: a jarl with a ginger braided beard, a gold-banded nasal helm, a fur mantle,
	-- a cloak in the side colour, a round knot shield and a great bearded axe
	list = {}
	legs(C.woolBrown, C.furDark)
	p(1.8, 2.0, 1.0, 0, 2.7, 0, { color = C.wool, material = M.Fabric })
	p(1.86, 1.1, 1.06, 0, 2.2, 0, { color = kit.STEEL, material = M.Metal }) -- mail
	p(1.95, 1.0, 1.1, 0, 1.55, 0, { tint = 0.6, material = M.Fabric })
	p(1.96, 0.25, 1.12, 0, 2.05, 0, { color = C.longWoodDark })
	p(0.38, 0.32, 0.1, 0, 2.05, -0.6, { color = kit.GOLD, material = M.Metal })
	p(2.4, 0.6, 1.2, 0, 3.75, 0.15, { color = C.fur, material = M.Fabric }) -- fur mantle
	p(2.2, 0.3, 1.1, 0, 3.45, 0.12, { color = C.furLight, material = M.Fabric })
	p(1.9, 3.0, 0.15, 0, 2.4, 0.7, { tint = 0.55, material = M.Fabric }, A(0.1, 0, 0)) -- cloak
	p(1.1, 1.1, 1.1, 0, 4.25, 0, { color = kit.SKIN, ball = true, head = true })
	p(1.0, 0.8, 0.4, 0, 4.15, 0.42, { color = C.ginger }) -- hair
	p(0.9, 0.75, 0.42, 0, 3.8, -0.42, { color = C.ginger }) -- beard
	p(0.8, 0.14, 0.12, 0, 4.05, -0.58, { color = C.ginger })
	for _, sx in { -1, 1 } do
		p(0.2, 0.75, 0.2, sx * 0.22, 3.2, -0.52, { color = C.ginger })
		p(0.24, 0.16, 0.24, sx * 0.22, 2.86, -0.52, { color = kit.GOLD, material = M.Metal })
	end
	p(1.2, 0.75, 1.2, 0, 4.65, 0, { color = kit.STEEL, material = M.Metal, ball = true }) -- helm
	p(1.24, 0.16, 1.24, 0, 4.47, 0, { color = kit.GOLD, material = M.Metal, cyl = true }, A(0, 0, math.rad(90)))
	p(0.16, 0.3, 1.1, 0, 4.98, 0, { color = kit.GOLD, material = M.Metal })
	p(0.16, 0.55, 0.12, 0, 4.25, -0.62, { color = kit.STEEL, material = M.Metal })
	arm({ color = C.wool, material = M.Fabric })
	p(0.56, 0.4, 0.6, 1.15, 2.2, 0, W({ color = C.longWoodDark })) -- bracer
	p(0.2, 3.2, 0.2, 1.15, 1.0, -0.1, W({ color = C.longWood, material = M.Wood }))
	p(0.12, 1.1, 1.0, 1.15, -0.3, -0.55, W({ color = kit.STEEL, material = M.Metal })) -- bearded axe
	p(0.14, 0.2, 0.7, 1.15, 0.1, -0.5, W({ color = kit.GOLD, material = M.Metal }))
	local face = A(0, math.rad(90), 0)
	p(0.3, 2.0, 2.0, -1.25, 2.7, -0.35, { tint = 1.0, material = M.Wood, cyl = true }, face)
	p(0.24, 2.14, 2.14, -1.22, 2.7, -0.28, { color = C.longWoodDark, cyl = true }, face)
	for _, r in { 0.785, -0.785 } do
		p(0.12, 1.6, 0.08, -1.25, 2.7, -0.52, { color = kit.GOLD }, A(0, 0, r))
	end
	p(0.5, 0.5, 0.5, -1.25, 2.7, -0.55, { color = kit.GOLD, material = M.Metal, ball = true })
	out.vikings = list

	return out
end

-- Buildings --------------------------------------------------------------------------------
-- BuildingView's format (size, pos, color, tint, material, shape, rot, wedge, roof, smoke,
-- emblem), on the same footprints (studs): TownHall 20, House 8, Storehouse 12, Barracks 16,
-- Stable 16, Forge 12, Tower 8, Palisade 4. Fronts face -Z. kit.GOLD and kit.EMBER are the
-- set's trim and light (its palette recolours them), so the glow of a set stays its own.

function FactionModels.buildings(kit)
	local out = {}
	local list
	local GOLD, EMBER, WATER = kit.GOLD, kit.EMBER, kit.WATER
	local UP = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder standing up
	local FACE = CFrame.Angles(0, math.rad(90), 0) -- a disc facing -Z, a log along Z
	local function e(extra, more)
		local r = if extra then table.clone(extra) else {}
		if more then
			for k, v in more do
				r[k] = v
			end
		end
		return r
	end
	-- a fixed-colour piece
	local function b(sx, sy, sz, x, y, z, color, mat, extra)
		local spec = { size = V(sx, sy, sz), pos = V(x, y, z), color = color, material = mat }
		if extra then
			for k, v in extra do
				spec[k] = v
			end
		end
		table.insert(list, spec)
	end
	-- a piece in the side colour
	local function t(sx, sy, sz, x, y, z, tint, mat, extra)
		local spec = { size = V(sx, sy, sz), pos = V(x, y, z), tint = tint, material = mat }
		if extra then
			for k, v in extra do
				spec[k] = v
			end
		end
		table.insert(list, spec)
	end
	local function post(h, d, x, y0, z, color, mat, extra) -- an upright cylinder from y0
		b(h, d, d, x, y0 + h / 2, z, color, mat, e(extra, { shape = CYL, rot = UP }))
	end
	local function disc(th, d, x, y, z, color, mat, extra) -- a flat round slab
		b(th, d, d, x, y, z, color, mat, e(extra, { shape = CYL, rot = UP }))
	end
	local function tdisc(th, d, x, y, z, tint, mat, extra)
		t(th, d, d, x, y, z, tint, mat, e(extra, { shape = CYL, rot = UP }))
	end
	local function gable(width, height, depth, y, z, tint, x, mat)
		kit.gable(list, width, height, depth, y, z, tint, x)
		if mat then
			list[#list].material = mat
			list[#list - 1].material = mat
		end
	end
	-- a cone of stacked discs in the side colour (leaf roofs, hats)
	local function cone(x, z, y, d, steps, h, tint, mat)
		for i = 0, steps - 1 do
			local k = 1 - i / steps
			tdisc(h, d * k, x, y + i * h, z, tint, mat, { roof = true })
		end
	end
	local function flag(x, z, h, y0)
		local base = y0 or 0
		b(0.3, h, 0.3, x, base + h / 2, z, kit.DARKWOOD)
		t(0.12, h * 0.26, h * 0.38, x, base + h * 0.84, z + h * 0.19, 1.1, M.Fabric)
		b(0.4, 0.4, 0.4, x, base + h + 0.2, z, GOLD, M.Metal, { shape = BALL })
	end
	local function lamp(x, z, h, pole, light)
		b(0.25, h, 0.25, x, h / 2, z, pole)
		b(0.55, 0.55, 0.55, x, h + 0.2, z, light or EMBER, M.Neon)
	end

	-- MODERN ARMY: a concrete base: an HQ with a helipad and radar, container homes, a
	-- hangar, barracks with tents, a motor pool, a factory, a watchtower, blast walls.
	local function sandbags(x0, x1, z, rows)
		local n = math.max(1, math.floor(math.abs(x1 - x0) / 1.1 + 0.5))
		for r = 0, (rows or 2) - 1 do
			for i = 0, n - 1 do
				local x = x0 + (x1 - x0) * (i + 0.5 + (r % 2) * 0.25) / n
				b(1.2, 0.5, 0.75, x, 0.25 + r * 0.48, z, C.sandbag, M.Fabric)
			end
		end
	end
	local function drum(x, z, color)
		post(1.2, 0.9, x, 0, z, color or C.olive, M.Metal)
	end
	local function jeep(x, z, turn)
		local r = A(0, turn or 0, 0)
		local function at(dx, dy, dz)
			return V(x, 0, z) + r:VectorToWorldSpace(V(dx, dy, dz))
		end
		local function piece(sx, sy, sz, d, color, mat, extra)
			local pos = at(d.X, d.Y, d.Z)
			b(
				sx,
				sy,
				sz,
				pos.X,
				pos.Y,
				pos.Z,
				color,
				mat,
				e(extra, { rot = r * ((extra and extra.rot) or CFrame.identity) })
			)
		end
		piece(2.2, 0.8, 3.8, V(0, 1.1, 0), C.olive, M.Metal)
		piece(2.1, 0.5, 1.2, V(0, 1.6, -1.2), C.olive, M.Metal)
		piece(2.0, 0.7, 0.1, V(0, 2.0, -0.5), C.visor, M.Glass)
		for _, w in { { -1.1, -1.2 }, { 1.1, -1.2 }, { -1.1, 1.2 }, { 1.1, 1.2 } } do
			piece(0.45, 1.1, 1.1, V(w[1], 0.55, w[2]), C.tyre, nil, { shape = CYL })
		end
	end

	out.modern = {}
	list = {}
	b(15, 0.6, 12, 0, 0.3, 1.5, C.concreteDark, M.Concrete)
	b(14, 6, 10, 0, 3.6, 2, C.concrete, M.Concrete)
	t(14.1, 0.7, 10.1, 0, 6.0, 2, 0.8)
	b(14.6, 0.5, 10.6, 0, 6.85, 2, C.concreteDark, M.Concrete)
	b(12, 1.1, 0.15, 0, 2.4, -3.05, C.glassBlue, M.Glass)
	for _, x in { -4.4, 4.4 } do
		b(4.2, 1.1, 0.15, x, 4.6, -3.05, C.glassBlue, M.Glass)
	end
	for _, x in { -6, -3, 3, 6 } do
		b(0.3, 1.3, 0.2, x, 2.4, -3.1, C.concrete, M.Concrete)
	end
	t(3.2, 2.2, 0.2, 0, 4.6, -3.15, 1.0, nil, { emblem = true })
	t(5, 0.4, 2.4, 0, 3.3, -4.2, 0.7, M.Metal) -- entrance canopy
	for _, x in { -2.2, 2.2 } do
		b(0.4, 3.1, 0.4, x, 1.55, -5.2, C.gun, M.Metal)
	end
	b(3, 2.6, 0.2, 0, 1.6, -3.1, C.glassBlue, M.Glass)
	b(5, 0.3, 1.2, 0, 0.15, -5.8, C.concrete, M.Concrete)
	-- roof: a helipad, a radar dish, a mast with a warning light, air units
	disc(0.1, 6, 2, 7.12, 2.4, GOLD, M.SmoothPlastic)
	disc(0.12, 5.4, 2, 7.14, 2.4, C.concreteDark, M.Concrete)
	b(0.4, 0.14, 2.4, 1.2, 7.22, 2.4, GOLD)
	b(0.4, 0.14, 2.4, 2.8, 7.22, 2.4, GOLD)
	b(1.6, 0.14, 0.4, 2, 7.22, 2.4, GOLD)
	b(0.4, 2.4, 0.4, -4.5, 8.3, 4, C.gun, M.Metal)
	b(0.3, 3.2, 3.2, -4.5, 9.8, 3.6, C.concrete, M.Metal, { shape = CYL, rot = A(-0.6, 0, 0) * FACE })
	b(0.25, 7, 0.25, 5.5, 10.6, 5.5, C.gun, M.Metal)
	b(0.5, 0.5, 0.5, 5.5, 14.2, 5.5, C.red, M.Neon)
	b(1.4, 0.8, 1.4, -1, 7.5, 5.6, C.concreteDark)
	b(1.4, 0.8, 1.4, -2.8, 7.5, 5.6, C.concreteDark)
	-- the yard
	sandbags(-8.6, -4.6, -7.2)
	sandbags(4.6, 8.6, -7.2)
	for _, x in { -6.5, -3.8, 3.8, 6.5 } do
		b(2.3, 1.0, 0.8, x, 0.5, -9.2, C.concrete, M.Concrete)
	end
	flag(8.4, -4.5, 9)
	lamp(-8.4, -4.5, 5, C.gun)
	for _, at in { { -8, 7 }, { -6.6, 7.6 }, { -8, 8.4 } } do
		b(1.2, 1.2, 1.2, at[1], 0.6, at[2], C.olive, M.WoodPlanks)
	end
	drum(8, 7.5)
	drum(7, 8.4)
	out.modern.TownHall = list

	list = {}
	t(6.4, 2.6, 2.6, 0, 1.3, -1.2, 0.68, M.CorrodedMetal) -- a container home in the side colour
	b(1.0, 2.1, 0.1, -1.6, 1.15, -2.55, C.gun)
	b(1.7, 0.8, 0.1, 1.2, 1.6, -2.55, C.glassBlue, M.Glass)
	b(6.4, 2.6, 2.6, 0.4, 3.9, 1.0, C.olive, M.CorrodedMetal)
	t(6.42, 0.4, 2.62, 0.4, 5.0, 1.0, 0.9)
	b(1.7, 0.8, 0.1, -0.8, 4.0, -0.35, C.glassBlue, M.Glass)
	b(0.9, 0.2, 3.6, -3.4, 1.9, 1.2, C.gun, M.Metal, { rot = A(-0.6, 0, 0) })
	b(1.0, 0.8, 0.6, 2.4, 5.6, 1.6, C.concreteDark)
	b(0.12, 1.6, 0.12, -2.4, 6.0, 1.6, C.black)
	b(0.4, 0.3, 0.3, -2.4, 2.4, -2.6, EMBER, M.Neon)
	sandbags(-3.2, 0.2, -3.4, 1)
	drum(3.0, -3.0)
	out.modern.House = list

	list = {}
	b(9, 3.2, 8, 0, 1.6, 0.8, C.olive, M.CorrodedMetal)
	t(8, 9, 9, 0, 3.2, 0.8, 0.62, M.CorrodedMetal, { shape = CYL, rot = FACE, roof = true }) -- arched hangar roof
	b(5, 3.6, 0.2, 0, 1.8, -3.25, C.gun, M.Metal)
	b(5.2, 0.3, 0.22, 0, 3.75, -3.26, GOLD)
	for _, x in { -4.5, -3.3 } do
		for _, z in { -4.6, -5.6 } do
			drum(x, z)
		end
	end
	for _, at in { { 3.6, -4.8, 0 }, { 4.9, -4.8, 0 }, { 4.2, -4.8, 1.2 } } do
		b(1.2, 1.2, 1.2, at[1], 0.6 + at[3], at[2], C.olive, M.WoodPlanks)
	end
	sandbags(-5, -2.4, 5.4, 2)
	out.modern.Storehouse = list

	list = {}
	b(12, 4.6, 6, 0, 2.3, 3.5, C.concrete, M.Concrete)
	t(12.1, 0.6, 6.1, 0, 4.0, 3.5, 0.8)
	b(12.6, 0.5, 6.6, 0, 4.85, 3.5, C.concreteDark, M.Concrete)
	for _, x in { -4.5, -1.6, 1.6, 4.5 } do
		b(1.4, 1.1, 0.15, x, 2.7, 0.45, C.glassBlue, M.Glass)
	end
	b(1.4, 2.4, 0.15, 0, 1.2, 0.45, C.gun)
	for _, x in { -4.6, 4.6 } do -- army tents in the side colour
		t(4, 2.2, 1.7, x, 1.1, -5.55, 0.6, M.Fabric, { wedge = true, roof = true })
		t(4, 2.2, 1.7, x, 1.1, -3.85, 0.6, M.Fabric, { wedge = true, roof = true, rot = A(0, math.pi, 0) })
	end
	flag(0, -5, 8)
	sandbags(-1.6, 1.6, -7.2, 1)
	for _, x in { -7, -5.8 } do
		b(1.0, 1.0, 1.0, x, 0.5, 6.8, C.olive, M.WoodPlanks)
	end
	b(0.3, 3.0, 0.3, 6.5, 1.5, 7, C.gun, M.Metal)
	b(1.4, 1.0, 0.2, 6.5, 3.1, 7, C.concrete)
	out.modern.Barracks = list

	list = {}
	b(13, 0.3, 8, 0, 0.15, 2.5, C.concreteDark, M.Concrete)
	b(13, 4, 0.6, 0, 2, 6.2, C.concrete, M.Concrete)
	for _, x in { -6.2, 6.2 } do
		b(0.6, 4, 8, x, 2, 2.5, C.concrete, M.Concrete)
	end
	for _, x in { -2.1, 2.1 } do
		b(0.5, 4, 0.5, x, 2, -1.3, C.concrete, M.Concrete)
	end
	t(13.6, 0.5, 8.6, 0, 4.25, 2.5, 0.62, M.CorrodedMetal, { roof = true })
	b(13.6, 0.3, 0.15, 0, 3.85, -1.75, GOLD)
	jeep(-4.2, 2.6)
	jeep(0, 2.6)
	b(4, 1.8, 1.8, 4.5, 1.6, -5.2, C.olive, M.Metal, { shape = CYL })
	for _, x in { 3.2, 5.8 } do
		b(0.3, 0.8, 1.2, x, 0.4, -5.2, C.gun)
	end
	drum(-6, -5)
	drum(-5, -5.8)
	b(0.3, 0.12, 6, -3, 0.12, -4.5, GOLD)
	out.modern.Stable = list

	list = {}
	local brick = rgb(140, 96, 74)
	b(8, 5, 7, -0.5, 2.5, 1.5, brick, M.Brick)
	t(8.1, 0.6, 7.1, -0.5, 4.4, 1.5, 0.8)
	for _, z in { -0.83, 1.5, 3.83 } do -- sawtooth roof
		t(8.4, 1.6, 2.33, -0.5, 5.8, z, 0.6, M.CorrodedMetal, { wedge = true, roof = true })
	end
	b(3, 3, 0.2, -0.5, 1.5, -2.05, EMBER, M.Neon)
	b(3.6, 0.4, 0.3, -0.5, 3.2, -2.1, C.gun, M.Metal)
	post(7.4, 1.4, 4.0, 0, 4.2, C.concreteDark, M.Concrete)
	post(1.2, 1.5, 4.0, 5.6, 4.2, C.red, M.Concrete)
	b(0.12, 0.9, 0.9, 4.0, 7.45, 4.2, kit.SOOT, nil, { smoke = true })
	b(0.4, 0.4, 5, 3.9, 3.2, 1.5, C.gun, M.Metal)
	b(2, 1.6, 1.4, 4.2, 0.8, -3.4, C.olive, M.Metal) -- generator
	for _, x in { -4.6, -4.0, -3.4 } do
		post(1.6, 0.5, x, 0, -3.6, C.red, M.Metal)
	end
	out.modern.Forge = list

	list = {}
	b(5.4, 2.4, 5.4, 0, 1.2, 0, C.concrete, M.Concrete)
	b(4, 0.3, 0.1, 0, 1.8, -2.75, C.black)
	for _, x in { -2, 2 } do
		for _, z in { -2, 2 } do
			b(0.4, 7.4, 0.4, x, 6.1, z, C.gun, M.Metal)
		end
	end
	for _, z in { -2, 2 } do
		b(0.2, 5.6, 0.2, 0, 6.1, z, C.gun, M.Metal, { rot = A(0, 0, 0.62) })
	end
	for _, x in { -2, 2 } do
		b(0.2, 5.6, 0.2, x, 6.1, 0, C.gun, M.Metal, { rot = A(0.62, 0, 0) })
	end
	b(5.6, 0.4, 5.6, 0, 9.8, 0, C.concreteDark, M.Concrete)
	t(4.6, 2.4, 4.6, 0, 11.2, 0, 0.7, M.Metal)
	b(4.7, 0.8, 4.7, 0, 11.5, 0, C.glassBlue, M.Glass)
	t(5.8, 0.4, 5.8, 0, 12.6, 0, 0.55, M.CorrodedMetal, { roof = true })
	b(0.9, 0.9, 1.2, 1.6, 13.3, -1.6, C.gun, M.Metal)
	b(0.7, 0.7, 0.1, 1.6, 13.3, -2.25, EMBER, M.Neon)
	b(0.12, 2.2, 0.12, -2.4, 13.9, 2.4, C.black)
	out.modern.Tower = list

	list = {}
	b(3.8, 0.8, 1.8, 0, 0.4, 0, C.concreteDark, M.Concrete)
	b(3.6, 4.4, 0.6, 0, 3.0, 0, C.concrete, M.Concrete)
	t(3.62, 0.5, 0.62, 0, 4.3, 0, 0.9)
	b(3.8, 0.5, 0.5, 0, 5.5, 0, C.gun, M.Metal, { shape = CYL })
	out.modern.Palisade = list

	-- CYBER LEGION: black glass and chrome, light strips in the side colour, the set's glow
	-- in doors, cores and beams: a tiered tower, pods, silos, a clone bay, a hover garage, a
	-- reactor, a laser pylon and an energy fence.
	local NEON = M.Neon
	out.cyber = {}
	list = {}
	b(15, 1.2, 13, 0, 0.6, 1, C.carbon, M.Metal)
	b(13, 5, 10, 0, 3.7, 1.5, C.night, M.SmoothPlastic)
	b(12.6, 3.6, 0.1, 0, 3.8, -3.52, C.glassBlue, M.Glass)
	t(13.1, 0.25, 10.1, 0, 6.0, 1.5, 1.1, NEON)
	for _, x in { -6.45, 6.45 } do
		t(0.2, 5, 0.2, x, 3.7, -3.45, 1.1, NEON)
	end
	b(9, 6, 7, 0, 9.2, 2.5, C.carbon, M.SmoothPlastic)
	b(8.6, 4.6, 0.1, 0, 9.2, -1.02, C.glassBlue, M.Glass)
	t(9.1, 0.25, 7.1, 0, 12.0, 2.5, 1.1, NEON)
	t(4, 3, 0.15, 0, 9.0, -1.15, 0.9, nil, { emblem = true })
	b(5, 5, 4.5, 0, 14.7, 3, C.night, M.SmoothPlastic)
	t(5.1, 0.25, 4.6, 0, 17.0, 3, 1.1, NEON)
	b(0.6, 6, 0.6, 0, 20.2, 3, C.chrome, M.Metal)
	b(1, 1, 1, 0, 23.4, 3, EMBER, NEON, { shape = BALL })
	b(4, 3, 0.3, 0, 2.7, -3.6, EMBER, NEON)
	for _, x in { -3, 3 } do
		t(0.3, 0.1, 5, x, 1.25, -6, 1.1, NEON)
	end
	for _, x in { -7.5, 7.5 } do
		b(1.2, 8, 1.2, x, 4, -6.5, C.carbon, M.Metal)
		b(1.0, 0.8, 1.0, x, 8.4, -6.5, EMBER, NEON)
	end
	out.cyber.TownHall = list

	list = {}
	b(5, 0.6, 5, 0, 0.3, 0, C.carbon, M.Metal)
	for _, x in { -1.8, 1.8 } do
		for _, z in { -1.2, 1.6 } do
			b(0.4, 1.4, 0.4, x, 1.0, z, C.chrome, M.Metal)
		end
	end
	b(5.4, 4.2, 4.2, 0, 3.4, 0.4, C.night, M.SmoothPlastic, { shape = CYL })
	for _, x in { -1.8, 1.8 } do
		t(0.3, 4.32, 4.32, x, 3.4, 0.4, 1.1, NEON, { shape = CYL })
	end
	t(5.5, 1.2, 1.2, 0, 5.2, 0.4, 0.8, M.Metal, { shape = CYL, roof = true })
	b(2.4, 0.9, 0.2, 0, 3.6, -1.65, EMBER, NEON)
	b(0.15, 2.2, 0.15, 1.5, 6.4, 1.4, C.chrome, M.Metal)
	b(0.35, 0.35, 0.35, 1.5, 7.6, 1.4, EMBER, NEON, { shape = BALL })
	out.cyber.House = list

	list = {}
	b(10, 0.6, 9, 0, 0.3, 1, C.carbon, M.Metal)
	for _, x in { -2.6, 2.6 } do
		post(5.6, 3.4, x, 0.6, 2, C.night, M.Metal)
		for _, y in { 2.2, 4.4 } do
			t(0.25, 3.5, 3.5, x, y, 2, 1.1, NEON, { shape = CYL, rot = UP })
		end
		b(3.4, 3.4, 3.4, x, 6.2, 2, C.chrome, M.Metal, { shape = BALL })
	end
	for _, at in { { -3.4, -3.0, 0 }, { -1.4, -3.0, 0 }, { -2.4, -3.0, 1.8 }, { 3.0, -3.4, 0 } } do
		b(1.8, 1.8, 1.8, at[1], 1.5 + at[3], at[2], C.night, M.SmoothPlastic)
		t(1.84, 0.12, 1.84, at[1], 2.25 + at[3], at[2], 1.1, NEON)
	end
	out.cyber.Storehouse = list

	list = {}
	b(12, 4, 6, 0, 2, 3.5, C.night, M.SmoothPlastic)
	b(12.4, 0.4, 6.4, 0, 4.2, 3.5, C.chrome, M.Metal)
	t(12.1, 0.2, 6.1, 0, 3.6, 3.5, 1.1, NEON)
	for _, x in { -4.5, -1.5, 1.5, 4.5 } do -- clone pods
		post(2.4, 0.9, x, 0.3, 0.1, EMBER, NEON)
		disc(0.3, 1.5, x, 0.15, 0.1, C.chrome, M.Metal)
		disc(0.3, 1.5, x, 2.85, 0.1, C.chrome, M.Metal)
	end
	tdisc(0.12, 7.4, 0, 0.06, -5, 1.1, NEON)
	disc(0.16, 7, 0, 0.1, -5, C.carbon, M.Metal)
	b(0.3, 0.1, 3, 0, 0.2, -5, EMBER, NEON)
	for _, x in { -5.5, 5.5 } do
		b(0.25, 3, 0.25, x, 5.7, 5.5, C.chrome, M.Metal)
		b(0.4, 0.4, 0.4, x, 7.3, 5.5, EMBER, NEON, { shape = BALL })
	end
	out.cyber.Barracks = list

	list = {}
	b(13, 0.3, 9, 0, 0.15, 2, C.carbon, M.Metal)
	b(13, 5.4, 0.5, 0, 2.7, 6.2, C.night, M.SmoothPlastic)
	for _, x in { -6.2, 6.2 } do
		b(0.4, 3.4, 0.4, x, 1.7, -1.6, C.chrome, M.Metal)
	end
	b(13, 0.3, 8, 0, 3.5, 2.3, C.carbon, M.Metal)
	t(13, 1.8, 8, 0, 4.55, 2.3, 0.6, M.Glass, { wedge = true, roof = true })
	t(13.05, 0.12, 0.12, 0, 3.4, -1.7, 1.1, NEON)
	for _, x in { -3.2, 3.2 } do -- parked hover bikes
		b(1.2, 0.8, 3.2, x, 1.5, 2.4, C.night, M.Metal)
		t(1.3, 0.4, 2.0, x, 2.0, 2.2, 0.75, M.Metal)
		b(1.0, 0.1, 2.6, x, 0.95, 2.4, EMBER, NEON)
	end
	for _, x in { -4, 4 } do
		b(0.6, 2.5, 0.6, x, 1.25, -4.5, C.chrome, M.Metal)
		b(0.5, 0.5, 0.5, x, 2.7, -4.5, EMBER, NEON)
	end
	t(0.2, 0.08, 7, 0, 0.32, -3.5, 1.1, NEON)
	out.cyber.Stable = list

	list = {}
	b(9, 1, 9, 0, 0.5, 1, C.carbon, M.Metal)
	t(9.1, 0.15, 9.1, 0, 0.85, 1, 1.1, NEON)
	post(5, 4, 0, 1, 1.5, C.night, M.Metal)
	for _, y in { 2.6, 4.6 } do
		b(0.5, 4.15, 4.15, 0, y, 1.5, EMBER, NEON, { shape = CYL, rot = UP })
	end
	b(4, 4, 4, 0, 6, 1.5, C.chrome, M.Metal, { shape = BALL })
	b(0.8, 2.5, 0.8, 0, 8.8, 1.5, EMBER, NEON, { rot = A(0, math.rad(45), 0) })
	for _, x in { -3.4, 3.4 } do
		post(4.2, 1.8, x, 1, -2.6, C.chrome, M.Metal)
		b(0.12, 1.2, 1.2, x, 5.26, -2.6, C.carbon, nil, { smoke = true, shape = CYL, rot = UP })
		b(0.4, 0.4, 3, x, 2.0, -0.6, C.carbon, M.Metal)
	end
	out.cyber.Forge = list

	list = {}
	b(5.6, 1.2, 5.6, 0, 0.6, 0, C.carbon, M.Metal)
	b(3.4, 4, 3.4, 0, 3.2, 0, C.night, M.SmoothPlastic)
	b(2.6, 4, 2.6, 0, 7.2, 0, C.night, M.SmoothPlastic)
	b(1.8, 2.5, 1.8, 0, 10.45, 0, C.carbon, M.Metal)
	for _, c in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		t(0.2, 4, 0.2, c[1] * 1.72, 3.2, c[2] * 1.72, 1.1, NEON)
		t(0.2, 4, 0.2, c[1] * 1.32, 7.2, c[2] * 1.32, 1.1, NEON)
	end
	b(3.2, 1.6, 2.6, 0, 12.5, 0, C.chrome, M.Metal)
	t(3.22, 0.3, 2.62, 0, 13.0, 0, 1.1, NEON)
	for _, x in { -0.6, 0.6 } do
		b(0.3, 0.3, 3, x, 12.4, -2.6, C.night, M.Metal)
		b(0.4, 0.4, 0.2, x, 12.4, -4.1, EMBER, NEON)
	end
	b(0.8, 0.4, 0.1, 0, 12.9, -1.32, EMBER, NEON)
	out.cyber.Tower = list

	list = {}
	b(4, 0.4, 1, 0, 0.2, 0, C.night, M.Metal)
	for _, x in { -1.7, 1.7 } do
		b(0.6, 4.6, 0.6, x, 2.5, 0, C.carbon, M.Metal)
		b(0.7, 0.3, 0.7, x, 4.9, 0, C.chrome, M.Metal)
	end
	for _, y in { 1.3, 2.5, 3.7 } do
		t(2.9, 0.18, 0.18, 0, y, 0, 1.15, NEON)
	end
	out.cyber.Palisade = list

	-- FOREST ELVES: living trees with halls in their roots, platforms and leaf roofs, white
	-- moonstone arches, lanterns of the set's light.
	local paleWood = rgb(214, 190, 150)
	local function tree(x, z, h, r)
		post(h, r * 0.35, x, 0, z, C.bark, M.Wood)
		b(r * 2, r * 2, r * 2, x, h + r * 0.6, z, C.leaf, M.Grass, { shape = BALL })
		b(r * 1.4, r * 1.4, r * 1.4, x + r * 0.7, h + r * 0.2, z - r * 0.3, C.leafDark, M.Grass, { shape = BALL })
	end
	local function roots(x, z, r, n, y)
		for i = 0, n - 1 do
			local a = i / n * math.pi * 2 + 0.3
			b(1.2, 1.2, r * 0.9, x + math.sin(a) * r * 0.75, y or 0.4, z + math.cos(a) * r * 0.75, C.barkDark, M.Wood, {
				rot = A(0, a, 0) * A(0.28, 0, 0),
			})
		end
	end
	local function bush(x, z, s)
		b(s, s * 0.8, s, x, s * 0.35, z, C.leafDark, M.Grass, { shape = BALL })
	end
	out.elves = {}
	list = {}
	roots(0, 2, 5, 7)
	post(14, 5, 0, 0, 2, C.bark, M.Wood)
	post(6, 3.6, 0, 14, 2, C.bark, M.Wood)
	b(2.6, 3.4, 0.3, 0, 1.7, -0.45, C.barkDark)
	b(2.0, 2.8, 0.2, 0, 1.5, -0.58, EMBER, M.Neon)
	b(3.0, 0.4, 0.4, 0, 3.5, -0.62, C.moonstone, M.Marble)
	disc(0.4, 11, 0, 7, 2, C.bark, M.WoodPlanks)
	tdisc(0.3, 11.5, 0, 6.85, 2, 0.85)
	for i = 0, 9 do
		local a = i / 10 * math.pi * 2
		b(0.22, 1.0, 0.22, math.sin(a) * 5.3, 7.7, 2 + math.cos(a) * 5.3, GOLD, M.Metal)
	end
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2 + 0.5
		b(0.35, 3, 0.35, math.sin(a) * 3.4, 8.7, 2 + math.cos(a) * 3.4, C.moonstone, M.Marble)
	end
	cone(0, 2, 10.4, 8.4, 4, 0.6, 0.72, M.Grass)
	b(9, 9, 9, 0, 21, 2, C.leaf, M.Grass, { shape = BALL })
	b(7, 7, 7, -4.2, 18.6, 0.2, C.leafDark, M.Grass, { shape = BALL })
	b(7, 7, 7, 4.2, 19, 3.6, C.leaf, M.Grass, { shape = BALL })
	b(6, 6, 6, -2.6, 19.8, 5.6, C.leafLight, M.Grass, { shape = BALL })
	b(5.4, 5.4, 5.4, 3.0, 18.2, -1.4, C.leafLight, M.Grass, { shape = BALL })
	for _, x in { -2.6, 2.6 } do
		t(1.5, 3, 0.12, x, 5.1, -3.2, 1.1, M.Fabric)
		b(0.5, 0.7, 0.5, x * 1.8, 6.1, -2.4, EMBER, M.Neon)
	end
	t(0.12, 3, 2.0, 0, 5.1, -3.35, 1.05, M.Fabric, { emblem = true, rot = FACE })
	for _, x in { -3.2, 3.2 } do
		b(0.8, 4.4, 0.8, x, 2.2, -7.5, C.moonstone, M.Marble)
		b(1.1, 0.4, 1.1, x, 4.5, -7.5, GOLD, M.Metal)
	end
	b(7.4, 0.7, 0.8, 0, 4.9, -7.5, C.moonstone, M.Marble)
	bush(-7, -6, 2.4)
	bush(7.2, -5.4, 2.2)
	bush(-7.4, 6.6, 2.6)
	out.elves.TownHall = list

	list = {}
	roots(1.6, 1.6, 2.2, 4)
	post(7.4, 1.6, 1.6, 0, 1.6, C.bark, M.Wood)
	b(4.6, 4.2, 4.6, -0.8, 2.7, -0.2, paleWood, M.Wood, { shape = BALL })
	cone(-0.8, -0.2, 4.6, 5.8, 4, 0.5, 0.72, M.Grass)
	b(1.0, 1.0, 1.0, -0.8, 2.9, -2.3, EMBER, M.Neon, { shape = BALL })
	b(1.2, 0.2, 1.6, -0.8, 0.5, -3.0, C.moonstone, M.Marble)
	b(4, 4, 4, 1.8, 8.4, 2.0, C.leaf, M.Grass, { shape = BALL })
	b(2.6, 2.6, 2.6, 0.4, 7.6, 3.0, C.leafLight, M.Grass, { shape = BALL })
	bush(3.0, -2.6, 1.6)
	out.elves.House = list

	list = {}
	post(3.4, 6, -1.2, 0, 1.2, paleWood, M.Wood)
	cone(-1.2, 1.2, 3.4, 7.6, 4, 0.55, 0.72, M.Grass)
	b(1.4, 2.2, 0.3, -1.2, 1.1, -1.85, C.barkDark)
	post(2.6, 4, 3.4, 0, -1.6, paleWood, M.Wood)
	cone(3.4, -1.6, 2.6, 5.2, 3, 0.55, 0.72, M.Grass)
	for _, at in { { 2.0, -4.6 }, { 3.2, -4.8 }, { -4.6, -3.0 }, { -3.6, -4.0 } } do
		post(0.9, 1.0, at[1], 0, at[2], C.straw, M.Fabric)
		b(0.7, 0.7, 0.7, at[1], 1.1, at[2], C.leafLight, M.Grass, { shape = BALL })
	end
	tree(4.2, 3.8, 4.4, 2.0)
	out.elves.Storehouse = list

	list = {}
	b(12, 0.6, 7, 0, 0.3, 2.5, C.moonstone, M.Marble)
	for _, x in { -5, 0, 5 } do
		for _, z in { -0.5, 5.5 } do
			post(4, 0.8, x, 0.6, z, C.moonstone, M.Marble)
		end
	end
	b(11, 3.6, 0.4, 0, 2.4, 5.6, paleWood, M.Wood)
	gable(13, 3.2, 8.6, 4.6, 2.5, 0.72, nil, M.Grass)
	b(13.2, 0.4, 0.4, 0, 7.85, 2.5, GOLD, M.Metal)
	for _, x in { -3.5, 3.5 } do
		b(0.3, 1.8, 1.8, x, 1.3, -5.2, C.straw, M.Fabric, { shape = CYL, rot = FACE })
		t(0.32, 0.7, 0.7, x, 1.3, -5.25, 1.1, nil, { shape = CYL, rot = FACE })
	end
	tree(6.4, -5, 4.6, 2.0)
	flag(-6.8, -5.6, 6)
	out.elves.Barracks = list

	list = {}
	for _, x in { -5, 5 } do
		for _, z in { -0.5, 6 } do
			b(0.5, 3.4, 0.5, x, 1.7, z, C.bark, M.Wood)
		end
	end
	gable(11, 2.4, 7.4, 3.4, 2.75, 0.72, nil, M.Grass)
	b(10, 1.2, 1.4, -1, 0.6, 5.2, C.straw, M.Grass)
	b(3, 0.8, 1.0, 3.2, 0.4, -3.4, C.moonstone, M.Marble)
	b(2.6, 0.2, 0.7, 3.2, 0.82, -3.4, WATER, M.Glass)
	for _, z in { -6.5 } do
		b(14, 0.2, 0.2, 0, 1.0, z, C.barkDark, M.Wood)
		b(14, 0.2, 0.2, 0, 0.5, z, C.barkDark, M.Wood)
	end
	tree(-5.8, -4, 4.4, 2.2)
	-- a stag of moonstone at the gate
	b(0.9, 0.8, 1.8, 0, 1.4, -4.2, C.moonstone, M.Marble)
	b(0.4, 1.0, 0.5, 0, 2.2, -5.0, C.moonstone, M.Marble, { rot = A(-0.4, 0, 0) })
	for _, sx in { -1, 1 } do
		b(0.1, 0.9, 0.1, sx * 0.3, 3.0, -5.1, GOLD, M.Metal, { rot = A(0, 0, -sx * 0.5) })
		b(0.2, 1.0, 0.2, sx * 0.3, 0.5, -4.2, C.moonstone, M.Marble)
	end
	out.elves.Stable = list

	list = {}
	post(1.2, 6, 0, 0, 1.5, C.moonstone, M.Marble)
	disc(0.2, 5, 0, 1.25, 1.5, EMBER, M.Neon)
	for _, c in { { -2.4, -0.9 }, { 2.4, -0.9 }, { -2.4, 3.9 }, { 2.4, 3.9 } } do
		b(0.6, 5, 0.6, c[1], 2.5, c[2], C.moonstone, M.Marble)
	end
	b(5.6, 0.5, 0.6, 0, 5.2, -0.9, GOLD, M.Metal)
	b(5.6, 0.5, 0.6, 0, 5.2, 3.9, GOLD, M.Metal)
	b(0.9, 2.6, 0.9, 0, 3.4, 1.5, EMBER, M.Neon, { rot = A(0.3, 0.5, 0.2) })
	b(5, 3, 3.6, -1, 1.5, 5.2, paleWood, M.Wood)
	cone(-1, 5.2, 3.0, 5.6, 3, 0.5, 0.72, M.Grass)
	b(1, 2.2, 1, 1.6, 4.4, 6.2, C.moonstone, M.Marble)
	b(0.12, 0.7, 0.7, 1.6, 5.56, 6.2, C.moonstone, nil, { smoke = true })
	tree(-4.4, -3.6, 4, 1.8)
	out.elves.Forge = list

	list = {}
	roots(0, 0, 3, 5)
	post(12, 2.4, 0, 0, 0, C.bark, M.Wood)
	disc(0.4, 6.6, 0, 10, 0, C.bark, M.WoodPlanks)
	tdisc(0.3, 7, 0, 9.85, 0, 0.85)
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2 + math.pi / 4
		b(0.3, 2.4, 0.3, math.sin(a) * 2.6, 11.4, math.cos(a) * 2.6, C.moonstone, M.Marble)
	end
	cone(0, 0, 12.6, 7, 4, 0.5, 0.72, M.Grass)
	b(3.6, 3.6, 3.6, -1.6, 7.4, 1.4, C.leaf, M.Grass, { shape = BALL })
	b(2.8, 2.8, 2.8, 1.8, 6.4, -0.6, C.leafDark, M.Grass, { shape = BALL })
	b(0.5, 0.7, 0.5, 2.6, 9.2, -2.2, EMBER, M.Neon)
	out.elves.Tower = list

	list = {}
	b(2.6, 2.4, 2.6, -1, 1.2, 0, C.leafDark, M.Grass, { shape = BALL })
	b(2.4, 2.2, 2.4, 1.1, 1.1, 0.2, C.leaf, M.Grass, { shape = BALL })
	b(2.2, 2.0, 2.2, 0, 2.8, 0, C.leafDark, M.Grass, { shape = BALL })
	for _, x in { -1.7, 1.7 } do
		b(0.25, 4.4, 0.25, x, 2.2, -0.4, C.barkDark, M.Wood, { rot = A(0, 0, x * 0.05) })
	end
	t(0.3, 0.6, 0.3, 0, 4.1, -0.2, 1.1)
	out.elves.Palisade = list

	-- EGYPT: sandstone and limestone, painted bands in the side colour, gold: a step pyramid
	-- behind a portico, whitewashed houses, domed granaries, a hypostyle hall, a chariot
	-- yard, a bronze workshop, a pylon tower and a crenellated mudbrick wall.
	local function palm(x, z, h)
		b(h, 0.55, 0.55, x, h / 2, z, C.trunk, M.Wood, { shape = CYL, rot = UP * A(0.08, 0, 0) })
		for i = 0, 5 do
			local a = i / 6 * math.pi * 2
			b(2.8, 0.14, 0.8, x + math.cos(a) * 1.25, h - 0.15, z + math.sin(a) * 1.25, C.palm, M.Grass, {
				rot = A(0, -a, 0) * A(0, 0, -0.45),
			})
		end
		b(0.7, 0.7, 0.7, x, h, z, C.trunk, nil, { shape = BALL })
	end
	local function obelisk(x, z, h)
		b(1.2, 1.0, 1.2, x, 0.5, z, C.sandDark, M.Sandstone)
		b(0.9, h, 0.9, x, 1.0 + h / 2, z, C.limestone, M.Limestone)
		b(0.7, 0.7, 0.7, x, 1.2 + h, z, GOLD, M.Metal, { rot = A(math.rad(45), 0, math.rad(45)) })
		t(0.92, 0.3, 0.92, x, 1.0 + h * 0.7, z, 0.9)
	end
	local function pennant(x, z, h)
		b(0.25, h, 0.25, x, h / 2, z, C.cedar)
		t(0.08, 0.6, h * 0.35, x, h - 0.4, z + h * 0.17, 1.15, M.Fabric)
	end
	out.egypt = {}
	list = {}
	local tiers = { { 16, 14 }, { 13, 11.4 }, { 10, 8.8 }, { 7, 6.2 }, { 4, 3.6 } }
	for i, tt in tiers do
		local y = (i - 1) * 2
		b(tt[1], 2, tt[2], 0, y + 1, 3, C.sand, M.Sandstone)
		t(tt[1] + 0.06, 0.3, tt[2] + 0.06, 0, y + 1.5, 3, 0.85)
		b(3, 2, 1.2, 0, y + 1, 3 - tt[2] / 2 - 0.4, C.limestone, M.Limestone)
	end
	b(2.4, 1.4, 2.4, 0, 10.7, 3, GOLD, M.Metal)
	b(1.2, 1.2, 1.2, 0, 11.8, 3, GOLD, M.Metal, { rot = A(math.rad(45), 0, math.rad(45)) })
	for _, x in { -4.5, -1.5, 1.5, 4.5 } do
		post(4.8, 1, x, 0, -7, C.limestone, M.Limestone)
		b(1.5, 0.6, 1.5, x, 5.0, -7, C.palm)
		b(1.6, 0.2, 1.6, x, 5.35, -7, GOLD, M.Metal)
	end
	b(11, 1, 1.6, 0, 5.9, -7, C.limestone, M.Limestone)
	t(11.05, 0.4, 1.65, 0, 5.9, -7, 1.0)
	b(11.4, 0.4, 2.0, 0, 6.6, -7, C.sandDark, M.Sandstone)
	t(2.0, 3.2, 0.12, 0, 3.7, -7, 1.05, M.Fabric, { emblem = true })
	obelisk(-8, -8, 6)
	obelisk(8, -8, 6)
	palm(-8.2, 8.2, 5.5)
	palm(8.0, 7.6, 6)
	out.egypt.TownHall = list

	list = {}
	b(6, 3.4, 5, 0, 1.7, 0.5, C.limestone, M.Plaster)
	t(6.05, 0.3, 5.05, 0, 3.0, 0.5, 0.9)
	b(3, 2.4, 3, 1.2, 4.6, 1.5, C.limestone, M.Plaster)
	b(1.2, 2.2, 0.2, -1, 1.1, -2.05, C.cedarDark)
	for _, x in { 1.0, 2.2 } do
		b(0.6, 0.6, 0.1, x, 2.3, -2.02, C.lacquer)
	end
	b(0.6, 0.6, 0.1, 1.2, 4.9, -0.02, C.lacquer)
	for _, x in { -2.6, -0.4 } do
		b(0.2, 2.0, 0.2, x, 4.4, -1.6, C.cedar)
	end
	t(3.0, 0.15, 2.4, -1.5, 5.45, -0.6, 0.95, M.Fabric, { roof = true })
	b(6.1, 0.4, 0.2, 0, 3.6, -1.95, C.limestone, M.Plaster)
	palm(3.2, -2.8, 4.6)
	for _, x in { -2.6, -2.0 } do
		b(0.7, 0.8, 0.7, x, 0.4, -2.8, C.mud, nil, { shape = BALL })
	end
	out.egypt.House = list

	list = {}
	b(10.4, 1.6, 0.5, 0, 0.8, -4.2, C.mud, M.Plaster)
	t(10.45, 0.25, 0.55, 0, 1.35, -4.2, 0.85)
	for _, at in { { -3, 1.5 }, { 0.6, 3.2 }, { 3.6, 0.2 } } do
		post(3.2, 3.2, at[1], 0, at[2], C.mud, M.Plaster)
		b(3.2, 3.2, 3.2, at[1], 3.2, at[2], C.mud, M.Plaster, { shape = BALL })
		t(0.4, 3.3, 3.3, at[1], 2.6, at[2], 0.85, nil, { shape = CYL, rot = UP })
		b(0.8, 0.8, 0.1, at[1], 1.1, at[2] - 1.62, C.lacquer)
	end
	for _, at in { { -1.4, -2.4 }, { -0.4, -2.6 }, { -0.9, -2.0 } } do
		b(0.9, 0.8, 0.8, at[1], 0.4, at[2], C.linen, M.Fabric, { shape = BALL })
	end
	palm(-4.6, -2.0, 4.4)
	out.egypt.Storehouse = list

	list = {}
	b(13, 0.8, 9, 0, 0.4, 2.5, C.sandDark, M.Sandstone)
	b(13, 5.6, 0.8, 0, 3.6, 6.6, C.sand, M.Sandstone)
	for _, x in { -6.1, 6.1 } do
		b(0.8, 5.6, 8.4, x, 3.6, 2.5, C.sand, M.Sandstone)
	end
	for _, x in { -4.5, -1.5, 1.5, 4.5 } do
		for _, z in { -1, 2.5 } do
			post(5, 1.1, x, 0.8, z, C.limestone, M.Limestone)
			b(1.5, 0.5, 1.5, x, 6.0, z, C.palm)
		end
	end
	b(13.4, 0.8, 9.4, 0, 6.7, 2.5, C.sand, M.Sandstone)
	t(13.5, 0.4, 9.5, 0, 6.7, 2.5, 0.85)
	b(12, 0.3, 0.1, 0, 4.5, 6.15, GOLD)
	for _, x in { -5.6, 5.6 } do
		pennant(x, -4, 9)
	end
	b(0.3, 2.4, 0.3, -2, 1.2, -5.4, C.cedar)
	b(0.3, 2.4, 0.3, 2, 1.2, -5.4, C.cedar)
	b(4.4, 0.25, 0.3, 0, 2.2, -5.4, C.cedar)
	for k = 0, 3 do
		b(0.12, 3.2, 0.12, -1.2 + k * 0.8, 1.6, -5.5, C.cedar)
		b(0.2, 0.45, 0.08, -1.2 + k * 0.8, 3.3, -5.5, C.brass, M.Metal)
	end
	out.egypt.Barracks = list

	list = {}
	b(12, 2.4, 0.5, 0, 1.2, 6.3, C.mud, M.Plaster)
	for _, x in { -5.6, -1.9, 1.9, 5.6 } do
		b(0.4, 3.6, 0.4, x, 1.8, 0.2, C.cedar)
		b(0.4, 3.6, 0.4, x, 1.8, 5.8, C.cedar)
	end
	b(12, 0.25, 6, 0, 3.75, 3, C.linen, M.Fabric, { roof = true })
	for _, z in { 0.6, 2.2, 3.8, 5.4 } do
		t(12.05, 0.27, 0.8, 0, 3.76, z, 0.9, M.Fabric, { roof = true })
	end
	-- a chariot in the yard
	for _, sx in { -1, 1 } do
		b(0.2, 1.8, 1.8, -2 + sx * 1.0, 0.9, 2.4, C.cedar, nil, { shape = CYL })
	end
	t(1.7, 1.0, 1.2, -2, 1.7, 2.4, 0.85)
	b(0.14, 0.14, 2.4, -2, 1.3, 0.6, C.cedar)
	b(3, 0.8, 1.0, 3.4, 0.4, -3.6, C.limestone, M.Limestone)
	b(2.6, 0.2, 0.7, 3.4, 0.82, -3.6, WATER, M.Glass)
	palm(-5.4, -4.6, 5)
	b(1.6, 1.0, 1.0, 2.6, 0.5, 2.4, C.straw, M.Grass)
	out.egypt.Stable = list

	list = {}
	b(7, 3.4, 6, -1.4, 1.7, 2.2, C.mud, M.Plaster)
	t(7.05, 0.3, 6.05, -1.4, 3.0, 2.2, 0.9)
	b(1.4, 2.2, 0.2, -2.6, 1.1, -0.85, C.cedarDark)
	b(3.6, 3.6, 3.6, 3.2, 1.0, -1.4, C.mud, M.Plaster, { shape = BALL })
	b(1.2, 1.0, 0.3, 3.2, 0.7, -3.1, EMBER, M.Neon)
	b(0.9, 2.6, 0.9, 3.2, 3.6, -1.0, C.sandDark, M.Sandstone)
	b(0.12, 0.7, 0.7, 3.2, 4.96, -1.0, kit.SOOT, nil, { smoke = true })
	t(3.4, 0.15, 2.2, -2.4, 2.8, -1.8, 0.95, M.Fabric, { roof = true })
	b(1.0, 0.8, 0.6, 0.6, 0.4, -3.4, C.stoneGrey, M.Rock)
	for _, x in { -0.8, -0.2 } do
		b(0.5, 0.2, 0.9, x, 0.1, -4.2, GOLD, M.Metal)
	end
	out.egypt.Forge = list

	list = {}
	b(6, 4, 6, 0, 2, 0, C.sand, M.Sandstone)
	b(5.2, 4, 5.2, 0, 6, 0, C.sand, M.Sandstone)
	b(4.4, 3, 4.4, 0, 9.5, 0, C.sand, M.Sandstone)
	t(4.8, 0.5, 4.8, 0, 11.25, 0, 0.85, nil, { roof = true })
	b(5.0, 0.5, 5.0, 0, 11.75, 0, C.sandDark, M.Sandstone)
	b(1.4, 2.4, 0.2, 0, 1.2, -3.02, C.cedarDark)
	b(0.3, 1.4, 0.1, 0, 6.0, -2.62, C.lacquer)
	b(0.2, 1.6, 1.6, 0, 9.5, -2.25, GOLD, M.Metal, { shape = CYL, rot = FACE })
	for _, sx in { -1, 1 } do
		b(1.5, 0.4, 0.1, sx * 1.4, 9.6, -2.25, C.lapis)
	end
	b(0.9, 0.6, 0.9, 0, 12.3, 0, GOLD, M.Metal)
	b(0.6, 0.8, 0.6, 0, 13.0, 0, EMBER, M.Neon)
	pennant(2.0, 2.0, 5)
	list[#list].pos += V(0, 12, 0)
	list[#list - 1].pos += V(0, 12, 0)
	out.egypt.Tower = list

	list = {}
	b(3.8, 3.6, 1.2, 0, 1.8, 0, C.mud, M.Plaster)
	t(3.82, 0.4, 1.22, 0, 3.0, 0, 0.85)
	b(4, 0.4, 1.4, 0, 3.8, 0, C.sandDark, M.Sandstone)
	for _, x in { -1.4, 0, 1.4 } do
		b(0.9, 0.8, 1.2, x, 4.4, 0, C.mud, M.Plaster)
	end
	out.egypt.Palisade = list

	-- SAMURAI: castle keeps on sloped stone bases, white walls, dark posts and tiled roofs in
	-- the side colour, a torii gate, nobori banners, stone lanterns and pines.
	local function lanternStone(x, z)
		b(0.4, 1.4, 0.4, x, 0.7, z, C.stoneGrey, M.Rock)
		b(0.9, 0.7, 0.9, x, 1.75, z, EMBER, M.Neon)
		b(1.3, 0.35, 1.3, x, 2.25, z, C.stoneGrey, M.Rock)
	end
	local function pine(x, z, h)
		b(0.5, h, 0.5, x, h / 2, z, C.cedarDark, M.Wood, { rot = A(0, 0, 0.12) })
		for i, s in { 3.4, 2.6, 1.6 } do
			b(s, 0.7, s * 0.8, x + 0.3 * i, h * 0.55 + i * 0.9, z, C.leafDark, M.Grass)
		end
	end
	local function nobori(x, z, h)
		b(0.2, h, 0.2, x, h / 2, z, C.lacquer)
		b(1.4, 0.15, 0.15, x + 0.7, h - 0.3, z, C.lacquer)
		t(1.3, h * 0.55, 0.08, x + 0.7, h * 0.66, z, 1.15, M.Fabric)
	end
	-- dark tiled eaves turned up at the four corners
	local function eaves(width, depth, y, z, x)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				b(
					1.2,
					0.35,
					0.5,
					(x or 0) + sx * (width / 2 - 0.3),
					y + 0.3,
					z + sz * (depth / 2 - 0.1),
					C.tile,
					M.Slate,
					{
						rot = A(0, 0, -sx * 0.4),
					}
				)
			end
		end
	end
	local function stoneBase(w, h, d, z)
		b(w, h, d, 0, h / 2, z, C.stoneGrey, M.Cobblestone)
		b(w, h, 1.6, 0, h / 2, z - d / 2 - 0.8, C.stoneGrey, M.Cobblestone, { wedge = true })
		b(w, h, 1.6, 0, h / 2, z + d / 2 + 0.8, C.stoneGrey, M.Cobblestone, { wedge = true, rot = A(0, math.pi, 0) })
		b(d, h, 1.6, -w / 2 - 0.8, h / 2, z, C.stoneGrey, M.Cobblestone, { wedge = true, rot = A(0, math.pi / 2, 0) })
		b(d, h, 1.6, w / 2 + 0.8, h / 2, z, C.stoneGrey, M.Cobblestone, { wedge = true, rot = A(0, -math.pi / 2, 0) })
	end
	out.samurai = {}
	list = {}
	stoneBase(13, 3, 10, 2.5)
	b(11, 4, 8.6, 0, 5, 2.5, C.whiteWall, M.Plaster)
	b(11.1, 1, 8.7, 0, 3.5, 2.5, C.lacquer)
	for _, x in { -3, 0, 3 } do
		b(1.0, 1.0, 0.1, x, 5.6, -1.82, C.lacquer)
	end
	gable(13.4, 2.4, 11, 7, 2.5, 0.72)
	eaves(13.4, 11, 7, 2.5)
	b(8, 3.4, 6.4, 0, 9.9, 2.5, C.whiteWall, M.Plaster)
	for _, x in { -2, 2 } do
		b(0.9, 0.9, 0.1, x, 10.2, -0.72, C.lacquer)
	end
	gable(10, 2, 8.4, 11.6, 2.5, 0.72)
	eaves(10, 8.4, 11.6, 2.5)
	b(5.6, 2.8, 4.4, 0, 14.4, 2.5, C.whiteWall, M.Plaster)
	b(0.9, 0.9, 0.1, 0, 14.6, 0.28, C.lacquer)
	gable(7.6, 1.9, 6.4, 15.8, 2.5, 0.72)
	eaves(7.6, 6.4, 15.8, 2.5)
	b(7.8, 0.5, 0.5, 0, 17.8, 2.5, C.tile, M.Slate)
	for _, sx in { -1, 1 } do
		b(0.5, 1.0, 0.7, sx * 3.6, 18.4, 2.5, GOLD, M.Metal, { rot = A(0, 0, -sx * 0.3) }) -- shachihoko
	end
	-- the gate with the house crest on its curtain
	for _, x in { -2.3, 2.3 } do
		b(0.6, 4, 0.6, x, 2, -7.6, C.cedarDark, M.Wood)
	end
	b(5.6, 0.6, 0.6, 0, 3.8, -7.6, C.cedarDark, M.Wood)
	gable(6.8, 1.1, 2.4, 4.1, -7.6, 0.72)
	t(3.4, 2.0, 0.1, 0, 2.6, -7.6, 1.05, M.Fabric, { emblem = true })
	lanternStone(-4.4, -7.8)
	lanternStone(4.4, -7.8)
	nobori(-8.4, -5.6, 7)
	nobori(7.4, -5.6, 7)
	pine(-7.6, 7.4, 4)
	out.samurai.TownHall = list

	list = {}
	b(6.4, 0.5, 5.4, 0, 0.25, 0.5, C.stoneGrey, M.Cobblestone)
	b(6, 3, 5, 0, 2, 0.5, C.cedar, M.WoodPlanks)
	b(4.4, 2, 0.1, 0, 1.75, -2.02, C.paper)
	for _, x in { -1.5, 0, 1.5 } do
		b(0.08, 2, 0.12, x, 1.75, -2.06, C.cedarDark)
	end
	b(4.4, 0.08, 0.12, 0, 1.75, -2.06, C.cedarDark)
	b(6.6, 0.3, 1.2, 0, 0.6, -2.6, C.cedar, M.WoodPlanks)
	gable(7.4, 1.8, 6.4, 3.5, 0.5, 0.72)
	eaves(7.4, 6.4, 3.5, 0.5)
	b(7.6, 0.4, 0.4, 0, 5.4, 0.5, C.tile, M.Slate)
	b(0.6, 0.8, 0.6, 2.6, 2.4, -2.5, EMBER, M.Neon)
	b(0.7, 0.15, 0.7, 2.6, 2.85, -2.5, C.lacquer)
	pine(-3.0, -2.8, 2.6)
	out.samurai.House = list

	list = {}
	b(8, 1, 6.5, 0, 0.5, 1.5, C.stoneGrey, M.Cobblestone)
	b(7.4, 4.2, 6, 0, 3.1, 1.5, C.whiteWall, M.Plaster)
	b(7.5, 1.3, 6.1, 0, 1.65, 1.5, C.lacquer)
	b(1.8, 2.6, 0.2, 0, 2.3, -1.55, C.lacquer)
	b(0.8, 0.6, 0.1, 2.2, 4.0, -1.52, C.lacquer)
	gable(9, 2.2, 7.6, 5.2, 1.5, 0.72)
	eaves(9, 7.6, 5.2, 1.5)
	b(9.2, 0.45, 0.45, 0, 7.5, 1.5, C.tile, M.Slate)
	for _, at in
		{
			{ -3.6, -3.3, 0 },
			{ -2.6, -3.3, 0 },
			{ -1.6, -3.3, 0 },
			{ -3.1, -3.3, 0.8 },
			{ -2.1, -3.3, 0.8 },
			{ -2.6, -3.3, 1.6 },
		}
	do
		b(1.0, 0.85, 0.85, at[1], 0.45 + at[3], at[2], C.straw, M.Fabric, { shape = CYL, rot = FACE })
	end
	lanternStone(3.6, -3.6)
	out.samurai.Storehouse = list

	list = {}
	b(12, 1.2, 8, 0, 0.6, 3, C.stoneGrey, M.Cobblestone)
	b(12.6, 0.3, 8.6, 0, 1.35, 3, C.cedar, M.WoodPlanks)
	b(11, 3.6, 7, 0, 3.3, 3.4, C.whiteWall, M.Plaster)
	for _, x in { -5.5, -2, 2, 5.5 } do
		b(0.4, 3.6, 0.4, x, 3.3, -0.2, C.cedarDark, M.Wood)
	end
	b(10.6, 2.6, 0.1, 0, 2.9, -0.12, C.paper)
	gable(14, 3.2, 10, 5.1, 3, 0.72)
	eaves(14, 10, 5.1, 3)
	b(14.2, 0.6, 0.6, 0, 8.4, 3, C.tile, M.Slate)
	for _, sx in { -1, 1 } do
		b(0.4, 0.9, 0.6, sx * 6.8, 8.9, 3, GOLD, M.Metal)
	end
	-- the torii
	for _, x in { -2.8, 2.8 } do
		post(5.4, 0.6, x, 0, -6, C.vermilion, M.SmoothPlastic)
	end
	b(6.6, 0.4, 0.4, 0, 4.4, -6, C.vermilion)
	b(7.2, 0.5, 0.7, 0, 5.55, -6, C.lacquer)
	for _, sx in { -1, 1 } do
		b(1.2, 0.5, 0.7, sx * 4.0, 5.75, -6, C.lacquer, nil, { rot = A(0, 0, -sx * 0.25) })
	end
	b(0.4, 1.0, 0.3, 0, 5.0, -6, C.lacquer)
	nobori(-7.2, -6, 7)
	nobori(6.0, -6, 7)
	out.samurai.Barracks = list

	list = {}
	b(12, 3, 5, 0, 1.5, 3.5, C.cedar, M.WoodPlanks)
	for _, x in { -4.5, -1.5, 1.5, 4.5 } do
		b(2.2, 2.2, 0.1, x, 1.3, 0.98, C.lacquer)
		b(0.5, 0.6, 1.1, x, 2.0, 0.6, C.lacquer, nil, { rot = A(0.3, 0, 0) })
	end
	gable(13, 2, 6.6, 3, 3.5, 0.72)
	eaves(13, 6.6, 3, 3.5)
	b(13.2, 0.4, 0.4, 0, 5.1, 3.5, C.tile, M.Slate)
	local bamboo = rgb(170, 168, 92)
	for _, y in { 0.5, 1.1 } do
		b(14, 0.2, 0.2, 0, y, -6, bamboo, M.Wood)
	end
	for k = 0, 6 do
		b(0.25, 1.5, 0.25, -6.6 + k * 2.2, 0.75, -6, bamboo, M.Wood)
	end
	for _, at in { { -4, -2.6 }, { -2.8, -3.0 } } do
		b(1.2, 0.9, 0.9, at[1], 0.45, at[2], C.straw, M.Fabric, { shape = CYL })
	end
	b(3, 0.8, 1.0, 3.6, 0.4, -2.8, C.cedarDark, M.Wood)
	b(2.6, 0.2, 0.7, 3.6, 0.82, -2.8, WATER, M.Glass)
	nobori(6.6, -4.2, 6)
	out.samurai.Stable = list

	list = {}
	b(7, 3.2, 6, -1, 1.6, 1.8, C.cedar, M.WoodPlanks)
	b(2.6, 2.2, 0.1, -1, 1.2, -1.22, C.lacquer)
	gable(8.4, 2, 7.4, 3.2, 1.8, 0.72, -1)
	eaves(8.4, 7.4, 3.2, 1.8, -1)
	b(1.0, 3.6, 1.0, 1.4, 4.4, 3.0, C.stoneGrey, M.Rock)
	b(0.12, 0.8, 0.8, 1.4, 6.26, 3.0, kit.SOOT, nil, { smoke = true })
	b(2.4, 1.2, 2.0, 3.2, 0.6, -2.4, C.stoneGrey, M.Rock) -- hearth
	b(1.4, 0.4, 1.0, 3.2, 1.35, -2.4, EMBER, M.Neon)
	b(1.0, 0.8, 0.6, 0.8, 0.4, -3.0, C.lacquer, M.Metal)
	b(2.4, 0.6, 0.9, -3.2, 0.3, -2.6, C.cedarDark, M.Wood)
	b(2.0, 0.15, 0.6, -3.2, 0.62, -2.6, WATER, M.Glass)
	b(2.2, 1.6, 0.2, -1, 1.4, -4.4, C.lacquer) -- a rack of blades
	for k = 0, 2 do
		b(1.8, 0.08, 0.12, -1, 1.0 + k * 0.4, -4.55, kit.BLADE, M.Metal)
	end
	out.samurai.Forge = list

	list = {}
	b(6.4, 2.4, 6.4, 0, 1.2, 0, C.stoneGrey, M.Cobblestone)
	b(5, 4.8, 5, 0, 4.8, 0, C.whiteWall, M.Plaster)
	for _, c in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } } do
		b(0.4, 4.8, 0.4, c[1] * 2.45, 4.8, c[2] * 2.45, C.cedarDark, M.Wood)
	end
	b(0.3, 1.2, 0.1, -1, 5.2, -2.52, C.lacquer)
	b(0.3, 1.2, 0.1, 1, 5.2, -2.52, C.lacquer)
	gable(6.8, 1.2, 6.8, 7.2, 0, 0.72)
	eaves(6.8, 6.8, 7.2, 0)
	b(4, 2.2, 4, 0, 9.2, 0, C.cedar, M.WoodPlanks)
	b(3.2, 1.2, 0.1, 0, 9.4, -2.02, C.lacquer)
	b(1.0, 1.1, 1.0, 0, 9.3, 0, C.brass, M.Metal, { shape = BALL }) -- the alarm bell
	gable(6, 1.8, 6, 10.3, 0, 0.72)
	eaves(6, 6, 10.3, 0)
	b(6.2, 0.4, 0.4, 0, 12.2, 0, C.tile, M.Slate)
	out.samurai.Tower = list

	list = {}
	b(3.8, 1, 1.2, 0, 0.5, 0, C.stoneGrey, M.Cobblestone)
	b(3.6, 2.8, 0.8, 0, 2.4, 0, C.whiteWall, M.Plaster)
	b(3.62, 0.7, 0.82, 0, 1.35, 0, C.lacquer)
	t(4, 0.7, 0.7, 0, 4.15, -0.35, 0.72, M.Slate, { wedge = true, roof = true })
	t(4, 0.7, 0.7, 0, 4.15, 0.35, 0.72, M.Slate, { wedge = true, roof = true, rot = A(0, math.pi, 0) })
	out.samurai.Palisade = list

	-- VIKINGS: plank longhouses on stone footings with shingled roofs in the side colour,
	-- snow along the ridges and dragon heads at the gable ends, round shields hung on the
	-- walls, braziers, snowy pines, a wooden watchtower with a fire and a longship on the fjord.
	local function snowcap(width, height, depth, y, z, x)
		local half = depth / 2
		local hs, ds = height * 0.5, half * 0.5
		b(width + 0.1, hs, ds, x or 0, y + height - hs / 2 + 0.12, z - ds / 2, C.snow, M.Snow, { wedge = true })
		b(width + 0.1, hs, ds, x or 0, y + height - hs / 2 + 0.12, z + ds / 2, C.snow, M.Snow, {
			wedge = true,
			rot = A(0, math.pi, 0),
		})
	end
	local function dragonEnds(width, ridgeY, z, x)
		for _, sx in { -1, 1 } do
			local ex = (x or 0) + sx * width / 2
			b(0.35, 1.8, 0.4, ex, ridgeY + 0.7, z, C.longWoodDark, M.Wood, { rot = A(0, 0, -sx * 0.35) })
			b(1.1, 0.55, 0.45, ex + sx * 0.6, ridgeY + 1.5, z, C.longWoodDark, M.Wood)
			b(0.6, 0.2, 0.4, ex + sx * 0.95, ridgeY + 1.15, z, C.longWoodDark, M.Wood, { rot = A(0, 0, sx * 0.3) })
			b(0.16, 0.16, 0.5, ex + sx * 0.75, ridgeY + 1.65, z, GOLD, M.Metal)
		end
	end
	-- a longhouse: footing, plank walls with dark posts, shingle roof, snow, ridge, dragons
	local function longhouse(w, d, h, roofH, x, z)
		b(w + 0.6, 0.6, d + 0.6, x, 0.3, z, C.runeStone, M.Rock)
		b(w, h, d, x, 0.6 + h / 2, z, C.longWood, M.WoodPlanks)
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				b(0.5, h, 0.5, x + sx * w / 2, 0.6 + h / 2, z + sz * d / 2, C.longWoodDark, M.Wood)
			end
		end
		local n = math.max(2, math.floor(w / 2.6))
		for i = 1, n - 1 do
			b(0.25, h, 0.12, x - w / 2 + w * i / n, 0.6 + h / 2, z - d / 2 - 0.06, C.longWoodDark, M.Wood)
		end
		b(w + 0.1, 0.3, d + 0.1, x, 0.6 + h - 0.15, z, C.longWoodDark, M.Wood)
		gable(w + 1.2, roofH, d + 1.6, 0.6 + h, z, 0.72, x, M.WoodPlanks)
		snowcap(w + 1.2, roofH, d + 1.6, 0.6 + h, z, x)
		b(w + 1.4, 0.4, 0.4, x, 0.6 + h + roofH + 0.15, z, C.longWoodDark, M.Wood)
		dragonEnds(w + 1.2, 0.6 + h + roofH, z, x)
	end
	local function hungShield(x, y, z, tint)
		t(0.15, 1.2, 1.2, x, y, z, tint or 1.0, M.Wood, { shape = CYL, rot = FACE })
		b(0.12, 1.3, 1.3, x, y, z + 0.05, C.longWoodDark, M.Wood, { shape = CYL, rot = FACE })
		b(0.32, 0.32, 0.32, x, y, z - 0.12, GOLD, M.Metal, { shape = BALL })
	end
	local function brazier(x, z, h)
		post(h, 0.35, x, 0, z, C.iron, M.Metal)
		disc(0.4, 1.2, x, h + 0.15, z, C.iron, M.Metal)
		b(0.75, 0.8, 0.75, x, h + 0.7, z, EMBER, M.Neon)
	end
	local function snowPine(x, z, h)
		b(0.5, h, 0.5, x, h / 2, z, C.longWoodDark, M.Wood)
		for i, s in { 3.2, 2.4, 1.5 } do
			local y = h * 0.45 + i * 1.0
			b(s, 0.9, s, x, y, z, C.pine, M.Grass, { rot = A(0, i * 0.5, 0) })
			b(s * 0.75, 0.25, s * 0.75, x, y + 0.55, z, C.snow, M.Snow, { rot = A(0, i * 0.5, 0) })
		end
	end
	local function woodpile(x, z, rows)
		for r = 0, (rows or 3) - 1 do
			for k = 0, 2 - r % 2 do
				b(1.8, 0.45, 0.45, x, 0.25 + r * 0.42, z - 0.5 + k * 0.48 + (r % 2) * 0.24, C.longWood, M.Wood, {
					shape = CYL,
				})
			end
		end
	end
	local function barrel(x, z)
		post(1.2, 1.0, x, 0, z, C.longWood, M.WoodPlanks)
		disc(0.12, 1.06, x, 0.3, z, C.iron, M.Metal)
		disc(0.12, 1.06, x, 0.9, z, C.iron, M.Metal)
	end
	local function stake(x, z, h)
		post(h, 0.62, x, 0, z, C.longWood, M.Wood)
		b(0.44, 0.44, 0.44, x, h + 0.05, z, C.longWood, M.Wood, { rot = A(0, math.rad(45), math.rad(45)) })
	end
	out.vikings = {}

	list = {}
	longhouse(15, 8, 4.8, 4.6, 0, 3)
	b(2.2, 3.0, 0.3, 0, 2.1, -1.1, C.longWoodDark, M.Wood) -- the doors
	for _, sx in { -1, 1 } do
		b(0.45, 3.8, 0.45, sx * 1.4, 2.5, -1.25, C.longWoodDark, M.Wood)
		b(0.5, 0.5, 0.5, sx * 1.4, 4.5, -1.25, GOLD, M.Metal, { shape = BALL })
	end
	b(3.3, 0.4, 0.45, 0, 4.3, -1.25, C.longWoodDark, M.Wood)
	for _, x in { -6, -4.6, -3.2, 3.2, 4.6, 6 } do
		hungShield(x, 2.9, -1.2, if x < 0 then 1.0 else 0.82)
	end
	-- the great banner with the owner's emblem
	b(0.35, 9.4, 0.35, -8.4, 4.7, -4.8, C.longWoodDark, M.Wood)
	b(2.8, 0.25, 0.25, -8.4, 9.0, -4.8, C.longWoodDark, M.Wood)
	t(2.4, 3.4, 0.1, -8.4, 7.1, -4.86, 1.1, M.Fabric, { emblem = true })
	b(0.5, 0.5, 0.5, -8.4, 9.6, -4.8, GOLD, M.Metal, { shape = BALL })
	brazier(-2.8, -4.2, 1.6)
	brazier(2.8, -4.2, 1.6)
	b(1.0, 2.4, 0.5, 7.6, 1.2, -4.2, C.runeStone, M.Rock) -- a rune stone
	b(0.12, 1.8, 0.1, 7.6, 1.3, -4.47, GOLD, M.Metal, { rot = A(0, 0, 0.3) })
	woodpile(5.2, -3.6, 3)
	snowPine(8.6, 8.4, 6)
	snowPine(-9.0, 8.0, 7)
	flag(8.8, -1.0, 7)
	out.vikings.TownHall = list

	list = {}
	longhouse(6, 4.4, 2.4, 2.6, 0, 0.8)
	b(1.2, 1.8, 0.2, 0, 1.5, -1.5, C.longWoodDark, M.Wood)
	hungShield(1.9, 2.0, -1.55)
	woodpile(-2.6, -2.8, 2)
	brazier(2.8, -2.8, 1.0)
	out.vikings.House = list

	list = {}
	for _, x in { -2.4, 2.4 } do -- a raised storehouse on posts (stabbur)
		for _, z in { -0.8, 2.8 } do
			b(0.9, 0.4, 0.9, x, 0.2, z, C.runeStone, M.Rock)
			b(0.6, 1.4, 0.6, x, 1.0, z, C.longWoodDark, M.Wood)
		end
	end
	b(6.4, 0.4, 5, 0, 1.9, 1, C.longWood, M.WoodPlanks)
	b(5.6, 3.0, 4.4, 0, 3.6, 1, C.longWood, M.WoodPlanks)
	b(1.2, 2.2, 0.2, 0, 3.2, -1.25, C.longWoodDark, M.Wood)
	b(1.4, 0.3, 2.0, 0, 1.2, -2.2, C.longWoodDark, M.Wood, { rot = A(-0.5, 0, 0) }) -- steps
	gable(7, 2.2, 6, 5.1, 1, 0.72, 0, M.WoodPlanks)
	snowcap(7, 2.2, 6, 5.1, 1)
	b(7.2, 0.4, 0.4, 0, 7.45, 1, C.longWoodDark, M.Wood)
	dragonEnds(7, 7.3, 1)
	barrel(-4.2, -2.8)
	barrel(-3.1, -3.6)
	barrel(4.4, -1.0)
	for _, at in { { 2.4, -3.6 }, { 3.4, -3.3 }, { 2.9, -4.4 } } do
		b(0.9, 0.8, 0.7, at[1], 0.4, at[2], C.hide, M.Fabric)
	end
	woodpile(-4.4, 3.4, 3)
	out.vikings.Storehouse = list

	list = {}
	longhouse(11, 6, 3.4, 3.6, 0, 3.8)
	b(1.8, 2.6, 0.3, 0, 1.9, 0.7, C.longWoodDark, M.Wood)
	for _, x in { -4, -2.4, 2.4, 4 } do
		hungShield(x, 2.4, 0.68, if x < 0 then 1.0 else 0.82)
	end
	-- the training yard: a weapon rack, a straw man, a target
	for _, x in { -6.4, -3.6 } do
		b(0.3, 2.2, 0.3, x, 1.1, -4.5, C.longWoodDark, M.Wood)
	end
	b(3.2, 0.25, 0.3, -5, 1.9, -4.5, C.longWoodDark, M.Wood)
	for k = 0, 3 do
		local x = -6.0 + k * 0.75
		b(0.12, 2.4, 0.12, x, 1.2, -4.25, C.longWood, M.Wood, { rot = A(0.25, 0, 0) })
		b(0.1, if k % 2 == 0 then 0.6 else 0.3, 0.45, x, 2.35, -4.05, kit.BLADE, M.Metal)
	end
	b(0.3, 2.6, 0.3, 0.6, 1.3, -5.2, C.longWoodDark, M.Wood)
	b(1.8, 0.25, 0.25, 0.6, 2.0, -5.2, C.longWoodDark, M.Wood)
	b(0.9, 1.2, 0.7, 0.6, 1.9, -5.2, C.hide, M.Fabric)
	b(0.7, 0.7, 0.7, 0.6, 2.85, -5.2, C.hide, M.Fabric, { shape = BALL })
	b(0.3, 2.2, 2.2, 5.2, 1.4, -4.8, C.hide, M.Fabric, { shape = CYL, rot = FACE })
	t(0.32, 1.4, 1.4, 5.2, 1.4, -4.86, 1.1, M.Fabric, { shape = CYL, rot = FACE })
	b(0.34, 0.6, 0.6, 5.2, 1.4, -4.9, C.snow, M.Fabric, { shape = CYL, rot = FACE })
	brazier(-1.8, -2.2, 1.4)
	brazier(1.8, -2.2, 1.4)
	flag(7.2, -2.0, 7)
	out.vikings.Barracks = list

	list = {}
	b(12, 3, 4.6, 0, 1.5, 4.6, C.longWood, M.WoodPlanks) -- the stable shed
	for _, x in { -4.5, -1.5, 1.5, 4.5 } do
		b(2.2, 2.2, 0.1, x, 1.3, 2.28, C.longWoodDark)
	end
	gable(13, 2, 6.4, 3, 4.6, 0.72, 0, M.WoodPlanks)
	snowcap(13, 2, 6.4, 3, 4.6)
	b(13.2, 0.4, 0.4, 0, 5.15, 4.6, C.longWoodDark, M.Wood)
	dragonEnds(13, 5.0, 4.6)
	for _, at in { { -6.4, 1.4 }, { 6.6, 1.2 } } do
		b(1.2, 0.9, 0.9, at[1], 0.45, at[2], C.straw, M.Fabric, { shape = CYL })
	end
	-- the fjord inlet and a longship drawn up in it
	b(15, 0.12, 4.0, 0, 0.06, -4.6, WATER, M.Glass)
	b(9, 1.1, 2.6, 0, 0.9, -4.6, C.longWoodDark, M.WoodPlanks)
	t(9.2, 0.35, 2.7, 0, 1.5, -4.6, 0.85, M.WoodPlanks)
	for _, sx in { -1, 1 } do
		b(1.8, 0.9, 1.8, sx * 5.1, 1.25, -4.6, C.longWoodDark, M.WoodPlanks, { rot = A(0, 0, -sx * 0.35) })
		b(0.4, 2.4, 0.5, sx * 6.0, 2.5, -4.6, C.longWoodDark, M.Wood, { rot = A(0, 0, -sx * 0.4) })
	end
	b(1.1, 0.5, 0.45, 6.9, 3.6, -4.6, C.longWoodDark, M.Wood) -- the dragon prow
	b(0.18, 0.18, 0.5, 6.9, 3.8, -4.6, GOLD, M.Metal)
	b(0.6, 0.6, 0.5, -6.6, 3.6, -4.6, C.longWoodDark, M.Wood, { rot = A(0, 0, 0.8) }) -- the stern curl
	for _, x in { -3.4, -1.7, 0, 1.7, 3.4 } do
		for _, sz in { -1, 1 } do
			t(0.9, 0.9, 0.14, x, 1.6, -4.6 + sz * 1.42, 1.0, M.Wood, { shape = CYL, rot = FACE })
			b(0.26, 0.26, 0.26, x, 1.6, -4.6 + sz * 1.52, GOLD, M.Metal, { shape = BALL })
		end
	end
	b(0.3, 5.6, 0.3, 0, 4.2, -4.6, C.longWoodDark, M.Wood) -- mast, yard, striped sail
	b(0.25, 0.25, 4.6, 0, 6.7, -4.6, C.longWoodDark, M.Wood)
	t(0.1, 3.2, 4.2, 0.2, 5.0, -4.6, 1.0, M.Fabric)
	for _, z in { -5.8, -4.6, -3.4 } do
		b(0.12, 3.2, 0.6, 0.22, 5.0, z, C.linen, M.Fabric)
	end
	snowPine(-7.2, 7.4, 5)
	out.vikings.Stable = list

	list = {}
	b(7, 3.2, 5.6, -1, 1.6, 2.2, C.longWood, M.WoodPlanks)
	b(2.6, 2.2, 0.1, -1, 1.2, -0.62, C.longWoodDark)
	gable(8.4, 2.2, 7.2, 3.2, 2.2, 0.72, -1, M.WoodPlanks)
	snowcap(8.4, 2.2, 7.2, 3.2, 2.2, -1)
	b(1.2, 4.0, 1.2, 2.0, 4.4, 3.4, C.runeStone, M.Rock) -- the chimney
	b(0.12, 0.9, 0.9, 2.0, 6.45, 3.4, kit.SOOT, nil, { smoke = true })
	b(2.4, 1.2, 2.0, 3.2, 0.6, -2.4, C.runeStone, M.Rock) -- hearth
	b(1.4, 0.4, 1.0, 3.2, 1.35, -2.4, EMBER, M.Neon)
	b(0.9, 0.7, 0.9, 0.6, 0.35, -2.6, C.longWoodDark, M.Wood, { shape = CYL, rot = UP }) -- anvil on a stump
	b(1.1, 0.4, 0.5, 0.6, 0.9, -2.6, C.iron, M.Metal)
	barrel(-1.4, -2.8)
	b(0.9, 0.12, 0.9, -1.4, 1.22, -2.8, WATER, M.Glass)
	b(0.3, 1.4, 1.4, -3.6, 1.0, -2.6, C.runeStone, M.Rock, { shape = CYL }) -- grindstone
	b(2.2, 1.6, 0.2, -1, 1.6, -4.6, C.longWoodDark, M.Wood) -- a rack of axes
	for k = 0, 2 do
		local x = -1.7 + k * 0.7
		b(0.1, 1.2, 0.1, x, 1.5, -4.75, C.longWood, M.Wood)
		b(0.08, 0.4, 0.4, x, 1.95, -4.9, kit.BLADE, M.Metal)
	end
	out.vikings.Forge = list

	list = {}
	for _, cx in { -2.2, 2.2 } do -- a timber watchtower with a fire on top
		for _, cz in { -2.2, 2.2 } do
			b(0.5, 12, 0.5, cx, 6, cz, C.longWoodDark, M.Wood)
		end
	end
	for _, y in { 2.6, 5.6 } do
		for _, sz in { -1, 1 } do
			b(4.9, 0.25, 0.25, 0, y, sz * 2.2, C.longWood, M.Wood, { rot = A(0, 0, sz * 0.55) })
		end
	end
	b(5.8, 0.5, 5.8, 0, 8.25, 0, C.longWood, M.WoodPlanks)
	for _, sz in { -1, 1 } do
		b(5.8, 1.0, 0.2, 0, 9.0, sz * 2.8, C.longWood, M.WoodPlanks)
		b(0.2, 1.0, 5.8, sz * 2.8, 9.0, 0, C.longWood, M.WoodPlanks)
	end
	hungShield(-1.3, 9.1, -2.95)
	hungShield(1.3, 9.1, -2.95, 0.82)
	disc(0.5, 1.6, 0, 8.75, 0, C.iron, M.Metal)
	b(1.1, 1.2, 1.1, 0, 9.5, 0, EMBER, M.Neon)
	gable(6.4, 2.0, 6.4, 12, 0, 0.72, 0, M.WoodPlanks)
	snowcap(6.4, 2.0, 6.4, 12, 0)
	b(6.6, 0.4, 0.4, 0, 14.15, 0, C.longWoodDark, M.Wood)
	dragonEnds(6.4, 14.0, 0)
	for _, sx in { -1, 1 } do -- the ladder
		b(0.18, 8.2, 0.18, sx * 0.5, 4.1, -2.75, C.longWood, M.Wood)
	end
	for k = 1, 7 do
		b(1.1, 0.14, 0.14, 0, k * 1.05, -2.75, C.longWood, M.Wood)
	end
	out.vikings.Tower = list

	list = {}
	b(4.2, 0.5, 1.4, 0, 0.25, 0, C.runeStone, M.Rock)
	for i, x in { -1.5, -0.5, 0.5, 1.5 } do
		stake(x, 0, 3.8 + (i % 2) * 0.4)
	end
	b(4.2, 0.35, 0.3, 0, 2.6, -0.4, C.longWoodDark, M.Wood)
	b(4.2, 0.35, 0.3, 0, 1.2, -0.4, C.longWoodDark, M.Wood)
	b(3.0, 0.2, 0.6, 0, 4.0, 0, C.snow, M.Snow)
	out.vikings.Palisade = list

	return out
end

return FactionModels
