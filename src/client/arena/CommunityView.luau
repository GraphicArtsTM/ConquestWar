--!strict
-- The game's Roblox community (stage 9q): the window that asks to join it, with its reward
-- (Shared/Group). Roblox's own join prompt (GroupService:PromptJoinAsync) opens from here; the
-- server checks the membership itself before it gives the reward. The window opens from the
-- menu's 🎖 button, or by itself at a random moment of the lobby menu (MenuScreen decides when:
-- never in a match, a search, a custom room, the training or over another window). A member
-- who has not taken the reward gets it on the first menu visit without any window.

local GroupService = game:GetService("GroupService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Group = require(Shared:WaitForChild("Group"))
local Common = script.Parent.Parent:WaitForChild("Common")
local Ui = require(Common:WaitForChild("Ui"))
local Lang = require(Common:WaitForChild("Lang"))
local Art = require(Common:WaitForChild("Art"))
local Anim = require(Common:WaitForChild("Anim"))
local Sfx = require(Common:WaitForChild("Sfx"))
local Page = require(Common:WaitForChild("Page"))

local ClientNet = require(script.Parent.ClientNet)
local MatchStore = require(script.Parent.MatchStore)

local CommunityView = {}

local GOLD = Color3.fromRGB(255, 205, 90)
local CREAM = Color3.fromRGB(250, 238, 214)
local INK = Color3.fromRGB(58, 36, 20)
local GREEN = Color3.fromRGB(150, 230, 140)
local RED = Color3.fromRGB(255, 160, 145)

-- "join": not a member yet; "claim": a member, the reward waits; "asking": a request is out;
-- "done": the reward is taken
local state = "join"
local note: string? = nil -- a line under the reward (an error, a pending join request)
local noteColor = CREAM
local refs: { [string]: any } = {}
local built = false
local asked = false -- the window opened by itself this session already
local menuSeconds = 0 -- the menu stood open (nothing on top) this long this session
local askAt = Group.askDelay()
local autoChecked = false -- a member's reward was tried without a window this session
local claimTries = 0

-- What a notice line in the menu shows (set by MenuScreen; the window may be closed).
CommunityView.notice = function(_text: string) end

local function profile(): { [string]: any }?
	local p = MatchStore.profile
	return if p and p.loaded then p else nil
end

local function rewarded(): boolean
	local p = profile()
	return p ~= nil and type(p.group) == "table" and p.group.rewarded == true
end

-- Whether Roblox says the local player is in the community (a LocalScript gets the latest).
local function isMember(): boolean
	local player = Players.LocalPlayer
	local ok, yes = pcall(function()
		return (player :: any):IsInGroupAsync(Group.id)
	end)
	if ok then
		return yes == true
	end
	local okOld, old = pcall(function()
		return player:IsInGroup(Group.id)
	end)
	return okOld and old == true
end

local function text(props: { [string]: any }, maxSize: number, minSize: number?): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		FontFace = Ui.fontBold,
		TextColor3 = CREAM,
		TextWrapped = true,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
	}
	for key, value in props do
		defaults[key] = value
	end
	local label = Ui.label(defaults)
	Ui.make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = minSize or 8, Parent = label })
	return label
end

local function picture(parent: Instance, key: string, glyph: string, props: { [string]: any }): ImageLabel
	local holder = Ui.make("ImageLabel", {
		BackgroundTransparency = 1,
		Image = "",
		Parent = parent,
	}) :: ImageLabel
	for k, v in props do
		(holder :: any)[k] = v
	end
	if not Art.apply(holder, key) then
		Ui.label({
			Size = UDim2.fromScale(1, 1),
			Text = glyph,
			TextScaled = true,
			ZIndex = holder.ZIndex,
			Parent = holder,
		})
	end
	return holder
end

local function rewardTile(parent: Instance, key: string, glyph: string, order: number): TextLabel
	local tile = Ui.panel("kit_parch", {
		Name = "Reward" .. order,
		LayoutOrder = order,
		Size = UDim2.fromOffset(196, 112),
		Parent = parent,
	}, 14)
	picture(tile, key, glyph, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(58, 58),
		ZIndex = 2,
	})
	local words = text({
		Name = "Words",
		Position = UDim2.fromOffset(8, 70),
		Size = UDim2.new(1, -16, 0, 34),
		FontFace = Ui.fontTitle,
		TextColor3 = INK,
		TextXAlignment = Enum.TextXAlignment.Center,
		ZIndex = 2,
	}, 18, 9)
	words.Parent = tile
	return words
end

