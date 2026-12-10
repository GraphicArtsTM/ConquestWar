--!nonstrict
-- Server entry point for the arena slice (single Place):
-- builds the grey-box arena, creates the remotes and starts the match service.

local Players = game:GetService("Players")

local ArenaBuilder = require(script.Parent.ArenaBuilder)
local Net = require(script.Parent.Net)
local MatchService = require(script.Parent.MatchService)
local StoreService = require(script.Parent.StoreService)

Players.CharacterAutoLoads = true

ArenaBuilder.build()
ArenaBuilder.watchWinter()
Net.init()
MatchService.start()
StoreService.inPlay = MatchService.inPlay
StoreService.start()

print("[GeneralsConquest] arena ready")
