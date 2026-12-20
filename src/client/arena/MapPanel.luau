--!nonstrict
-- Arena map with two labelled modes. The map is rotated like the camera: your camp is
-- at the bottom. It shows forests, rocks, water, gold mines, every building, squads,
-- beacons, the cargo and your commander.
--   Order:   a tap acts like a tap in the world (move there, attack an enemy building,
--            capture a beacon, open your building); a tap on your squad selects it.
--   Inspect: a tap moves the camera there; the HUD then shows "To commander".
-- Stage 8p: closed, the map stays in the bottom-left corner as a minimap: a click (or tap) moves
-- the camera there, a right click sends the selected army, the ⤢ corner opens the big map.
-- Fights flash ⚔ on it and a beacon being taken pulses in the taker's colour, so the whole
-- field reads at a glance.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))
local WorldGen = require(Shared:WaitForChild("Sim"):WaitForChild("WorldGen"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Art = require(Common:WaitForChild("Art"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)

local MapPanel = {}

local WORLD = MapConfig.arenaSize -- studs shown across the map
local BLOCK = 2 -- cells per terrain block on the map
local TERRAIN_COLORS = {
	[1] = Color3.fromRGB(46, 96, 52),
	[2] = Color3.fromRGB(128, 124, 118),
	[3] = Color3.fromRGB(70, 130, 190),
	[4] = Color3.fromRGB(128, 184, 204), -- the shallow ford
	[5] = Color3.fromRGB(206, 232, 246), -- ice (a winter map, stage 7u)
}
local GROUND = Color3.fromRGB(104, 150, 82)
local ROAD = Color3.fromRGB(196, 170, 120)
-- the desert canyon (stage 9m): sand, olive groves, terracotta rock, a turquoise lake, dry beds
local DESERT_COLORS = {
	[1] = Color3.fromRGB(98, 122, 60),
	[2] = Color3.fromRGB(170, 98, 66),
	[3] = Color3.fromRGB(46, 152, 170),
	[4] = Color3.fromRGB(236, 222, 190), -- a dry riverbed
	[5] = Color3.fromRGB(206, 232, 246),
}
local DESERT_GROUND = Color3.fromRGB(214, 184, 128)
local DESERT_ROAD = Color3.fromRGB(176, 108, 70)

local gui: ScreenGui
local refs: { [string]: any } = {}
local open = false
local mode = "Order" -- "Order" | "Inspect"
local terrainFrames: { Frame } = {}
local terrainDirty = true
local terrainBuiltAt = 0
local terrainSize = 0
local terrainForward = ""
local beaconDots: { [string]: any } = {}
local campDots: { [number]: any } = {} -- bandit camps: ⚔ with the reward, or the return timer
local alertRing: Frame? = nil
local signalMarks: { TextLabel } = {} -- ally signals (MatchStore.signals)
local buildingDots: { [number]: Frame } = {}
local squadDots: { [number]: Frame } = {}
local mineDots: { [number]: Frame } = {}
local battleMarks: { TextLabel } = {} -- stage 8p: where squads fight now
local mini = true -- the layout drawn now (closed: the corner minimap)
local miniPlace: { x: number, bottom: number, side: number }? = nil

-- Set by the bootstrap: a tap on a world point, the same as tapping the world.
MapPanel.onWorldTap = nil :: ((Vector3) -> ())?

local function forward(): (number, number)
	local seat = MatchStore.mySeat()
	if seat then
		return MapConfig.forwardOfSeat(seat)
	end
	return 0, -1 -- spectators: north up
end

-- World (x, z) -> map pixels relative to the map area's top-left corner.
local function toMap(x: number, z: number): (number, number)
	local fx, fz = forward()
	local sx = -fz * x + fx * z
	local sy = -(fx * x + fz * z)
	local size = refs.area.AbsoluteSize.X
	return (0.5 + sx / WORLD) * size, (0.5 + sy / WORLD) * size
end

local function toWorld(px: number, py: number): (number, number)
	local fx, fz = forward()
	local size = refs.area.AbsoluteSize.X
	local sx = (px / size - 0.5) * WORLD
	local sy = (py / size - 0.5) * WORLD
	return -fz * sx - fx * sy, fx * sx - fz * sy
end

-- Places an axis-aligned world rectangle (rotations are multiples of 90 degrees).
local function placeRect(frame: GuiObject, x0: number, z0: number, x1: number, z1: number)
	local ax, ay = toMap(x0, z0)
	local bx, by = toMap(x1, z1)
	frame.Position = UDim2.fromOffset(math.min(ax, bx), math.min(ay, by))
	frame.Size = UDim2.fromOffset(math.max(1, math.abs(bx - ax)), math.max(1, math.abs(by - ay)))
end

local function placeAt(guiObject: GuiObject, x: number, z: number)
	local px, py = toMap(x, z)
	guiObject.Position = UDim2.fromOffset(px, py)
end

local function dot(size: number, zIndex: number, round: boolean): Frame
	local frame = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		BorderSizePixel = 0,
		ZIndex = zIndex,
		Parent = refs.area,
	}) :: Frame
	if round then
		Ui.corner(size).Parent = frame
	end
	return frame
end

-- Terrain: blocks of BLOCK x BLOCK cells by majority, merged into horizontal runs.
local function rebuildTerrain()
	for _, frame in terrainFrames do
		frame:Destroy()
	end
	terrainFrames = {}
	local world = MatchStore.world
	if not world then
		return
	end
	local desert = MapConfig.current.desert == true
	local colors = if desert then DESERT_COLORS else TERRAIN_COLORS
	refs.area.BackgroundColor3 = if desert then DESERT_GROUND else GROUND
	local W = world.w
	local blocks = W // BLOCK
	local c = MapConfig.cellSize
	local half = MapConfig.halfSize
	local function blockType(bx: number, bz: number): number
		local counts = { 0, 0, 0, 0, 0 }
		for z = bz * BLOCK, bz * BLOCK + BLOCK - 1 do
			for x = bx * BLOCK, bx * BLOCK + BLOCK - 1 do
				local i = z * W + x + 1
				local t = if world.ice and world.ice[i] then 5 elseif world.slow[i] then 4 else world.terrain[i]
				if t > 0 then
					counts[t] += 1
				end
			end
		end
		local best, bestCount = 0, BLOCK * BLOCK // 2 - 1
		for t = 1, 5 do
			if counts[t] > bestCount then
				best, bestCount = t, counts[t]
			end
		end
		return best
	end
	for bz = 0, blocks - 1 do
		local runStart, runType = nil, 0
		for bx = 0, blocks do
			local t = if bx < blocks then blockType(bx, bz) else 0
			if t ~= runType then
				if runStart and runType > 0 then
					local frame = Ui.make("Frame", {
						BackgroundColor3 = colors[runType],
						BorderSizePixel = 0,
						ZIndex = 2,
						Parent = refs.area,
					}) :: Frame
					placeRect(
						frame,
						-half + runStart * BLOCK * c,
						-half + bz * BLOCK * c,
						-half + bx * BLOCK * c,
						-half + (bz + 1) * BLOCK * c
					)
					table.insert(terrainFrames, frame)
				end
				runStart, runType = bx, t
			end
		end
	end
	-- Roads
	local scale = refs.area.AbsoluteSize.X / WORLD
	for _, p in WorldGen.layout(world.seed).paths do
		for i = 1, #p.pts - 1 do
			local a, b = p.pts[i], p.pts[i + 1]
			local ax, ay = toMap(a.x, a.z)
			local bx, by = toMap(b.x, b.z)
			local len = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
			local frame = Ui.make("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset((ax + bx) / 2, (ay + by) / 2),
				Size = UDim2.fromOffset(len + 2, math.max(2, p.width * 1.4 * scale)),
				Rotation = math.deg(math.atan2(by - ay, bx - ax)),
				BackgroundColor3 = if desert then DESERT_ROAD else ROAD,
				BackgroundTransparency = 0.35,
				BorderSizePixel = 0,
				ZIndex = 2,
				Parent = refs.area,
			}) :: Frame
			table.insert(terrainFrames, frame)
		end
	end
	terrainDirty = false
	terrainBuiltAt = os.clock()
	terrainSize = refs.area.AbsoluteSize.X
	local fx, fz = forward()
	terrainForward = fx .. ":" .. fz
