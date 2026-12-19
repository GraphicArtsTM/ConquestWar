--!nonstrict
-- Pictures from the art atlases (stage 8b). Every helper falls back to the old emoji when a
-- piece is missing, so the interface never shows an empty square.
--
-- Keys follow ArtConfig.pieces: "res_gold", "bld_Barracks", "unit_Guard", "rs_Axes", ...

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ArtConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ArtConfig"))

local Art = {}

-- Turn off to see the emoji interface again (a quick test switch).
Art.enabled = true

function Art.piece(key: string?): ArtConfig.Piece?
	if not Art.enabled or not key then
		return nil
	end
	local piece = ArtConfig.pieces[key]
	if piece and ArtConfig.atlases[piece.atlas] then
		return piece
	end
	return nil
end

function Art.has(key: string?): boolean
	return Art.piece(key) ~= nil
end

function Art.url(id: number): string
	return "rbxassetid://" .. id
end

-- Shows a piece on an ImageLabel or ImageButton. Returns false (nothing changed) when the
-- piece is missing.
function Art.apply(target: ImageLabel | ImageButton, key: string?): boolean
	local piece = Art.piece(key)
	if not piece then
		return false
	end
	local image = target :: any
	image.Image = Art.url(ArtConfig.atlases[piece.atlas])
	image.ImageRectOffset = Vector2.new(piece.x, piece.y)
	image.ImageRectSize = Vector2.new(piece.w, piece.h)
	if piece.slice then
		image.ScaleType = Enum.ScaleType.Slice
		local s = piece.slice
		image.SliceCenter = Rect.new(s[1], s[2], piece.w - s[3], piece.h - s[4])
	else
		image.ScaleType = Enum.ScaleType.Fit
	end
	return true
end

-- A transparent ImageLabel with the piece, or nil when the piece is missing.
function Art.image(key: string?, props: { [string]: any }?): ImageLabel?
	if not Art.has(key) then
		return nil
	end
	local image = Instance.new("ImageLabel")
	image.Name = "Art"
	image.BackgroundTransparency = 1
	if props then
		for prop, value in props do
			if prop ~= "Parent" then
				(image :: any)[prop] = value
			end
		end
	end
	Art.apply(image, key)
	if props and props.Parent then
		image.Parent = props.Parent
	end
	return image
end

-- Puts an icon at the left edge of a text label and pads the text past it. Use Art.tag
-- when setting the text so the emoji is left out only while the icon shows. `inset` is the
-- gap between the label's left edge and the icon.
function Art.lead(label: TextLabel | TextButton, key: string?, size: number?, inset: number?): ImageLabel?
	local px = size or 24
	local gap = inset or 0
	-- A UIPadding moves the children as well as the text, so the icon sits back over the
	-- padding it adds (it lands `gap` pixels from the edge).
	local image = Art.image(key, {
		Name = "ArtLead",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, -(px + 4), 0.5, 0),
		Size = UDim2.fromOffset(px, px),
		ZIndex = label.ZIndex,
		Parent = label,
	})
	if image then
		local pad = label:FindFirstChildOfClass("UIPadding") or Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, gap + px + 4)
		pad.Parent = label
		label:SetAttribute("ArtLead", true)
	end
	return image
end

-- The emoji prefix for a label: empty while Art.lead put a picture there.
function Art.tag(label: Instance, glyph: string): string
	return if label:GetAttribute("ArtLead") then "" else glyph .. " "
end

-- Stretchable interface piece as the background of a frame or button whose content is in
-- child objects. `corner` is the size in pixels the piece's corners take on screen. The
-- frame's own background and border stay until the picture has loaded (stage 8f: a picture
-- still in moderation never leaves an invisible button). options.textStroke keeps the frame's
-- UIStroke as an outline of its text instead of hiding it.
-- The text of a skinned label or button, drawn again above its skin (stage 8j). Every screen
-- uses ZIndexBehavior.Sibling, where a child always draws over its parent: the skin, a child,
-- covered the parent's own text as soon as its picture loaded, so buttons looked empty. The
-- copy follows the parent's text properties, its text outline (a Contextual UIStroke) and
-- its UITextSizeConstraint; the parent keeps its text for layout, sizes and fallbacks.
local MIRRORED = {
	"Text",
	"TextColor3",
	"TextSize",
	"FontFace",
	"TextScaled",
	"TextWrapped",
	"TextXAlignment",
	"TextYAlignment",
	"TextTransparency",
	"RichText",
	"TextStrokeColor3",
	"TextStrokeTransparency",
	"LineHeight",
	"TextTruncate",
	"MaxVisibleGraphemes",
	"ZIndex",
}
local STROKE_PROPS = { "Color", "Thickness", "Transparency", "LineJoinMode", "Enabled" }

