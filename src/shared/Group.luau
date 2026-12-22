--!strict
-- The game's Roblox community (stage 9q): the reward for joining it and the window that asks
-- to join. The reward comes once per account: Embers and an emblem nobody can buy. The server
-- checks the membership itself (Player:IsInGroupAsync / GroupService), never the client's word.
-- The window shows at a random moment of the lobby menu (never in a match, a search, a custom
-- room or the training), at most once a session and once per `askEvery` seconds.

local Group = {}

Group.id = 735228116 -- "GraphicArts", the owner of the experience
Group.name = "GraphicArts"
Group.embers = 50
Group.item = "emblem_group"

-- seconds of the menu standing open (nothing else on top) before the window, chosen at random
Group.askAfter = { min = 35, max = 150 }
-- seconds between two windows of one account (the profile keeps the last one)
Group.askEvery = 20 * 3600
-- a failed membership check waits this long before the next one (seconds, server)
Group.checkCooldown = 4

-- The menu seconds before the window this session: a random moment in askAfter.
function Group.askDelay(random: Random?): number
	local r = random or Random.new()
	return r:NextNumber(Group.askAfter.min, Group.askAfter.max)
end

return Group