end

local function tapAt(px: number, py: number)
	local x, z = toWorld(px, py)
	-- Placing an ally signal: the tap marks the point, whatever the map mode.
	if Controller.signalPick then
		MapPanel.setOpen(false)
		Controller.signal(Controller.signalPick, x, z)
		return
	end
	if mode == "Inspect" then
		CameraController.inspect(Vector3.new(x, 0, z))
		MapPanel.setOpen(false)
		return
	end
	-- Own squads are tiny on the map: pick them with a finger-sized radius.
	local best, bestD = nil, 12
	for _, squad in MatchStore.mySquads() do
		local sx, sy = toMap(squad.x, squad.z)
		local d = math.sqrt((sx - px) ^ 2 + (sy - py) ^ 2)
		if d < bestD then
			best, bestD = squad, d
		end
	end
	if best then
		Controller.selectSquad(best.id)
		return
	end
	-- Beacons: a generous radius too.
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local bx, by = toMap(node.x, node.z)
		if math.sqrt((bx - px) ^ 2 + (by - py) ^ 2) < 18 then
			Controller.orderTo(id)
			return
		end
	end
	-- Bandit camps: the selected army goes to clear them.
	for _, camp in (MatchStore.state and MatchStore.state.camps) or {} do
		local cx, cy = toMap(camp.x, camp.z)
		if camp.alive and math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2) < 16 then
			Controller.orderAttackCamp(camp.id)
			return
		end
	end
	local cargo = MatchStore.state and MatchStore.state.cargo
	if cargo and not cargo.carrier then
		local cx, cy = toMap(cargo.x, cargo.z)
		if math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2) < 16 then
			Controller.orderTo(RulesConfig.cargoTargetId)
			return
		end
	end
	if MapPanel.onWorldTap then
		MapPanel.onWorldTap(Vector3.new(x, 0, z))
	end
