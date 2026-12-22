--!nocheck
-- Builds one screen of the game's interface headless and dumps what Roblox would draw
-- (stage 8k): `lune run scripts/ui/preview.luau <screen> <out.json>`, then
-- `node scripts/ui/render.js <out.json> <out.png>` paints it. Screens: menu, search,
-- shop[:tab], career[:tab], settings[:tab], party, search, custom, results, hud.

local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

local Sandbox = require("./sandbox")

local screen = process.args[1] or "menu"
local out = process.args[2] or "preview.json"
local lang = process.args[3] or "ru"

local root = process.cwd
Sandbox.mountProject(root)
local env = Sandbox.env
local Enum = env.Enum

local now = env.os.time()

-- A player some days into the game: a level, Embers, keys, a pass, a few matches.
local Profile = Sandbox.require("Shared.Profile")
local Catalog = Sandbox.require("Shared.Catalog")
local data = Profile.new(now - 86400 * 20)
data.xp = 6840
data.embers = 12450
data.keys.field = 3
data.tutorialDone = true
pcall(function()
	data.owned = data.owned or {}
end)
-- UI_FRAME=frame_ember shows the profile in a shop frame (stage 8l)
local frameId = process.env.UI_FRAME
if frameId and frameId ~= "" then
	table.insert(data.owned, frameId)
	data.equipped.frame = frameId
end
-- UI_PASS_XP=62000 shows the battle pass that far (premium on): its end and the bonus chests (8r)
local passXp = tonumber(process.env.UI_PASS_XP)
if passXp then
	Profile.syncPass(data, now)
	data.pass.premium = true
	Profile.passProgress(data, now, passXp)
end
local view = Profile.view(data, 1309714966, now)
view.loaded = true
-- a few finished matches for the statistics page
view.history = {
	{ at = now - 3600, mode = "quick_ffa", map = "valley", place = 1, seats = 4, xp = 320 },
	{ at = now - 7200, mode = "quick_2v2", map = "frost", place = 2, seats = 4, xp = 180, quests = 1 },
	{ at = now - 86400, mode = "ranked_duel", map = "isthmus", place = 1, seats = 2, xp = 0, rating = 24 },
	{ at = now - 90000, mode = "quick_ffa", map = "valley", place = 4, seats = 4, xp = 60 },
	{ at = now - 99000, mode = "ranked_duel", map = "isthmus", place = 2, seats = 2, xp = 0, rating = -18 },
}

-- A made-up leaderboard and shop answers: requests to the server answer at once.
local ClientNet = Sandbox.require("Arena.ClientNet")
local BOARD = {
	{ place = 1, userId = 1, name = "Amber", rating = 2480, level = 10 },
	{ place = 2, userId = 2, name = "Falcon", rating = 2360, level = 10 },
	{ place = 3, userId = 3, name = "Spark", rating = 2290, level = 9 },
	{ place = 4, userId = 4, name = "Bars", rating = 2210, level = 9 },
	{ place = 5, userId = 5, name = "Flint", rating = 2180, level = 9 },
	{ place = 6, userId = 6, name = "Rowan", rating = 2105, level = 8 },
}
ClientNet.request = function(name, payload, callback)
	if callback and name == ClientNet.C2S.RequestLeaderboard then
		callback({ ok = true, rows = BOARD, season = 1 })
	end
end

