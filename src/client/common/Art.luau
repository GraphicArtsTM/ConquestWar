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
-- child objects: the frame's own background and stroke are hidden. `corner` is the size
-- in pixels the piece's corners take on screen.
function Art.skin(frame: GuiObject, key: string, corner: number?): ImageLabel?
	local piece = Art.piece(key)
	if not piece then
		return nil
	end
	-- A UIPadding would shrink the skin too: reach back out over it.
	local pad = frame:FindFirstChildOfClass("UIPadding")
	local l = if pad then pad.PaddingLeft.Offset else 0
	local t = if pad then pad.PaddingTop.Offset else 0
	local r = if pad then pad.PaddingRight.Offset else 0
	local b = if pad then pad.PaddingBottom.Offset else 0
	local image = Art.image(key, {
		Name = "ArtSkin",
		Position = UDim2.fromOffset(-l, -t),
		Size = UDim2.new(1, l + r, 1, t + b),
		ZIndex = 0,
		Parent = frame,
	})
	if not image then
		return nil
	end
	if piece.slice and corner then
		image.SliceScale = corner / math.max(piece.slice[1], piece.slice[2], 1)
	end
	frame.BackgroundTransparency = 1
	local stroke = frame:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = false
	end
	if frame:IsA("GuiButton") then
		-- Hover and press feedback the hidden background used to give.
		local base = image.ImageColor3
		frame.MouseEnter:Connect(function()
			image.ImageColor3 = base:Lerp(Color3.new(1, 1, 1), 0.25)
		end)
		frame.MouseLeave:Connect(function()
			image.ImageColor3 = base
		end)
		frame.MouseButton1Down:Connect(function()
			image.ImageColor3 = base:Lerp(Color3.new(0, 0, 0), 0.2)
		end)
		frame.MouseButton1Up:Connect(function()
			image.ImageColor3 = base
		end)
	end
	return image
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
