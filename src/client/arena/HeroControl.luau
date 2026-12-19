--!nonstrict
-- The player's hero: "on its own" (the default) or "I drive it".
--   * On its own: the server's smart hero decides where to go and whom to fight; the avatar
--     walks after the hero's position, the character controls are off, and WASD / arrows /
--     a finger move the camera freely, like in a classic strategy game.
--   * I drive it: the usual commander; WASD or the stick walk the avatar, the camera follows.
-- One button in the HUD (and the Q key) switches between the two.
-- Stage 9g: on a phone the general walks by the HUD's own stick (Roblox's thumbstick sat under
-- the HUD's minimap and buttons, and a drag on the world only moved the camera there).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local RulesConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RulesConfig"))

local MatchStore = require(script.Parent.MatchStore)
local Controller = require(script.Parent.Controller)
local CameraController = require(script.Parent.CameraController)
local GroundHeight = require(script.Parent.GroundHeight)

local HeroControl = {}

local player = Players.LocalPlayer
local controls = nil -- the PlayerModule's controls (false: not available)
local applied: boolean? = nil -- the mode the controls and camera are set up for
local pending: boolean? = nil -- asked for, not yet confirmed by the state
local pendingAt = 0
local SNAP = 16 -- the avatar is put on the hero when it lags this far behind
local STICK_DEAD = 0.15 -- the stick's middle that does nothing (a resting thumb)
local stick = {
	input = nil :: InputObject?, -- the finger on the stick
	start = Vector2.zero, -- where it landed (the stick's middle follows the finger)
	vector = Vector2.zero, -- -1..1 each way, y down as on the screen
	controlsOff = false, -- the PlayerModule's controls are off while the stick drives
	onMove = nil :: ((Vector2) -> ())?, -- draws the thumb
}

-- A phone without a keyboard: the HUD's stick is the only one (Roblox's own would start under
-- the HUD or with a drag meant for the camera).
local function touchOnly(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function myHero()
	local seat = MatchStore.mySeatInfo()
	local state = MatchStore.state
	if not seat or not state or state.phase ~= "Running" or not seat.alive then
		return nil
	end
	return seat.hero
end

-- True while my hero acts on its own (what the player sees right after pressing the button).
function HeroControl.isAuto(): boolean
	if pending ~= nil and os.clock() - pendingAt < 3 then
		return pending
	end
	local hero = myHero()
	return hero ~= nil and hero.auto == true
end

function HeroControl.hasHero(): boolean
	return myHero() ~= nil
end

function HeroControl.toggle()
	if not myHero() then
		return
	end
	local want = not HeroControl.isAuto()
	pending, pendingAt = want, os.clock()
	Controller.setHeroAuto(want, function(ok: boolean)
		if not ok then
			pending = nil
		end
	end)
end

local function setControls(enabled: boolean)
	if controls then
		pcall(function()
			if enabled then
				controls:Enable()
			else
				controls:Disable()
			end
		end)
	end
end

-- The server sets the walk speed (0 while the hero is down); following changes it locally,
-- so give the normal speed back when the player takes the hero over.
local function restoreWalkSpeed()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hero = myHero()
	if humanoid then
		humanoid:Move(Vector3.zero)
		if hero and hero.alive then
			humanoid.WalkSpeed = RulesConfig.commanderWalkSpeed
		end
	end
end

local function apply(auto: boolean)
	if applied == auto then
		return
	end
	local was = applied
	applied = auto
	setControls(not auto and not touchOnly())
	-- the free camera starts over the hero (at the start of a match the camera may still
	-- look at the lobby the avatar just left)
	local hero = myHero()
	CameraController.setFree(auto, if hero then Vector3.new(hero.x, 0, hero.z) else nil)
	if was == true and not auto then
		restoreWalkSpeed()
	end
end

-- Walk the avatar after the hero the server moves, at the hero's pace (a little faster while
-- it lags), and put it on the hero when it fell far behind (stuck on a corner, a reset).
local function follow(hero)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not root or not hero.alive then
		if humanoid then
			humanoid:Move(Vector3.zero)
		end
		return
	end
	local flat = Vector3.new(hero.x - root.Position.X, 0, hero.z - root.Position.Z)
	local d = flat.Magnitude
	if d > SNAP then
		local y = GroundHeight.at(hero.x, hero.z) + 3.5
		local look = if d > 0.01 then flat.Unit else Vector3.new(0, 0, -1)
		local at = Vector3.new(hero.x, y, hero.z)
		character:PivotTo(CFrame.lookAt(at, at + look))
		humanoid:Move(Vector3.zero)
	elseif d > 0.8 then
		-- the hero's own pace, a little faster while behind: a steady walk, no stop-and-go
		humanoid.WalkSpeed = math.min(RulesConfig.commanderMaxSpeed, RulesConfig.hero.autoSpeed + d * 2)
		humanoid:Move(flat.Unit)
	else
		humanoid:Move(Vector3.zero)
	end