local function mirrorText(frame: GuiObject)
	if not (frame:IsA("TextLabel") or frame:IsA("TextButton")) then
		return
	end
	local source = frame :: TextLabel
	local copy = Instance.new("TextLabel")
	copy.Name = "SkinText"
	copy.BackgroundTransparency = 1
	copy.Size = UDim2.fromScale(1, 1)
	copy.AutoLocalize = false
	copy.Active = false
	for _, prop in MIRRORED do
		(copy :: any)[prop] = (source :: any)[prop]
		source:GetPropertyChangedSignal(prop):Connect(function()
			(copy :: any)[prop] = (source :: any)[prop]
		end)
	end
	-- always shown: it lies exactly over the parent's text, which the loaded skin hides (not
	-- waiting for IsLoaded, which the logo showed cannot always be trusted)
	-- the text outline: a copy of the parent's Contextual stroke, kept in step
	local outline: UIStroke? = nil
	local watched: { [Instance]: boolean } = {}
	local function syncStroke()
		local stroke = source:FindFirstChildOfClass("UIStroke")
		local contextual = stroke ~= nil and stroke.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual
		if not contextual then
			if outline then
				outline.Enabled = false
			end
			return
		end
		local from = stroke :: UIStroke
		if not outline then
			local made = Instance.new("UIStroke")
			made.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
			made.Parent = copy
			outline = made
		end
		local to = outline :: UIStroke
		for _, prop in STROKE_PROPS do
			(to :: any)[prop] = (from :: any)[prop]
		end
	end
	local function watch(child: Instance)
		if child:IsA("UIStroke") and not watched[child] then
			watched[child] = true
			child.Changed:Connect(syncStroke)
			child.Destroying:Connect(function()
				watched[child] = nil
				task.defer(syncStroke)
			end)
			syncStroke()
		elseif child:IsA("UITextSizeConstraint") then
			local limit = child:Clone()
			limit:SetAttribute("ZoomSkip", true) -- a mirror of the text's own (already zoomed) limits
			limit.Parent = copy
			child.Changed:Connect(function()
				limit.MaxTextSize = child.MaxTextSize
				limit.MinTextSize = child.MinTextSize
			end)
		end
	end
	for _, child in source:GetChildren() do
		watch(child)
	end
	source.ChildAdded:Connect(watch)
	copy.Parent = source
end

