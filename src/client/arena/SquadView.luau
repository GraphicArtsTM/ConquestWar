--!nonstrict
-- Draws every squad as a group of figures (5 swordsmen or archers, 3 lancers, one ram).
-- The server fights squad against squad; this view stages the battle:
--   * on the march and at rest the figures keep formation;
--   * when two squads clash, the melee figures break ranks: every swordsman picks a foe
--     and duels it, lancers charge through the enemy, wheel around and charge again,
--     archers loose their own arrows at their own targets; each figure strikes on its own
--     rhythm; a figure that is hit staggers;
--   * lost health topples figures where they stand (they fall back, lie, sink);
--   * when the fight is over the survivors run back to their places in the formation.
-- Figures are rigged: limbs swing about joints (legs, sword arm, shield, bow string,
-- lance, horse legs, the ram's log). Parts are pooled, anchored and moved with BulkMoveTo.
-- Sparks, dust and arrows go through hooks that Fx installs.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local Armies = require(Shared:WaitForChild("Armies"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))

local MatchStore = require(script.Parent.MatchStore)
local GroundHeight = require(script.Parent.GroundHeight)
local FactionModels = require(script.Parent.FactionModels)

local SquadView = {}

-- Hooks set by Fx: positions of other things, arrows, sparks, dust, healing.
SquadView.onHeal = nil :: ((Vector3) -> ())?

-- Set by Fx (which knows every view): world position of any entity id, and effects.
SquadView.positionOf = nil :: ((number) -> Vector3?)?
SquadView.onArrow = nil :: ((Vector3, Vector3, string?) -> ())? -- the shooter's set (stage 8m)
SquadView.onSpark = nil :: ((Vector3) -> ())?
SquadView.onDust = nil :: ((Vector3, number) -> ())?
SquadView.onFall = nil :: ((Vector3) -> ())? -- stage 8z: a figure falls (a short cry)

local HIDDEN = CFrame.new(0, -500, 0)
local SKIN = Color3.fromRGB(232, 196, 156)
local DARK = Color3.fromRGB(60, 58, 64)
local WOOD = Color3.fromRGB(116, 82, 52)
local MOUNT = Color3.fromRGB(126, 92, 62)
local METAL = Color3.fromRGB(170, 172, 178)

local LUNGE_TIME = 0.3 -- the ram's log swing
local SPAWN_TIME = 0.5

-- Battle choreography (client only: the server fights squad against squad).
local MELEE_ENGAGE = 16 -- squad centres closer than this: melee figures break ranks
-- Level of detail: far from the camera a squad draws fewer figures (hysteresis in studs).
local LOD_FAR_ON = 190
local LOD_FAR_OFF = 165
local LOD_FIGURES = 2 -- figures kept by a far squad (the rest are hidden, not fallen)
local LEASH = 15 -- a figure never strays further than this from its squad centre
local FIGHT_MEMORY = 2.2 -- seconds a squad keeps fighting after its last attack event
local CHEER_TIME = 1.6 -- stage 8p: a won fight is cheered this long
local RUN = { Guard = 14, Ranger = 14, Rider = 22, Ram = 10 }
local DUEL = { Guard = 2.8, Rider = 3.8 } -- how close a melee figure stands to its foe
local SWING_TIME = { Guard = 0.55, Rider = 0.5, Ranger = 1.0, Ram = 0.6 }
local SWING_PERIOD = { Guard = 1.05, Rider = 1.5, Ranger = 1.6, Ram = 1.2 }
local IMPACT = { Guard = 0.56, Rider = 0.45, Ranger = 0.6, Ram = 0.5 } -- share of the swing
local DEATH_FALL, DEATH_LIE, DEATH_SINK = 0.45, 1.3, 0.8

-- Formation offsets in squad space; the squad faces -Z.

local FORMATION = {
	[1] = { Vector3.new(0, 0, 0) },
	[5] = {
		Vector3.new(-2.4, 0, -1.0),
		Vector3.new(0, 0, -1.6),
		Vector3.new(2.4, 0, -1.0),
		Vector3.new(-1.2, 0, 1.4),
		Vector3.new(1.2, 0, 1.4),
	},
	[3] = {
		Vector3.new(0, 0, -1.2),
		Vector3.new(-2.7, 0, 0.6),
		Vector3.new(2.7, 0, 0.6),
	},
}
-- Figures are drawn 55% larger than their designs below (readable on a phone from the RTS
-- camera); the ranks open up to match.
local FIGURE_SCALE = 1.55
local FORMATION_SPACING = 1.45
for _, slots in FORMATION do
	for k, v in slots do
		slots[k] = v * FORMATION_SPACING
	end
end

type PartSpec = {
	size: Vector3,
	offset: CFrame,
	color: Color3?,
	tint: number?,
	shape: Enum.PartType?,
	material: Enum.Material?,
	role: string?, -- animated limb: legL/legR, h1..h4 (horse legs), weapon, shield, bow, draw, nock, lance, log
	joint: Vector3?, -- pivot of the limb in figure space
	acc: string?, -- stage 8i: a part of a faction set's look (helm, shield, cape): only when worn
	accent: boolean?, -- stage 8i: in the set's accent colour (crests, plumes, horns, crowns)
}

local LEATHER = Color3.fromRGB(92, 64, 40)
local STEEL = Color3.fromRGB(196, 200, 208)
local HORSE_DARK = Color3.fromRGB(70, 50, 34)
local STRING = Color3.fromRGB(235, 230, 210)

local function spec(size: Vector3, offset: CFrame, extra: { [string]: any }?): PartSpec
	local out: any = { size = size, offset = offset }
	if extra then
		for k, v in extra do
			out[k] = v
		end
	end
	return out
end

-- Figures face -Z, +X is their right hand. Height about 4 studs (riders 5) as designed;
-- drawn with longer legs and FIGURE_SCALE larger (see below the table).
-- tint: nil = fixed colour; a number = side colour darkened/lightened by that factor.
local DESIGNS: { [string]: { PartSpec } } = {
	-- Swordsman: kite shield on the left arm, sword in the right hand, crested helmet.
	Guard = {
		spec(
			Vector3.new(0.45, 1.0, 0.5),
			CFrame.new(-0.3, 0.5, 0),
			{ color = DARK, role = "legL", joint = Vector3.new(-0.3, 1.0, 0) }
		),
		spec(
			Vector3.new(0.45, 1.0, 0.5),
			CFrame.new(0.3, 0.5, 0),
			{ color = DARK, role = "legR", joint = Vector3.new(0.3, 1.0, 0) }
		),
		spec(Vector3.new(1.3, 1.5, 0.8), CFrame.new(0, 1.75, 0), { tint = 0.7, material = Enum.Material.Metal }),
		spec(Vector3.new(1.0, 1.15, 0.1), CFrame.new(0, 1.6, -0.43), { tint = 1.15 }), -- tabard
		spec(Vector3.new(1.36, 0.22, 0.86), CFrame.new(0, 1.12, 0), { color = LEATHER }),
		spec(Vector3.new(0.9, 0.9, 0.9), CFrame.new(0, 2.95, 0), { color = SKIN, shape = Enum.PartType.Ball }),
		spec(Vector3.new(1.0, 0.5, 1.0), CFrame.new(0, 3.3, 0), { color = METAL, material = Enum.Material.Metal }),
		spec(Vector3.new(0.16, 0.38, 0.85), CFrame.new(0, 3.68, 0.05), { tint = 1.25, acc = "crest" }), -- crest
		spec(Vector3.new(1.7, 0.36, 0.95), CFrame.new(0, 2.42, 0), { tint = 1.1 }), -- pauldrons: the side seen from above
		spec(
			Vector3.new(0.38, 1.2, 0.4),
			CFrame.new(0.84, 2.05, 0),
			{ tint = 0.7, role = "weapon", joint = Vector3.new(0.84, 2.6, 0) }
		),
		spec(
			Vector3.new(0.16, 1.7, 0.3),
			CFrame.new(0.84, 0.75, -0.05),
			{ color = STEEL, material = Enum.Material.Metal, role = "weapon", joint = Vector3.new(0.84, 2.6, 0) }
		), -- sword: continues the arm, so a raised arm lifts the blade overhead
		spec(
			Vector3.new(1.45, 2.0, 0.25),
			CFrame.new(-0.78, 1.85, -0.6),
			{ tint = 1.05, role = "shield", joint = Vector3.new(-0.78, 2.6, 0), acc = "kite" }
		),
		spec(
			Vector3.new(0.45, 0.45, 0.2),
			CFrame.new(-0.78, 1.95, -0.76),
			{ color = METAL, material = Enum.Material.Metal, role = "shield", joint = Vector3.new(-0.78, 2.6, 0) }
		),
	},
	-- Archer: hood, quiver on the back, a recurved bow (two limbs and a string).
	Ranger = {
		spec(
			Vector3.new(0.42, 1.0, 0.45),
			CFrame.new(-0.28, 0.5, 0),
			{ color = LEATHER, role = "legL", joint = Vector3.new(-0.28, 1.0, 0) }
		),
		spec(
			Vector3.new(0.42, 1.0, 0.45),
			CFrame.new(0.28, 0.5, 0),
			{ color = LEATHER, role = "legR", joint = Vector3.new(0.28, 1.0, 0) }
		),
		spec(Vector3.new(1.1, 1.5, 0.7), CFrame.new(0, 1.75, 0), { tint = 0.9 }),
		spec(Vector3.new(1.14, 0.2, 0.74), CFrame.new(0, 1.12, 0), { color = LEATHER }),
		spec(Vector3.new(0.85, 0.85, 0.85), CFrame.new(0, 2.9, 0), { color = SKIN, shape = Enum.PartType.Ball }),
		spec(Vector3.new(0.98, 0.72, 0.98), CFrame.new(0, 3.18, 0.08), { tint = 0.65 }), -- hood
		spec(Vector3.new(1.4, 0.3, 0.9), CFrame.new(0, 2.42, 0), { tint = 1.1 }), -- cape collar
		spec(
			Vector3.new(0.42, 1.3, 0.42),
			CFrame.new(0.3, 2.2, 0.5) * CFrame.Angles(0.25, 0, -0.2),
			{ color = LEATHER }
		),
		spec(
			Vector3.new(0.34, 1.0, 0.36),
			CFrame.new(-0.62, 2.35, -0.45) * CFrame.Angles(1.35, 0, 0),
			{ tint = 0.9, role = "bow", joint = Vector3.new(-0.62, 2.55, 0) }
		), -- bow arm, held out
		spec(
			Vector3.new(0.14, 1.55, 0.2),
			CFrame.new(-0.62, 3.0, -1.05) * CFrame.Angles(0.32, 0, 0),
			{ color = WOOD, material = Enum.Material.Wood, role = "bow", joint = Vector3.new(-0.62, 2.55, 0) }
		),
		spec(
			Vector3.new(0.14, 1.55, 0.2),
			CFrame.new(-0.62, 1.7, -1.05) * CFrame.Angles(-0.32, 0, 0),
			{ color = WOOD, material = Enum.Material.Wood, role = "bow", joint = Vector3.new(-0.62, 2.55, 0) }
		),
		spec(
			Vector3.new(0.05, 2.5, 0.05),
			CFrame.new(-0.62, 2.35, -0.75),
			{ color = STRING, role = "draw", joint = Vector3.new(0, 0, 0) }
		),
		spec(
			Vector3.new(0.34, 1.0, 0.36),
			CFrame.new(0.2, 2.35, -0.45) * CFrame.Angles(1.45, 0, 0.35),
			{ tint = 0.9, role = "draw", joint = Vector3.new(0, 0, 0) }
		), -- drawing arm
		spec(
			Vector3.new(0.08, 0.08, 1.7),
			CFrame.new(-0.55, 2.35, -1.3),
			{ color = STRING, role = "nock", joint = Vector3.new(0, 0, 0) }
		), -- the nocked arrow, seen only while drawing
	},
	-- Lancer on a caparisoned horse; the lance drops level for a charge.
	Rider = {
		spec(Vector3.new(1.4, 1.3, 3.2), CFrame.new(0, 2.2, 0), { color = MOUNT }),
		spec(Vector3.new(0.7, 1.6, 0.9), CFrame.new(0, 3.0, -1.6) * CFrame.Angles(-0.5, 0, 0), { color = MOUNT }),
		spec(Vector3.new(0.6, 0.65, 1.35), CFrame.new(0, 3.65, -2.25) * CFrame.Angles(0.35, 0, 0), { color = MOUNT }),
		spec(
			Vector3.new(0.34, 1.6, 0.4),
			CFrame.new(-0.45, 0.8, -1.2),
			{ color = HORSE_DARK, role = "h1", joint = Vector3.new(-0.45, 1.6, -1.2) }
		),
		spec(
			Vector3.new(0.34, 1.6, 0.4),
			CFrame.new(0.45, 0.8, -1.2),
			{ color = HORSE_DARK, role = "h2", joint = Vector3.new(0.45, 1.6, -1.2) }
		),
		spec(
			Vector3.new(0.34, 1.6, 0.4),
			CFrame.new(-0.45, 0.8, 1.2),
			{ color = HORSE_DARK, role = "h3", joint = Vector3.new(-0.45, 1.6, 1.2) }
		),
		spec(
			Vector3.new(0.34, 1.6, 0.4),
			CFrame.new(0.45, 0.8, 1.2),
			{ color = HORSE_DARK, role = "h4", joint = Vector3.new(0.45, 1.6, 1.2) }
		),
		spec(
			Vector3.new(0.25, 1.2, 0.25),
			CFrame.new(0, 2.15, 1.75) * CFrame.Angles(0.55, 0, 0),
			{ color = HORSE_DARK }
		),
		spec(Vector3.new(1.56, 0.95, 2.3), CFrame.new(0, 2.05, 0.15), { tint = 0.95 }), -- caparison
		spec(Vector3.new(1.0, 1.4, 0.75), CFrame.new(0, 3.55, 0.25), { tint = 0.75, material = Enum.Material.Metal }),
		spec(Vector3.new(0.8, 0.8, 0.8), CFrame.new(0, 4.6, 0.25), { color = SKIN, shape = Enum.PartType.Ball }),
		spec(
			Vector3.new(0.86, 0.48, 0.86),
			CFrame.new(0, 4.95, 0.25),
			{ color = METAL, material = Enum.Material.Metal }
		),
		spec(
			Vector3.new(0.2, 0.2, 5.2),
			CFrame.new(0.75, 3.7, -1.5),
			{ color = WOOD, material = Enum.Material.Wood, role = "lance", joint = Vector3.new(0.75, 3.6, 0.4) }
		),
		spec(
			Vector3.new(0.05, 0.5, 0.75),
			CFrame.new(0.75, 3.98, -3.45),
			{ tint = 1.25, role = "lance", joint = Vector3.new(0.75, 3.6, 0.4) }
		), -- pennant
	},
	Ram = {
		spec(Vector3.new(3.6, 1.2, 6.0), CFrame.new(0, 1.4, 0), { color = WOOD, material = Enum.Material.WoodPlanks }),
		spec(
			Vector3.new(1.6, 1.6, 0.6),
			CFrame.new(-2.0, 0.8, -1.8) * CFrame.Angles(0, math.rad(90), 0),
			{ color = DARK, shape = Enum.PartType.Cylinder }
		),
		spec(
			Vector3.new(1.6, 1.6, 0.6),
			CFrame.new(2.0, 0.8, -1.8) * CFrame.Angles(0, math.rad(90), 0),
			{ color = DARK, shape = Enum.PartType.Cylinder }
		),
		spec(
			Vector3.new(1.6, 1.6, 0.6),
			CFrame.new(-2.0, 0.8, 1.8) * CFrame.Angles(0, math.rad(90), 0),
			{ color = DARK, shape = Enum.PartType.Cylinder }
		),
		spec(
			Vector3.new(1.6, 1.6, 0.6),
			CFrame.new(2.0, 0.8, 1.8) * CFrame.Angles(0, math.rad(90), 0),
			{ color = DARK, shape = Enum.PartType.Cylinder }
		),
		spec(Vector3.new(7.4, 1.1, 1.1), CFrame.new(0, 2.6, -0.8) * CFrame.Angles(0, math.rad(90), 0), {
			color = Color3.fromRGB(140, 104, 66),
			shape = Enum.PartType.Cylinder,
			material = Enum.Material.Wood,
			role = "log",
			joint = Vector3.new(0, 0, 0),
		}),
		spec(
			Vector3.new(1.3, 1.3, 0.6),
			CFrame.new(0, 2.6, -4.5),
			{ color = METAL, material = Enum.Material.Metal, role = "log", joint = Vector3.new(0, 0, 0) }
		),
		spec(Vector3.new(4.2, 0.4, 5.4), CFrame.new(0, 4.2, 0.4), { tint = 0.8 }),
		spec(Vector3.new(0.3, 2.2, 0.3), CFrame.new(-1.7, 3.0, 2.6), { color = WOOD }),
		spec(Vector3.new(0.3, 2.2, 0.3), CFrame.new(1.7, 3.0, 2.6), { color = WOOD }),
		spec(Vector3.new(0.3, 2.2, 0.3), CFrame.new(-1.7, 3.0, -1.8), { color = WOOD }),
		spec(Vector3.new(0.3, 2.2, 0.3), CFrame.new(1.7, 3.0, -1.8), { color = WOOD }),
	},
}

-- Faction sets (stage 8i): headgear on top of a helmet whose top is at height `top`, centred
-- on depth `z`, `w` wide. Only the parts of the worn set's helm are used (see `acc`).
local SHIELD_JOINT = Vector3.new(-0.78, 2.6, 0)
local function headgear(list: { PartSpec }, top: number, z: number, w: number, kinds: { [string]: boolean })
	local function add(size: Vector3, offset: CFrame, extra: { [string]: any })
		table.insert(list, spec(size, offset, extra))
	end
	if kinds.plume then
		add(Vector3.new(0.24, 1.0, 0.5), CFrame.new(0, top + 0.42, z + 0.24) * CFrame.Angles(-0.45, 0, 0), {
			accent = true,
			acc = "plume",
			material = Enum.Material.Fabric,
		})
		add(Vector3.new(0.3, 0.2, 0.3), CFrame.new(0, top + 0.04, z), { accent = true, acc = "plume" })
	end
	if kinds.horns then
		for _, sx in { -1, 1 } do
			add(
				Vector3.new(0.2, 0.62, 0.2),
				CFrame.new(sx * (w / 2 + 0.06), top - 0.02, z) * CFrame.Angles(0, 0, -sx * 0.8),
				{ accent = true, acc = "horns" }
			)
			add(
				Vector3.new(0.13, 0.34, 0.13),
				CFrame.new(sx * (w / 2 + 0.34), top + 0.3, z) * CFrame.Angles(0, 0, -sx * 0.2),
				{ accent = true, acc = "horns" }
			)
		end
	end
	if kinds.crown then
		add(Vector3.new(w + 0.08, 0.2, w + 0.08), CFrame.new(0, top - 0.04, z), { accent = true, acc = "crown" })
		for _, c in { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 }, { 0, -1.2 } } do
			add(
				Vector3.new(0.15, if c[1] == 0 then 0.42 else 0.32, 0.15),
				CFrame.new(c[1] * w * 0.42, top + 0.2, z + c[2] * w * 0.42),
				{ accent = true, acc = "crown" }
			)
		end
	end
	if kinds.spike then
		add(Vector3.new(0.17, 0.66, 0.17), CFrame.new(0, top + 0.3, z), { accent = true, acc = "spike" })
		for _, sx in { -1, 1 } do
			add(
				Vector3.new(0.11, 0.38, 0.11),
				CFrame.new(sx * w * 0.36, top + 0.12, z) * CFrame.Angles(0, 0, -sx * 0.45),
				{ accent = true, acc = "spike" }
			)
		end
	end
	if kinds.wings then
		for _, sx in { -1, 1 } do
			add(
				Vector3.new(0.08, 0.6, 0.72),
				CFrame.new(sx * (w / 2 + 0.06), top + 0.14, z + 0.1) * CFrame.Angles(0.2, 0, -sx * 0.5),
				{ accent = true, acc = "wings" }
			)
		end
	end
	if kinds.bucket then
		add(
			Vector3.new(w + 0.14, 0.92, w + 0.14),
			CFrame.new(0, top - 0.4, z),
			{ color = METAL, material = Enum.Material.Metal, acc = "bucket" }
		)
		add(
			Vector3.new(w * 0.72, 0.09, 0.05),
			CFrame.new(0, top - 0.4, z - (w + 0.14) / 2 - 0.02),
			{ color = Color3.fromRGB(16, 16, 18), acc = "bucket" }
		)
		add(Vector3.new(0.13, 0.13, w + 0.16), CFrame.new(0, top + 0.08, z), { accent = true, acc = "bucket" })
	end
	if kinds.turban then
		add(Vector3.new(w + 0.18, 0.44, w + 0.18), CFrame.new(0, top - 0.06, z), {
			accent = true,
			acc = "turban",
			material = Enum.Material.Fabric,
		})
		add(Vector3.new(0.32, 0.26, 0.32), CFrame.new(0, top + 0.22, z), {
			accent = true,
			acc = "turban",
			material = Enum.Material.Fabric,
		})
	end
	if kinds.hood then
		add(Vector3.new(w + 0.1, 0.72, w + 0.1), CFrame.new(0, top - 0.16, z + 0.06), {
			tint = 0.6,
			acc = "hood",
			material = Enum.Material.Fabric,
		})
		add(Vector3.new(0.1, 0.34, 0.55), CFrame.new(0, top + 0.24, z + 0.1), { accent = true, acc = "hood" })
	end
