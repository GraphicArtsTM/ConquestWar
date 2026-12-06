--!strict
-- UI strings by key, EN and RU. UZ can be added as a third table after a translation check.
-- Placeholders: {1}, {2}, ...

local Locale = {}

export type Lang = "en" | "ru"

local strings: { [string]: { [string]: string } } = {
	en = {
		["game.title"] = "Four Banners",
		["menu.play"] = "Play",
		["menu.cancel"] = "Cancel",
		["menu.searching"] = "Searching… {1}",
		["menu.inQueue"] = "In queue: {1}",
		["menu.matchRunning"] = "A match is in progress. Queue up for the next one.",
		["menu.rejoin"] = "Return to match",
		["menu.language"] = "Русский",
		["menu.hint"] = "Gather gold and wood, build a base, raise an army. Destroy enemy Town Halls or hold the most influence after 12:00.",
		["menu.slice"] = "Strategy slice · 1 player + bots",
		["menu.training"] = "Training",
		["countdown.go"] = "Go!",

		["hud.you"] = "You",
		["hud.bot"] = "Bot",
		["hud.all"] = "All",
		["hud.centerOpensIn"] = "Center opens in {1}",
		["hud.centerOpen"] = "Center is open: +2 influence and gold every 10 s",
		["hud.lastMinute"] = "Last minute!",
		["hud.leaveConfirm"] = "Leave? A bot will take your seat.",
		["hud.yes"] = "Leave",
		["hud.no"] = "Stay",
		["hud.captured"] = "{1} captured {2}",
		["hud.toCommander"] = "To commander",

		["order.Follow"] = "Follow me",
		["order.ReturnBase"] = "Return",
		["order.build"] = "Build",
		["order.sent"] = "Order: {1}",
		["order.attack"] = "attack {1}",
		["order.point"] = "move there",

		["build.title"] = "Construction",
		["build.info"] = "Build near your buildings. A storehouse may stand anywhere away from enemies.",
		["build.started"] = "Construction started: {1}",
		["build.place"] = "Place",
		["build.cancel"] = "Cancel",
		["build.hintPc"] = "Click to place · RMB or Esc to cancel",
		["build.hintTouch"] = "Tap the ground to move the plan",

		["panel.constructing"] = "Under construction: {1}%",
		["panel.researching"] = "Researching: {1}",
		["panel.queue"] = "Training {1} · in queue {2}",
		["panel.cancel"] = "Cancel last",
		["panel.refund"] = "Full refund",
		["panel.done"] = "Done",
		["panel.inProgress"] = "In progress",

		["building.TownHall"] = "Town Hall",
		["building.House"] = "House",
		["building.Storehouse"] = "Storehouse",
		["building.Barracks"] = "Barracks",
		["building.Stable"] = "Stable",
		["building.Forge"] = "Forge",
		["building.Tower"] = "Tower",
		["building.Palisade"] = "Palisade",
		["buildingDesc.TownHall"] = "Trains workers, takes resources, shoots at raiders. If it falls, you are out.",
		["buildingDesc.House"] = "+6 population.",
		["buildingDesc.Storehouse"] = "Drop-off point for workers: build it next to a forest or a mine.",
		["buildingDesc.Barracks"] = "Trains guards and rangers.",
		["buildingDesc.Stable"] = "Trains riders.",
		["buildingDesc.Forge"] = "Builds rams and researches weapons, armor and masonry.",
		["buildingDesc.Tower"] = "Shoots at enemies nearby.",
		["buildingDesc.Palisade"] = "A wall segment: blocks the way until destroyed.",

		["unit.Worker"] = "Worker",
		["unit.Guard"] = "Guards",
		["unit.Ranger"] = "Rangers",
		["unit.Rider"] = "Riders",
		["unit.Ram"] = "Ram",

		["research.Axes"] = "Sharp axes",
		["research.Picks"] = "Iron picks",
		["research.Weapons1"] = "Weapons I",
		["research.Weapons2"] = "Weapons II",
		["research.Armor1"] = "Armor I",
		["research.Armor2"] = "Armor II",
		["research.Masonry"] = "Masonry",

		["toast.built"] = "Built: {1}",
		["toast.lost"] = "Lost: {1}",
		["toast.research"] = "Research done: {1}",
		["toast.underAttack"] = "Your base is under attack!",
		["toast.eliminated"] = "{1} is out: Town Hall destroyed",
		["toast.mineEmpty"] = "A gold mine is exhausted",

		["hint.pop"] = "Population is full: build a House",
		["hint.barracks"] = "Build Barracks to train an army",
		["hint.order"] = "Tap the ground to move your army, tap an enemy building to attack",

		["elim.title"] = "Your Town Hall has fallen",
		["elim.text"] = "You are out of this match. Watch till the end or go back to the lobby.",
		["elim.leave"] = "To lobby",
		["elim.watch"] = "Watch",

		["err.phase"] = "The match is not running",
		["err.busy"] = "Already in progress",
		["err.limit"] = "Limit reached",
		["err.noSquads"] = "No squad selected",
		["err.notOwner"] = "That is not yours",
		["err.badTarget"] = "Not a valid target",
		["err.badKind"] = "Not possible here",
		["err.badRequest"] = "Request rejected",
		["err.rate"] = "Too many orders",
		["err.control"] = "You do not control this seat",
		["err.timeout"] = "No answer from the server",
		["err.eliminated"] = "You are out of this match",
		["err.resources"] = "Not enough resources",
		["err.pop"] = "Population is full: build a House",
		["err.queueFull"] = "The queue is full",
		["err.notBuilt"] = "Not built yet",
		["err.done"] = "Already researched",
		["err.empty"] = "The queue is empty",
		["err.bounds"] = "Too close to the edge",
		["err.blocked"] = "The spot is blocked",
		["err.beacon"] = "Too close to a beacon",
		["err.zone"] = "Too far from your buildings",
		["err.enemyNear"] = "Too close to enemy buildings",
		["err.requires"] = "Requires another building first",
		["err.needs"] = "Requires: {1}",

		["ring.Locked"] = "Opens in {1}",
		["ring.Neutral"] = "Free",
		["ring.Capturing"] = "Capturing",
		["ring.Contested"] = "Contested",
		["node.C"] = "Center",
		["node.O_NE"] = "NE beacon",
		["node.O_SE"] = "SE beacon",
		["node.O_SW"] = "SW beacon",
		["node.O_NW"] = "NW beacon",
		["node.Base"] = "Camp",
		["side.Blue"] = "Blue Diamond",
		["side.Amber"] = "Amber Sun",
		["side.Green"] = "Green Triangle",
		["side.Purple"] = "Purple Crescent",

		["results.title"] = "Results",
		["results.place"] = "Place",
		["results.side"] = "Side",
		["results.status"] = "Status",
		["results.alive"] = "Alive",
		["results.score"] = "Influence",
		["results.gathered"] = "Gathered",
		["results.kills"] = "Kills",
		["results.razed"] = "Razed",
		["results.deliveries"] = "💎",
		["results.vsBots"] = "Against bots",
		["results.youPlace"] = "You placed #{1}",
		["results.winner"] = "Winner: {1}",
		["results.winners"] = "Winners: {1}",
		["results.playAgain"] = "Play again",
		["results.menu"] = "Menu",
		["results.rewardsLater"] = "Career rewards arrive in a later stage",

		["cargo.warning"] = "Crystal cargo in {1}",
		["cargo.spawned"] = "Crystal cargo at the center!",
		["cargo.label"] = "Cargo",
		["cargo.carrying"] = "Carrying cargo",
		["cargo.pickedYou"] = "Your squad carries the cargo: bring it to the Town Hall!",
		["cargo.pickedOther"] = "{1} took the cargo",
		["cargo.dropped"] = "Cargo dropped!",
		["cargo.deliveredBy"] = "{1}: cargo delivered ({2})",
		["cargo.expired"] = "The crystal faded",

		["map.button"] = "Map",
		["map.order"] = "Order",
		["map.inspect"] = "Inspect",
		["map.hintOrder"] = "Tap the map to send your army; tap an enemy building to attack",
		["map.hintInspect"] = "Tap the map to look there",

		["tutorial.title"] = "Training",
		["tutorial.step"] = "Step {1}/{2}",
		["tutorial.skip"] = "Skip",
		["tutorial.next"] = "Next",
		["tutorial.s0"] = "This is your camp. Workers gather gold ⛏ and wood 🌲 on their own. Walk with WASD or the stick; drag with the right mouse button or a finger to look around.",
		["tutorial.s1"] = "More workers, more income. Tap your Town Hall 🏰 and train a 👷 Worker.",
		["tutorial.s2"] = "Each House gives +6 population. Press 🔨 Build → House and place it near the Town Hall.",
		["tutorial.s3"] = "Now Barracks ⚔: they train the army. Build them the same way.",
		["tutorial.s4"] = "When the Barracks are finished, tap them and train Guards or Rangers.",
		["tutorial.s5"] = "Tap the highlighted beacon to send your army there. Beacons give influence and gold.",
		["tutorial.s6"] = "Enemy raiders attack your Town Hall! Select your army and tap the ground next to them.",
		["tutorial.s7"] = "Well done! Win by destroying enemy Town Halls or by holding the most influence at 12:00. Storehouses near forests and mines speed up gathering, towers and palisades protect the base, the Forge makes rams and upgrades.",
		["tutorial.fight"] = "To battle",
		["tutorial.menu"] = "Menu",
		["tutorial.dummy"] = "Dummy",
	},
	ru = {
		["game.title"] = "Четыре знамени",
		["menu.play"] = "Играть",
		["menu.cancel"] = "Отмена",
		["menu.searching"] = "Поиск… {1}",
		["menu.inQueue"] = "В очереди: {1}",
		["menu.matchRunning"] = "Идёт матч. Встаньте в очередь на следующий.",
		["menu.rejoin"] = "Вернуться в матч",
		["menu.language"] = "English",
		["menu.hint"] = "Добывайте золото и дерево, стройте базу, собирайте армию. Разрушьте ратуши врагов или наберите больше всех влияния к 12:00.",
		["menu.slice"] = "Стратегический срез · 1 игрок + боты",
		["menu.training"] = "Обучение",
		["countdown.go"] = "Вперёд!",

		["hud.you"] = "Вы",
		["hud.bot"] = "Бот",
		["hud.all"] = "Все",
		["hud.centerOpensIn"] = "Центр откроется через {1}",
		["hud.centerOpen"] = "Центр открыт: +2 влияния и золото каждые 10 с",
		["hud.lastMinute"] = "Последняя минута!",
		["hud.leaveConfirm"] = "Выйти? Ваше место займёт бот.",
		["hud.yes"] = "Выйти",
		["hud.no"] = "Остаться",
		["hud.captured"] = "{1}: захвачен {2}",
		["hud.toCommander"] = "К командиру",

		["order.Follow"] = "За мной",
		["order.ReturnBase"] = "На базу",
		["order.build"] = "Стройка",
		["order.sent"] = "Приказ: {1}",
		["order.attack"] = "атаковать: {1}",
		["order.point"] = "идти туда",

		["build.title"] = "Строительство",
		["build.info"] = "Стройте рядом со своими зданиями. Склад можно ставить где угодно вдали от врагов.",
		["build.started"] = "Начата стройка: {1}",
		["build.place"] = "Поставить",
		["build.cancel"] = "Отмена",
		["build.hintPc"] = "ЛКМ — поставить · ПКМ или Esc — отмена",
		["build.hintTouch"] = "Коснитесь земли, чтобы сдвинуть план",

		["panel.constructing"] = "Строится: {1}%",
		["panel.researching"] = "Исследуется: {1}",
		["panel.queue"] = "Обучается: {1} · в очереди {2}",
		["panel.cancel"] = "Отменить последнее",
		["panel.refund"] = "Полный возврат",
		["panel.done"] = "Готово",
		["panel.inProgress"] = "В процессе",

		["building.TownHall"] = "Ратуша",
		["building.House"] = "Дом",
		["building.Storehouse"] = "Склад",
		["building.Barracks"] = "Казарма",
		["building.Stable"] = "Конюшня",
		["building.Forge"] = "Кузница",
		["building.Tower"] = "Башня",
		["building.Palisade"] = "Частокол",
		["buildingDesc.TownHall"] = "Обучает рабочих, принимает ресурсы, стреляет по налётчикам. Падёт — вы выбываете.",
		["buildingDesc.House"] = "+6 к населению.",
		["buildingDesc.Storehouse"] = "Пункт сдачи ресурсов: ставьте у леса или шахты.",
		["buildingDesc.Barracks"] = "Обучает стражу и лучников.",
		["buildingDesc.Stable"] = "Обучает всадников.",
		["buildingDesc.Forge"] = "Строит тараны, исследует оружие, броню и каменную кладку.",
		["buildingDesc.Tower"] = "Стреляет по врагам рядом.",
		["buildingDesc.Palisade"] = "Секция стены: перекрывает путь, пока её не сломают.",

		["unit.Worker"] = "Рабочий",
		["unit.Guard"] = "Стража",
		["unit.Ranger"] = "Лучники",
		["unit.Rider"] = "Всадники",
		["unit.Ram"] = "Таран",

		["research.Axes"] = "Острые топоры",
		["research.Picks"] = "Железные кирки",
		["research.Weapons1"] = "Оружие I",
		["research.Weapons2"] = "Оружие II",
		["research.Armor1"] = "Броня I",
		["research.Armor2"] = "Броня II",
		["research.Masonry"] = "Каменная кладка",

		["toast.built"] = "Построено: {1}",
		["toast.lost"] = "Потеряно: {1}",
		["toast.research"] = "Исследовано: {1}",
		["toast.underAttack"] = "Вашу базу атакуют!",
		["toast.eliminated"] = "{1} выбывает: ратуша разрушена",
		["toast.mineEmpty"] = "Золотая шахта истощена",

		["hint.pop"] = "Население заполнено: постройте дом",
		["hint.barracks"] = "Постройте казарму, чтобы нанимать армию",
		["hint.order"] = "Коснитесь земли — армия идёт туда; коснитесь здания врага — атака",

		["elim.title"] = "Ваша ратуша пала",
		["elim.text"] = "Вы выбыли из матча. Досмотрите до конца или вернитесь в лобби.",
		["elim.leave"] = "В лобби",
		["elim.watch"] = "Смотреть",

		["err.phase"] = "Матч не идёт",
		["err.busy"] = "Уже выполняется",
		["err.limit"] = "Достигнут предел",
		["err.noSquads"] = "Отряд не выбран",
		["err.notOwner"] = "Это не ваше",
		["err.badTarget"] = "Неверная цель",
		["err.badKind"] = "Здесь так нельзя",
		["err.badRequest"] = "Запрос отклонён",
		["err.rate"] = "Слишком много приказов",
		["err.control"] = "Вы не управляете этим местом",
		["err.timeout"] = "Сервер не ответил",
		["err.eliminated"] = "Вы выбыли из матча",
		["err.resources"] = "Не хватает ресурсов",
		["err.pop"] = "Население заполнено: постройте дом",
		["err.queueFull"] = "Очередь заполнена",
		["err.notBuilt"] = "Ещё не построено",
		["err.done"] = "Уже исследовано",
		["err.empty"] = "Очередь пуста",
		["err.bounds"] = "Слишком близко к краю",
		["err.blocked"] = "Место занято",
		["err.beacon"] = "Слишком близко к маяку",
		["err.zone"] = "Слишком далеко от ваших зданий",
		["err.enemyNear"] = "Слишком близко к зданиям врага",
		["err.requires"] = "Сначала нужно другое здание",
		["err.needs"] = "Нужно: {1}",

		["ring.Locked"] = "Откроется через {1}",
		["ring.Neutral"] = "Свободен",
		["ring.Capturing"] = "Захват",
		["ring.Contested"] = "Спорный",
		["node.C"] = "Центр",
		["node.O_NE"] = "Маяк СВ",
		["node.O_SE"] = "Маяк ЮВ",
		["node.O_SW"] = "Маяк ЮЗ",
		["node.O_NW"] = "Маяк СЗ",
		["node.Base"] = "Лагерь",
		["side.Blue"] = "Синий ромб",
		["side.Amber"] = "Янтарное солнце",
		["side.Green"] = "Зелёный треугольник",
		["side.Purple"] = "Пурпурный месяц",

		["results.title"] = "Итоги",
		["results.place"] = "Место",
		["results.side"] = "Сторона",
		["results.status"] = "Статус",
		["results.alive"] = "В игре",
		["results.score"] = "Влияние",
		["results.gathered"] = "Добыто",
		["results.kills"] = "Убито",
		["results.razed"] = "Снесено",
		["results.deliveries"] = "💎",
		["results.vsBots"] = "Против ботов",
		["results.youPlace"] = "Вы на {1}-м месте",
		["results.winner"] = "Победитель: {1}",
		["results.winners"] = "Победители: {1}",
		["results.playAgain"] = "Играть ещё",
		["results.menu"] = "Меню",
		["results.rewardsLater"] = "Награды карьеры появятся на следующем этапе",

		["cargo.warning"] = "Кристалл появится через {1}",
		["cargo.spawned"] = "Кристалл в центре!",
		["cargo.label"] = "Кристалл",
		["cargo.carrying"] = "Несёт кристалл",
		["cargo.pickedYou"] = "Ваш отряд несёт кристалл: доставьте его к ратуше!",
		["cargo.pickedOther"] = "{1} забирает кристалл",
		["cargo.dropped"] = "Кристалл упал!",
		["cargo.deliveredBy"] = "{1}: кристалл доставлен ({2})",
		["cargo.expired"] = "Кристалл угас",

		["map.button"] = "Карта",
		["map.order"] = "Приказ",
		["map.inspect"] = "Осмотр",
		["map.hintOrder"] = "Коснитесь карты — армия идёт туда; здание врага — атака",
		["map.hintInspect"] = "Коснитесь карты, чтобы посмотреть туда",

		["tutorial.title"] = "Обучение",
		["tutorial.step"] = "Шаг {1}/{2}",
		["tutorial.skip"] = "Пропустить",
		["tutorial.next"] = "Далее",
		["tutorial.s0"] = "Это ваш лагерь. Рабочие сами добывают золото ⛏ и дерево 🌲. Ходите WASD или стиком; тяните правой кнопкой мыши или пальцем, чтобы осмотреться.",
		["tutorial.s1"] = "Больше рабочих — больше дохода. Коснитесь ратуши 🏰 и обучите 👷 рабочего.",
		["tutorial.s2"] = "Каждый дом даёт +6 населения. Нажмите 🔨 Стройка → Дом и поставьте его у ратуши.",
		["tutorial.s3"] = "Теперь казарма ⚔: в ней обучается армия. Постройте её так же.",
		["tutorial.s4"] = "Когда казарма достроится, коснитесь её и обучите стражу или лучников.",
		["tutorial.s5"] = "Коснитесь подсвеченного маяка, чтобы отправить туда армию. Маяки дают влияние и золото.",
		["tutorial.s6"] = "Налётчики атакуют вашу ратушу! Выберите армию и коснитесь земли рядом с ними.",
		["tutorial.s7"] = "Отлично! Побеждает тот, кто разрушит ратуши врагов или наберёт больше всех влияния к 12:00. Склады у леса и шахт ускоряют добычу, башни и частокол защищают базу, кузница даёт тараны и улучшения.",
		["tutorial.fight"] = "В бой",
		["tutorial.menu"] = "Меню",
		["tutorial.dummy"] = "Чучело",
	},
}

function Locale.get(lang: string, key: string, ...: any): string
	local tableForLang = strings[lang] or strings.en
	local text = tableForLang[key] or strings.en[key] or key
	local args = { ... }
	if #args > 0 then
		text = string.gsub(text, "{(%d+)}", function(index: string): string
			local value = args[tonumber(index) :: number]
			return if value ~= nil then tostring(value) else ""
		end)
	end
	return text
end

-- "m:ss"
function Locale.format(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

function Locale.has(lang: string, key: string): boolean
	local list = strings[lang]
	return list ~= nil and list[key] ~= nil
end

function Locale.missingKeys(): { string }
	local missing = {}
	for lang, list in strings do
		for otherLang, otherList in strings do
			if otherLang ~= lang then
				for key in otherList do
					if list[key] == nil then
						table.insert(missing, lang .. ":" .. key)
					end
				end
			end
		end
	end
	table.sort(missing)
	return missing
end

return Locale
