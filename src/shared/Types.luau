--!strict
-- Shared types: simulation state (server authority) and the network protocol payloads.

export type UnitType = "Guard" | "Ranger" | "Rider"
export type OrderKind = "MoveTo" | "Follow" | "ReturnBase"
export type SquadMode = "Hold" | "MoveTo" | "Follow" | "ReturnBase"
export type SeatMode = "Human" | "Bot" | "TakeoverBot"
export type BotPersonality = "Flanker" | "Centrist" | "Raider"
export type SimPhase = "Running" | "Finished"
export type NodeKind = "Base" | "Junction" | "Beacon" | "Center"
export type BeaconStatus = "Locked" | "Neutral" | "Owned" | "Capturing" | "Contested"

export type MapNode = {
	id: string,
	x: number,
	z: number,
	kind: NodeKind,
	seat: number?, -- owner seat for bases
	radius: number, -- capture radius for beacons, safe radius for bases, 0 for junctions
	nameKey: string,
}

export type MapEdge = {
	a: string,
	b: string,
	length: number,
}

export type Waypoint = {
	x: number,
	z: number,
	node: string?, -- nil for the final "slot" point next to a node or next to the commander
}

export type Squad = {
	id: number,
	seat: number,
	slot: number, -- 1..3, matches the card in the HUD
	unitType: UnitType,
	hp: number,
	maxHp: number,
	alive: boolean,
	x: number,
	z: number,
	faceX: number,
	faceZ: number,
	lastNode: string, -- last road node reached, or the node the squad is parked next to
	waypoints: { Waypoint },
	mode: SquadMode,
	targetNode: string?, -- destination node (beacon, own base, or the follow node)
	followRepathTick: number,
	cooldown: number,
	moving: boolean,
	spawnTick: number,
}

export type Recruit = {
	unitType: UnitType,
	readyTick: number,
	slot: number,
	requestId: string,
}

export type SeatStats = {
	captures: number,
	centerPoints: number,
	sidePoints: number,
	centerPayouts: number,
	sideBeaconsLastPayout: number,
	recruits: number,
	usefulOrders: number,
	usefulMinutes: { [number]: boolean },
	deliveries: number,
	pickups: number,
	controlTicks: number, -- ticks this seat was driven by its human
}

export type Seat = {
	seatId: number,
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number, -- index into RulesConfig.sides
	baseId: string,
	score: number,
	supplies: number,
	recruit: Recruit?,
	noForceTicks: number,
	recoveryUsed: boolean,
	commanderX: number,
	commanderZ: number,
	stats: SeatStats,
	recruitReplies: { [string]: CommandReply },
	recruitReplyOrder: { string },
}

export type Beacon = {
	id: string,
	isCenter: boolean,
	radius: number,
	captureTicks: number,
	points: number,
	owner: number?,
	progressSeat: number?,
	progress: number,
	status: BeaconStatus,
	scoring: boolean,
}

export type Cargo = {
	index: number, -- 1..4, which event of the match
	x: number,
	z: number,
	spawnTick: number,
	expireTick: number,
	carrier: number?, -- squad id
	pickupSeat: number?,
	pickupProgress: number,
	lockedUntil: number,
}

export type CommandReply = {
	ok: boolean,
	err: string?,
}

export type SimEvent = {
	-- "attack" | "death" | "spawn" | "capture" | "centerOpen" | "payout" | "recovery" | "lastMinute"
	-- | "cargoWarning" | "cargoSpawn" | "cargoPickup" | "cargoDrop" | "cargoDelivered" | "cargoExpired" | "finished"
	kind: string,
	a: number?,
	b: number?,
	amount: number?,
	seat: number?,
	node: string?,
	tick: number,
}

export type SeatResult = {
	seatId: number,
	place: number,
	score: number,
	centerPayouts: number,
	sideBeaconsLastPayout: number,
	centerPoints: number,
	sidePoints: number,
	captures: number,
	deliveries: number,
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
}

export type MatchResult = {
	endTick: number,
	places: { SeatResult },
}

export type SeatInit = {
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
}

export type SimParams = {
	matchId: string,
	seed: number,
	seats: { SeatInit },
}

-- Network payloads -------------------------------------------------------------

export type NetSquad = {
	id: number,
	seat: number,
	slot: number,
	unitType: UnitType,
	hp: number,
	maxHp: number,
	x: number,
	z: number,
	fx: number,
	fz: number,
	mode: SquadMode,
	target: string?,
	moving: boolean,
}

export type NetBeacon = {
	id: string,
	owner: number?,
	status: BeaconStatus,
	progress: number, -- 0..1
	progressSeat: number?,
	scoring: boolean,
}

export type NetSeat = {
	seatId: number,
	mode: SeatMode,
	userId: number?,
	name: string,
	side: number,
	score: number,
	supplies: number,
	recruitType: UnitType?,
	recruitReadyTick: number?,
	recruitTotalTicks: number,
	recoveryUsed: boolean,
}

export type NetCargo = {
	index: number,
	x: number,
	z: number,
	expireTick: number,
	carrier: number?,
	pickupSeat: number?,
	pickupProgress: number, -- 0..1
	lockedUntil: number,
}

export type NetState = {
	matchId: string,
	tick: number,
	phase: SimPhase,
	seats: { NetSeat },
	squads: { NetSquad },
	beacons: { NetBeacon },
	cargo: NetCargo?,
}

export type NetSnapshot = {
	matchId: string,
	protocol: number,
	rulesVersion: string,
	yourSeat: number?,
	countdownEndsAt: number, -- workspace:GetServerTimeNow() at which tick 0 starts
	timeScale: number,
	humansAtStart: number,
	tutorial: boolean?,
	state: NetState,
}

export type LobbyPhase = "Idle" | "Queue" | "Countdown" | "Running" | "Results"

export type NetLobbyState = {
	phase: LobbyPhase,
	queuedNames: { string },
	inQueue: boolean,
	queueDeadline: number?, -- server time
	inMatch: boolean,
	matchId: string?,
	canRejoin: boolean,
}

export type NetResults = {
	matchId: string,
	yourSeat: number?,
	humansAtStart: number,
	result: MatchResult,
}

return {}
