--!nonstrict
-- Current UI language (EN / RU) with a change signal. Strings live in Shared/Locale.

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Locale = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Locale"))
local Signal = require(script.Parent.Signal)

local Lang = {}

Lang.changed = Signal.new()

local function detect(): string
	local ok, localeId = pcall(function()
		return Players.LocalPlayer.LocaleId
	end)
	if not ok or typeof(localeId) ~= "string" or localeId == "" then
		localeId = LocalizationService.RobloxLocaleId
	end
	if string.sub(string.lower(localeId or ""), 1, 2) == "ru" then
		return "ru"
	end
	return "en"
end

Lang.current = detect()

function Lang.t(key: string, ...: any): string
	return Locale.get(Lang.current, key, ...)
end

-- A refusal from the server in the player's language (never a raw "err.x" key).
function Lang.err(code: any): string
	return Locale.err(Lang.current, code)
end

function Lang.set(lang: string)
	if lang ~= Lang.current then
		Lang.current = lang
		Lang.changed:fire(lang)
	end
end

function Lang.toggle()
	Lang.set(if Lang.current == "ru" then "en" else "ru")
end

Lang.formatTime = Locale.format

return Lang