end

-- Stage 8p: the fights going on now: squads of different teams within reach of each other,
-- merged into one mark per place. { x, z, mine } (mine: one of my squads is in it).
function MapPanel.battles(state, mine: number?): { { x: number, z: number, mine: boolean } }
	local marks = {}
	local squads = state.squads or {}
	for i = 1, #squads do
		local a = squads[i]
		for j = i + 1, #squads do
			local b = squads[j]
			if a.seat ~= b.seat and not MatchStore.isAlly(a.seat, b.seat) then
				local dx, dz = a.x - b.x, a.z - b.z
				if dx * dx + dz * dz < 26 * 26 then
					local x, z = (a.x + b.x) / 2, (a.z + b.z) / 2
					local merged = false
					for _, m in marks do
						if (m.x - x) ^ 2 + (m.z - z) ^ 2 < 30 * 30 then
							merged = true
							m.mine = m.mine or a.seat == mine or b.seat == mine
							break
						end
					end
					if not merged then
						table.insert(marks, { x = x, z = z, mine = a.seat == mine or b.seat == mine })
					end
				end
			end
		end
	end
	return marks
end

function MapPanel.start()
	gui = Ui.screen("FB_Map", 8, Players.LocalPlayer:WaitForChild("PlayerGui"))
	gui.Enabled = false
	local panel = Ui.make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.52),
		Size = UDim2.fromOffset(440, 500),
		BackgroundColor3 = Ui.colors.panel,
		BackgroundTransparency = 0.05,
		Parent = gui,
	}, { Ui.corner(16) })
	refs.pad = Ui.padding(10)
	refs.pad.Parent = panel
	Art.skin(panel, "kit_wood", 22)
	refs.panel = panel
	refs.title = Ui.label({
		Size = UDim2.fromOffset(90, 44),
		FontFace = Ui.fontBold,
		TextSize = 18,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = panel,
	})
	refs.orderMode = Ui.button({ Position = UDim2.fromOffset(92, 0), Size = UDim2.fromOffset(120, 44), Parent = panel })
	refs.inspectMode =
		Ui.button({ Position = UDim2.fromOffset(218, 0), Size = UDim2.fromOffset(120, 44), Parent = panel })
	refs.close = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(48, 44),
		Text = "×",
		Parent = panel,
	})
	refs.area = Ui.make("TextButton", {
		Name = "Area",
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 1, -82),
		BackgroundColor3 = GROUND,
		AutoButtonColor = false,
		Text = "",
		ClipsDescendants = true,
		Parent = panel,
	}, { Ui.corner(10) }) :: TextButton
	Ui.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = refs.area })
	-- stage 8u: the kit's gold frame around the corner minimap
	refs.frame = Ui.make("ImageLabel", {
		Name = "MiniFrame",
		Position = UDim2.fromOffset(-3, -3),
		Size = UDim2.new(1, 6, 1, 6),
		BackgroundTransparency = 1,
		ZIndex = 15,
		Active = false,
		Parent = panel,
	}) :: ImageLabel
	local framePiece = Art.piece("hud_minimap_frame")
	if framePiece and Art.apply(refs.frame, "hud_minimap_frame") then
		Art.sliceScale(refs.frame, framePiece, 14)
	end
	-- the minimap's corner button: the big map
	refs.expand = Ui.button({
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -2, 0, 2),
		Size = UDim2.fromOffset(30, 30),
		Text = "⤢",
		TextSize = 18,
		ZIndex = 20,
		Parent = panel,
	})
	refs.expand.Activated:Connect(function()
		MapPanel.setOpen(true)
	end)
	refs.hint = Ui.label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 28),
		TextSize = 13,
		TextWrapped = true, -- stage 9g: a long hint takes two lines, never runs out of the panel
		TextColor3 = Ui.colors.textDim,
		Parent = panel,
	})
	refs.hint.TextScaled = true
	Ui.make("UITextSizeConstraint", { MaxTextSize = 13, MinTextSize = 8, Parent = refs.hint })
	for _, id in MapConfig.beaconIds do
		local node = MapConfig.node(id)
		local frame = dot(if node.kind == "Center" then 26 else 20, 6, true)
		local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, 0.1)
		stroke.Parent = frame
		local label = Ui.label({
			Size = UDim2.fromScale(1, 1),
			TextSize = 11,
			FontFace = Ui.fontBold,
			ZIndex = 7,
			Parent = frame,
		})
		beaconDots[id] = { frame = frame, stroke = stroke, label = label, node = node }
	end
	refs.cargo = dot(18, 9, true)
	refs.cargo.BackgroundColor3 = Color3.fromRGB(120, 230, 255)
	refs.commander = dot(12, 10, true)
	refs.commander.BackgroundColor3 = Color3.new(1, 1, 1)
	refs.view = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(40, 30),
		BackgroundTransparency = 1,
		ZIndex = 11,
		Parent = refs.area,
	})
	Ui.stroke(Color3.new(1, 1, 1), 1.5, 0.3).Parent = refs.view

	refs.orderMode.Activated:Connect(function()
		mode = "Order"
	end)
	refs.inspectMode.Activated:Connect(function()
		mode = "Inspect"
	end)
	refs.close.Activated:Connect(function()
		MapPanel.setOpen(false)
	end)
	refs.area.InputBegan:Connect(function(input)
		local t = input.UserInputType
		local rel = Vector2.new(input.Position.X, input.Position.Y) - refs.area.AbsolutePosition
		if mini then
			-- the minimap: look there (left click, tap) or send the army there (right click)
			if t == Enum.UserInputType.MouseButton2 then
				if MapPanel.onWorldTap then
					local x, z = toWorld(rel.X, rel.Y)
					MapPanel.onWorldTap(Vector3.new(x, 0, z))
				end
			elseif t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
				local x, z = toWorld(rel.X, rel.Y)
				CameraController.inspect(Vector3.new(x, 0, z))
			end
			return
		end
		if t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch then
			return
		end
		tapAt(rel.X, rel.Y)
	end)
	MatchStore.worldChanged:connect(function()
		terrainDirty = true
		terrainBuiltAt = -math.huge -- a new world (maybe another map): redraw at once
	end)
	MatchStore.treesCut:connect(function()
		terrainDirty = true
	end)
