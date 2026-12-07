--!nonstrict
-- The player's hero: "on its own" (the default) or "I drive it".
--   * On its own: the server's smart hero decides where to go and whom to fight; the avatar
--     walks after the hero's position, the character controls are off, and WASD / arrows /
--     a finger move the camera freely, like in a classic strategy game.
--   * I drive it: the usual commander; WASD or the stick walk the avatar, the camera follows.
-- One button in the HUD (and the Q key) switches between the two.

local Players = game:GetService("Players")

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

local function apply(auto: boolean)
	if applied == auto then
		return
	end
	applied = auto
	setControls(not auto)
	CameraController.setFree(auto)
end

-- Walk the avatar after the hero the server moves (analog speed: it slows down as it
-- arrives, so it does not overshoot and stop every step).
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
		humanoid:Move(flat.Unit * math.clamp(d / 3, 0.35, 1))
	else
		humanoid:Move(Vector3.zero)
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
end

function HeroControl.clear()
	pending = nil
	apply(false)
end

function HeroControl.start()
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
