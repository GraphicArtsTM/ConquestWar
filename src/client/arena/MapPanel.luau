--!nonstrict
-- Simple arena map with two labelled modes.
--   Order:   tap a beacon, your own camp or the cargo to send the selected squads there;
--            tap one of your squads to select its card.
--   Inspect: tap anywhere (or a camp / squad) to move the camera there; the HUD then shows
--            "To commander". The map is rotated like the camera: your camp at the bottom.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapConfig = require(Shared:WaitForChild("MapConfig"))
local RulesConfig = require(Shared:WaitForChild("RulesConfig"))

local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)

local MapPanel = {}

local WORLD = MapConfig.arenaSize + 20 -- studs shown across the map

local gui: ScreenGui
local refs = {}
local open = false
local mode = "Order" -- "Order" | "Inspect"
local nodeButtons: { [string]: any } = {}
local squadDots: { [number]: any } = {}
local onCargoTap: () -> () = function() end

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

local function act(kind: string, id: any, worldX: number?, worldZ: number?)
	if mode == "Inspect" then
		if worldX and worldZ then
			CameraController.inspect(Vector3.new(worldX, 0, worldZ))
			MapPanel.setOpen(false)
		end
		return
	end
	if kind == "node" then
		local node = MapConfig.node(id)
		if node.kind == "Base" then
			if node.seat == MatchStore.mySeat() then
				Controller.orderTo(id)
			end
		elseif node.kind ~= "Junction" then
			Controller.orderTo(id)
		end
	elseif kind == "squad" then
		Controller.selectSquadId(id)
	elseif kind == "cargo" then
		onCargoTap()
	end
end

local function circleButton(size: number, zIndex: number): TextButton
	local button = Ui.make("TextButton", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = Ui.colors.panelLight,
		AutoButtonColor = true,
		Text = "",
		FontFace = Ui.fontBold,
		TextSize = 14,
		TextColor3 = Color3.new(1, 1, 1),
		ZIndex = zIndex,
		Parent = refs.area,
	}) :: TextButton
	Ui.corner(size).Parent = button
	return button
end

local function buildStatic()
	-- Roads
	for _, edge in MapConfig.edges do
		local road = Ui.make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = Color3.fromRGB(206, 182, 136),
			BorderSizePixel = 0,
			ZIndex = 2,
			Parent = refs.area,
		})
		nodeButtons["road:" .. edge.a .. edge.b] = { road = road, edge = edge }
	end
	for _, node in MapConfig.nodes do
		local size = if node.kind == "Center"
			then 46
			elseif node.kind == "Beacon" then 38
			elseif node.kind == "Base" then 40
			else 10
		local button = circleButton(size, if node.kind == "Junction" then 3 else 4)
		if node.kind == "Junction" then
			button.BackgroundColor3 = Color3.fromRGB(206, 182, 136)
			button.Active = false
			button.AutoButtonColor = false
		end
		if node.kind == "Base" then
			button:FindFirstChildOfClass("UICorner").CornerRadius = UDim.new(0, 8)
		end
		local stroke = Ui.stroke(Color3.new(1, 1, 1), 3, 0.2)
		stroke.Parent = button
		local id = node.id
		button.Activated:Connect(function()
			act("node", id, node.x, node.z)
		end)
		nodeButtons[id] = { button = button, stroke = stroke, node = node }
	end
	refs.cargo = circleButton(34, 6)
	refs.cargo.Text = "💎"
	refs.cargo.TextSize = 20
	refs.cargo.BackgroundColor3 = Color3.fromRGB(20, 70, 90)
	refs.cargo.Activated:Connect(function()
		local pos = MatchStore.state and MatchStore.state.cargo
		act("cargo", nil, pos and pos.x, pos and pos.z)
	end)
	refs.commander = Ui.make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = Color3.new(1, 1, 1),
		ZIndex = 7,
		Parent = refs.area,
	}, { Ui.corner(8) })
end

function MapPanel.start(cargoTap: () -> ())
	onCargoTap = cargoTap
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
	}, { Ui.corner(16), Ui.padding(10) })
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
		Text = "✕",
		Parent = panel,
	})
	refs.area = Ui.make("TextButton", {
		Name = "Area",
		Position = UDim2.fromOffset(0, 52),
		Size = UDim2.new(1, 0, 1, -82),
		BackgroundColor3 = Color3.fromRGB(104, 150, 82),
		AutoButtonColor = false,
		Text = "",
		ClipsDescendants = true,
		Parent = panel,
	}, { Ui.corner(10) }) :: TextButton
	Ui.make("UIAspectRatioConstraint", { AspectRatio = 1, Parent = refs.area })
	refs.hint = Ui.label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, 0),
		Size = UDim2.new(1, 0, 0, 24),
		TextSize = 13,
		TextColor3 = Ui.colors.textDim,
		Parent = panel,
	})
	buildStatic()

	refs.orderMode.Activated:Connect(function()
		mode = "Order"
	end)
	refs.inspectMode.Activated:Connect(function()
		mode = "Inspect"
	end)
	refs.close.Activated:Connect(function()
		MapPanel.setOpen(false)
	end)
	-- A tap on empty map area: only Inspect mode reacts (never sends an order).
	refs.area.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if mode ~= "Inspect" or (t ~= Enum.UserInputType.MouseButton1 and t ~= Enum.UserInputType.Touch) then
			return
		end
		local rel = Vector2.new(input.Position.X, input.Position.Y) - refs.area.AbsolutePosition
		local x, z = toWorld(rel.X, rel.Y)
		act("ground", nil, x, z)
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