end

local ALL_HELMS =
	{ plume = true, horns = true, crown = true, spike = true, wings = true, bucket = true, turban = true, hood = true }
local RANGER_HELMS = { plume = true, horns = true, crown = true, spike = true, wings = true, turban = true }
headgear(DESIGNS.Guard, 3.55, 0, 1.0, ALL_HELMS)
headgear(DESIGNS.Ranger, 3.54, 0.08, 0.98, RANGER_HELMS)
headgear(DESIGNS.Rider, 5.19, 0.25, 0.86, ALL_HELMS)
-- capes down the back, in the side colour
table.insert(
	DESIGNS.Guard,
	spec(Vector3.new(1.25, 1.9, 0.12), CFrame.new(0, 1.85, 0.47) * CFrame.Angles(0.08, 0, 0), {
		tint = 0.72,
		material = Enum.Material.Fabric,
		acc = "cape",
	})
)
table.insert(
	DESIGNS.Ranger,
	spec(Vector3.new(1.0, 1.6, 0.1), CFrame.new(0, 1.9, 0.41) * CFrame.Angles(0.08, 0, 0), {
		tint = 0.72,
		material = Enum.Material.Fabric,
		acc = "cape",
	})
)
table.insert(
	DESIGNS.Rider,
	spec(Vector3.new(1.0, 1.5, 0.12), CFrame.new(0, 3.35, 0.7) * CFrame.Angles(0.3, 0, 0), {
		tint = 0.72,
		material = Enum.Material.Fabric,
		acc = "cape",
	})
)
-- round and tower shields (the kite one is in the design above)
table.insert(
	DESIGNS.Guard,
	spec(Vector3.new(0.25, 1.8, 1.8), CFrame.new(-0.78, 1.95, -0.6) * CFrame.Angles(0, math.rad(90), 0), {
		tint = 1.05,
		shape = Enum.PartType.Cylinder,
		role = "shield",
		joint = SHIELD_JOINT,
		acc = "round",
	})
)
table.insert(
	DESIGNS.Guard,
	spec(Vector3.new(0.2, 2.0, 2.0), CFrame.new(-0.78, 1.95, -0.55) * CFrame.Angles(0, math.rad(90), 0), {
		color = METAL,
		material = Enum.Material.Metal,
		shape = Enum.PartType.Cylinder,
		role = "shield",
		joint = SHIELD_JOINT,
		acc = "round",
	})
)
table.insert(
	DESIGNS.Guard,
	spec(Vector3.new(1.55, 2.6, 0.28), CFrame.new(-0.78, 1.7, -0.6), {
		tint = 1.05,
		role = "shield",
		joint = SHIELD_JOINT,
		acc = "tower",
	})
)
table.insert(
	DESIGNS.Guard,
	spec(Vector3.new(1.62, 0.2, 0.32), CFrame.new(-0.78, 2.62, -0.62), {
		color = METAL,
		material = Enum.Material.Metal,
		role = "shield",
		joint = SHIELD_JOINT,
		acc = "tower",
	})
)

