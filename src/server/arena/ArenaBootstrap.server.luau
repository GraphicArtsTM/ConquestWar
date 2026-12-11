--!nonstrict
-- Server entry point for the arena slice (single Place):
-- builds the grey-box arena, creates the remotes and starts the match service.

local Players = game:GetService("Players")

local ArenaBuilder = require(script.Parent.ArenaBuilder)
local Net = require(script.Parent.Net)
local MatchService = require(script.Parent.MatchService)
local StoreService = require(script.Parent.StoreService)
local ErrorReports = require(script.Parent.ErrorReports)

Players.CharacterAutoLoads = true

ArenaBuilder.build()
ArenaBuilder.watchWinter()
Net.init()
ErrorReports.start() -- first: errors of everything that starts after it are counted
MatchService.start()
StoreService.inPlay = MatchService.inPlay
StoreService.start()
ErrorReports.modeOf = function(player: Player): string?
	local match = MatchService.getActive()
	if match and MatchService.inPlay(player) then
		return match.mode.id
	end
	return nil
end

print("[GeneralsConquest] arena ready")