local function build()
	built = true
	local screen = Ui.screen("FB_Community", 14, Players.LocalPlayer:WaitForChild("PlayerGui"))
	screen.Enabled = false
	local shade = Ui.fill(
		Ui.make("TextButton", {
			Name = "Shade",
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.4,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Text = "",
			Parent = screen,
		}) :: TextButton,
		screen
	)
	local canvas = Ui.make("Frame", {
		Name = "Canvas",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(1280, 720),
		BackgroundTransparency = 1,
		Parent = screen,
	}) :: Frame
	local zone = Ui.fitCanvas(screen, canvas, 1280, 720)(0.5, 0.5, "Middle")
	local panel = Ui.panel("kit_wood", {
		Name = "Window",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(820, 470),
		Parent = zone,
	}, 24)
	-- the community's banner on the left: the emblem it gives, its name on a ribbon
	local banner = Ui.panel("kit_frame", {
		Name = "Banner",
		Position = UDim2.fromOffset(32, 44),
		Size = UDim2.fromOffset(220, 250),
		Parent = panel,
	}, 18)
	local medal = picture(banner, Group.item, "🎖", {
		Name = "Medal",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(150, 150),
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 2,
	})
	Anim.pulse(medal, 0.06, 2.4)
	local ribbon = Ui.panel("kit_ribbon", {
		Name = "Ribbon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1, 0),
		Size = UDim2.fromOffset(260, 66),
		BackgroundColor3 = Color3.fromRGB(50, 90, 180),
		ZIndex = 3,
		Parent = banner,
	}, 20)
	local name = text({
		Position = UDim2.fromOffset(36, 12),
		Size = UDim2.new(1, -72, 0, 34),
		FontFace = Ui.fontTitle,
		TextXAlignment = Enum.TextXAlignment.Center,
		Text = Group.name,
		ZIndex = 4,
	}, 22, 10)
	name.Parent = ribbon
	local members = text({
		Name = "Perks",
		Position = UDim2.fromOffset(28, 340),
		Size = UDim2.fromOffset(232, 100),
		TextColor3 = Ui.colors.textDim,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, 16, 9)
	members.Parent = panel

	local title = text({
		Name = "Title",
		Position = UDim2.fromOffset(284, 30),
		Size = UDim2.new(1, -316, 0, 48),
		FontFace = Ui.fontTitle,
		TextColor3 = GOLD,
	}, 34, 14)
	title.TextWrapped = false
	title.Parent = panel
	local body = text({
		Name = "Text",
		Position = UDim2.fromOffset(284, 82),
		Size = UDim2.new(1, -316, 0, 84),
		TextYAlignment = Enum.TextYAlignment.Top,
	}, 19, 10)
	body.Parent = panel
	local row = Ui.make("Frame", {
		Name = "Rewards",
		Position = UDim2.fromOffset(284, 172),
		Size = UDim2.new(1, -316, 0, 112),
		BackgroundTransparency = 1,
		Parent = panel,
	})
	Ui.make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 16),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = row,
	})
	local embersWords = rewardTile(row, "res_embers", "🔶", 1)
	local itemWords = rewardTile(row, Group.item, "🎖", 2)
	local tick = text({
		Name = "Tick",
		Position = UDim2.fromOffset(284, 292),
		Size = UDim2.new(1, -316, 0, 44),
		TextXAlignment = Enum.TextXAlignment.Center,
		FontFace = Ui.fontTitle,
		TextColor3 = GREEN,
		Visible = false,
		ZIndex = 5,
	}, 28, 12)
	tick.Parent = panel
	local noteLabel = text({
		Name = "Note",
		Position = UDim2.fromOffset(284, 292),
		Size = UDim2.new(1, -316, 0, 44),
		TextXAlignment = Enum.TextXAlignment.Center,
	}, 17, 9)
	noteLabel.Parent = panel
	local main = Ui.kitButton("gold", {
		Name = "Join",
		Position = UDim2.new(0, 284, 1, -114),
		Size = UDim2.fromOffset(300, 78),
		TextSize = 24,
		FontFace = Ui.fontTitle,
		Parent = panel,
	}, 18)
	Anim.shine(main, 2.6, 16)
	local later = Ui.kitButton("wood", {
		Name = "Later",
		Position = UDim2.new(0, 598, 1, -114),
		Size = UDim2.fromOffset(190, 78),
		TextSize = 20,
		FontFace = Ui.fontTitle,
		Parent = panel,
	}, 18)
	refs = {
		gui = screen,
		shade = shade,
		panel = panel,
		title = title,
		body = body,
		perks = members,
		embers = embersWords,
		item = itemWords,
		tick = tick,
		note = noteLabel,
		main = main,
		later = later,
		row = row,
	}
	main.Activated:Connect(function()
		if state == "join" then
			CommunityView.join()
		elseif state == "claim" then
			CommunityView.claim()
		elseif state == "done" then
			CommunityView.close()
		end
	end)
	later.Activated:Connect(function()
		CommunityView.close()
	end)
end

local function refresh()
	if not built then
		return
	end
	local done = state == "done"
	refs.title.Text = Lang.t(if done then "group.thanksTitle" else "group.title")
	refs.body.Text = Lang.t(if done then "group.thanksText" else "group.text", Group.embers)
	refs.perks.Text = Lang.t("group.perks")
	refs.embers.Text = Lang.t("group.rewardEmbers", Group.embers)
	refs.item.Text = Lang.t("item." .. Group.item)
	refs.tick.Text = "✔ " .. Lang.t("group.got")
	refs.tick.Visible = done
	refs.main.Text = Page.upper(
		Lang.t(
			if state == "claim"
				then "group.claim"
				elseif state == "asking" then "group.asking"
				elseif done then "group.great"
				else "group.join"
		)
	)
	refs.main.Active = state ~= "asking"
	refs.main.AutoButtonColor = state ~= "asking"
	refs.later.Text = Lang.t("group.later")
	refs.later.Visible = not done
	refs.note.Text = note or ""
	refs.note.TextColor3 = noteColor
