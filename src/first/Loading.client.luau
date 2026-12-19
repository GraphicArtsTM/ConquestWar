--!strict
-- Loading screen (stage 8b): the generals' war table while the game loads, with a bar that
-- fills as the picture atlases arrive. Runs from ReplicatedFirst, before anything else, so it
-- cannot use the shared modules yet: the picture ids are written here and a test checks that
-- they match ArtConfig.backgrounds.loading and .logo. The logo (stage 8i) sits over the picture.

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local LOADING_IMAGE = 139435177685972
local LOGO_IMAGE = 75219734024981
local GOLD = Color3.fromRGB(240, 196, 80)
local MAX_WAIT = 20 -- seconds: the game shows even if something never reports ready

local player = Players.LocalPlayer
local russian = string.sub(string.lower(player.LocaleId or ""), 1, 2) == "ru"
local playerGui = player:WaitForChild("PlayerGui")

ReplicatedFirst:RemoveDefaultLoadingScreen()

local gui = Instance.new("ScreenGui")
gui.Name = "FB_Loading"
gui.IgnoreGuiInset = true
gui.ScreenInsets = Enum.ScreenInsets.None -- stage 9g: the picture to every edge of a phone
gui.ClipToDeviceSafeArea = false
gui.ResetOnSpawn = false
gui.DisplayOrder = 100
gui.Parent = playerGui

local picture = Instance.new("ImageLabel")
picture.Size = UDim2.fromScale(1, 1)
picture.BackgroundColor3 = Color3.fromRGB(28, 22, 18)
picture.BorderSizePixel = 0
picture.ScaleType = Enum.ScaleType.Crop
picture.Image = "rbxassetid://" .. LOADING_IMAGE
picture.Parent = gui

local shade = Instance.new("Frame")
shade.AnchorPoint = Vector2.new(0, 1)
shade.Position = UDim2.fromScale(0, 1)
shade.Size = UDim2.new(1, 0, 0, 150)
shade.BackgroundColor3 = Color3.new(0, 0, 0)
shade.BorderSizePixel = 0
shade.Parent = picture
local fade = Instance.new("UIGradient")
fade.Rotation = 90
fade.Transparency = NumberSequence.new(1, 0.25)
fade.Parent = shade

local title = Instance.new("TextLabel")
title.AnchorPoint = Vector2.new(0.5, 1)
title.Position = UDim2.new(0.5, 0, 1, -64)
title.Size = UDim2.fromOffset(600, 44)
title.BackgroundTransparency = 1
title.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
title.TextSize = 36
title.TextColor3 = GOLD
title.TextStrokeTransparency = 0.4
title.Text = "GENERALS CONQUEST"
title.Parent = picture