end

-- The stick's push for a drag of `offset` pixels on a stick of `radius` (pure, for tests): no
-- push in the dead middle, full push at the rim and beyond, the direction kept.
function HeroControl.stickVector(offset: Vector2, radius: number): Vector2
	if radius <= 0 then
		return Vector2.zero
	end
	local push = offset.Magnitude / radius
	if push < STICK_DEAD then
		return Vector2.zero
	end
	return offset.Unit * math.min(1, (push - STICK_DEAD) / (1 - STICK_DEAD))
end

-- The walk on the ground for a push of the stick, by the camera's yaw (up = away from it).
function HeroControl.stickWalk(push: Vector2, look: Vector3): Vector3
	local forward = Vector3.new(look.X, 0, look.Z)
	forward = if forward.Magnitude > 1e-3 then forward.Unit else Vector3.new(0, 0, -1)
	local right = Vector3.new(-forward.Z, 0, forward.X)
	return right * push.X - forward * push.Y
end

-- True while a finger drives the general by the stick (the camera does not pan meanwhile).
function HeroControl.stickHeld(): boolean
	return stick.input ~= nil
end

local function releaseStick()
	stick.input = nil
	stick.vector = Vector2.zero
	if stick.onMove then
		stick.onMove(Vector2.zero)
	end
end

-- The HUD's stick: base takes the finger, thumb shows the push (moved in base's units).
function HeroControl.bindStick(base: GuiObject, thumb: GuiObject?)
	local function radius(): number
		return math.max(1, base.AbsoluteSize.X * 0.4)
	end
	stick.onMove = function(offset: Vector2)
		if thumb then
			local units = base.Size.X.Offset / math.max(1, base.AbsoluteSize.X)
			thumb.Position = UDim2.new(0.5, offset.X * units, 0.5, offset.Y * units)
		end
	end
	base.InputBegan:Connect(function(input: InputObject)
		if
			stick.input == nil
			and (
				input.UserInputType == Enum.UserInputType.Touch
				or input.UserInputType == Enum.UserInputType.MouseButton1
			)
		then
			stick.input = input
			stick.start = Vector2.new(input.Position.X, input.Position.Y)
			stick.vector = Vector2.zero
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local same = input == stick.input
			or (
				stick.input ~= nil
				and stick.input.UserInputType == Enum.UserInputType.MouseButton1
				and input.UserInputType == Enum.UserInputType.MouseMovement
			)
		if same then
			local offset = Vector2.new(input.Position.X, input.Position.Y) - stick.start
			local r = radius()
			stick.vector = HeroControl.stickVector(offset, r)
			local shown = if offset.Magnitude > r then offset.Unit * r else offset
			stick.onMove(shown)
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input == stick.input then
			releaseStick()
		end
	end)
end

-- Each frame: the stick walks the avatar (the PlayerModule's controls would set the walk back
-- to nothing every frame, so they are off while the finger is down).
local function driveByStick(driving: boolean)
	if stick.input and not driving then
		releaseStick()
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if stick.input then
		if not stick.controlsOff then
			stick.controlsOff = true
			setControls(false)
		end
		if humanoid then
			local camera = Workspace.CurrentCamera
			local look = if camera then camera.CFrame.LookVector else Vector3.new(0, 0, -1)
			humanoid:Move(HeroControl.stickWalk(stick.vector, look))
		end
		-- the camera that looked elsewhere comes back to the general it now drives
		if CameraController.isInspecting() then
			CameraController.recenter()
		end
	elseif stick.controlsOff then
		stick.controlsOff = false
		if humanoid then
			humanoid:Move(Vector3.zero)
		end
		setControls(applied == false and not touchOnly())
	end
end

function HeroControl.update(_dt: number)
	local hero = myHero()
	if pending ~= nil and hero and (hero.auto == pending or os.clock() - pendingAt >= 3) then
		pending = nil
	end
	local auto = hero ~= nil and HeroControl.isAuto()
	apply(auto)
	if auto and hero and hero.auto then
		follow(hero)
	end
	driveByStick(hero ~= nil and hero.alive and not auto)
end

function HeroControl.clear()
	pending = nil
	releaseStick()
	driveByStick(false)
	apply(false)
end

function HeroControl.start()
	CameraController.setPanBlock(HeroControl.stickHeld)
	task.spawn(function()
		local ok, result = pcall(function()
			local scripts = player:WaitForChild("PlayerScripts", 10)
			local module = scripts and scripts:WaitForChild("PlayerModule", 10)
			return module and require(module):GetControls()
		end)
		controls = if ok and result then result else false
		if applied == true then
			setControls(false)
		end
	end)
end

return HeroControl
