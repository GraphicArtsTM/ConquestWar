--!strict
-- The training (stage 9h): six short chapters that teach the match by doing it, the reward
-- for finishing it once, and the pure step logic the client runner and the tests share.
--
-- Chapters: 1 the camp (camera), 2 economy (worker, house), 3 the army (barracks, soldiers,
-- selection), 4 the general (drive him to a flag and give him back), 5 the map (a beacon, a
-- robbers' camp), 6 the defence (raiders at the Town Hall). Each step has one goal with a
-- counter; a step that takes long shows more help and then lets the player go on.

local Tutorial = {}

export type Step = {
	id: string,
	chapter: number,
	goal: string, -- "camera" | "train" | "army" | "build" | "select" | "manual" | "reach" | "auto" | "capture" | "camp" | "defend"
	need: number,
	unit: string?, -- train: the unit kind
	btype: string?, -- build: the building type
	ui: { string }?, -- the HUD targets the arrow shows, first one shown wins (Tutorial targets)
	world: string?, -- the world target: "hall" | "barracks" | "flag" | "beacon" | "camp" | "enemy"
}

Tutorial.chapters = { "camp", "economy", "army", "general", "map", "defence" }

-- The HUD's tutorial targets (the attribute "Tut" of a GuiObject): "build" the build button,
-- "build:<type>" a card of the build menu, "place" the touch "Place" button, "train:<kind>" a
-- card of the building panel, "card:<kind>" a squad card, "lead" the general's button,
-- "stick" the general's stick.
Tutorial.steps = {
	{ id = "look", chapter = 1, goal = "camera", need = 1 },
	-- stage 9k: the Town Hall trains a gold worker or a wood worker: one of each
	{
		id = "workerGold",
		chapter = 2,
		goal = "train",
		unit = "WorkerGold",
		need = 1,
		ui = { "train:WorkerGold" },
		world = "hall",
	},
	{
		id = "workerWood",
		chapter = 2,
		goal = "train",
		unit = "WorkerWood",
		need = 1,
		ui = { "train:WorkerWood" },
		world = "hall",
	},
	{
		id = "house",
		chapter = 2,
		goal = "build",
		btype = "House",
		need = 1,
		ui = { "place", "build:House", "build" },
	},
	{
		id = "barracks",
		chapter = 3,
		goal = "build",
		btype = "Barracks",
		need = 1,
		ui = { "place", "build:Barracks", "build" },
	},
	{
		id = "soldiers",
		chapter = 3,
		goal = "army",
		need = 2,
		ui = { "train:Guard", "train:Ranger" },
		world = "barracks",
	},
	{ id = "select", chapter = 3, goal = "select", need = 1, ui = { "card:All" } },
	{ id = "lead", chapter = 4, goal = "manual", need = 1, ui = { "lead" } },
	{ id = "walk", chapter = 4, goal = "reach", need = 1, ui = { "stick" }, world = "flag" },
	{ id = "auto", chapter = 4, goal = "auto", need = 1, ui = { "lead" } },
	{ id = "beacon", chapter = 5, goal = "capture", need = 1, ui = { "card:All" }, world = "beacon" },
	{ id = "camp", chapter = 5, goal = "camp", need = 1, ui = { "card:All" }, world = "camp" },
	{ id = "defend", chapter = 6, goal = "defend", need = 1, ui = { "card:All" }, world = "enemy" },
} :: { Step }

Tutorial.count = #Tutorial.steps

-- More help after HELP_AFTER seconds on a step, "Next step" after SKIP_AFTER.
Tutorial.helpAfter = 30
Tutorial.skipAfter = 75
-- Seconds a finished goal stays ticked before the next step comes.
Tutorial.doneHold = 1.2
-- Studs the camera's aim has to move for the camera step (or seconds of looking around).
Tutorial.lookDistance = 28
Tutorial.lookSeconds = 14
-- The general's flag: studs from the camp towards the middle, and how near counts.
Tutorial.flagAhead = 46
Tutorial.flagRadius = 9
-- The robbers' camp of the lesson is weaker: this share of its health.
Tutorial.campShare = 0.3

-- The reward for finishing the training, once per account.
Tutorial.reward = { embers = 67, fieldKeys = 1, xp = 67, title = "cadet" }

function Tutorial.step(index: number): Step?
	return Tutorial.steps[index]
end

function Tutorial.indexOf(id: string): number?
	for i, step in Tutorial.steps do
		if step.id == id then
			return i
		end
	end
	return nil
end

-- The steps of chapter `chapter`: (first index, last index).
function Tutorial.chapterRange(chapter: number): (number, number)
	local first, last = math.huge, 0
	for i, step in Tutorial.steps do
		if step.chapter == chapter then
			first = math.min(first, i)
			last = math.max(last, i)
		end
	end
	return first, last
end

-- Is step `index` the last of its chapter (a chapter fanfare after it)?
function Tutorial.endsChapter(index: number): boolean
	local step = Tutorial.steps[index]
	if not step then
		return false
	end
	local _, last = Tutorial.chapterRange(step.chapter)
	return last == index
end

-- Share of the training done when step `index` starts (0 at the first step, 1 at the end).
function Tutorial.share(index: number): number
	return math.clamp((index - 1) / Tutorial.count, 0, 1)
end

-- The step's counter from what happened: (have, done). `facts` holds the runner's numbers:
--   moved (studs the camera aim moved), looked (seconds on the step), trained (kind -> count;
--   a worker as "Worker" .. job: "WorkerGold" / "WorkerWood"),
--   army (soldiers ordered), built (type -> count), selected (squads selected), manual (bool),
--   flagDistance (studs from the general to the flag), captured, camps, defended.
function Tutorial.progress(step: Step, facts: { [string]: any }): (number, boolean)
	local goal = step.goal
	local have = 0
	if goal == "camera" then
		local moved = (facts.moved or 0) >= Tutorial.lookDistance
		local looked = (facts.looked or 0) >= Tutorial.lookSeconds
		have = if moved or looked then 1 else 0
	elseif goal == "train" then
		have = ((facts.trained or {}) :: { [string]: number })[step.unit or ""] or 0
	elseif goal == "army" then
		have = facts.army or 0
	elseif goal == "build" then
		have = ((facts.built or {}) :: { [string]: number })[step.btype or ""] or 0
	elseif goal == "select" then
		have = facts.selected or 0
	elseif goal == "manual" then
		have = if facts.manual == true then 1 else 0
	elseif goal == "reach" then
		local d = facts.flagDistance
		have = if d ~= nil and d <= Tutorial.flagRadius then 1 else 0
	elseif goal == "auto" then
		have = if facts.manual == false then 1 else 0
	elseif goal == "capture" then
		have = facts.captured or 0
	elseif goal == "camp" then
		have = facts.camps or 0
	elseif goal == "defend" then
		have = facts.defended or 0
	end
	have = math.min(have, step.need)
	return have, have >= step.need
end

-- The help level after `seconds` on a step: 0 the instruction, 1 more help, 2 "Next step".
function Tutorial.helpLevel(seconds: number): number
	if seconds >= Tutorial.skipAfter then
		return 2
	elseif seconds >= Tutorial.helpAfter then
		return 1
	end
	return 0
end

-- The first target of `wanted` that `shown(key)` finds on the screen, or nil.
function Tutorial.pickTarget(wanted: { string }?, shown: (string) -> boolean): string?
	if not wanted then
		return nil
	end
	for _, key in wanted do
		if shown(key) then
			return key
		end
	end
	return nil
end

return Tutorial