local function placeAt(guiObject: GuiObject, x: number, z: number)
	local px, py = toMap(x, z)
	guiObject.Position = UDim2.fromOffset(px, py)
end

function MapPanel.update()
	local state = MatchStore.state
	local running = state ~= nil and state.phase == "Running" and MatchStore.mySeat() ~= nil
	if not running then
		open = false
	end
	gui.Enabled = open
	if not open then
		return
	end
	-- Fit the panel into the screen (phones in landscape are short).
	local viewport = Workspace.CurrentCamera.ViewportSize
	local side = math.clamp(viewport.Y - 150, 220, 460)
	refs.panel.Size = UDim2.fromOffset(math.max(side, 360), side + 82)

	refs.title.Text = Lang.t("map.button")
	refs.orderMode.Text = Lang.t("map.order")
	refs.inspectMode.Text = Lang.t("map.inspect")
	refs.orderMode.BackgroundColor3 = if mode == "Order" then Color3.fromRGB(70, 150, 80) else Ui.colors.panelLight
	refs.inspectMode.BackgroundColor3 = if mode == "Inspect" then Color3.fromRGB(70, 110, 170) else Ui.colors.panelLight
	refs.hint.Text = Lang.t(if mode == "Order" then "map.hintOrder" else "map.hintInspect")

	local size = refs.area.AbsoluteSize.X
	local scale = size / WORLD
	for key, entry in nodeButtons do
		if entry.road then
			local a, b = MapConfig.node(entry.edge.a), MapConfig.node(entry.edge.b)
			local ax, ay = toMap(a.x, a.z)
			local bx, by = toMap(b.x, b.z)
			local length = math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
			entry.road.Position = UDim2.fromOffset((ax + bx) / 2, (ay + by) / 2)
			entry.road.Size = UDim2.fromOffset(length, math.max(3, MapConfig.roadWidth * scale * 0.6))
			entry.road.Rotation = math.deg(math.atan2(by - ay, bx - ax))
		else
			local node = entry.node
			placeAt(entry.button, node.x, node.z)
			if node.kind == "Base" then
				local seat = MatchStore.seat(node.seat)
				entry.button.BackgroundColor3 = Ui.sideColor(seat and seat.side)
				entry.button.Text = Ui.sideSymbol(seat and seat.side)
				entry.stroke.Transparency = if node.seat == MatchStore.mySeat() then 0 else 0.7
			elseif node.kind ~= "Junction" then
				local beacon = MatchStore.beacon(key)
				local owner = beacon and MatchStore.seat(beacon.owner)
				entry.button.BackgroundColor3 = if owner then Ui.sideColor(owner.side) else Ui.colors.panelLight
				entry.button.Text = if beacon and beacon.status == "Locked"
					then "🔒"
					else "+" .. (if node.kind == "Center"
						then RulesConfig.centerBeaconPoints
						else RulesConfig.sideBeaconPoints)
				local contested = beacon and beacon.status == "Contested"
				entry.stroke.Color = if contested
					then (if math.sin(os.clock() * 10) > 0 then Ui.colors.contested else Color3.new(1, 1, 1))
					elseif beacon and beacon.status == "Capturing" then Ui.colors.accent
					else Color3.new(1, 1, 1)
			end
		end
	end

	-- Squads
	local seen = {}
	local mine = MatchStore.mySeat()
	for _, squad in state.squads do
		seen[squad.id] = true
		local dot = squadDots[squad.id]
		if not dot then
			local own = squad.seat == mine
			local button = circleButton(if own then 22 else 14, 5)
			local seat = MatchStore.seat(squad.seat)
			button.BackgroundColor3 = Ui.sideColor(seat and seat.side)
			button.Text = if own then tostring(squad.slot) else ""
			button.TextSize = 13
			local stroke = Ui.stroke(Color3.new(1, 1, 1), 2, if own then 0 else 0.5)
			stroke.Parent = button
			local id = squad.id
			button.Activated:Connect(function()
				local current = nil
				for _, s in MatchStore.state.squads do
					if s.id == id then
						current = s
					end
				end
				if current then
					act(if current.seat == MatchStore.mySeat() then "squad" else "enemy", id, current.x, current.z)
				end
			end)
			dot = { button = button }
			squadDots[squad.id] = dot
		end
		local x, z = MatchStore.squadPose(squad.id)
		placeAt(dot.button, x or squad.x, z or squad.z)
	end
	for id, dot in squadDots do
		if not seen[id] then
			dot.button:Destroy()
			squadDots[id] = nil
		end
	end

	-- Cargo and commander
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
end

function MapPanel.clear()
	for id, dot in squadDots do
		dot.button:Destroy()
		squadDots[id] = nil
	end
	open = false
end

return MapPanel