end

function MapPanel.setOpen(value: boolean)
	open = value
	if open then
		mode = "Order"
	end
end

function MapPanel.toggle()
	MapPanel.setOpen(not open)
end

function MapPanel.isOpen(): boolean
	return open
end

local function syncDots(map: { [number]: Frame }, seen: { [number]: boolean })
	for id, frame in map do
		if not seen[id] then
			frame:Destroy()
			map[id] = nil
		end
	end
end

function MapPanel.update()
	local state = MatchStore.state
	local running = state ~= nil and state.phase == "Running"
	if not running then
		open = false
	end
	-- stage 8p: closed, the map is the corner minimap
	gui.Enabled = running and (open or MapPanel.miniShown)
	if not gui.Enabled then
		return
	end
	mini = not open
	local viewport = Workspace.CurrentCamera.ViewportSize
	refs.title.Visible = not mini
	refs.orderMode.Visible = not mini
	refs.inspectMode.Visible = not mini
	refs.close.Visible = not mini
	refs.hint.Visible = not mini
	refs.expand.Visible = mini
	refs.frame.Visible = mini
	if mini then
		-- stage 8u: the HUD tells where its corner is (the kit's layout, scaled with the HUD)
		local place = miniPlace
		local side = if place then place.side else math.floor(math.clamp(viewport.Y * 0.28, 140, 270)) + 12
		local pad = math.max(4, math.floor(side * 0.045))
		refs.panel.AnchorPoint = Vector2.new(0, 1)
		refs.panel.Position = if place then UDim2.new(0, place.x, 1, -place.bottom) else UDim2.new(0, 10, 1, -10)
		refs.panel.Size = UDim2.fromOffset(side, side)
		refs.pad.PaddingTop, refs.pad.PaddingBottom = UDim.new(0, pad), UDim.new(0, pad)
		refs.pad.PaddingLeft, refs.pad.PaddingRight = UDim.new(0, pad), UDim.new(0, pad)
		refs.area.AnchorPoint = Vector2.zero
		refs.area.Position = UDim2.new()
		refs.area.Size = UDim2.fromScale(1, 1)
	else
		-- Fit the panel into the screen (phones in landscape are short).
		local side = math.clamp(viewport.Y - 150, 220, 520)
		refs.panel.AnchorPoint = Vector2.new(0.5, 0.5)
		refs.panel.Position = UDim2.fromScale(0.5, 0.52)
		local width = math.max(side, 360)
		refs.panel.Size = UDim2.fromOffset(width, side + 82)
		refs.pad.PaddingTop, refs.pad.PaddingBottom = UDim.new(0, 10), UDim.new(0, 10)
		refs.pad.PaddingLeft, refs.pad.PaddingRight = UDim.new(0, 10), UDim.new(0, 10)
		-- stage 9g: the square map in the middle (on a phone it sat on the left of a wider
		-- panel), the two tabs share the row between the title and the close button (the
		-- second one went under ✕)
		refs.area.AnchorPoint = Vector2.new(0.5, 0)
		refs.area.Position = UDim2.new(0.5, 0, 0, 52)
		refs.area.Size = UDim2.new(1, 0, 1, -82)
		local inner = width - 20
		local titleW = if inner >= 400 then 90 else 76
		local tabW = math.floor((inner - titleW - 2 - 48 - 12) / 2)
		refs.title.Size = UDim2.fromOffset(titleW, 44)
		refs.orderMode.Position = UDim2.fromOffset(titleW + 2, 0)
		refs.orderMode.Size = UDim2.fromOffset(tabW, 44)
		refs.inspectMode.Position = UDim2.fromOffset(titleW + 2 + tabW + 6, 0)
		refs.inspectMode.Size = UDim2.fromOffset(tabW, 44)
	end

	refs.title.Text = Lang.t("map.button")
	refs.orderMode.Text = Lang.t("map.order")
	refs.inspectMode.Text = Lang.t("map.inspect")
	refs.orderMode.BackgroundColor3 = if mode == "Order" then Color3.fromRGB(70, 150, 80) else Ui.colors.panelLight
	refs.inspectMode.BackgroundColor3 = if mode == "Inspect" then Color3.fromRGB(70, 110, 170) else Ui.colors.panelLight
	refs.hint.Text = Lang.t(if mode == "Order" then "map.hintOrder" else "map.hintInspect")

	local fx, fz = forward()
	local size = refs.area.AbsoluteSize.X
	if
		size > 0
		and (
			math.abs(size - terrainSize) > 1
			or terrainForward ~= fx .. ":" .. fz
			or (terrainDirty and os.clock() - terrainBuiltAt > 3)
		)
	then
		rebuildTerrain()
	end
	local scale = size / WORLD
	local mine = MatchStore.mySeat()
	-- marks shrink with the minimap, never below what a finger or an eye can find
	local k = math.clamp(size / 420, 0.5, 1)

	for id, entry in beaconDots do
		local d = math.floor((if entry.node.kind == "Center" then 26 else 20) * k + 0.5)
		entry.frame.Size = UDim2.fromOffset(d, d)
		entry.label.TextSize = math.max(8, math.floor(11 * k + 0.5))
		placeAt(entry.frame, entry.node.x, entry.node.z)
		local beacon = MatchStore.beacon(id)
		local owner = beacon and MatchStore.seat(beacon.owner)
		entry.frame.BackgroundColor3 = if owner then Ui.sideColor(owner.side) else Color3.fromRGB(230, 225, 210)
		entry.label.Text = if beacon and beacon.status == "Locked" then "🔒" else "🚩"
		local contested = beacon and beacon.status == "Contested"
		local capturing = beacon and beacon.status == "Capturing"
		entry.stroke.Color = if contested
			then (if math.sin(os.clock() * 10) > 0 then Ui.colors.contested else Color3.new(1, 1, 1))
			elseif capturing then Ui.colors.accent
			else Color3.new(0, 0, 0)
		-- stage 8p: a beacon being taken pulses (bigger, thicker edge): seen on the minimap too
		if contested or capturing then
			local grow = 1 + (math.sin(os.clock() * 7) + 1) * 0.18
			entry.frame.Size = UDim2.fromOffset(math.floor(d * grow), math.floor(d * grow))
			entry.stroke.Thickness = 3
		else
			entry.stroke.Thickness = 2
		end
	end

	-- stage 8p: fights going on now: a ⚔ flashing (red where my squads fight)
	local battles = MapPanel.battles(state, mine)
	for i, b in battles do
		local mark = battleMarks[i]
		if not mark or not mark.Parent then
			mark = Ui.label({
				AnchorPoint = Vector2.new(0.5, 0.5),
				Text = "⚔",
				FontFace = Ui.fontBold,
				TextStrokeTransparency = 0.2,
				ZIndex = 12,
				BackgroundTransparency = 0.25,
				Parent = refs.area,
			})
			Ui.corner(20).Parent = mark
			battleMarks[i] = mark
		end
		local pulse = math.floor((18 + (math.sin(os.clock() * 9 + i) + 1) * 4) * k + 4)
		mark.Size = UDim2.fromOffset(pulse, pulse)
		mark.TextSize = math.max(10, math.floor(pulse * 0.7))
		mark.BackgroundColor3 = if b.mine then Ui.colors.bad else Color3.fromRGB(230, 150, 60)
		mark.TextColor3 = Color3.new(1, 1, 1)
		placeAt(mark, b.x, b.z)
		mark.Visible = true
	end
	for i = #battles + 1, #battleMarks do
		battleMarks[i].Visible = false
	end

	-- A pulsing ring where my camp was attacked last (for 20 s).
	if not alertRing or not alertRing.Parent then
		alertRing = dot(18, 9, true)
		alertRing.BackgroundTransparency = 1
		local stroke = Ui.stroke(Ui.colors.bad, 3, 0)
		stroke.Parent = alertRing
	end
	local alertAge = os.clock() - MatchStore.alertTime
	if MatchStore.alertAt and alertAge <= 20 then
		local pulse = 14 + (math.sin(os.clock() * 8) + 1) * 6
		alertRing.Size = UDim2.fromOffset(pulse, pulse)
		placeAt(alertRing, MatchStore.alertAt.X, MatchStore.alertAt.Z)
		alertRing.Visible = true
	else
		alertRing.Visible = false
	end

	-- Ally signals: an icon in the signal's colour, pulsing.
	for i, signal in MatchStore.signals do
		local mark = signalMarks[i]
		if not mark or not mark.Parent then
			mark = Ui.label({
				AnchorPoint = Vector2.new(0.5, 0.5),
				Size = UDim2.fromOffset(26, 26),
				TextSize = 20,
				ZIndex = 10,
				BackgroundTransparency = 0.2,
				Parent = refs.area,
			})
			Ui.corner(13).Parent = mark
			signalMarks[i] = mark
		end
		local seat = MatchStore.seat(signal.seat)
		mark.Text = Ui.signalIcons[signal.kind] or "📍"
		mark.BackgroundColor3 = Ui.sideColor(seat and seat.side)
		local pulse = 24 + (math.sin(os.clock() * 6) + 1) * 3
		mark.Size = UDim2.fromOffset(pulse, pulse)
		placeAt(mark, signal.x, signal.z)
		mark.Visible = true
	end
	for i = #MatchStore.signals + 1, #signalMarks do
		signalMarks[i].Visible = false
	end

	-- Mines
	local world = MatchStore.world
	if world then
		local seen = {}
		for _, m in world.mines do
			seen[m.id] = true
			local frame = mineDots[m.id]
			if not frame then
				frame = dot(math.max(5, m.size * MapConfig.cellSize * scale), 4, false)
				frame.BackgroundColor3 = Color3.fromRGB(246, 200, 64)
				mineDots[m.id] = frame
			end
			placeAt(frame, m.x, m.z)
			local gold = MatchStore.mineGold(m.id)
			frame.BackgroundTransparency = if gold == 0 then 0.7 else 0
		end
		syncDots(mineDots, seen)
	end

	-- Buildings
	local seenB = {}
	local c = MapConfig.cellSize
	for _, b in state.buildings do
		seenB[b.id] = true
		local frame = buildingDots[b.id]
		if not frame then
			frame = Ui.make("Frame", { BorderSizePixel = 0, ZIndex = 5, Parent = refs.area }) :: Frame
			local seat = MatchStore.seat(b.seat)
			frame.BackgroundColor3 = Ui.sideColor(seat and seat.side)
			if b.btype == "TownHall" then
				Ui.stroke(Color3.new(1, 1, 1), 2, 0).Parent = frame
			end
			buildingDots[b.id] = frame
		end
		local s = RulesConfig.buildings[b.btype].size
		local x0, z0 = -MapConfig.halfSize + b.cx * c, -MapConfig.halfSize + b.cz * c
		placeRect(frame, x0, z0, x0 + s * c, z0 + s * c)
		frame.BackgroundTransparency = if b.built then 0 else 0.5
	end
	syncDots(buildingDots, seenB)

	-- Squads
	local seenS = {}
	for _, squad in state.squads do
		seenS[squad.id] = true
		local frame = squadDots[squad.id]
		if not frame then
			local own = squad.seat == mine
			frame = dot(if own then 9 else 7, 8, true)
			local seat = MatchStore.seat(squad.seat)
			frame.BackgroundColor3 = Ui.sideColor(seat and seat.side)
			Ui.stroke(if own then Color3.new(1, 1, 1) else Color3.new(0, 0, 0), 1.5, 0).Parent = frame
			squadDots[squad.id] = frame
		end
		local x, z = MatchStore.squadPose(squad.id)
		local d = math.max(5, math.floor((if squad.seat == mine then 9 else 7) * math.max(k, 0.7) + 0.5))
		frame.Size = UDim2.fromOffset(d, d)
		placeAt(frame, x or squad.x, z or squad.z)
	end
	syncDots(squadDots, seenS)

	-- Bandit camps
	for _, camp in state.camps or {} do
		local entry = campDots[camp.id]
		if not entry then
			local frame = dot(22, 6, true)
			frame.BackgroundColor3 = Color3.fromRGB(70, 45, 35)
			local stroke = Ui.stroke(Color3.fromRGB(220, 160, 90), 2, 0.1)
			stroke.Parent = frame
			local label = Ui.label({
				Size = UDim2.fromScale(1, 1),
				TextSize = 11,
				FontFace = Ui.fontBold,
				ZIndex = 7,
				Parent = frame,
			})
			local sub = Ui.label({
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 1, 1),
				Size = UDim2.fromOffset(60, 12),
				TextSize = 10,
				TextStrokeTransparency = 0.4,
				ZIndex = 7,
				Parent = frame,
			})
			entry = { frame = frame, label = label, sub = sub }
			campDots[camp.id] = entry
		end
		local cd = math.floor(22 * k + 0.5)
		entry.frame.Size = UDim2.fromOffset(cd, cd)
		entry.label.TextSize = math.max(8, math.floor(11 * k + 0.5))
		entry.sub.Visible = not mini
		placeAt(entry.frame, camp.x, camp.z)
		entry.frame.BackgroundTransparency = if camp.alive then 0 else 0.6
		entry.label.Text = if not camp.alive then "⏳" elseif camp.kind == "Gold" then "💰" else "⭐"
		if camp.alive then
			entry.sub.Text = ""
		else
			local left = math.max(0, (camp.respawnTick - MatchStore.estimateTick()) * RulesConfig.tickSeconds)
			entry.sub.Text = Lang.formatTime(left)
		end
	end

	-- Cargo, commander and the camera view
	local cargo = state.cargo
	refs.cargo.Visible = cargo ~= nil
	if cargo then
		local x, z = cargo.x, cargo.z
		if cargo.carrier then
			local px, pz = MatchStore.squadPose(cargo.carrier)
			x, z = px or x, pz or z
		end
		placeAt(refs.cargo, x, z)
	end
	local character = Players.LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	refs.commander.Visible = root ~= nil
	if root then
		placeAt(refs.commander, root.Position.X, root.Position.Z)
	end
	local camera = Workspace.CurrentCamera
	local focus = camera.Focus.Position
	placeAt(refs.view, focus.X, focus.Z)
	-- the camera's ground footprint, wider when zoomed out
	local height = math.max(20, camera.CFrame.Position.Y - focus.Y)
	refs.view.Size = UDim2.fromOffset(math.max(10, height * 1.6 * scale), math.max(8, height * 1.05 * scale))
end

function MapPanel.clear()
	for _, entry in campDots do
		entry.frame:Destroy()
	end
	campDots = {}
	syncDots(squadDots, {})
	syncDots(buildingDots, {})
	syncDots(mineDots, {})
	for _, mark in battleMarks do
		mark:Destroy()
	end
	battleMarks = {}
	terrainDirty = true
	open = false
end

-- Whether the closed map shows as the corner minimap (the settings may turn it off).
MapPanel.miniShown = true

-- Where the corner minimap sits, in pixels from the bottom left corner (the HUD, stage 8u).
function MapPanel.placeMini(x: number, bottom: number, side: number)
	miniPlace = { x = math.floor(x), bottom = math.floor(bottom), side = math.floor(side) }
end

return MapPanel
