--!nonstrict
-- Server entry point for the arena slice (single Place):
-- builds the grey-box arena, creates the remotes and starts the match service.

local Players = game:GetService("Players")

local ArenaBuilder = require(script.Parent.ArenaBuilder)
local Net = require(script.Parent.Net)
local MatchService = require(script.Parent.MatchService)

Players.CharacterAutoLoads = true

ArenaBuilder.build()
Net.init()
MatchService.start()

print("[FourBanners] arena ready")
