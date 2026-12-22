--!strict
-- Stage 9u: what the army is told to attack, made plain (RTS "target lock").
--
--   * flash(key): the moment an attack order goes out, red brackets (a building) or a red ring
--     (a squad, a general, a worker, a camp) close in on the target from wide to tight, blink
--     twice and fade; crossed swords pop over it and float up.
--   * while the own squads attack something, thin red marks stay on it (a slow glow), so the
--     chosen building or squad stays visible until it falls or the order changes.
--   * setHover(key): the enemy under the mouse while squads are chosen gets a faint red mark:
--     a click here is an attack.
--
-- A target key: "B<id>" a building, "U<id>" a squad, general or worker, "N<id>" a camp (as the
-- squads' net `target` names it). Every mark follows its target each frame.

local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local MatchStore = require(script.Parent.MatchStore)
local GroundMarks = require(script.Parent.GroundMarks)
local GroundHeight = require(script.Parent.GroundHeight)
local HeroView = require(script.Parent.HeroView)
local Fx = require(script.Parent.Fx)

local Common = script.Parent.Parent:WaitForChild("Common")
local Art = require(Common:WaitForChild("Art"))

local AttackMarks = {}

local RED = Color3.fromRGB(255, 64, 52)
local HOT = Color3.fromRGB(255, 196, 120) -- the white-hot first instant of a flash
local FLAT = CFrame.Angles(math.rad(90), 0, 0)
local LIFT = 0.25

local CLOSE_TIME = 0.32 -- the marks close in
local FLASH_TIME = 1.35 -- the whole flash
local ICON_SIZE = 46

-- Where a target stands and how big its mark is: x, z, "box" (a footprint span) or "ring"
-- (a radius). nil when it is gone.
type Place = { x: number, z: number, shape: "box" | "ring", size: number }

local function campOf(id: number)
	local state = MatchStore.state
	for _, camp in (state and state.camps) or {} do
		if camp.id == id then
			return camp
		end
	end
	return nil
end

local function resolve(key: string): Place?
	local kind = string.sub(key, 1, 1)
	local id = tonumber(string.sub(key, 2))
	if not id then
		return nil
	end
	local state = MatchStore.state
	if not state then
		return nil
	end
	if kind == "B" then
		local b = MatchStore.building(id)
		if not b or (b.hp or 1) <= 0 then
			return nil
		end
		local stats = RulesConfig.buildings[b.btype]
		local x, z = MatchStore.buildingCenter(b)
		return { x = x, z = z, shape = "box", size = (if stats then stats.size else 2) * MapConfig.cellSize }
	elseif kind == "N" then
		local camp = campOf(id)
		if not camp or not camp.alive then
			return nil
		end
		return { x = camp.x, z = camp.z, shape = "ring", size = 9 }
	elseif kind == "U" then
		local squad = MatchStore.squad(id)
		if squad then
			local x, z = MatchStore.squadPose(id)
			return { x = x or squad.x, z = z or squad.z, shape = "ring", size = 5.6 }
		end
		for _, seat in state.seats or {} do
			local hero = seat.hero
			if hero and hero.id == id then
				if not hero.alive then
					return nil
				end
				local pos = HeroView.position(id)
				return {
					x = if pos then pos.X else hero.x,
					z = if pos then pos.Z else hero.z,
					shape = "ring",
					size = 3.4,
				}
			end
		end
		for _, w in state.workers or {} do
			if w.id == id then
				local x, z = MatchStore.workerPose(id)
				return { x = x or w.x, z = z or w.z, shape = "ring", size = 2.8 }
			end
		end
	end
	return nil
end

-- One mark: a ring and eight bracket bars (four corners), only one shape shows.
type Mark = {
	ring: CylinderHandleAdornment,
	bars: { BoxHandleAdornment },
}

local function newMark(zIndex: number): Mark
	local bars = {}
	for i = 1, 8 do
		bars[i] = GroundMarks.box(RED, 0.2, zIndex)
	end
	return { ring = GroundMarks.ring(RED, 0.2, zIndex), bars = bars }
end

local function hideMark(mark: Mark)
	mark.ring.Visible = false
	for _, bar in mark.bars do
		bar.Visible = false
	end
end

-- Draws `mark` on `place`, `grow` times its size (1 = tight), this thick and see-through.
local function drawMark(mark: Mark, place: Place, grow: number, width: number, transparency: number, color: Color3)
	local y = GroundHeight.at(place.x, place.z) + LIFT
	if place.shape == "ring" then
		for _, bar in mark.bars do
			bar.Visible = false
		end
		local r = place.size * grow
		local ring = mark.ring
		ring.Radius = r
		ring.InnerRadius = math.max(0, r - width)
		ring.CFrame = CFrame.new(place.x, y, place.z) * FLAT
		ring.Color3 = color
		ring.Transparency = transparency
		ring.Visible = true
		return
	end
	mark.ring.Visible = false
	-- corner brackets a little outside the footprint
	local h = (place.size / 2 + 1.2) * grow
	local len = math.max(2, place.size * 0.3) * grow
	local i = 0
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			for along = 1, 2 do
				i += 1
				local bar = mark.bars[i]
				local bx, bz, w, d
				if along == 1 then
					bx, bz, w, d = sx * (h - len / 2), sz * h, len + width, width
				else
					bx, bz, w, d = sx * h, sz * (h - len / 2), width, len
				end
				bar.Size = Vector3.new(w, 0.1, d)
				bar.CFrame = CFrame.new(place.x + bx, y, place.z + bz)
				bar.Color3 = color
				bar.Transparency = transparency
				bar.Visible = true
			end
		end
	end
end

-- The swords over a flash: a small billboard on its own invisible part.
type Icon = { part: BasePart, gui: BillboardGui, scale: UIScale, image: GuiObject }

local folder: Folder? = nil
local function getFolder(): Folder
	if folder and folder.Parent then
		return folder
	end
	local f = Instance.new("Folder")
	f.Name = "FB_AttackMarks"
	f.Parent = Workspace
	folder = f
	return f
end

local function newIcon(): Icon
	local part = Instance.new("Part")
	part.Name = "AttackIcon"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.CFrame = CFrame.new(0, -500, 0)
	part.Parent = getFolder()
	local gui = Instance.new("BillboardGui")
	gui.Size = UDim2.fromOffset(ICON_SIZE, ICON_SIZE)
	gui.AlwaysOnTop = true
	gui.LightInfluence = 0
	gui.Enabled = false
	gui.Adornee = part
	gui.Parent = part
	local image: GuiObject? = Art.image("icon_swords", {
		Size = UDim2.fromScale(1, 1),
		ImageColor3 = Color3.new(1, 1, 1),
		Parent = gui,
	})
	if not image then
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, 1)
		label.Text = "⚔"
		label.TextScaled = true
		label.TextColor3 = RED
		label.TextStrokeTransparency = 0.2
		label.Font = Enum.Font.GothamBlack
		label.Parent = gui
		image = label
	end
	local scale = Instance.new("UIScale")
	scale.Parent = gui
	return { part = part, gui = gui, scale = scale, image = image :: GuiObject }