local MatchStore = Sandbox.require("Arena.MatchStore")
MatchStore.profile = view
MatchStore.lobby = {
	phase = if screen == "search" then "Queue" else "Idle",
	inQueue = screen == "search",
	queuedNames = if screen == "search" then { "GraphicArtsTM", "Niksh", "Chloe" } else {},
	inMatch = false,
	canRejoin = process.env.UI_REJOIN == "1", -- UI_REJOIN=1: the menu with "Return to match"
	queueMode = "ranked_ffa",
	teleporting = false,
	search = if screen == "search" then { searching = 3, waited = 12, window = 150, botsIn = 28 } else nil,
	party = if screen == "party" or screen == "invite"
		then {
			leader = true,
			size = 4,
			-- UI_PARTY=4: a full party of four (stage 9n)
			members = if process.env.UI_PARTY == "4"
				then {
					{ userId = 1309714966, name = "GraphicArtsTM", leader = true },
					{ userId = 2, name = "Niksh" },
					{ userId = 3, name = "Chloe" },
					{ userId = 4, name = "Falcon_The_Brave" },
				}
				else { { userId = 1309714966, name = "GraphicArtsTM", leader = true } },
			others = {
				{ userId = 2, name = "Niksh" },
				{ userId = 3, name = "Chloe", inParty = true },
				{ userId = 4, name = "Falcon_The_Brave" },
			},
			sent = { 4 },
			invite = if screen == "invite" then { userId = 2, name = "Niksh" } else nil,
		}
		else nil,
	custom = if screen == "custom"
		then {
			member = true,
			isHost = true,
			host = "GraphicArtsTM",
			members = { "GraphicArtsTM", "Niksh", "Chloe" },
			-- stage 9n: the seats in match order; UI_FORMAT=teams shows the teams
			seats = if process.env.UI_FORMAT == "teams"
				then {
					{ seat = 1, userId = 1309714966, name = "GraphicArtsTM", host = true, team = 1 },
					{ seat = 2, userId = 3, name = "Chloe", team = 1 },
					{ seat = 3, userId = 2, name = "Niksh", team = 2 },
					{ seat = 4, bot = true, team = 2 },
				}
				else {
					{ seat = 1, userId = 1309714966, name = "GraphicArtsTM", host = true },
					{ seat = 2, userId = 2, name = "Niksh" },
					{ seat = 3, userId = 3, name = "Chloe" },
					{ seat = 4, bot = true },
				},
			settings = {
				map = process.env.UI_MAP or "valley",
				format = process.env.UI_FORMAT or "ffa",
				fastBuild = true,
			},
		}
		else nil,
}

local Lang = Sandbox.require("Common.Lang")
pcall(function()
	Lang.set(lang)
end)

local started = {}
local function start(name: string, ...)
	local module = Sandbox.require("Arena." .. name)
	module.start(...)
	started[name] = module
	return module
end

local menuVisible = true
env.game:GetService("RunService").RenderStepped:Connect(function(dt)
	for name, module in started do
		if module.update then
			local ok, err = pcall(module.update, if name == "ShopView" or name == "CareerView" then menuVisible else dt)
			if not ok then
				Sandbox.warn(name .. ".update: " .. tostring(err))
			end
		end
	end
end)

local split = string.split(screen, ":")
local kind, tab = split[1], split[2]