function Art.skin(frame: GuiObject, key: string, corner: number?, options: { [string]: any }?): ImageLabel?
	local piece = Art.piece(key)
	if not piece then
		return nil
	end
	local image = Art.image(key, {
		Name = "ArtSkin",
		ZIndex = 0,
		Parent = frame,
	})
	if not image then
		return nil
	end
	-- A UIPadding would shrink the skin too: reach back out over it, also over one added later
	-- (Art.lead pads a button for its icon after the skin is on).
	local watched: { [Instance]: boolean } = {}
	local function fit()
		local pad = frame:FindFirstChildOfClass("UIPadding")
		local l = if pad then pad.PaddingLeft.Offset else 0
		local t = if pad then pad.PaddingTop.Offset else 0
		local r = if pad then pad.PaddingRight.Offset else 0
		local b = if pad then pad.PaddingBottom.Offset else 0
		image.Position = UDim2.fromOffset(-l, -t)
		image.Size = UDim2.new(1, l + r, 1, t + b)
		if pad and not watched[pad] then
			watched[pad] = true
			pad.Changed:Connect(fit)
		end
	end
	fit()
	frame.ChildAdded:Connect(function(child)
		if child:IsA("UIPadding") then
			fit()
		end
	end)
	image:SetAttribute("SkinCorner", corner or 0)
	Art.sliceScale(image, piece, corner)
	local textStroke = options and options.textStroke
	local function hide()
		frame.BackgroundTransparency = 1
		local stroke = frame:FindFirstChildOfClass("UIStroke")
		-- the border stroke goes with the background; a text outline (Contextual) stays
		if stroke and not textStroke and stroke.ApplyStrokeMode == Enum.ApplyStrokeMode.Border then
			stroke.Enabled = false
		end
	end
	if image.IsLoaded then
		hide()
	else
		image:GetPropertyChangedSignal("IsLoaded"):Connect(function()
			if image.IsLoaded then
				hide()
			end
		end)
	end
	image:SetAttribute("SkinKey", key)
	mirrorText(frame)
	if frame:IsA("GuiButton") then
		-- Hover and press feedback the hidden background used to give: the piece's own hover
		-- and pressed pictures when it has them (stage 8g), a lighter or darker tint otherwise.
		-- The resting tint lives in an attribute so a reskin (Art.reskin) keeps it.
		image:SetAttribute("SkinTint", image.ImageColor3)
		local function tint(): Color3
			return image:GetAttribute("SkinTint") or Color3.new(1, 1, 1)
		end
		local function show(suffix: string?, fallback: Color3?)
			local base = image:GetAttribute("SkinKey") or key
			local variant = if suffix then base .. suffix else base
			local piece = Art.piece(variant)
			if suffix and piece then
				Art.apply(image, variant)
				Art.sliceScale(image, piece, image:GetAttribute("SkinCorner") :: number?)
				image.ImageColor3 = tint()
				return
			end
			local basePiece = Art.piece(base)
			if basePiece then
				Art.apply(image, base)
				Art.sliceScale(image, basePiece, image:GetAttribute("SkinCorner") :: number?)
			end
			image.ImageColor3 = if fallback
				then tint():Lerp(fallback, if suffix == "_hover" then 0.25 else 0.2)
				else tint()
		end
		frame.MouseEnter:Connect(function()
			show("_hover", Color3.new(1, 1, 1))
		end)
		frame.MouseLeave:Connect(function()
			show(nil)
		end)
		frame.MouseButton1Down:Connect(function()
			show("_pressed", Color3.new(0, 0, 0))
		end)
		frame.MouseButton1Up:Connect(function()
			show(nil)
		end)
	end
	return image
end

-- Corner size on screen for a sliced piece.
function Art.sliceScale(image: ImageLabel, piece: ArtConfig.Piece, corner: number?)
	if piece.slice and corner and corner > 0 then
		image.SliceScale = corner / math.max(piece.slice[1], piece.slice[2], 1)
	end
end

-- Swaps the piece of a skin made by Art.skin (a selected tab turning blue, ...) and its tint.
function Art.reskin(image: ImageLabel, key: string, tint: Color3?)
	local piece = Art.piece(key)
	if not piece then
		return
	end
	Art.apply(image, key)
	Art.sliceScale(image, piece, image:GetAttribute("SkinCorner") :: number?)
	image:SetAttribute("SkinKey", key)
	local color = tint or Color3.new(1, 1, 1)
	image:SetAttribute("SkinTint", color)
	image.ImageColor3 = color
end

-- Key helpers -------------------------------------------------------------------------------

function Art.building(btype: string): string
	return "bld_" .. btype
end

function Art.unit(kind: string): string
	return "unit_" .. kind
end

-- HeroSword1 and HeroSword2 share one picture; Weapons1/2 and Armor1/2 have their own.
function Art.research(rid: string): string
	local hero = string.match(rid, "^(Hero%a+)%d$")
	return "rs_" .. (hero or rid)
end

function Art.side(side: number?): string?
	return if side then "side_" .. side else nil
end

function Art.general(side: number?): string?
	return if side then "general_" .. side else nil
end

function Art.mode(modeId: string): string
	return "mode_" .. modeId
end

function Art.level(level: number): string
	return "level_" .. math.clamp(level, 1, 10)
end

function Art.rank(rankId: string): string
	return "rank_" .. rankId
end

function Art.achievement(id: string): string
	return "ach_" .. id
end

-- Shop items (emblems, capture effects) and packs use their catalog id as the key.
function Art.item(id: string): string
	return id
end

return Art