end

local function setIconFade(icon: Icon, alpha: number)
	local img = icon.image :: any
	if img:IsA("ImageLabel") then
		img.ImageTransparency = alpha
	else
		img.TextTransparency = alpha
		img.TextStrokeTransparency = math.max(alpha, 0.2)
	end
end

-- Flashes running now (a few at most: one per order).
type Flash = { key: string, born: number, mark: Mark, icon: Icon }
local flashes: { Flash } = {}
local flashPool: { Flash } = {}

-- The steady marks on what the own squads attack, and the hover mark.
local held: { [string]: Mark } = {}
local spareMarks: { Mark } = {}
local hoverKey: string? = nil
local hoverMark: Mark? = nil

local function takeMark(): Mark
	return table.remove(spareMarks) or newMark(3)
end

local function backOut(t: number): number
	-- overshoots a touch, then settles: the marks "snap" onto the target
	local c = 1.7
	t -= 1
	return 1 + t * t * ((c + 1) * t + c)
end

-- An attack order went out at `key`: the target-lock flash.
function AttackMarks.flash(key: string)
	local place = resolve(key)
	if not place then
		return
	end
	-- one flash per target: a second click starts it again
	for i = #flashes, 1, -1 do
		if flashes[i].key == key then
			local old = table.remove(flashes, i) :: Flash
			hideMark(old.mark)
			old.icon.gui.Enabled = false
			table.insert(flashPool, old)
		end
	end
	local flash = table.remove(flashPool)
	if not flash then
		flash = { key = key, born = 0, mark = newMark(4), icon = newIcon() }
	end
	local f = flash :: Flash
	f.key = key
	f.born = os.clock()
	table.insert(flashes, f)
	local ground = GroundHeight.at(place.x, place.z)
	Fx.flash(Vector3.new(place.x, ground, place.z), RED, 16, 0.35)