-- Stage 8n: the classic troops get the small things that make them read as people — a cross
-- guard on the sword, a belt buckle, a nose guard, an emblem on the shield; fletching and a
-- pouch for the archer; for the lancer's horse a mane, ears, eyes, a bridle and a saddle, and
-- the lancer legs and arms of his own (he had none).
local GOLD = Color3.fromRGB(214, 176, 90)
local EYE = Color3.fromRGB(28, 24, 22)
do
	local ARM = Vector3.new(0.84, 2.6, 0)
	local function add(unitType: string, list: { PartSpec })
		for _, s in list do
			table.insert(DESIGNS[unitType], s)
		end
	end
	add("Guard", {
		spec(
			Vector3.new(0.55, 0.1, 0.22),
			CFrame.new(0.84, 1.3, -0.05),
			{ color = GOLD, role = "weapon", joint = ARM }
		),
		spec(Vector3.new(0.3, 0.2, 0.06), CFrame.new(0, 1.12, -0.45), { color = GOLD }),
		spec(
			Vector3.new(0.1, 0.36, 0.08),
			CFrame.new(0, 3.02, -0.47),
			{ color = METAL, material = Enum.Material.Metal }
		),
		spec(Vector3.new(1.12, 0.12, 1.12), CFrame.new(0, 3.07, 0), { color = METAL, material = Enum.Material.Metal }), -- helm rim
		spec(
			Vector3.new(0.24, 1.8, 0.05),
			CFrame.new(-0.78, 1.85, -0.75),
			{ tint = 1.4, role = "shield", joint = SHIELD_JOINT, acc = "kite" }
		),
		spec(
			Vector3.new(1.3, 0.24, 0.05),
			CFrame.new(-0.78, 2.2, -0.75),
			{ tint = 1.4, role = "shield", joint = SHIELD_JOINT, acc = "kite" }
		),
	})
	add("Ranger", {
		spec(
			Vector3.new(0.36, 0.32, 0.36),
			CFrame.new(0.3, 2.2, 0.5) * CFrame.Angles(0.25, 0, -0.2) * CFrame.new(0, 0.78, 0),
			{ color = Color3.fromRGB(196, 64, 52) }
		), -- the fletching of the arrows in the quiver
		spec(Vector3.new(0.3, 0.32, 0.22), CFrame.new(0.42, 1.0, -0.38), { color = LEATHER }),
		spec(Vector3.new(0.26, 0.18, 0.06), CFrame.new(0, 1.12, -0.38), { color = GOLD }),
	})
	local neck = CFrame.new(0, 3.0, -1.6) * CFrame.Angles(-0.5, 0, 0)
	local head = CFrame.new(0, 3.65, -2.25) * CFrame.Angles(0.35, 0, 0)
	local LANCE = Vector3.new(0.75, 3.6, 0.4)
	add("Rider", {
		spec(Vector3.new(0.24, 1.5, 0.34), neck * CFrame.new(0, 0.15, 0.48), { color = HORSE_DARK }), -- mane
		spec(Vector3.new(0.14, 0.32, 0.14), head * CFrame.new(-0.18, 0.45, 0.5), { color = MOUNT }),
		spec(Vector3.new(0.14, 0.32, 0.14), head * CFrame.new(0.18, 0.45, 0.5), { color = MOUNT }),
		spec(Vector3.new(0.66, 0.14, 0.14), head * CFrame.new(0, 0.12, -0.15), { color = EYE }), -- eyes
		spec(Vector3.new(0.64, 0.12, 0.12), head * CFrame.new(0, -0.1, -0.4), { color = LEATHER }), -- bridle
		spec(Vector3.new(1.2, 0.22, 1.2), CFrame.new(0, 2.92, 0.3), { color = LEATHER }), -- saddle
		spec(Vector3.new(0.36, 1.1, 0.42), CFrame.new(-0.66, 2.55, 0.15), { color = DARK }), -- the rider's legs
		spec(Vector3.new(0.36, 1.1, 0.42), CFrame.new(0.66, 2.55, 0.15), { color = DARK }),
		spec(
			Vector3.new(0.34, 1.0, 0.36),
			CFrame.new(0.74, 3.85, -0.05) * CFrame.Angles(math.rad(70), 0, 0),
			{ tint = 0.75, role = "lance", joint = LANCE }
		), -- the lance arm
		spec(
			Vector3.new(0.32, 0.9, 0.34),
			CFrame.new(-0.62, 3.6, -0.1) * CFrame.Angles(math.rad(55), 0, 0),
			{ tint = 0.75, role = "rein", joint = Vector3.new(-0.62, 4.0, 0.25) }
		), -- the rein arm
		spec(Vector3.new(0.9, 0.16, 0.08), CFrame.new(0, 3.35, -0.14), { color = GOLD }), -- belt
	})
	-- the horse's neck and head (with mane, ears, eyes, bridle) nod about the withers; its
	-- tail swishes
	local NECK = Vector3.new(0, 2.7, -1.2)
	local TAIL = Vector3.new(0, 2.6, 1.6)
	for _, s in DESIGNS.Rider do
		local pos = s.offset.Position
		if s.role then
			continue
		elseif pos.Z < -1.1 and pos.Y > 2.5 then
			s.role, s.joint = "neck", NECK
		elseif pos.Z > 1.6 and pos.Y < 2.4 and s.size.Y > 1 then
			s.role, s.joint = "tail", TAIL
		end
	end
end

-- Stage 8n: what every design gets, classic or themed: eyes on a round head, a hand at the end
-- of each arm, boots under the legs and hooves under a horse's legs. Hand and eyes take the
-- head's colour (an elf's or an Egyptian's skin), and follow the limb they belong to.
local BOOT = Color3.fromRGB(58, 42, 30)
local HOOF = Color3.fromRGB(40, 34, 30)
local function darker(c: Color3): Color3
	return Color3.new(c.R * 0.6, c.G * 0.6, c.B * 0.6)
end
local ARM_ROLES = { weapon = true, shield = true, bow = true, draw = true, lance = true, rein = true, arm = true }
local function detail(unitType: string, specs: { PartSpec })
	if unitType == "Ram" then
		return
	end
	local skin = SKIN
	for _, s in specs do
		if s.shape == Enum.PartType.Ball and s.size.X >= 0.7 and s.size.X <= 1.0 and s.offset.Position.Y > 2.4 then
			skin = s.color or SKIN
			break
		end
	end
	local extra = {}
	local handed: { [string]: boolean } = {}
	for _, s in specs do
		local size = s.size
		local y = s.offset.Position.Y
		if s.shape == Enum.PartType.Ball and size.X >= 0.7 and size.X <= 1.0 and y > 2.4 and not s.acc then
			local r = size.X / 2
			for _, side in { -1, 1 } do
				table.insert(
					extra,
					spec(
						Vector3.new(0.12, 0.16, 0.06),
						s.offset * CFrame.new(side * r * 0.4, r * 0.1, -r * 0.92),
						{ color = EYE, role = s.role, joint = s.joint }
					)
				)
			end
		elseif (s.role == "legL" or s.role == "legR") and size.Y >= 0.8 and size.Y <= 1.3 then
			table.insert(
				extra,
				spec(
					Vector3.new(size.X + 0.08, 0.3, size.Z + 0.2),
					s.offset * CFrame.new(0, -size.Y / 2 + 0.15, -0.1),
					{
						-- a darker shade of the leg (a cyber leg gets a cyber boot)
						color = if s.color then darker(s.color) elseif s.tint then nil else BOOT,
						tint = if s.tint and not s.color then s.tint * 0.6 else nil,
						material = s.material,
						role = s.role,
						joint = s.joint,
					}
				)
			)
		elseif s.role and string.match(s.role, "^h%d$") and s.shape == nil and size.Y > 1.2 then
			table.insert(
				extra,
				spec(
					Vector3.new(size.X + 0.08, 0.28, size.Z + 0.1),
					s.offset * CFrame.new(0, -size.Y / 2 + 0.14, 0),
					{ color = HOOF, role = s.role, joint = s.joint }
				)
			)
		elseif
			s.role
			and ARM_ROLES[s.role]
			and not handed[s.role]
			and s.shape == nil
			and size.X >= 0.28
			and size.X <= 0.5
			and size.Y >= 0.8
			and size.Y <= 1.4
		then
			handed[s.role] = true
			table.insert(
				extra,
				spec(
					Vector3.new(0.38, 0.38, 0.38),
					s.offset * CFrame.new(0, -size.Y / 2 - 0.06, 0),
					{ color = skin, shape = Enum.PartType.Ball, role = s.role, joint = s.joint }
				)
			)
		end
	end
	for _, e in extra do
		table.insert(specs, e)
	end
