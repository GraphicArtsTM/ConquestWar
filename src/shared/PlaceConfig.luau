--!strict
-- Places of the experience and the role of a server (GDD "Межсерверный поиск"). One build is
-- published to both places; the role comes from game.PlaceId:
--   * "lobby" — the root place: menu, search (MemoryStore queues), custom rooms, teleports out;
--   * "arena" — reserved servers, one match each: accept by matchId, play, teleport back;
--   * "solo"  — Studio or an unknown place: the old single-place flow (local queue and match
--               on one server), so everything can be tried alone without teleports.

local PlaceConfig = {}

export type Role = "lobby" | "arena" | "solo"

PlaceConfig.universeId = 10783162404
PlaceConfig.lobbyPlaceId = 119583480821852
PlaceConfig.arenaPlaceId = 92089364055574

-- Seconds an arena waits for the people of its lineup before it starts without the missing
-- ones (their seats play as takeover bots and stay open for them like a rejoin).
PlaceConfig.arrivalSeconds = 25
-- A lineup's reservation is dropped when nobody reached the arena by then.
PlaceConfig.lineupTtl = 120
-- Join in progress: a seat the lobby routes a player to is held this long for them; if they do
-- not arrive by then (a failed teleport, a closed game), the arena offers it again.
PlaceConfig.jipHoldSeconds = 30

function PlaceConfig.role(placeId: number, isStudio: boolean): Role
	if isStudio then
		return "solo"
	end
	if placeId == PlaceConfig.lobbyPlaceId then
		return "lobby"
	elseif placeId == PlaceConfig.arenaPlaceId then
		return "arena"
	end
	return "solo"
end

return PlaceConfig