if kind == "hud" or kind == "tags" then
	-- a real match: four seats, a minute of play, so the bars have something to show
	local MatchSim = Sandbox.require("Shared.Sim.MatchSim")
	-- stage 8x: hud:duel / hud:2v2 play those modes; late, board, beacon and elim play
	-- minutes first (8 of 12), so the armies, beacons and the score have grown
	local mode = if tab == "duel" then "ranked_duel" elseif tab == "2v2" then "quick_2v2" else nil
	local seats = { { mode = "Human", userId = 1, name = "GraphicArtsTM", side = 1 } }
	for seatId, name in { "Falcon", "Amber", "Spark" } do
		if mode ~= "ranked_duel" or seatId == 1 then
			table.insert(seats, { mode = "Bot", name = name, side = seatId + 1 })
		end
	end
	local sim = MatchSim.new({ matchId = "preview", seed = 1, seats = seats, mode = mode })
	local late = tab == "late" or tab == "board" or tab == "beacon" or tab == "elim"
	for _ = 1, if late then 4800 else 600 do
		MatchSim.step(sim)
	end
	MatchStore.applySnapshot({
		matchId = sim.matchId,
		protocol = 2,
		seed = sim.seed,
		yourSeat = 1,
		countdownEndsAt = 0,
		timeScale = 1,
		humansAtStart = 1,
		mode = mode, -- the server sends the mode too: 2 v 2 needs it for the ally's buttons
		map = sim.map,
		goneTrees = {},
		state = MatchSim.toNetState(sim),
	})
	start("Hud")
	start("MapPanel") -- stage 8p: the corner minimap
	local SocialView = start("SocialView") -- chat, signals, the scoreboard, the feed (8x)
	if tab == "build" then
		started.Hud.toggleBuildMenu()
	elseif tab == "hall" then
		for _, b in MatchStore.state.buildings do
			if b.seat == 1 and b.btype == "TownHall" then
				Sandbox.require("Arena.Controller").selectBuilding(b.id)
			end
		end
	elseif tab == "board" then
		SocialView.toggleBoard()
	elseif tab == "phrases" then
		SocialView.togglePhrases()
	elseif tab == "beacon" then
		local pick = nil
		for _, beacon in MatchStore.state.beacons do
			if beacon.owner == 1 then
				pick = beacon
			end
		end
		pick = pick or MatchStore.state.beacons[1]
		if pick then
			pick.owner = 1
			Sandbox.require("Arena.Controller").selectBeacon(pick.id)
		end
	elseif tab == "place" then
		local BuildMode = Sandbox.require("Arena.BuildMode")
		BuildMode.start()
		BuildMode.begin("House")
	elseif tab == "elim" then
		for _, seat in MatchStore.state.seats do
			if seat.id == 1 or seat.seatId == 1 then
				seat.alive = false
			end
		end
	end
	if kind == "tags" then
		-- stage 8p: the squad tags laid out flat: plain, selected, fighting, wounded
		local SquadView = start("SquadView")
		SquadView.update(0.1)
		local ids = {}
		local os = env.os
		for _, squad in MatchStore.state.squads do
			table.insert(ids, squad.id)
		end
		table.sort(ids)
		if ids[1] then
			SquadView.setSelection({ [ids[1]] = true })
		end
		if ids[2] then
			SquadView.visual(ids[2]).foeUntil = os.clock() + 60
			SquadView.visual(ids[2]).foe = ids[3]
		end
		for i, squad in MatchStore.state.squads do
			if i == 3 or i == 4 then
				squad.hp = math.floor(squad.maxHp * (if i == 3 then 0.45 else 0.2))
			end
		end
		SquadView.update(0.1)
		local Ui = Sandbox.require("Common.Ui")
		local UDim2, Color3 = env.UDim2, env.Color3
		local sheet = Ui.screen("FB_TagSheet", 20, Sandbox.playerGui)
		local back = Ui.make("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = Color3.fromRGB(96, 132, 70),
			Parent = sheet,
		})
		local n = 0
		for _, billboard in Sandbox.playerGui:GetChildren() do
			if billboard.ClassName == "BillboardGui" and string.sub(billboard.Name, 1, 5) == "Squad" then
				local holder = Ui.make("Frame", {
					Position = UDim2.fromOffset(40 + (n % 6) * 140, 40 + (n // 6) * 70),
					Size = billboard.Size,
					BackgroundTransparency = 1,
					Parent = back,
				})
				for _, child in billboard:GetChildren() do
					child.Parent = holder
				end
				n += 1
			end
		end
	end
else
	start("CareerView")
	start("ShopView")
	start("SettingsView")
	start("PartyView")
	start("MenuScreen", {
		training = function() end,
		needsTraining = function()
			return false
		end,
	})
	if kind == "results" then
		MatchStore.results = {
			matchId = "preview",
			yourSeat = 1,
			mode = "quick_2v2",
			map = "valley",
			result = {
				places = {
					{
						seatId = 1,
						side = 1,
						team = 1,
						name = "GraphicArtsTM",
						place = 1,
						alive = true,
						score = 100,
						gathered = 1840,
						kills = 42,
						razed = 3,
						deliveries = 2,
					},
					{
						seatId = 2,
						side = 2,
						team = 1,
						name = "Falcon",
						place = 1,
						alive = true,
						score = 86,
						gathered = 1500,
						kills = 30,
						razed = 2,
						deliveries = 1,
					},
					{
						seatId = 3,
						side = 3,
						team = 2,
						name = "Amber",
						place = 2,
						alive = false,
						eliminatedTick = 4800,
						score = 76,
						gathered = 1320,
						kills = 25,
						razed = 1,
						deliveries = 0,
					},
					{
						seatId = 4,
						side = 4,
						team = 2,
						name = "Spark",
						place = 2,
						alive = false,
						eliminatedTick = 4100,
						score = 51,
						gathered = 990,
						kills = 12,
						razed = 0,
						deliveries = 0,
					},
				},
			},
		}
		if tab == "ffa" then
			-- stage 9c: the game's own case, Frost Vale FFA, a player won, I am third
			MatchStore.results.mode = "quick_ffa"
			MatchStore.results.map = "frost"
			MatchStore.results.yourSeat = 3
			local places = MatchStore.results.result.places
			places[1].name, places[1].userId = "xXRocketXx", 1
			places[2].name, places[2].place, places[2].team = "Falcon", 2, 2
			places[3].place, places[3].team, places[3].name = 3, 3, "GraphicArtsTM"
			places[4].place, places[4].team = 4, 4
			places[4].gathered, places[4].kills, places[4].razed = nil, nil, nil
		end
		MatchStore.reward = {
			matchId = "preview",
			qualified = true,
			xp = 320,
			embers = 180,
			rating = { change = 24, to = 1024, levelFrom = 4, levelTo = 4 },
			levelFrom = 20,
			levelTo = 21,
			firstWin = true,
		}
		start("ResultsScreen")
	end
end
MatchStore.profileChanged:fire(view)
MatchStore.lobbyChanged:fire(MatchStore.lobby)
Sandbox.advance(0.2)
if kind == "reel" then
	-- stage 9a: the box carousel at a moment: reel:<field|royal>:<seconds> (UI_RARITY=legendary)
	started.ShopView.open("boxes")
	Sandbox.advance(0.3)
	local BoxReel = Sandbox.require("Arena.BoxReel")
	local Boxes = Sandbox.require("Shared.Boxes")
	local box = tab or "field"
	local rarity = process.env.UI_RARITY or (if box == "royal" then "epic" else "rare")
	local picks = {}
	for i = 1, Boxes.boxes[box].picks do
		local r = if i == 1 then rarity else "rare"
		local pool = Boxes.itemsOf(r)
		table.insert(picks, { id = pool[1 + (i * 7) % #pool], rarity = r, repeated = i == 2, shards = 25 })
	end
	BoxReel.play({ kind = box, picks = picks, shards = 25, untilPity = 12 }, { keysLeft = 2, again = function() end })
	BoxReel.advance(math.max(0, (tonumber(split[3]) or 3) - 3)) -- (the sandbox runs 3 s more below)
elseif kind == "shop" then
	started.ShopView.open(tab, process.env.UI_PICK) -- UI_PICK=army_dune: the faction window at a set
elseif kind == "career" then
	started.CareerView.open(tab)
elseif kind == "settings" then
	Sandbox.require("Arena.SettingsView").open(tab)
elseif kind == "party" then
	started.PartyView.open()
elseif kind == "invite" then
	started.PartyView.update()
end
Sandbox.advance(3)
if kind == "hud" and tab == "tutorial" then
	-- stage 9h: the training's card at a step (hud:tutorial:<step>[:<have>|help|next|done]) with the
	-- arrow at its button, or its last window (hud:tutorial:final[:got|level|claimed|failed])
	local Tutorial = Sandbox.require("Shared.Tutorial")
	local Runner = Sandbox.require("Arena.TutorialRunner")
	Runner.init()
	-- the match is the training's (the HUD hides its own hint then: stage 9k)
	if MatchStore.snapshot then
		MatchStore.snapshot.tutorial = true
	end
	local which = split[3] or "1"
	if which == "final" then
		Runner.preview(Tutorial.count + 1, nil, split[4])
	else
		local i = tonumber(which) or 1
		local step = Tutorial.step(i)
		if step and step.ui and string.find(step.ui[1], "train:Worker", 1, true) then
			for _, b in MatchStore.state.buildings do
				if b.seat == 1 and b.btype == "TownHall" then
					Sandbox.require("Arena.Controller").selectBuilding(b.id)
				end
			end
		elseif step and step.goal == "build" then
			started.Hud.toggleBuildMenu()
		end
		Sandbox.advance(0.3)
		-- hud:tutorial:<step>:help shows the help text, :next the "Next" button too
		local seconds = if split[4] == "help"
			then Tutorial.helpAfter
			elseif split[4] == "next" then Tutorial.skipAfter
			else nil
		-- :done shows the "what it gave" line (stage 9s)
		Runner.preview(i, tonumber(split[4]), if split[4] == "done" then "done" else nil, seconds)
	end
	Sandbox.advance(0.4)
end
if kind == "offer" then
	-- stage 9h: the first visit's window over the menu
	local Runner = Sandbox.require("Arena.TutorialRunner")
	Runner.init()
	Runner.offer(function() end, function() end)
	Sandbox.advance(0.6)
end
if kind == "group" then
	-- stage 9q: the community window over the menu (group:<join|claim|done>)
	Sandbox.require("Arena.CommunityView").preview(tab)
	Sandbox.advance(0.6)
end
if kind == "hud" and tab == "select" then
	-- stage 8v: each card tap adds one squad; "Selected: ..." shows for a moment after it
	local Controller = Sandbox.require("Arena.Controller")
	if split[3] == "all" then
		-- stage 9l: the whole army (a double tap, the "All" card) has the "Deselect" button too
		Controller.clearSelection()
		Controller.toggleCard("All")
	else
		Controller.addCard("Guard")
		Controller.addCard("Ranger") -- none in the sandbox: a toast says so
	end
	Sandbox.advance(0.5)
end

-- Dump ---------------------------------------------------------------------------------------

local ids = serde.decode("json", fs.readFile("scripts/art/ids.json"))
local files = {}
for name, id in ids.atlas do
	files[tostring(id)] = "art/atlas/atlas_" .. name .. ".png"
end
files[tostring(ids.background.menu)] = "art/atlas/bg_menu.png"
files[tostring(ids.background.loading)] = "art/atlas/bg_loading.png"
files[tostring(ids.background.logo)] = "art/logo/logo.png"
for name, id in ids.factions or {} do -- the faction set arts (8o)
	files[tostring(id)] = "art/factions/" .. name .. ".jpg"
end

local function color(c, transparency)
	return {
		math.floor(c.R * 255 + 0.5),
		math.floor(c.G * 255 + 0.5),
		math.floor(c.B * 255 + 0.5),
		1 - (transparency or 0),
	}
end

local function fontOf(node)
	local face = node.FontFace
	local family = string.match(face.Family, "families/([%w_]+)%.json") or "Arial"
	return { family = family, weight = face.Weight.Value, italic = face.Style == Enum.FontStyle.Italic }
end

local function imageOf(image: string)
	if image == nil or image == "" then
		return nil
	end
	local id = string.match(image, "rbxassetid://(%d+)") or string.match(image, "^(%d+)$")
	if id then
		return files[id] or ("missing:" .. id)
	end
	if string.find(image, "^rbxthumb") then
		return "thumb"
	end
	return "missing:" .. image
end

local nodes = {}
local function childOf(node, className)
	return node:FindFirstChildOfClass(className)
end

local function walk(node, clip, depth, hidden)
	if not node.Visible then
		return
	end
	local rect = rawget(node, "__").rect
	if not rect then
		return
	end
	local k = rect.k
	local cls = node.ClassName
	local entry = {
		cls = cls,
		name = node.Name,
		path = node:GetFullName(),
		x = rect.x,
		y = rect.y,
		w = rect.w,
		h = rect.h,
		rot = node.Rotation,
		clip = clip,
		depth = depth,
	}
	local bgT = node.BackgroundTransparency
	if bgT < 1 then
		entry.bg = color(node.BackgroundColor3, bgT)
	end
	local corner = childOf(node, "UICorner")
	if corner then
		local cr = corner.CornerRadius
		entry.corner = cr.Scale * math.min(rect.w, rect.h) + cr.Offset * k
	end
	local gradient = childOf(node, "UIGradient")
	if gradient and gradient.Enabled then
		local keys = {}
		for _, kp in gradient.Color.Keypoints do
			table.insert(keys, { kp.Time, color(kp.Value) })
		end
		local tkeys = {}
		for _, kp in gradient.Transparency.Keypoints do
			table.insert(tkeys, { kp.Time, kp.Value })
		end
		entry.gradient = {
			colors = keys,
			transparency = tkeys,
			rotation = gradient.Rotation,
			offset = { gradient.Offset.X, gradient.Offset.Y },
		}
	end
	for _, stroke in node:GetChildren() do
		if stroke.ClassName == "UIStroke" and stroke.Enabled then
			local isText = string.find(cls, "^Text") and stroke.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual
			local data = { color = color(stroke.Color, stroke.Transparency), thickness = stroke.Thickness * k }
			if isText then
				entry.textStroke = data
			else
				entry.stroke = data
			end
		end
	end
	if cls == "ImageLabel" or cls == "ImageButton" then
		local file = imageOf(node.Image)
		if file then
			entry.image = {
				file = file,
				offset = { node.ImageRectOffset.X, node.ImageRectOffset.Y },
				size = { node.ImageRectSize.X, node.ImageRectSize.Y },
				scaleType = node.ScaleType.Name,
				slice = {
					node.SliceCenter.Min.X,
					node.SliceCenter.Min.Y,
					node.SliceCenter.Max.X,
					node.SliceCenter.Max.Y,
				},
				sliceScale = node.SliceScale * k,
				color = color(node.ImageColor3, node.ImageTransparency),
			}
		end
	end
	if cls == "TextLabel" or cls == "TextButton" or cls == "TextBox" then
		local text = node.Text
		if cls == "TextBox" and text == "" then
			text = node.PlaceholderText
		end
		if text ~= "" and node.TextTransparency < 1 then
			local limit = childOf(node, "UITextSizeConstraint")
			local pad = childOf(node, "UIPadding")
			local pl, pr, pt, pb = 0, 0, 0, 0
			if pad then
				pl = pad.PaddingLeft.Scale * rect.w + pad.PaddingLeft.Offset * k
				pr = pad.PaddingRight.Scale * rect.w + pad.PaddingRight.Offset * k
				pt = pad.PaddingTop.Scale * rect.h + pad.PaddingTop.Offset * k
				pb = pad.PaddingBottom.Scale * rect.h + pad.PaddingBottom.Offset * k
			end
			entry.text = {
				text = text,
				rich = node.RichText,
				color = color(node.TextColor3, node.TextTransparency),
				size = node.TextSize * k,
				scaled = node.TextScaled,
				-- stage 9g: Roblox applies the limits in screen pixels, not under the UIScales
				minSize = if limit then limit.MinTextSize else 1,
				maxSize = if limit then limit.MaxTextSize else 100,
				font = fontOf(node),
				xa = node.TextXAlignment.Name,
				ya = node.TextYAlignment.Name,
				wrap = node.TextWrapped,
				truncate = node.TextTruncate ~= Enum.TextTruncate.None,
				lineHeight = node.LineHeight,
				pad = { pl, pr, pt, pb },
				legacyStroke = if node.TextStrokeTransparency < 1
					then color(node.TextStrokeColor3, node.TextStrokeTransparency)
					else nil,
			}
		end
	end
	if cls == "ViewportFrame" then
		entry.viewport = true
	end
	if cls == "ScrollingFrame" then
		entry.scroll = { thickness = node.ScrollBarThickness * k }
	end
	table.insert(nodes, entry)
	local childClip = clip
	if node.ClipsDescendants then
		local c = { rect.x, rect.y, rect.w, rect.h }
		if clip then
			local x0 = math.max(c[1], clip[1])
			local y0 = math.max(c[2], clip[2])
			local x1 = math.min(c[1] + c[3], clip[1] + clip[3])
			local y1 = math.min(c[2] + c[4], clip[2] + clip[4])
			c = { x0, y0, math.max(0, x1 - x0), math.max(0, y1 - y0) }
		end
		childClip = c
	end
	-- Sibling order: by ZIndex, then the order they were added
	local kids = {}
	for i, c in node:GetChildren() do
		if c:IsA("GuiObject") then
			table.insert(kids, { node = c, i = i })
		end
	end
	table.sort(kids, function(a, b)
		if a.node.ZIndex ~= b.node.ZIndex then
			return a.node.ZIndex < b.node.ZIndex
		end
		return a.i < b.i
	end)
	for _, item in kids do
		walk(item.node, childClip, depth + 1)
	end
end

Sandbox.layoutDirty = true
Sandbox.layout()
local guis = {}
for _, gui in Sandbox.playerGui:GetChildren() do
	if gui.ClassName == "ScreenGui" and gui.Enabled then
		table.insert(guis, gui)
	end
end
table.sort(guis, function(a, b)
	return a.DisplayOrder < b.DisplayOrder
end)
for _, gui in guis do
	local kids = {}
	for i, c in gui:GetChildren() do
		if c:IsA("GuiObject") then
			table.insert(kids, { node = c, i = i })
		end
	end
	table.sort(kids, function(a, b)
		if a.node.ZIndex ~= b.node.ZIndex then
			return a.node.ZIndex < b.node.ZIndex
		end
		return a.i < b.i
	end)
	for _, item in kids do
		walk(item.node, nil, 1)
	end
end

fs.writeFile(
	out,
	serde.encode("json", {
		width = Sandbox.viewport.X,
		height = Sandbox.viewport.Y,
		topInset = Sandbox.topInset,
		nodes = nodes,
		warnings = Sandbox.warnings,
	})
)
print(string.format("%s: %d nodes, %d warnings -> %s", screen, #nodes, #Sandbox.warnings, out))
-- UI_STRICT_READ=1: members read that the instance does not have (Roblox would throw)
for note, n in Sandbox.unknownReads or {} do
	print(string.format("  ? %s (x%d)", note, n))
end
for i, w in Sandbox.warnings do
	if i > 12 then
		break
	end
	print("  ! " .. string.sub(w, 1, 300))
end
