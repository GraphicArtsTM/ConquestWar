--!nonstrict
-- Small UI kit: palette, constructors and side colours. Interactive targets are at
-- least 48x48 px on the mobile layout.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))

local Sfx = require(script.Parent:WaitForChild("Sfx"))

local Ui = {}

Ui.font = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Medium)
Ui.fontBold = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)

Ui.colors = {
	panel = Color3.fromRGB(28, 30, 36),
	panelLight = Color3.fromRGB(44, 47, 56),
	stroke = Color3.fromRGB(255, 255, 255),
	text = Color3.fromRGB(245, 242, 235),
	textDim = Color3.fromRGB(180, 178, 170),
	accent = Color3.fromRGB(240, 196, 80),
	good = Color3.fromRGB(110, 200, 120),
	bad = Color3.fromRGB(230, 90, 80),
	neutral = Color3.fromRGB(200, 200, 200),
	contested = Color3.fromRGB(240, 80, 70),
	disabled = Color3.fromRGB(90, 90, 96),
}

-- Ally signal icons (RulesConfig.talk.signals).
Ui.signalIcons = { attack = "⚔", defend = "🛡", help = "🆘" }

function Ui.sideColor(side: number?): Color3
	local info = side and RulesConfig.sides[side]
	if not info then
		return Ui.colors.neutral
	end
	return Color3.fromRGB(info.color[1], info.color[2], info.color[3])
end

function Ui.sideSymbol(side: number?): string
	local info = side and RulesConfig.sides[side]
	return if info then info.symbol else "?"
end

function Ui.make(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local instance = Instance.new(className)
	for key, value in props do
		if key ~= "Parent" then
			instance[key] = value
		end
	end
	if children then
		for _, child in children do
			child.Parent = instance
		end
	end
	if props.Parent then
		instance.Parent = props.Parent
	end
	return instance
end

function Ui.corner(radius: number?): UICorner
	return Ui.make("UICorner", { CornerRadius = UDim.new(0, radius or 10) }) :: UICorner
end

function Ui.stroke(color: Color3?, thickness: number?, transparency: number?): UIStroke
	return Ui.make("UIStroke", {
		Color = color or Ui.colors.stroke,
		Thickness = thickness or 1,
		Transparency = transparency or 0.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}) :: UIStroke
end

function Ui.padding(px: number): UIPadding
	return Ui.make("UIPadding", {
		PaddingLeft = UDim.new(0, px),
		PaddingRight = UDim.new(0, px),
		PaddingTop = UDim.new(0, px),
		PaddingBottom = UDim.new(0, px),
	}) :: UIPadding
end

function Ui.label(props: { [string]: any }): TextLabel
	local defaults = {
		BackgroundTransparency = 1,
		TextColor3 = Ui.colors.text,
		FontFace = Ui.font,
		TextSize = 16,
		TextScaled = false,
		TextWrapped = true,
		Text = "",
	}
	for key, value in props do
		defaults[key] = value
	end
	return Ui.make("TextLabel", defaults) :: TextLabel
end

function Ui.button(props: { [string]: any }): TextButton
	local defaults = {
		BackgroundColor3 = Ui.colors.panelLight,
		TextColor3 = Ui.colors.text,
		FontFace = Ui.fontBold,
		TextSize = 18,
		AutoButtonColor = true,
		Text = "",
	}
	for key, value in props do
		defaults[key] = value
	end
	local button = Ui.make("TextButton", defaults) :: TextButton
	Ui.corner(10).Parent = button
	Ui.stroke(nil, 1, 0.75).Parent = button
	button.Activated:Connect(function()
		Sfx.play("click") -- stage 7m
	end)
	return button
end

function Ui.screen(name: string, order: number, parent: Instance): ScreenGui
	return Ui.make("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = order,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Parent = parent,
	}) :: ScreenGui
end

return Ui