end

-- The enemy under the mouse (nil: none) while squads are chosen.
function AttackMarks.setHover(key: string?)
	hoverKey = key
end

-- What the own squads attack now: their net targets naming an enemy.
local function heldTargets(): { [string]: boolean }
	local keys = {}
	for _, squad in MatchStore.mySquads() do
		local target = squad.target
		if type(target) == "string" then
			local kind = string.sub(target, 1, 1)
			if (kind == "B" or kind == "U" or kind == "N") and tonumber(string.sub(target, 2)) then
				keys[target] = true
			end
		end
	end
	return keys
end

function AttackMarks.update(_dt: number)
	local now = os.clock()
	-- flashes
	for i = #flashes, 1, -1 do
		local f = flashes[i]
		local age = now - f.born
		local place = resolve(f.key)
		if age >= FLASH_TIME or not place then
			hideMark(f.mark)
			f.icon.gui.Enabled = false
			table.remove(flashes, i)
			table.insert(flashPool, f)
			continue
		end
		local p = place :: Place
		local close = math.clamp(age / CLOSE_TIME, 0, 1)
		local grow = 1 + (1 - backOut(close)) * 0.9 -- from wide to tight, a small snap
		local alpha
		if age < CLOSE_TIME then
			alpha = 0.05
		else
			-- two blinks, then a fade
			local after = age - CLOSE_TIME
			local blink = if after < 0.5 then (math.cos(after * math.pi * 4) + 1) / 2 else 1
			local fade = math.clamp((age - (FLASH_TIME - 0.45)) / 0.45, 0, 1)
			alpha = math.clamp(0.05 + (1 - blink) * 0.55 + fade * 0.95, 0, 1)
		end
		local color = if age < 0.08 then HOT else RED
		drawMark(f.mark, p, grow, if p.shape == "ring" then 0.55 else 0.6, alpha, color)
		-- the swords: pop in, rise a little, fade with the marks
		local icon = f.icon
		local ground = GroundHeight.at(p.x, p.z)
		local top = if p.shape == "box" then p.size * 0.7 + 6 else 7
		icon.part.CFrame = CFrame.new(p.x, ground + top + math.min(age, 1) * 2.5, p.z)
		local pop = math.clamp(age / 0.18, 0, 1)
		icon.scale.Scale = if pop < 1 then 0.3 + pop * 1.0 else 1.3 - math.min((age - 0.18) / 0.25, 1) * 0.3
		setIconFade(icon, math.clamp((age - (FLASH_TIME - 0.5)) / 0.5, 0, 1))
		icon.gui.Enabled = true
	end
	-- steady marks on what is being attacked
	local wanted = heldTargets()
	for key, mark in held do
		if not wanted[key] then
			hideMark(mark)
			table.insert(spareMarks, mark)
			held[key] = nil
		end
	end
	local glow = (math.sin(now * 2.6) + 1) / 2
	for key in wanted do
		local place = resolve(key)
		local mark = held[key]
		if place then
			if not mark then
				mark = takeMark()
				held[key] = mark
			end
			drawMark(mark :: Mark, place, 1.04, 0.35, 0.35 + glow * 0.3, RED)
		elseif mark then
			hideMark(mark)
		end
	end
	-- hover
	local hoverPlace = if hoverKey and not wanted[hoverKey] then resolve(hoverKey) else nil
	if hoverPlace then
		hoverMark = hoverMark or newMark(2)
		drawMark(hoverMark :: Mark, hoverPlace, 1.12, 0.3, 0.45 + glow * 0.2, RED)
	elseif hoverMark then
		hideMark(hoverMark)
	end
end

function AttackMarks.clear()
	for _, f in flashes do
		hideMark(f.mark)
		f.icon.gui.Enabled = false
		table.insert(flashPool, f)
	end
	table.clear(flashes)
	for key, mark in held do
		hideMark(mark)
		table.insert(spareMarks, mark)
		held[key] = nil
	end
	hoverKey = nil
	if hoverMark then
		hideMark(hoverMark)
	end
end

return AttackMarks