end

-- Foot soldiers get longer legs (everything above the hips moves up), then every
-- figure but the ram is scaled up: sizes, offsets and limb joints together, so the
-- animations still pivot where they should.
local LEG_STRETCH = { Guard = 0.25, Ranger = 0.25 } -- extra leg length (legs were 1 stud)
local function scaleDesign(unitType: string, specs: { PartSpec })
	if unitType == "Ram" then
		return
	end
	local lift = LEG_STRETCH[unitType] or 0
	local k = FIGURE_SCALE
	for _, s in specs do
		local pos = s.offset.Position
		local rot = s.offset - pos
		local size = s.size
		local y = pos.Y
		local joint = s.joint
		local jy = if joint then joint.Y else 0
		if s.role == "legL" or s.role == "legR" then
			size = Vector3.new(size.X, size.Y * (1 + lift), size.Z)
			y *= 1 + lift
			jy *= 1 + lift
		else
			y += lift
			jy += lift
		end
		s.size = size * k
		s.offset = CFrame.new(pos.X * k, y * k, pos.Z * k) * rot
		if joint then
			s.joint = Vector3.new(joint.X * k, jy * k, joint.Z * k)
		end
	end
end
for unitType, specs in DESIGNS do
	detail(unitType, specs)
	scaleDesign(unitType, specs)
end

-- Themed sets (stage 8m): their own troops, with the same limbs, scaled the same way.
local THEMED: { [string]: { [string]: { PartSpec } } } = FactionModels.squads({ SKIN = SKIN, STEEL = STEEL })
for _, designs in THEMED do
	for unitType, specs in designs do
		detail(unitType, specs)
		scaleDesign(unitType, specs)
	end
end

local function designOf(unitType: string, style): { PartSpec }
	local themed = if style.theme then THEMED[style.theme] else nil
	return (themed and themed[unitType]) or DESIGNS[unitType]
end

type Figure = {
	unitType: string,
	key: string, -- the pool: unit type and faction set
	parts: { BasePart },
	offsets: { CFrame },
	tints: { [number]: number },
	roles: { [number]: string },
	joints: { [number]: Vector3 },
}

local folder: Folder
local tagFolder: Instance
local pools: { [string]: { Figure } } = {} -- by unit type and faction set (stage 8i)
local visuals: { [number]: any } = {}
local selected: { [number]: boolean } = {}

local function scaleColor(color: Color3, factor: number): Color3
	return Color3.new(
		math.clamp(color.R * factor, 0, 1),
		math.clamp(color.G * factor, 0, 1),
		math.clamp(color.B * factor, 0, 1)
	)
end

local function newPart(): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = Enum.Material.SmoothPlastic
	part.CFrame = HIDDEN
	return part
end

-- Faction sets (stage 8i): the fixed colours of the designs and what a set puts in their place.
local function c3(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end
local LOG = Color3.fromRGB(140, 104, 66)
local FIXED = {
	[METAL:ToHex()] = "metal",
	[STEEL:ToHex()] = "steel",
	[LEATHER:ToHex()] = "leather",
	[DARK:ToHex()] = "dark",
	[WOOD:ToHex()] = "wood",
	[MOUNT:ToHex()] = "mount",
	[HORSE_DARK:ToHex()] = "horseDark",
	[LOG:ToHex()] = "log",
}

local function material(name: string, fallback: Enum.Material): Enum.Material
	local ok, value = pcall(function()
		return (Enum.Material :: any)[name]
	end)
	return if ok and value then value else fallback
end

-- The parts of a design a set wears: every common part, plus its helm, shield and cape.
local function wears(style, spec: PartSpec, classic: boolean): boolean
	local acc = spec.acc
	if not acc then
		return true
	end
	local t = style.troops
	if acc == "cape" then
		return t.cape
	end
	if acc == "kite" or acc == "round" or acc == "tower" then
		return acc == t.shield
	end
	if acc == "crest" then
		return classic or t.helm == "crest"
	end
	return acc == t.helm
end

local function buildFigure(unitType: string, army: string, parent: Instance?): Figure
	local style = Armies.style(army)
	local t = style.troops
	local classic = style.id == "army_classic"
	local figure: Figure = {
		unitType = unitType,
		key = unitType .. "|" .. style.id,
		parts = {},
		offsets = {},
		tints = {},
		roles = {},
		joints = {},
	}
	local accent = c3(t.accent)
	local i = 0
	for _, spec in designOf(unitType, style) do
		if not wears(style, spec, classic) then
			continue
		end
		i += 1
		if spec.role then
			figure.roles[i] = spec.role
			figure.joints[i] = spec.joint or Vector3.zero
		end
		local part = newPart()
		part.Size = spec.size
		if spec.shape then
			part.Shape = spec.shape
		end
		if spec.material then
			part.Material = spec.material
		end
		if spec.color then
			local field = FIXED[spec.color:ToHex()]
			part.Color = if field and not classic then c3((t :: any)[field]) else spec.color
			if field == "metal" and spec.material == Enum.Material.Metal then
				part.Material = material(t.metalMat, Enum.Material.Metal)
			end
		end
		if spec.tint then
			figure.tints[i] = spec.tint
			if spec.material == Enum.Material.Metal then
				part.Material = material(t.armorMat, Enum.Material.Metal)
			end
		end
		if spec.accent then
			part.Color = accent
			if t.glow then
				part.Material = Enum.Material.Neon
			elseif not spec.material then
				part.Material = Enum.Material.Metal
			end
		end
		if part.Size.Magnitude < 0.6 then
			part.CastShadow = false
		end
		part.Parent = parent or folder
		figure.parts[i] = part
		figure.offsets[i] = spec.offset
	end
	return figure
end

local function acquireFigure(unitType: string, color: Color3, army: string?): Figure
	local key = unitType .. "|" .. Armies.style(army).id
	local pool = pools[key]
	if not pool then
		pool = {}
		pools[key] = pool
	end
	local figure = table.remove(pool)
	if not figure then
		figure = buildFigure(unitType, army or "army_classic")
	end
	for i, factor in figure.tints do
		figure.parts[i].Color = scaleColor(color, factor)
	end
	for _, part in figure.parts do
		part.Transparency = 0
	end
	return figure
end

local function releaseFigure(figure: Figure)
	local parts, cframes = {}, {}
	for _, part in figure.parts do
		table.insert(parts, part)
		table.insert(cframes, HIDDEN)
	end
	Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	local pool = pools[figure.key]
	if not pool then
		pool = {}
		pools[figure.key] = pool
	end
	table.insert(pool, figure)
end

-- Stage 8p: the role colours of the tag's chip: what a squad is, read from the far camera
-- before its figures are (melee steel, archers green, riders amber, the ram brown).
local ROLE_COLORS: { [string]: Color3 } = {
	Guard = Color3.fromRGB(96, 116, 150),
	Ranger = Color3.fromRGB(62, 140, 76),
	Rider = Color3.fromRGB(196, 138, 40),
	Ram = Color3.fromRGB(126, 84, 52),
}
SquadView.roleColors = ROLE_COLORS
local TAG_TOP = 14 -- room above the box for the selection chevron
-- Stage 9t: the selection ring: this far inside the side disc, this thick, this colour.
local SELECT_INSET = 1.3
local SELECT_WIDTH = 0.3
local SELECT_COLOR = Color3.fromRGB(140, 255, 150)
local TAG_H = 33 -- the box and the health bar under it

local function makeTag(visual)
	local mine = visual.seat == MatchStore.mySeat()
	local color = Ui.sideColor(visual.side)
	local billboard = Ui.worldLabel(Ui.make("BillboardGui", {
		Name = "Squad" .. visual.id,
		Adornee = visual.anchor,
		Size = UDim2.fromOffset(if mine then 64 else 74, TAG_TOP + TAG_H),
		StudsOffsetWorldSpace = Vector3.new(0, 0, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 900,
		ResetOnSpawn = false,
		Parent = tagFolder,
	}))
	local box = Ui.make("Frame", {
		Position = UDim2.fromOffset(0, TAG_TOP),
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(6) })
	local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, if mine then 0.2 else 1)
	stroke.Parent = box
	local icon = RulesConfig.units[visual.unitType].icon
	-- the role chip: the troop type's icon on its role colour, at the left of the box
	local chip = Ui.make("Frame", {
		Size = UDim2.fromOffset(25, 22),
		BackgroundColor3 = ROLE_COLORS[visual.unitType] or Color3.fromRGB(80, 80, 80),
		BorderSizePixel = 0,
		Parent = box,
	}, { Ui.corner(6) })
	Ui.label({
		Size = UDim2.fromScale(1, 1),
		Text = icon,
		TextSize = 16,
		Parent = chip,
	})
	visual.tagText = if mine then "" else Ui.sideSymbol(visual.side)
	visual.tagLabel = Ui.label({
		Position = UDim2.fromOffset(25, 0),
		Size = UDim2.new(1, -27, 1, 0),
		Text = visual.tagText,
		FontFace = Ui.fontBold,
		TextSize = 15,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		Parent = box,
	})
	-- health: a thick bar with a dark edge and a notch per soldier, so a half-dead squad is seen
	-- at once and "3 of 5" can be counted
	local bar = Ui.make("Frame", {
		Position = UDim2.new(0, 1, 0, TAG_TOP + 24),
		Size = UDim2.new(1, -2, 0, 8),
		BackgroundColor3 = Color3.fromRGB(24, 22, 20),
		BorderSizePixel = 0,
		Parent = billboard,
	}, { Ui.corner(3) })
	Ui.stroke(Color3.new(0, 0, 0), 1, 0.2).Parent = bar
	local fill = Ui.make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Ui.colors.good,
		BorderSizePixel = 0,
		Parent = bar,
	}, { Ui.corner(3) })
	local figures = RulesConfig.units[visual.unitType].figures
	for i = 1, figures - 1 do
		Ui.make("Frame", {
			Position = UDim2.new(i / figures, -1, 0, 0),
			Size = UDim2.new(0, 2, 1, 0),
			BackgroundColor3 = Color3.fromRGB(24, 22, 20),
			BackgroundTransparency = 0.25,
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = bar,
		})
	end
	-- in a fight: crossed swords at the left, pulsing
	local fight = Ui.label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(0, -2, 0, TAG_TOP + 15),
		Size = UDim2.fromOffset(24, 24),
		Text = "⚔",
		TextSize = 17,
		FontFace = Ui.fontBold,
		BackgroundColor3 = Color3.fromRGB(170, 40, 30),
		BackgroundTransparency = 0.1,
		Visible = false,
		Parent = billboard,
	})
	Ui.corner(10).Parent = fight
	-- selected: a white chevron over the box
	local chevron = Ui.label({
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, -2),
		Size = UDim2.fromOffset(24, 16),
		Text = "▼",
		TextSize = 18,
		FontFace = Ui.fontBold,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.2,
		Visible = false,
		Parent = billboard,
	})
	visual.billboard = billboard
	visual.billboard.ClipsDescendants = false
	visual.hpFill = fill
	visual.hpBar = bar
	visual.tagStroke = stroke
	visual.fightBadge = fight
	visual.chevron = chevron
