--!strict
-- UI strings by key, EN and RU. UZ can be added as a third table after a translation check.
-- Placeholders: {1}, {2}, ...

local Locale = {}

export type Lang = "en" | "ru"

local strings: { [string]: { [string]: string } } = {
	en = {
		["game.title"] = "Four Banners",
		["game.subtitle"] = "Four commanders, five beacons, 6:30",
		["menu.play"] = "Play",
		["menu.cancel"] = "Cancel",
		["menu.searching"] = "Searching… {1}",
		["menu.inQueue"] = "In queue: {1}",
		["menu.startsIn"] = "Match starts in {1}",
		["menu.matchRunning"] = "A match is in progress. Queue up for the next one.",
		["menu.rejoin"] = "Return to match",
		["menu.language"] = "Русский",
		["menu.hint"] = "Lead squads to beacons. The most influence after 6:30 wins.",
		["menu.slice"] = "Vertical slice · 1 player + bots",
		["countdown.go"] = "Go!",
		["hud.you"] = "You",
		["hud.bot"] = "Bot",
		["hud.all"] = "All",
		["hud.recruit"] = "Recruit",
		["hud.supplies"] = "Supplies",
		["hud.empty"] = "Empty",
		["hud.recruiting"] = "Recruiting {1}s",
		["hud.centerOpensIn"] = "Center opens in {1}",
		["hud.centerOpen"] = "Center is open: +2 every 10 s",
		["hud.lastMinute"] = "Last minute!",
		["hud.firstHint"] = "Tap a beacon to send your guards",
		["hud.recruitHint"] = "Recruit a second squad",
		["hud.leave"] = "Leave match",
		["hud.leaveConfirm"] = "Leave? A bot will take your seat.",
		["hud.yes"] = "Leave",
		["hud.no"] = "Stay",
		["hud.freeGuards"] = "Reinforcements: free guards arrived",
		["hud.captured"] = "{1} captured {2}",
		["status.Hold"] = "Holding camp",
		["status.Moving"] = "→ {1}",
		["status.At"] = "At {1}",
		["status.Follow"] = "Following",
		["status.ReturnBase"] = "Returning",
		["status.AtBase"] = "In camp",
		["order.Follow"] = "Follow me",
		["order.ReturnBase"] = "Return to base",
		["order.sent"] = "Order: {1}",
		["recruit.title"] = "Recruit a squad",
		["recruit.close"] = "Close",
		["recruit.counter"] = "Strong vs {1}",
		["recruit.arrives"] = "Appears in camp in 2 s",
		["unit.Guard"] = "Guards",
		["unit.Ranger"] = "Rangers",
		["unit.Rider"] = "Riders",
		["role.Guard"] = "Hold points, shield allies",
		["role.Ranger"] = "Ranged support",
		["role.Rider"] = "Fast flanking",
		["err.phase"] = "The match is not running",
		["err.busy"] = "A squad is already being recruited",
		["err.limit"] = "Squad limit reached (3)",
		["err.supplies"] = "Not enough supplies",
		["err.noSquads"] = "No squad selected",
		["err.notOwner"] = "That squad is not yours",
		["err.badTarget"] = "Not a valid target",
		["err.badKind"] = "Unknown order",
		["err.badRequest"] = "Request rejected",
		["err.rate"] = "Too many orders",
		["err.control"] = "You do not control this seat",
		["err.timeout"] = "No answer from the server",
		["ring.Locked"] = "Opens in {1}",
		["ring.Neutral"] = "Free",
		["ring.Capturing"] = "Capturing",
		["ring.Contested"] = "Contested",
		["ring.Owned"] = "{1}",
		["beacon.Contested"] = "Beacon contested",
		["cargo.delivered"] = "Cargo delivered",
		["node.C"] = "Center",
		["node.O_NE"] = "NE beacon",
		["node.O_SE"] = "SE beacon",
		["node.O_SW"] = "SW beacon",
		["node.O_NW"] = "NW beacon",
		["node.Base"] = "Camp",
		["node.Junction"] = "Crossroads",
		["side.Blue"] = "Blue Diamond",
		["side.Amber"] = "Amber Sun",
		["side.Green"] = "Green Triangle",
		["side.Purple"] = "Purple Crescent",
		["results.title"] = "Results",
		["results.place"] = "Place",
		["results.side"] = "Side",
		["results.score"] = "Influence",
		["results.center"] = "Center",
		["results.sides"] = "Side beacons",
		["results.captures"] = "Captures",
		["results.vsBots"] = "Against bots",
		["results.youPlace"] = "You placed #{1}",
		["results.winner"] = "Winner: {1}",
		["results.winners"] = "Winners: {1}",
		["results.playAgain"] = "Play again",
		["results.menu"] = "Menu",
		["results.rewardsLater"] = "Career rewards arrive in a later stage",
	},
	ru = {
		["game.title"] = "Четыре знамени",
		["game.subtitle"] = "Четыре командира, пять маяков, 6:30",
		["menu.play"] = "Играть",
		["menu.cancel"] = "Отмена",
		["menu.searching"] = "Поиск… {1}",
		["menu.inQueue"] = "В очереди: {1}",
		["menu.startsIn"] = "Матч начнётся через {1}",
		["menu.matchRunning"] = "Идёт матч. Встаньте в очередь на следующий.",
		["menu.rejoin"] = "Вернуться в матч",
		["menu.language"] = "English",
		["menu.hint"] = "Ведите отряды к маякам. Побеждает тот, у кого больше влияния через 6:30.",
		["menu.slice"] = "Игровой срез · 1 игрок + боты",
		["countdown.go"] = "Вперёд!",
		["hud.you"] = "Вы",
		["hud.bot"] = "Бот",
		["hud.all"] = "Все",
		["hud.recruit"] = "Нанять",
		["hud.supplies"] = "Припасы",
		["hud.empty"] = "Пусто",
		["hud.recruiting"] = "Набор {1} с",
		["hud.centerOpensIn"] = "Центр откроется через {1}",
		["hud.centerOpen"] = "Центр открыт: +2 каждые 10 сек.",
		["hud.lastMinute"] = "Последняя минута!",
		["hud.firstHint"] = "Нажмите на маяк, чтобы отправить стражей",
		["hud.recruitHint"] = "Наймите второй отряд",
		["hud.leave"] = "Покинуть матч",
		["hud.leaveConfirm"] = "Покинуть матч? Ваше место займёт бот.",
		["hud.yes"] = "Покинуть",
		["hud.no"] = "Остаться",
		["hud.freeGuards"] = "Подкрепление: прибыли бесплатные стражи",
		["hud.captured"] = "{1} захватил: {2}",
		["status.Hold"] = "Держит лагерь",
		["status.Moving"] = "→ {1}",
		["status.At"] = "У цели: {1}",
		["status.Follow"] = "За командиром",
		["status.ReturnBase"] = "Возвращается",
		["status.AtBase"] = "В лагере",
		["order.Follow"] = "За мной",
		["order.ReturnBase"] = "На базу",
		["order.sent"] = "Приказ: {1}",
		["recruit.title"] = "Нанять отряд",
		["recruit.close"] = "Закрыть",
		["recruit.counter"] = "Силён против: {1}",
		["recruit.arrives"] = "Появится в лагере через 2 с",
		["unit.Guard"] = "Стражи",
		["unit.Ranger"] = "Стрелки",
		["unit.Rider"] = "Всадники",
		["role.Guard"] = "Держать точку, прикрывать",
		["role.Ranger"] = "Поддержка с расстояния",
		["role.Rider"] = "Быстрый фланг",
		["err.phase"] = "Матч не идёт",
		["err.busy"] = "Уже идёт набор отряда",
		["err.limit"] = "Достигнут лимит отрядов (3)",
		["err.supplies"] = "Не хватает припасов",
		["err.noSquads"] = "Не выбран отряд",
		["err.notOwner"] = "Это не ваш отряд",
		["err.badTarget"] = "Недопустимая цель",
		["err.badKind"] = "Неизвестный приказ",
		["err.badRequest"] = "Запрос отклонён",
		["err.rate"] = "Слишком много приказов",
		["err.control"] = "Вы не управляете этим местом",
		["err.timeout"] = "Сервер не ответил",
		["ring.Locked"] = "Откроется через {1}",
		["ring.Neutral"] = "Свободен",
		["ring.Capturing"] = "Захват",
		["ring.Contested"] = "Спор",
		["ring.Owned"] = "{1}",
		["beacon.Contested"] = "Маяк оспаривается",
		["cargo.delivered"] = "Груз доставлен",
		["node.C"] = "Центр",
		["node.O_NE"] = "Маяк СВ",
		["node.O_SE"] = "Маяк ЮВ",
		["node.O_SW"] = "Маяк ЮЗ",
		["node.O_NW"] = "Маяк СЗ",
		["node.Base"] = "Лагерь",
		["node.Junction"] = "Перекрёсток",
		["side.Blue"] = "Синий ромб",
		["side.Amber"] = "Янтарное солнце",
		["side.Green"] = "Зелёный треугольник",
		["side.Purple"] = "Фиолетовый полумесяц",
		["results.title"] = "Итоги",
		["results.place"] = "Место",
		["results.side"] = "Сторона",
		["results.score"] = "Влияние",
		["results.center"] = "Центр",
		["results.sides"] = "Боковые",
		["results.captures"] = "Захваты",
		["results.vsBots"] = "Против ботов",
		["results.youPlace"] = "Ваше место: {1}",
		["results.winner"] = "Победитель: {1}",
		["results.winners"] = "Победители: {1}",
		["results.playAgain"] = "Играть снова",
		["results.menu"] = "В меню",
		["results.rewardsLater"] = "Награды карьеры появятся на следующих этапах",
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