-- the logo over the picture; the plain title shows only until it loads
local logo = Instance.new("ImageLabel")
logo.AnchorPoint = Vector2.new(0.5, 0.5)
logo.Position = UDim2.fromScale(0.5, 0.36)
logo.Size = UDim2.fromScale(0.62, 0.62)
logo.BackgroundTransparency = 1
logo.ScaleType = Enum.ScaleType.Fit
logo.Image = "rbxassetid://" .. LOGO_IMAGE
logo.ImageTransparency = 1
logo.Parent = picture
local logoSize = Instance.new("UISizeConstraint")
logoSize.MaxSize = Vector2.new(720, 280)
logoSize.Parent = logo
local logoRatio = Instance.new("UIAspectRatioConstraint")
logoRatio.AspectRatio = 1024 / 396
logoRatio.Parent = logo
task.spawn(function()
	-- the fetch status decides (stage 8j): IsLoaded could still read false right after
	local fetched = false
	pcall(function()
		ContentProvider:PreloadAsync({ logo }, function(_, status)
			if status == Enum.AssetFetchStatus.Success then
				fetched = true
			end
		end)
	end)
	if fetched or logo.IsLoaded then
		title.Visible = false
		TweenService:Create(logo, TweenInfo.new(0.6, Enum.EasingStyle.Quad), { ImageTransparency = 0 }):Play()
		-- the logo breathes a little while the game loads
		TweenService:Create(
			logo,
			TweenInfo.new(2.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
			{ Position = UDim2.fromScale(0.5, 0.345) }
		):Play()
	end
end)

local bar = Instance.new("Frame")
bar.AnchorPoint = Vector2.new(0.5, 1)
bar.Position = UDim2.new(0.5, 0, 1, -36)
bar.Size = UDim2.fromOffset(360, 14)
bar.BackgroundColor3 = Color3.fromRGB(24, 26, 32)
bar.Parent = picture
local barCorner = Instance.new("UICorner")
barCorner.CornerRadius = UDim.new(0.5, 0)
barCorner.Parent = bar
local barStroke = Instance.new("UIStroke")
barStroke.Color = GOLD
barStroke.Thickness = 2
barStroke.Parent = bar
local fill = Instance.new("Frame")
fill.Size = UDim2.fromScale(0.05, 1)
fill.BackgroundColor3 = GOLD
fill.BorderSizePixel = 0
fill.Parent = bar
local fillCorner = Instance.new("UICorner")
fillCorner.CornerRadius = UDim.new(0.5, 0)
fillCorner.Parent = fill

local status = Instance.new("TextLabel")
status.AnchorPoint = Vector2.new(0.5, 1)
status.Position = UDim2.new(0.5, 0, 1, -12)
status.Size = UDim2.fromOffset(360, 20)
status.BackgroundTransparency = 1
status.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)
status.TextSize = 14
status.TextColor3 = Color3.fromRGB(235, 230, 220)
status.Text = if russian
	then "Генералы собираются на совет…"
	else "The generals gather for council…"
status.Parent = picture

local function progress(part: number)
	TweenService:Create(fill, TweenInfo.new(0.25), { Size = UDim2.fromScale(math.clamp(part, 0.05, 1), 1) }):Play()
end

local started = os.clock()
local function timeLeft(): number
	return MAX_WAIT - (os.clock() - started)
end

pcall(function()
	ContentProvider:PreloadAsync({ picture })
end)
if not game:IsLoaded() then
	game.Loaded:Wait()
end
progress(0.3)

-- The atlases, so the icons are there when the menu opens.
local sharedFolder = ReplicatedStorage:WaitForChild("Shared", math.max(1, timeLeft()))
local artModule = sharedFolder and sharedFolder:WaitForChild("ArtConfig", math.max(1, timeLeft()))
if artModule and artModule:IsA("ModuleScript") then
	local ok, art = pcall(require, artModule)
	if ok and type(art) == "table" and type(art.atlases) == "table" then
		local ids = {}
		for _, id in art.atlases do
			table.insert(ids, "rbxassetid://" .. tostring(id))
		end
		local done = 0
		pcall(function()
			ContentProvider:PreloadAsync(ids, function()
				done += 1
				progress(0.3 + 0.5 * done / math.max(1, #ids))
			end)
		end)
	end
end
progress(0.85)

-- The game interface is up: the lobby menu or the match screen.
while timeLeft() > 0 and not (playerGui:FindFirstChild("FB_Menu") or playerGui:FindFirstChild("FB_Hud")) do
	task.wait(0.2)
end
progress(1)
task.wait(0.4)

local out = TweenInfo.new(0.6)
for _, object in gui:GetDescendants() do
	if object:IsA("ImageLabel") then
		TweenService:Create(object, out, { ImageTransparency = 1, BackgroundTransparency = 1 }):Play()
	elseif object:IsA("TextLabel") then
		TweenService:Create(object, out, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	elseif object:IsA("Frame") then
		TweenService:Create(object, out, { BackgroundTransparency = 1 }):Play()
	elseif object:IsA("UIStroke") then
		TweenService:Create(object, out, { Transparency = 1 }):Play()
	end
end
task.wait(0.7)
gui:Destroy()