end

local function createVisual(squad)
	local seat = MatchStore.seat(squad.seat)
	local side = if seat then seat.side else nil
	local color = Ui.sideColor(side)
	local stats = RulesConfig.units[squad.unitType]
	local army = MatchStore.seatLook(squad.seat).army or "army_classic"
	local visual = {
		id = squad.id,
		seat = squad.seat,
		side = side,
		army = army, -- the faction set its figures wear (stage 8i)
		color = color,
		unitType = squad.unitType,
		figures = {},
		yaw = math.atan2(-squad.fx, -squad.fz),
		lunge = 0,
		spacing = 1,
		bornAt = os.clock(),
		dyingSince = nil,
		x = squad.x,
		z = squad.z,
	}
	for i = 1, stats.figures do
		visual.figures[i] = acquireFigure(squad.unitType, color, army)
	end
	local anchor = newPart()
	anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	anchor.Transparency = 1
	anchor.Parent = folder
	visual.anchor = anchor
	-- A soft disc in the side colour under every squad: whose squad it is, seen from afar.
	local radius = if squad.unitType == "Ram" then 6.5 else 6
	local disc = Instance.new("CylinderHandleAdornment")
	disc.Adornee = anchor
	disc.Radius = radius - 0.3
	disc.InnerRadius = radius - 1.1
	disc.Height = 0.08
	disc.CFrame = CFrame.new(0, -8.35, 0) * CFrame.Angles(math.rad(90), 0, 0)
	disc.AlwaysOnTop = true
	disc.ZIndex = 1
	disc.Color3 = color
	disc.Transparency = 0.4 -- stage 8p: whose squad it is, clearer from afar
	disc.Parent = anchor
	visual.disc = disc
	-- Selection ring: drawn over the terrain's grass, hangs under the anchor (8.5 above ground).
	local ring = Instance.new("CylinderHandleAdornment")
	ring.Adornee = anchor
	-- stage 9t: a thin, fitted RTS ring round the figures (it was wide, thick and breathing)
	local ringRadius = radius - SELECT_INSET
	ring.Radius = ringRadius
	ring.InnerRadius = ringRadius - SELECT_WIDTH
	ring.Height = 0.1
	ring.CFrame = CFrame.new(0, -8.3, 0) * CFrame.Angles(math.rad(90), 0, 0)
	ring.AlwaysOnTop = true
	ring.ZIndex = 2
	ring.Color3 = SELECT_COLOR
	ring.Transparency = 0.15
	ring.Visible = false
	ring.Parent = anchor
	visual.ring = ring
	visual.ringRadius = ringRadius
	makeTag(visual)
	visuals[squad.id] = visual
	return visual
end

local function destroyVisual(visual)
	for _, figure in visual.figures do
		releaseFigure(figure)
	end
	visual.figures = {}
	if visual.billboard then
		visual.billboard:Destroy()
	end
	visual.anchor:Destroy()
	visual.ring:Destroy()
	visuals[visual.id] = nil
end

local function nearestEnemyDirection(squad, state): (number?, number?)
	-- Attacking a building: face it.
	local target = squad.target
	if target and string.sub(target, 1, 1) == "B" and target ~= "BASE" then
		local b = MatchStore.building(tonumber(string.sub(target, 2)))
		if b then
			local bx, bz = MatchStore.buildingCenter(b)
			local d = math.sqrt((bx - squad.x) ^ 2 + (bz - squad.z) ^ 2)
			if d > 0.1 and d < 40 then
				return (bx - squad.x) / d, (bz - squad.z) / d
			end
		end
	end
	local best, bestD = nil, 35
	for _, other in state.squads do
		if other.seat ~= squad.seat then
			local d = math.sqrt((other.x - squad.x) ^ 2 + (other.z - squad.z) ^ 2)
			if d < bestD then
				best, bestD = other, d
			end
		end
	end
	if best and bestD > 0.1 then
		return (best.x - squad.x) / bestD, (best.z - squad.z) / bestD
	end
	return nil, nil
end

local function lerpAngle(a: number, b: number, t: number): number
	local diff = (b - a + math.pi) % (2 * math.pi) - math.pi
	return a + diff * t
end

-- Stage 9t: an enemy squad just ordered attacked wears a red ring a moment (the RTS "this one").
local MARK_TIME = 1.4
local MARK_COLOR = Color3.fromRGB(255, 70, 60)
local marked: { [number]: number } = {}
function SquadView.markAttack(id: number)
	marked[id] = os.clock() + MARK_TIME
end

function SquadView.setSelection(ids: { [number]: boolean })
	selected = ids
end

