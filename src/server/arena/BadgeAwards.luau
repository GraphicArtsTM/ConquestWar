--!strict
-- Gives the Roblox badges a profile has earned (Shared/Badges, stage 9r). Called with every
-- fresh copy of a player's profile; each badge is asked of Roblox at most once per server
-- session and player. Wrapped: a failed badge call never breaks the game.

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Badges = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Badges"))

local BadgeAwards = {}

local done: { [number]: { [number]: boolean } } = {} -- userId -> badge ids asked this session

Players.PlayerRemoving:Connect(function(player)
	done[player.UserId] = nil
end)

function BadgeAwards.sync(userId: number, data: any)
	local player = Players:GetPlayerByUserId(userId)
	if not player or type(data) ~= "table" or type(data.achievements) ~= "table" then
		return
	end
	local asked = done[userId] or {}
	done[userId] = asked
	for _, id in Badges.due(data) do
		if not asked[id] then
			asked[id] = true
			task.spawn(function()
				local okHas, has = pcall(function()
					return BadgeService:UserHasBadgeAsync(userId, id)
				end)
				if okHas and has then
					return
				end
				local ok, err = pcall(function()
					return BadgeService:AwardBadge(userId, id)
				end)
				if not ok then
					asked[id] = nil -- try again with the next profile copy
					warn("[GeneralsConquest] badge " .. id .. ": " .. tostring(err))
				end
			end)
		end
	end
end

return BadgeAwards
