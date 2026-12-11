--!strict
-- Roblox analytics (GDD section 13, stage 7m): the Embers economy (where they come from and
-- where they go), the onboarding funnel and a custom event per finished match. Every call is
-- wrapped: analytics never breaks the game, and Studio without the service just skips it.

local AnalyticsService = game:GetService("AnalyticsService")

local Analytics = {}

Analytics.currency = "Embers"

-- The onboarding funnel: Roblox keeps the first time of each step per player.
Analytics.steps = {
	joined = { 1, "Joined" },
	tutorial = { 2, "TutorialDone" },
	firstMatch = { 3, "FirstMatch" },
	firstWin = { 4, "FirstWin" },
	level5 = { 5, "Level5" },
} :: { [string]: { any } }

-- One change of the Embers balance. `txType` is an Enum.AnalyticsEconomyTransactionType name
-- (Gameplay, Shop, IAP, TimedReward, Onboarding, ContextualPurchase); `sku` what it was for.
function Analytics.embers(player: Player?, delta: number, balance: number, txType: string, sku: string?)
	if not player or delta == 0 then
		return
	end
	pcall(function()
		local flow = if delta > 0 then Enum.AnalyticsEconomyFlowType.Source else Enum.AnalyticsEconomyFlowType.Sink
		local kind = (Enum.AnalyticsEconomyTransactionType :: any)[txType]
			or Enum.AnalyticsEconomyTransactionType.Gameplay
		AnalyticsService:LogEconomyEvent(player, flow, Analytics.currency, math.abs(delta), balance, kind.Name, sku)
	end)
end

function Analytics.step(player: Player?, name: string)
	local step = Analytics.steps[name]
	if not player or not step then
		return
	end
	pcall(function()
		AnalyticsService:LogOnboardingFunnelStepEvent(player, step[1], step[2])
	end)
end

-- A finished public match: the value is the place, the mode is a custom field.
function Analytics.match(player: Player?, mode: string, place: number, seats: number)
	if not player then
		return
	end
	pcall(function()
		AnalyticsService:LogCustomEvent(player, "MatchEnd", place, {
			[Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = mode,
			[Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = tostring(seats),
		})
	end)
end

-- A person's place in a match with bots (stage 8d): the value is the place, the fields the
-- bots' level, the mode and how many bots played. Read in the Roblox analytics as "BotMatch"
-- by level: the average should stay near 2.5 (bots fitted to the player's rating).
function Analytics.botMatch(player: Player?, place: number, botLevel: string, mode: string, bots: number)
	if not player then
		return
	end
	pcall(function()
		AnalyticsService:LogCustomEvent(player, "BotMatch", place, {
			[Enum.AnalyticsCustomFieldKeys.CustomField01.Name] = botLevel,
			[Enum.AnalyticsCustomFieldKeys.CustomField02.Name] = mode,
			[Enum.AnalyticsCustomFieldKeys.CustomField03.Name] = tostring(bots),
		})
	end)
end

return Analytics