function SquadView.onEvents(events)
	local now = os.clock()
	for _, event in events do
		if event.kind == "attack" or event.kind == "hitBuilding" then
			local attacker = visuals[event.a]
			if attacker then
				attacker.foe = event.b
				attacker.foeIsBuilding = event.kind == "hitBuilding"
				attacker.foeUntil = now + FIGHT_MEMORY
				attacker.lunge = LUNGE_TIME
			end
		end
		local attackerVisual = visuals[event.a]
		local staged = attackerVisual ~= nil
			and (attackerVisual.unitType == "Guard" or attackerVisual.unitType == "Rider")
		if event.kind == "attack" and not staged then
			-- Hit by arrows, a tower or a hero: one of the squad's figures staggers.
			-- (Swordsmen and riders stagger their own foes, blow by blow, in the staging.)
			local target = visuals[event.b]
			if target and target.fs then
				local alive = {}
				for i, f in target.fs do
					if not f.lostAt then
						table.insert(alive, i)
					end
				end
				if #alive > 0 then
					local f = target.fs[alive[math.random(1, #alive)]]
					f.flinch = math.max(f.flinch, 0.3)
					if not f.hitAt or now - f.hitAt > 1.5 then
						f.hitAt = now -- unless a figure's own blow already marked someone
					end
				end
			end
		end
	end
end

function SquadView.clear()
	for _, visual in visuals do
		destroyVisual(visual)
	end
	visuals = {}
end

-- Animation ---------------------------------------------------------------------------------------

local function ease(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- Sword arm angle about the shoulder (0 = hanging, ~1.6 = forward, ~2.8 = overhead).
local function swingAngle(t: number, rest: number): number
	if t < 0 then
		return rest
	elseif t < 0.45 then
		return rest + (2.75 - rest) * ease(t / 0.45) -- wind up over the head
	elseif t < 0.6 then
		return 2.75 + (0.15 - 2.75) * ((t - 0.45) / 0.15) -- the blow
	end
	return 0.15 + (rest - 0.15) * ease((t - 0.6) / 0.4) -- recover
end

-- Pose of one limb (a transform about its joint), or nil to hide the part.
local function pose(role: string, a): CFrame?
	if role == "legL" then
		return CFrame.Angles(a.leg, 0, 0)
	elseif role == "legR" then
		return CFrame.Angles(-a.leg, 0, 0)
	elseif role == "h1" then
		return CFrame.Angles(a.gallop[1], 0, 0)
	elseif role == "h2" then
		return CFrame.Angles(a.gallop[2], 0, 0)
	elseif role == "h3" then
		return CFrame.Angles(a.gallop[3], 0, 0)
	elseif role == "h4" then
		return CFrame.Angles(a.gallop[4], 0, 0)
	elseif role == "weapon" then
		return CFrame.Angles(swingAngle(a.swing, a.armRest), 0, 0)
	elseif role == "shield" then
		-- stage 8n: the shield arm swings against the legs while marching, unless it guards
		local sway = (a.armSway or 0) * (1 - math.min(1, a.block * 2))
		return CFrame.new(0, 0.15 * a.block, -0.4 * a.block) * CFrame.Angles(0.2 * a.block + sway, 0, 0)
	elseif role == "rein" then
		return CFrame.Angles(a.rein or 0, 0, 0)
	elseif role == "neck" then
		return CFrame.Angles(a.nod or 0, 0, 0)
	elseif role == "tail" then
		return CFrame.Angles(0, a.swish or 0, 0)
	elseif role == "bow" then
		return CFrame.Angles(-0.1 * a.aim + (a.armSway or 0) * 0.5 * (1 - a.aim), 0, 0)
	elseif role == "draw" then
		return CFrame.new(0, 0, 0.6 * math.max(0, a.draw))
	elseif role == "nock" then
		if a.draw <= 0 then
			return nil
		end
		return CFrame.new(0, 0, 0.6 * a.draw)
	elseif role == "lance" then
		return CFrame.new(0, 0, -1.3 * a.thrust) * CFrame.Angles(0.55 * (1 - a.couch), 0, 0)
	elseif role == "log" then
		return CFrame.new(0, 0, -1.4 * a.thrust)
	end
	return CFrame.identity
end

local function placeFigure(figure: Figure, root: CFrame, anim, parts, cframes)
	local roles, joints, offsets = figure.roles, figure.joints, figure.offsets
	for j, part in figure.parts do
		local role = roles[j]
		local cf
		if role then
			local p = pose(role, anim)
			if p then
				local joint = joints[j]
				cf = root * CFrame.new(joint) * p * CFrame.new(-joint) * offsets[j]
			else
				cf = HIDDEN
			end
		else
			cf = root * offsets[j]
		end
		table.insert(parts, part)
		table.insert(cframes, cf)
	end
end

-- Per-figure state: where it stands, what it does. Created at its formation slot.
local function figState(visual, i: number, x: number, z: number, yaw: number)
	visual.fs = visual.fs or {}
	local f = visual.fs[i]
	if not f then
		f = {
			x = x,
			z = z,
			yaw = yaw,
			phase = math.random() * 6,
			seed = math.random() * 6, -- stage 8n: each figure idles on its own beat
			walk = 0,
			swingAt = -1,
			nextSwing = os.clock() + math.random() * 0.9,
			hitDone = true,
			flinch = 0,
			couch = 0,
			lostAt = nil,
			chargeX = nil,
			chargeZ = nil,
		}
		visual.fs[i] = f
	end
	return f
end

-- Living figures of a squad visual (their states) as a list and as a set, for picking duel
-- partners. Built once per frame per squad (rangers and melee of many squads ask for them).
local livingCache = {}
local function livingFigures(visual)
	local cached = livingCache[visual]
	if cached then
		return cached.list, cached.set
	end
	local list, set = {}, {}
	if visual.fs and not visual.dyingSince then
		for i = 1, visual.visible or 0 do
			local f = visual.fs[i]
			if f and not f.lostAt then
				table.insert(list, f)
				set[f] = true
			end
		end
	end
	livingCache[visual] = { list = list, set = set }
	return list, set
end

-- A duel partner. A figure keeps its foe while that one stands (pairs stay stable through
-- the whole fight instead of swapping every time someone falls); otherwise it takes the
-- nearest enemy figure that is not already crowded, so nobody is left fighting the air.
local function pickFoe(f, enemies, living, load, crowd: number, sticky: boolean?)
	local current = f.duel
	-- stage 8q: a rider keeps its foe while it stands (a crowd never makes it swap mid-charge)
	if current and living[current] and (sticky or (load[current] or 0) < crowd) then
		load[current] = (load[current] or 0) + 1
		return current
	end
	local best, bestScore = nil, math.huge
	for _, e in enemies do
		local score = math.sqrt((e.x - f.x) ^ 2 + (e.z - f.z) ^ 2) + (load[e] or 0) * 5
		if score < bestScore then
			best, bestScore = e, score
		end
	end
	f.duel = best
	f.chargeX, f.chargeZ = nil, nil -- a new foe: a new charge line
	if best then
		load[best] = (load[best] or 0) + 1
	end
	return best
end

-- A fallen figure: topples (mostly backwards, now and then sideways, stage 8z), is thrown back
-- a step by the blow, lies a moment, sinks into the ground.
local function deathRoot(f, now: number): CFrame?
	local t = now - f.lostAt
	if t > DEATH_FALL + DEATH_LIE + DEATH_SINK then
		return nil
	end
	if not f.dustDone then
		f.dustDone = true
		f.fallRoll = (math.random() - 0.5) * 0.9
		f.fallKnock = 0.4 + math.random() * 0.9
		local at = Vector3.new(f.x, GroundHeight.at(f.x, f.z) + 0.6, f.z)
		if SquadView.onDust then
			SquadView.onDust(at, 5)
		end
		if SquadView.onFall then
			SquadView.onFall(at)
		end
	end
	local k = ease(t / DEATH_FALL)
	local fall = k * 1.45
	local sink = math.max(0, t - DEATH_FALL - DEATH_LIE) / DEATH_SINK * 2.8
	return CFrame.new(f.x, GroundHeight.at(f.x, f.z) - sink, f.z)
		* CFrame.Angles(0, f.yaw, 0)
		* CFrame.new(0, 0, k * (f.fallKnock or 0))
		* CFrame.Angles(fall, 0, k * (f.fallRoll or 0))
end

local function animFor(unitType: string, f, now: number, fighting: boolean, lunge: number)
	local swing = if f.swingAt >= 0 then (now - f.swingAt) / SWING_TIME[unitType] else -1
	local walk = f.walk
	local p = f.phase
	local a = {
		leg = math.sin(p) * 0.75 * walk,
		gallop = {
			math.sin(p) * 0.8 * walk,
			math.sin(p + 0.7) * 0.8 * walk,
			math.sin(p + math.pi) * 0.8 * walk,
			math.sin(p + math.pi + 0.7) * 0.8 * walk,
		},
		swing = if unitType == "Guard" then swing else -1,
		armRest = if fighting then 0.9 else 0.35 + math.sin(p + math.pi) * 0.35 * walk,
		block = math.max(
			math.min(1, f.flinch / 0.3),
			if swing >= 0 and swing < 0.45 then 0.4 else 0,
			if fighting then 0.35 else 0
		),
		aim = if fighting then 1 else 0,
		draw = -1,
		thrust = 0,
		couch = f.couch,
	}
	-- stage 8n: arms swing with the stride and drift a little at rest; a horse nods its head
	-- with the gallop and swishes its tail
	local idle = 1 - walk
	local seed = f.seed or 0
	a.armSway = -math.sin(p) * 0.45 * walk + math.sin(now * 1.3 + seed) * 0.05 * idle
	a.armRest += math.sin(now * 1.1 + seed) * 0.06 * idle
	a.rein = math.sin(p * 2) * 0.18 * walk + math.sin(now * 1.5 + seed) * 0.04
	a.nod = math.sin(p * 2 + 0.6) * 0.16 * walk + math.sin(now * 0.9 + seed) * 0.05 * idle
	a.swish = math.sin(now * (2 + walk * 4) + seed) * (0.25 + 0.2 * walk)
	-- stage 8p: a cheer after a won fight: the weapon goes up and pumps, the guard drops
	local cheer = f.cheer or 0
	if cheer > 0 then
		local pump = math.sin(now * 9 + seed * 3)
		a.armRest += (2.3 + pump * 0.35 - a.armRest) * cheer
		a.block *= 1 - cheer
		a.aim *= 1 - cheer
		a.nod += 0.25 * cheer * pump
	end
	if unitType == "Ranger" and swing >= 0 then
		a.draw = if swing < 0.6 then ease(swing / 0.6) else -1
	elseif unitType == "Rider" and swing >= 0 then
		a.thrust = math.sin(math.clamp(swing, 0, 1) * math.pi)
	elseif unitType == "Ram" then
		a.thrust = if lunge > 0 then math.sin(lunge / LUNGE_TIME * math.pi) else 0
	end
	return a, swing
end

function SquadView.update(dt: number)
	local state = MatchStore.state
	if not state then
		return
	end
	local now = os.clock()
	local camera = Workspace.CurrentCamera
	local parts, cframes = {}, {}
	local seen = {}
	local impacts = 0
	local duelLoad = {}
	livingCache = {}
	for _, squad in state.squads do
		seen[squad.id] = true
		local visual = visuals[squad.id] or createVisual(squad)
		-- the seat's looks came (or changed): the figures put on the new faction set
		local army = MatchStore.seatLook(squad.seat).army or "army_classic"
		if army ~= visual.army then
			visual.army = army
			for i, figure in visual.figures do
				releaseFigure(figure)
				visual.figures[i] = acquireFigure(squad.unitType, visual.color, army)
			end
		end
		if visual.dyingSince then
			-- Back in the state after a gap: not dead after all.
			visual.dyingSince = nil
			if visual.billboard then
				visual.billboard.Enabled = true
			end
		end
		local x, z, fx, fz = MatchStore.squadPose(squad.id)
		x, z = x or squad.x, z or squad.z
		-- stage 8q: the squad's own speed, so riders ride along with it instead of trailing
		local svx, svz = 0, 0
		if visual.x and dt > 0 then
			svx, svz = (x - visual.x) / dt, (z - visual.z) / dt
			local sv = math.sqrt(svx * svx + svz * svz)
			if sv > 40 then
				svx, svz = 0, 0 -- a jump (teleport, first frame), not a march
			end
		end
		visual.x, visual.z = x, z
		local wantYaw = visual.yaw
		if squad.moving then
			wantYaw = math.atan2(-(fx or 0), -(fz or -1))
		else
			local ex, ez = nearestEnemyDirection(squad, state)
			if ex then
				wantYaw = math.atan2(-ex, -ez)
			end
		end
		visual.yaw = lerpAngle(visual.yaw, wantYaw, math.clamp(dt * 8, 0, 1))
		visual.lunge = math.max(0, visual.lunge - dt)

		local unitType = squad.unitType
		local stats = RulesConfig.units[unitType]
		local visible = math.clamp(math.ceil(squad.hp / squad.maxHp * stats.figures - 1e-6), 1, stats.figures)
		-- Who falls: the figure that was struck last, not simply the last one in the list.
		-- Its state and its body swap places with the last living index, which then falls.
		-- Far away: draw only a couple of figures (the health tag still tells the strength).
		local camPos = camera.CFrame.Position
		local camDist = math.sqrt((camPos.X - x) ^ 2 + camPos.Y ^ 2 + (camPos.Z - z) ^ 2)
		if visual.far then
			visual.far = camDist > LOD_FAR_OFF
		else
			visual.far = camDist > LOD_FAR_ON
		end
		local drawCap = if visual.far and unitType ~= "Ram" then LOD_FIGURES else stats.figures
		local before = visual.prevVisible or visible
		if visible < before and visual.fs then
			for k = before, visible + 1, -1 do
				local best, bestAt = nil, now - 1.5
				for j = 1, k do
					local f = visual.fs[j]
					if f and not f.lostAt and f.hitAt and f.hitAt > bestAt then
						best, bestAt = j, f.hitAt
					end
				end
				if best and best ~= k and visual.fs[k] then
					visual.fs[best], visual.fs[k] = visual.fs[k], visual.fs[best]
					visual.figures[best], visual.figures[k] = visual.figures[k], visual.figures[best]
				end
			end
		end
		if visible > before and now - visual.bornAt > 1 and SquadView.onHeal then
			-- Healed at the camp: a fallen comrade is back in the ranks.
			SquadView.onHeal(Vector3.new(x, GroundHeight.at(x, z) + 2.5, z))
		end
		visual.prevVisible = visible
		visual.visible = visible
		-- Marching formations close up on the road and open again when they stop.
		local wantSpacing = if squad.moving then 0.7 else 1
		visual.spacing += (wantSpacing - visual.spacing) * math.clamp(dt * 4, 0, 1)
		local rise = math.clamp((now - visual.bornAt) / SPAWN_TIME, 0, 1)
		local base = CFrame.new(x, 0, z) * CFrame.Angles(0, visual.yaw, 0)
		local offsets = FORMATION[stats.figures]

		-- What is this squad fighting?
		local fighting = visual.foeUntil ~= nil and now < visual.foeUntil
		local foeVisual = if fighting then visuals[visual.foe] else nil
		local foePos: Vector3? = nil
		if foeVisual and foeVisual.dyingSince then
			foeVisual = nil -- the foe squad is gone: the fight is over, nobody swings at the dead
			fighting = false
			-- stage 8p: the winners raise their weapons and hop for a moment
			visual.cheerUntil = now + CHEER_TIME
		elseif fighting then
			if foeVisual then
				foePos = Vector3.new(foeVisual.x, 2, foeVisual.z)
			elseif SquadView.positionOf then
				foePos = SquadView.positionOf(visual.foe)
			end
			if not foePos then
				fighting = false -- a worker, hero or building that is no longer there
			end
		end
		if not fighting then
			visual.foeUntil = nil
		end
		local melee = unitType == "Guard" or unitType == "Rider"
		local skirmish = melee
			and foeVisual ~= nil
			and math.sqrt((foeVisual.x - x) ^ 2 + (foeVisual.z - z) ^ 2) < MELEE_ENGAGE
		local enemies, living = {}, {}
		if foeVisual then
			enemies, living = livingFigures(foeVisual)
		end
		-- A hero or a worker: melee figures close in around it.
		local surround = melee
			and fighting
			and not foeVisual
			and not visual.foeIsBuilding
			and foePos ~= nil
			and math.sqrt((foePos.X - x) ^ 2 + (foePos.Z - z) ^ 2) < MELEE_ENGAGE

		-- Swordsmen against a squad: two clean battle lines, shield to shield. Both squads
		-- work out the same line (axis from the lower squad id to the higher), each stands on
		-- its own side of the middle, figures keep their order along the line, and nobody
		-- chases a moving foe (that is what made the old melee twitch into a crowd).
		local line = nil
		if skirmish and unitType == "Guard" and #enemies > 0 and visual.fs then
			local lo, hi = visual, foeVisual
			if foeVisual.id < visual.id then
				lo, hi = foeVisual, visual
			end
			local ax, az = hi.x - lo.x, hi.z - lo.z
			local ad = math.sqrt(ax * ax + az * az)
			if ad > 0.5 then
				ax, az = ax / ad, az / ad
			else
				ax, az = visual.lineX or 1, visual.lineZ or 0
			end
			-- smooth turns of the line when the squads shift
			if visual.lineX then
				local k = math.clamp(dt * 3, 0, 1)
				ax, az = visual.lineX + (ax - visual.lineX) * k, visual.lineZ + (az - visual.lineZ) * k
				local n = math.max(1e-3, math.sqrt(ax * ax + az * az))
				ax, az = ax / n, az / n
			end
			visual.lineX, visual.lineZ = ax, az
			local sign = if visual == lo then -1 else 1
			local midX, midZ = (lo.x + hi.x) / 2, (lo.z + hi.z) / 2
			local frontX = midX + ax * sign * DUEL.Guard / 2
			local frontZ = midZ + az * sign * DUEL.Guard / 2
			local px, pz = -az, ax
			local ranked = {}
			for i = 1, visible do
				local f = visual.fs[i]
				if f and not f.lostAt then
					table.insert(ranked, { i = i, f = f, along = (f.x - midX) * px + (f.z - midZ) * pz })
				end
			end
			table.sort(ranked, function(a, b)
				return a.along < b.along
			end)
			line = { faceX = -ax * sign, faceZ = -az * sign, slots = {} }
			local n = #ranked
			for r, entry in ranked do
				local lateral = (r - (n + 1) / 2) * 2.3
				local tx, tz = frontX + px * lateral, frontZ + pz * lateral
				local best, bestD = nil, math.huge
				for _, e in enemies do
					local d = (e.x - tx) ^ 2 + (e.z - tz) ^ 2
					if d < bestD then
						best, bestD = e, d
					end
				end
				entry.f.duel = best
				line.slots[entry.i] = { x = tx, z = tz, foe = best }
			end
		else
			visual.lineX, visual.lineZ = nil, nil
		end

		for i, figure in visual.figures do
			local slot = base * Vector3.new(offsets[i].X * visual.spacing, 0, offsets[i].Z * visual.spacing)
			local f = figState(visual, i, slot.X, slot.Z, visual.yaw)
			if i > visible then
				-- Fallen in battle: dies where it stood.
				f.lostAt = f.lostAt or now
				local root = deathRoot(f, now)
				if root then
					placeFigure(figure, root, animFor(unitType, f, now, false, 0), parts, cframes)
				else
					for _, part in figure.parts do
						table.insert(parts, part)
						table.insert(cframes, HIDDEN)
					end
				end
				continue
			end
			f.lostAt = nil
			f.dustDone = false
			if i > drawCap then
				-- LOD: hidden while far, kept at its slot so it reappears in formation.
				f.x, f.z = slot.X, slot.Z
				f.vx, f.vz = nil, nil
				if not figure.lodHidden then
					figure.lodHidden = true
					for _, part in figure.parts do
						table.insert(parts, part)
						table.insert(cframes, HIDDEN)
					end
				end
				continue
			end
			figure.lodHidden = false

			-- Where to go and what to face.
			local gx, gz = slot.X, slot.Z
			local faceX, faceZ = nil, nil
			local canStrike = false
			local foeFig = nil
			if unitType == "Ram" then
				f.x, f.z = slot.X, slot.Z
				canStrike = fighting
			elseif line and line.slots[i] then
				local spot = line.slots[i]
				gx, gz = spot.x, spot.z
				faceX, faceZ = f.x + line.faceX * 5, f.z + line.faceZ * 5
				foeFig = spot.foe
				canStrike = foeFig ~= nil
					and (spot.x - f.x) ^ 2 + (spot.z - f.z) ^ 2 < 2.5
					and (foeFig.x - f.x) ^ 2 + (foeFig.z - f.z) ^ 2 < 25
			elseif skirmish and #enemies > 0 then
				foeFig =
					pickFoe(f, enemies, living, duelLoad, if unitType == "Rider" then 2 else 3, unitType == "Rider")
				local dx, dz = f.x - foeFig.x, f.z - foeFig.z
				local d = math.max(0.01, math.sqrt(dx * dx + dz * dz))
				if unitType == "Rider" then
					-- Charge through the enemy, wheel around, charge again. Stage 8q: the wheel
					-- comes at most once a second (at the leash the old code flipped every frame
					-- and the horse shook on the spot), and only when the rider runs outwards.
					if not f.chargeX then
						f.chargeX, f.chargeZ = -dx / d, -dz / d
						f.wheelAt = now
					end
					gx, gz = foeFig.x + f.chargeX * 6, foeFig.z + f.chargeZ * 6
					local dg = math.sqrt((gx - f.x) ^ 2 + (gz - f.z) ^ 2)
					local ox, oz = f.x - x, f.z - z
					local far = ox * ox + oz * oz > (LEASH - 1) ^ 2 and ox * f.chargeX + oz * f.chargeZ > 0
					if (dg < 1.5 or far) and now - (f.wheelAt or 0) > 1 then
						f.chargeX, f.chargeZ = -dx / d, -dz / d -- wheel around: charge back through the foe
						f.wheelAt = now
						gx, gz = foeFig.x + f.chargeX * 6, foeFig.z + f.chargeZ * 6
					end
					canStrike = d < 3.4
				else
					-- Duel: stand just in front of the foe, a little to the side of the comrades.
					local side = ((i % 3) - 1) * 0.7
					gx = foeFig.x + dx / d * DUEL.Guard - dz / d * side
					gz = foeFig.z + dz / d * DUEL.Guard + dx / d * side
					faceX, faceZ = foeFig.x, foeFig.z
					canStrike = d < DUEL.Guard + 1.3
				end
			elseif surround and foePos then
				local angle = i * 2 * math.pi / visible
				gx, gz = foePos.X + math.cos(angle) * 2.4, foePos.Z + math.sin(angle) * 2.4
				faceX, faceZ = foePos.X, foePos.Z
				canStrike = math.sqrt((foePos.X - f.x) ^ 2 + (foePos.Z - f.z) ^ 2) < 3.6
			elseif fighting and foePos then
				-- Rangers, fights at walls and buildings, distant foes: hold the line, face it.
				faceX, faceZ = foePos.X, foePos.Z
				canStrike = unitType == "Ranger" or visual.foeIsBuilding == true
				if unitType == "Ranger" and #enemies > 0 then
					foeFig = pickFoe(f, enemies, living, duelLoad, 4)
				end
			end
			-- Stay near the squad: the server's squad position is the truth.
			local lx, lz = gx - x, gz - z
			local ld = math.sqrt(lx * lx + lz * lz)
			if ld > LEASH then
				gx, gz = x + lx / ld * LEASH, z + lz / ld * LEASH
			end

			-- Move (faster when far behind: catching up after the fight or a march).
			local mx, mz = gx - f.x, gz - f.z
			local md = math.sqrt(mx * mx + mz * mz)
			local moved = 0
			if unitType == "Rider" then
				-- stage 8q: a horse has weight: its velocity turns and speeds up gradually, so it
				-- rides arcs instead of snapping from one heading to another (softer in a fight,
				-- tighter in formation, where it also rides along with the squad)
				local inFight = fighting or skirmish
				local gain = if inFight then 2.5 else 4
				local wvx, wvz = svx, svz
				if md > 0.05 then
					local want = math.min(RUN.Rider + md * 2, md * gain)
					wvx += mx / md * want
					wvz += mz / md * want
				end
				local top = RUN.Rider + md * 2
				local wv = math.sqrt(wvx * wvx + wvz * wvz)
				if wv > top then
					wvx, wvz = wvx / wv * top, wvz / wv * top
				end
				local k = math.clamp(dt * (if inFight then 4 else 8), 0, 1)
				f.vx = (f.vx or 0) + (wvx - (f.vx or 0)) * k
				f.vz = (f.vz or 0) + (wvz - (f.vz or 0)) * k
				local sx, sz = f.vx * dt, f.vz * dt
				f.x += sx
				f.z += sz
				moved = math.sqrt(sx * sx + sz * sz)
			elseif md > 0.05 and unitType ~= "Ram" then
				local step = math.min(md, (RUN[unitType] + md * 3) * dt)
				f.x += mx / md * step
				f.z += mz / md * step
				moved = step
			elseif unitType == "Ram" and squad.moving then
				moved = stats.speed * dt
			end
			if f.pushX then
				f.x += f.pushX * dt
				f.z += f.pushZ * dt
				local fade = math.max(0, 1 - dt * 6)
				f.pushX *= fade
				f.pushZ *= fade
				if math.abs(f.pushX) + math.abs(f.pushZ) < 0.05 then
					f.pushX, f.pushZ = nil, nil
				end
			end
			local speedNow = if dt > 0 then moved / dt else 0
			f.walk += (math.clamp(speedNow / 8, 0, 1) - f.walk) * math.clamp(dt * 10, 0, 1)
			f.phase += moved * (if unitType == "Rider" then 0.75 else 1.5)
			f.couch += ((if fighting and unitType == "Rider" then 1 else 0) - f.couch) * math.clamp(dt * 5, 0, 1)

			-- Facing: the foe, else the way it runs, else the squad's facing.
			local wantFace = visual.yaw
			if faceX and faceZ then
				local ax, az = faceX - f.x, faceZ - f.z
				if ax * ax + az * az > 0.01 then
					wantFace = math.atan2(-ax, -az)
				end
			elseif unitType == "Rider" and (f.vx or 0) ^ 2 + (f.vz or 0) ^ 2 > 4 then
				wantFace = math.atan2(-f.vx, -f.vz) -- a horse faces the way it goes
			elseif moved > 0.02 and md > 0.3 then
				wantFace = math.atan2(-mx, -mz)
			end
			-- a horse turns slower than a man on foot
			f.yaw = lerpAngle(f.yaw, wantFace, math.clamp(dt * (if unitType == "Rider" then 5 else 10), 0, 1))
			local ground = GroundHeight.at(f.x, f.z)

			-- Strikes on the figure's own rhythm while its squad fights.
			if fighting and canStrike and f.swingAt < 0 and now >= f.nextSwing then
				f.swingAt = now
				f.hitDone = false
				f.nextSwing = now + SWING_PERIOD[unitType] * (0.75 + math.random() * 0.55)
			end
			local cheerLeft = if visual.cheerUntil then visual.cheerUntil - now else 0
			f.cheer = if cheerLeft > 0 and not fighting
				then math.clamp(math.min(cheerLeft, CHEER_TIME - cheerLeft) / 0.25, 0, 1)
				else 0
			local anim, swing = animFor(unitType, f, now, fighting, visual.lunge)
			if swing > 1 then
				f.swingAt = -1
			elseif swing >= 0 and not f.hitDone and swing >= IMPACT[unitType] then
				f.hitDone = true
				if impacts < 24 then
					impacts += 1
					if unitType == "Ranger" then
						local to = if foeFig
							then Vector3.new(foeFig.x, GroundHeight.at(foeFig.x, foeFig.z) + 2.8, foeFig.z)
							else foePos
						if foeFig then
							foeFig.hitAt = now
						end
						if to and SquadView.onArrow then
							local yawCF = CFrame.Angles(0, f.yaw, 0)
							SquadView.onArrow(
								Vector3.new(f.x, ground + 3.1, f.z)
									+ yawCF:VectorToWorldSpace(Vector3.new(-0.75, 0, -1.4)),
								to,
								visual.army
							)
						end
					elseif foeFig then
						local mid = Vector3.new((f.x + foeFig.x) / 2, ground + 3, (f.z + foeFig.z) / 2)
						if unitType == "Rider" and f.chargeX then
							-- The lance strikes home: the foe is thrown back along the charge.
							foeFig.flinch = 0.45
							foeFig.hitAt = now
							-- stage 8q: a shove over a few frames, not a teleport (the struck horse jolted)
							-- (a horse is heavy: it gives way less than a man on foot)
							local shove = if foeVisual and foeVisual.unitType == "Rider" then 1.5 else 4
							foeFig.pushX = (foeFig.pushX or 0) + f.chargeX * shove
							foeFig.pushZ = (foeFig.pushZ or 0) + f.chargeZ * shove
							if SquadView.onDust then
								SquadView.onDust(Vector3.new(foeFig.x, ground + 0.6, foeFig.z), 3)
							end
						elseif math.random() < 0.3 then
							-- Parried on the shield: a clang of sparks, no stagger.
							mid += Vector3.new(0, -0.5, 0)
						else
							foeFig.flinch = math.max(foeFig.flinch, 0.3)
							foeFig.hitAt = now
						end
						if SquadView.onSpark then
							SquadView.onSpark(mid)
						end
					elseif foePos and SquadView.onSpark then
						local to = Vector3.new(foePos.X - f.x, 0, foePos.Z - f.z)
						local reach = math.min(to.Magnitude, 2.2)
						local at = Vector3.new(f.x, ground + 2.8, f.z)
							+ (if to.Magnitude > 0.01 then to.Unit * reach else Vector3.zero)
						SquadView.onSpark(at)
						if visual.foeIsBuilding and SquadView.onDust then
							SquadView.onDust(at, 2)
						end
					end
				end
			end
			if unitType == "Rider" and moved > 0.15 and SquadView.onDust and math.random() < dt * 3 then
				SquadView.onDust(Vector3.new(f.x, ground + 0.4, f.z), 1) -- hooves kick up dust
			end
			f.flinch = math.max(0, f.flinch - dt)

			-- Body: bob while walking, lean into the blow, stagger when hit.
			local bob
			if unitType == "Ram" then
				bob = if squad.moving then math.abs(math.sin(f.phase * 0.5)) * 0.1 else 0
			elseif f.walk > 0.05 then
				bob = math.abs(math.sin(f.phase)) * (if unitType == "Rider" then 0.35 else 0.2) * f.walk
			else
				bob = math.sin(now * 2 + i) * 0.03 -- breathing
			end
			if (f.cheer or 0) > 0 and unitType ~= "Ram" then
				bob += math.abs(math.sin(now * 8 + i * 1.7)) * 0.45 * f.cheer -- a hop of joy
			end
			local lean = -0.1 * f.walk
			if swing >= 0.45 and swing < 0.75 and unitType == "Guard" then
				lean -= 0.18
			end
			-- a smooth rock back and forth (no snap) when struck
			local stagger = if f.flinch > 0 then math.sin(math.clamp(1 - f.flinch / 0.3, 0, 1) * math.pi) else 0
			-- swordsmen step into their blow and back
			local step = 0
			if unitType == "Guard" and swing >= 0.35 and swing < 0.8 then
				step = math.sin((swing - 0.35) / 0.45 * math.pi) * 0.4
			end
			-- stage 8n: a side to side sway with the stride; the swordsman turns his shoulders
			-- into the blow (back on the wind-up, through on the strike); the archer rocks back
			-- as the arrow leaves; a horse rocks nose to tail at the gallop
			local roll = math.sin(f.phase) * 0.05 * f.walk
			local twist = 0
			if unitType == "Guard" and swing >= 0 and swing < 1 then
				twist = if swing < 0.45
					then -0.35 * ease(swing / 0.45)
					elseif swing < 0.6 then -0.35 + 0.6 * ((swing - 0.45) / 0.15)
					else 0.25 * (1 - ease((swing - 0.6) / 0.4))
			elseif unitType == "Ranger" and swing >= 0.6 and swing < 0.9 then
				lean += 0.1 * math.sin((swing - 0.6) / 0.3 * math.pi)
			elseif unitType == "Rider" then
				lean = math.sin(f.phase * 2) * 0.07 * f.walk - 0.04 * f.walk
				roll *= 0.4
			end
			local root = CFrame.new(f.x, ground + (rise - 1) * 5 + bob, f.z)
				* CFrame.Angles(0, f.yaw + twist, 0)
				* CFrame.new(0, 0, 0.3 * stagger - step)
				* CFrame.Angles(lean + 0.16 * stagger, 0, roll)
			placeFigure(figure, root, anim, parts, cframes)
		end
		table.insert(parts, visual.anchor)
		table.insert(cframes, CFrame.new(x, GroundHeight.at(x, z) + 8.5, z))
		-- stage 9t: a chosen squad wears one thin ring (the side disc steps aside), it only glows
		local chosen = selected[squad.id] == true
		local markEnd = marked[squad.id]
		local markedNow = markEnd ~= nil and os.clock() < markEnd
		if markEnd and not markedNow then
			marked[squad.id] = nil
		end
		visual.ring.Visible = chosen or markedNow
		visual.disc.Visible = not (chosen or markedNow)
		if markedNow then
			-- three quick blinks in red
			local blink = (math.sin(os.clock() * 14) + 1) / 2
			visual.ring.Color3 = MARK_COLOR
			visual.ring.Transparency = blink * 0.6
		elseif chosen then
			local pulse = (math.sin(now * 3) + 1) / 2
			visual.ring.Color3 = SELECT_COLOR
			visual.ring.Transparency = 0.05 + pulse * 0.3
		end
		if visual.tagLabel then
			local carrying = state.cargo ~= nil and state.cargo.carrier == squad.id
			-- veteran stars after the icon
			local rank = squad.rank or 0
			local tier = squad.tier or 0
			-- the owner's mastery of this troop type (stage 7i): a badge, never strength
			local mastery = MatchStore.masteryLevel(squad.seat, squad.unitType)
			local text = visual.tagText
				.. (if tier > 0 then " " .. (if tier >= 2 then "III" else "II") else "")
				.. string.rep("⭐", rank)
				.. (if mastery > 0 then " ◆" .. mastery else "")
			visual.tagLabel.Text = if carrying then "💎 " .. text else text
			local selectedNow = selected[squad.id] == true
			local shown = rank * 100 + mastery + tier * 10000 + (if selectedNow then 100000 else 0)
			if visual.shownRank ~= shown then
				visual.shownRank = shown
				local width = if squad.seat == MatchStore.mySeat() then 64 else 74
				local extra = (if mastery >= 10 then 34 elseif mastery > 0 then 26 else 0)
					+ (if tier > 0 then 22 else 0)
				-- a selected squad's tag is a size larger: the eye finds the chosen ones first
				local grow = if selectedNow then 1.2 else 1
				-- (in screen pixels like the tag's first size: smaller on a phone, stage 9g)
				local k = Ui.worldScale()
				visual.billboard.Size = UDim2.fromOffset(
					math.floor((width + rank * 15 + extra) * grow * k),
					math.floor((TAG_TOP + TAG_H) * k)
				)
			end
			-- stage 8p: in a fight the ⚔ badge pulses; a selected squad shows the chevron
			local fightingNow = visual.foeUntil ~= nil and now < visual.foeUntil
			visual.fightBadge.Visible = fightingNow
			if fightingNow then
				local beat = (math.sin(now * 9 + squad.id) + 1) / 2
				visual.fightBadge.TextSize = 15 + beat * 5
				visual.fightBadge.BackgroundTransparency = 0.05 + beat * 0.3
			end
			visual.chevron.Visible = selectedNow
			if selectedNow then
				visual.chevron.Position = UDim2.new(0.5, 0, 0, -3 + math.sin(now * 5) * 2)
			end
		end
		if visual.hpFill then
			local ratio = squad.hp / squad.maxHp
			-- stage 8p: a blow flashes the bar's edge red for a moment
			if visual.lastHp and squad.hp < visual.lastHp then
				visual.hurtAt = now
			end
			visual.lastHp = squad.hp
			local hurt = visual.hurtAt ~= nil and now - visual.hurtAt < 0.35
			visual.hpBar.BackgroundColor3 = if hurt then Color3.fromRGB(200, 40, 30) else Color3.fromRGB(24, 22, 20)
			visual.hpFill.Size = UDim2.fromScale(ratio, 1)
			visual.hpFill.BackgroundColor3 = if ratio > 0.5
				then Ui.colors.good
				elseif ratio > 0.25 then Ui.colors.accent
				else Ui.colors.bad
			visual.tagStroke.Transparency = if selected[squad.id]
				then 0
				elseif squad.seat == MatchStore.mySeat() then 0.5
				else 1
		end
	end
	-- Squads gone from the state: every remaining figure falls where it stood.
	for id, visual in visuals do
		if not seen[id] then
			visual.dyingSince = visual.dyingSince or now
			if now - visual.dyingSince > DEATH_FALL + DEATH_LIE + DEATH_SINK then
				destroyVisual(visual)
			else
				if visual.billboard then
					visual.billboard.Enabled = false
				end
				visual.visible = 0
				local offsets = FORMATION[#visual.figures] or FORMATION[5]
				local base = CFrame.new(visual.x, 0, visual.z) * CFrame.Angles(0, visual.yaw, 0)
				for i, figure in visual.figures do
					local slot = base * (offsets[i] or Vector3.zero)
					local f = figState(visual, i, slot.X, slot.Z, visual.yaw)
					f.lostAt = f.lostAt or visual.dyingSince
					local root = deathRoot(f, now)
					if root then
						placeFigure(figure, root, animFor(visual.unitType, f, now, false, 0), parts, cframes)
					else
						for _, part in figure.parts do
							table.insert(parts, part)
							table.insert(cframes, HIDDEN)
						end
					end
				end
				visual.ring.Visible = false
				visual.disc.Visible = false
			end
		end
	end
	if #parts > 0 then
		Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

function SquadView.start()
	folder = Instance.new("Folder")
	folder.Name = "FB_Squads"
	folder.Parent = Workspace
	-- BillboardGuis live directly in PlayerGui (ResetOnSpawn = false) so they stay interactive.
	tagFolder = Players.LocalPlayer:WaitForChild("PlayerGui")
end

function SquadView.visual(id: number)
	return visuals[id]
end

-- A figure for a picture (the shop's preview of a faction set, stage 8i): a Model of the
-- figure's parts at rest, in `color`, facing -Z with its feet at the origin.
function SquadView.preview(unitType: string, army: string, color: Color3): Model
	local model = Instance.new("Model")
	model.Name = unitType
	local figure = buildFigure(unitType, army, model)
	for i, factor in figure.tints do
		figure.parts[i].Color = scaleColor(color, factor)
	end
	for i, part in figure.parts do
		part.CFrame = figure.offsets[i]
		if figure.roles[i] == "nock" then
			part.Transparency = 1 -- the arrow shows only while drawing
		end
	end
	model.WorldPivot = CFrame.identity -- PivotTo then places the feet
	return model
end

return SquadView