end

local function setNote(key: string?, color: Color3?)
	note = if key then Lang.t(key) else nil
	noteColor = color or CREAM
	refresh()
end

local function gotReward()
	state = "done"
	note = nil
	Sfx.play("reward")
	refresh()
	if built then
		for i, tile in refs.row:GetChildren() do
			if tile:IsA("GuiObject") then
				Anim.popIn(tile, 0.12 * i, 0.4)
			end
		end
		Anim.popIn(refs.tick, 0.3, 0.5)
	end
end

-- Asks the server for the reward (it checks the membership itself). `quiet`: no window (a
-- member's first visit), the menu shows a notice line instead.
function CommunityView.claim(quiet: boolean?)
	if state == "asking" or rewarded() then
		return
	end
	state = "asking"
	refresh()
	ClientNet.request(ClientNet.C2S.GroupReward, {}, function(reply)
		if reply.ok then
			claimTries = 0
			if quiet and not (built and refs.gui.Enabled) then
				state = "done"
				Sfx.play("reward")
				CommunityView.notice(Lang.t("group.notice", Group.embers))
			else
				gotReward()
			end
		elseif reply.err == "claimed" then
			state = "done"
			refresh()
		elseif (reply.err == "notMember" or reply.err == "cooldown" or reply.err == "timeout") and claimTries < 3 then
			-- Roblox can take a few seconds to show a fresh member to the server
			claimTries += 1
			state = "claim"
			setNote("group.checking")
			task.delay(Group.checkCooldown + 1, function()
				if state == "claim" then
					CommunityView.claim(quiet)
				end
			end)
		else
			claimTries = 0
			state = if reply.err == "notMember" then "join" else "claim"
			setNote(if reply.err == "notMember" then "group.notYet" else "group.failed", RED)
		end
	end)
end

-- Roblox's own join prompt; a join (or an old membership) goes on to the reward.
function CommunityView.join()
	if state == "asking" then
		return
	end
	state = "asking"
	setNote(nil)
	task.spawn(function()
		local ok, status = pcall(function()
			return (GroupService :: any):PromptJoinAsync(Group.id)
		end)
		local name = if ok and typeof(status) == "EnumItem" then (status :: EnumItem).Name else nil
		if name == "Joined" or name == "AlreadyMember" or (not ok and isMember()) then
			state = "claim"
			claimTries = 0
			CommunityView.claim()
		elseif name == "JoinRequestPending" then
			state = "claim"
			setNote("group.pending", GOLD)
		elseif ok then
			state = "join" -- closed without joining
			refresh()
		else
			-- no prompt on this device: the community by name, then "Check"
			state = "claim"
			note = Lang.t("group.byName", Group.name)
			noteColor = GOLD
			refresh()
		end
	end)
end

function CommunityView.open()
	if not built then
		build()
	end
	if rewarded() then
		state = "done"
	elseif state ~= "asking" then
		state = "join"
		task.spawn(function()
			if isMember() and state == "join" then
				state = "claim"
				refresh()
			end
		end)
	end
	note = nil
	refresh()
	refs.gui.Enabled = true
	Anim.windowIn(refs.panel, refs.shade, 0.35)
end

function CommunityView.close()
	if built then
		refs.gui.Enabled = false
	end
end

function CommunityView.isOpen(): boolean
	return built and refs.gui.Enabled
end

-- Whether the menu's 🎖 button shows its dot (the reward still waits).
function CommunityView.waiting(): boolean
	return profile() ~= nil and not rewarded()
end

-- Every frame of the menu. `free`: the lobby menu stands open with nothing on top (no match,
-- search, room, training or other window). The window opens itself once a session, after a
-- random stretch of such time, when the profile says it is due (Profile.groupAskDue).
function CommunityView.update(dt: number, free: boolean)
	local p = profile()
	if not p or type(p.group) ~= "table" or rewarded() then
		return
	end
	if not autoChecked then
		autoChecked = true
		task.spawn(function()
			if isMember() then
				CommunityView.claim(true) -- a member already: the reward without a window
			end
		end)
	end
	if asked or not free or CommunityView.isOpen() or state ~= "join" then
		return
	end
	menuSeconds += dt
	if menuSeconds >= askAt and p.group.ask then
		asked = true
		ClientNet.send(ClientNet.C2S.GroupAsked, {})
		CommunityView.open()
	end
end

-- The UI preview (scripts/ui/preview.luau): the window in state `s` ("join" | "claim" | "done").
function CommunityView.preview(s: string?)
	CommunityView.open()
	state = s or "join"
	if state == "claim" then
		note = Lang.t("group.checking")
	end
	refresh()
end

Lang.changed:connect(refresh)

return CommunityView
