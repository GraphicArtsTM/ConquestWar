# Четыре знамени / Four Banners — стратегический слой

Roblox 3D, ПК и телефон. Полный дизайн — в [`docs/GDD.md`](docs/GDD.md), план стратегического
слоя — в [`docs/STRATEGY_PLAN.md`](docs/STRATEGY_PLAN.md).

Этапы 1–2 дали матч на четыре места, маяки, отряды и кристальный груз. Стратегический слой
превращает это в RTS, где побеждает тот, кто лучше планирует:

- **Экономика.** Рабочие сами добывают **золото** в шахтах и **дерево** в лесу (каждое дерево
  рубится и падает, лес редеет) и несут к ратуше или складу. Кнопки «−/+» в верхней панели
  делят рабочих между золотом и деревом. Население ограничено домами (до 60).
- **База.** Ратуша, дом, склад (точка сдачи у дальнего леса или шахты-расширения), казарма,
  конюшня, кузница, башня, частокол. Стройка только в зоне своих зданий (склад — где угодно
  вдали от врагов); фундамент сам «вырастает» из земли. Башни и ратуша стреляют.
- **Армия.** Стража 🛡, лучники 🏹, всадники 🐎 (камень-ножницы-бумага, ×1,5 по контр-типу)
  и таран 🪵 против зданий. Кузница даёт оружие и броню I/II и каменную кладку,
  ратуша — топоры и кирки.
- **Карта** генерируется по seed матча: лес, скалы, пруды, проходы, шахты у каждой базы и
  в углах. Карта симметрична поворотом на 90°, так что старты равны, но каждый матч другой.
  Нет «дорог» — армия идёт куда угодно, обходя лес, воду и стены (поиск пути по сетке).
- **Победа:** разрушить ратуши всех соперников или иметь больше всех **влияния** к 12:00
  (маяки дают влияние и золото каждые 10 с, центр открывается в 2:00, груз приносит
  золото и дерево). Выбывший видит «Ваша ратуша пала» и может досмотреть матч.
- **Боты** трёх стилей (Раш, Экономика, Контроль) играют теми же командами: строят по плану,
  держат баланс рабочих, контрят состав врага, защищают базу, ходят волнами с таранами.
- **Обучение** (7 шагов): рабочий → дом → казарма → найм → маяк → оборона ратуши.

## Быстрый старт

Нужны Roblox Studio и [Rojo 7](https://rojo.space) (версии инструментов закреплены в `rokit.toml`).

```bash
rokit install
```

```bash
rojo serve
```

1. Откройте в Studio пустой Baseplate, в плагине Rojo нажмите **Connect** (localhost:34872).
2. Нажмите **Play** (F5). Появится меню — нажмите **«Играть»**. Если на сервере все игроки нажали
   «Играть», матч стартует сразу; свободные места займут боты.
3. Для 2–4 игроков: вкладка **Test → Clients and Servers**, выберите число клиентов, **Start**.
   В каждом окне клиента нажмите «Играть».

Без живой синхронизации можно собрать готовый Place и открыть его двойным щелчком:

```bash
rojo build default.project.json -o FourBanners.rbxlx
```

### Ускорение матча для проверки

Только в Studio: во время Play в командной строке **сервера** выполните

```lua
workspace:SetAttribute("FB_TimeScale", 10)
```

Матч 12:00 пройдёт примерно за 72 секунды. Верните `1`, чтобы играть в обычном темпе.

## Управление

| Действие | ПК | Телефон |
|---|---|---|
| Движение командира | WASD | Стик слева |
| Выбор армии | `1` — все, `2`–`5` — стража / лучники / всадники / тараны, или карточки внизу | Карточки внизу |
| Выбрать отряд | ЛКМ по своему отряду (второй клик — весь его тип) | Тап по отряду |
| Идти в точку | ЛКМ по земле | Тап по земле |
| Атаковать здание | ЛКМ по зданию врага | Тап по зданию врага |
| Захватить маяк / к грузу | ЛКМ по кольцу маяка или грузу | Тап по кольцу или грузу |
| За мной / На базу | `F` / `R` или кнопки | Кнопки |
| Стройка | `B` → здание → ЛКМ поставить (частокол — серией), ПКМ/`Esc` отмена | «Стройка» → здание → тап по месту → «Поставить» |
| Панель своего здания (найм, очередь, исследования) | ЛКМ по зданию, `H` — ратуша | Тап по зданию, кнопка 🏰 |
| Рабочие на золото / дерево | Кнопки «−/+» в верхней панели | То же |
| Осмотреться | Тянуть ПКМ | Тянуть пальцем по миру |
| Карта «Приказ/Осмотр» | `M` или кнопка «Карта» | Кнопка «Карта» |
| Камера к командиру | `Space` или кнопка | Кнопка «К командиру» |
| Масштаб | Колесо мыши | Pinch |

Призрак здания зелёный, если место подходит, и красный с причиной, если нет (та же проверка
`Shared/Sim/Placement`, что и на сервере). Зоны стройки показаны кругами.

## Где лежит каждый скрипт

`default.project.json` монтирует папки так (таблица из GDD, раздел 10):

| Файл в репозитории | Объект в Studio | Тип |
|---|---|---|
| `src/shared/Types.luau` | `ReplicatedStorage.Shared.Types` | ModuleScript |
| `src/shared/RulesConfig.luau` | `ReplicatedStorage.Shared.RulesConfig` — весь баланс и тайминги | ModuleScript |
| `src/shared/MapConfig.luau` | `ReplicatedStorage.Shared.MapConfig` — сетка, лагеря, маяки | ModuleScript |
| `src/shared/NetCodec.luau` | `ReplicatedStorage.Shared.NetCodec` — упаковка состояния в buffer | ModuleScript |
| `src/shared/Protocol.luau` | `ReplicatedStorage.Shared.Protocol` — имена RemoteEvent | ModuleScript |
| `src/shared/Locale.luau` | `ReplicatedStorage.Shared.Locale` — строки EN/RU по ключам | ModuleScript |
| `src/shared/Sim/MatchSim.luau` | `ReplicatedStorage.Shared.Sim.MatchSim` — правила матча | ModuleScript |
| `src/shared/Sim/BotBrain.luau` | `ReplicatedStorage.Shared.Sim.BotBrain` — ИИ ботов | ModuleScript |
| `src/shared/Sim/WorldGen.luau` | `ReplicatedStorage.Shared.Sim.WorldGen` — генерация карты по seed | ModuleScript |
| `src/shared/Sim/Grid.luau` | `ReplicatedStorage.Shared.Sim.Grid` — сетка и поиск пути | ModuleScript |
| `src/shared/Sim/Placement.luau` | `ReplicatedStorage.Shared.Sim.Placement` — где можно строить | ModuleScript |
| `src/shared/Sim/Ranking.luau` | `ReplicatedStorage.Shared.Sim.Ranking` — места и ничьи | ModuleScript |
| `src/shared/Sim/Rng.luau` | `ReplicatedStorage.Shared.Sim.Rng` — детерминированный ГСЧ | ModuleScript |
| `src/server/arena/ArenaBootstrap.server.luau` | `ServerScriptService.Arena.ArenaBootstrap` | **Script** |
| `src/server/arena/ArenaBuilder.luau` | `ServerScriptService.Arena.ArenaBuilder` — строит арену и лобби | ModuleScript |
| `src/server/arena/MatchService.luau` | `ServerScriptService.Arena.MatchService` — очередь, матч, итоги | ModuleScript |
| `src/server/arena/Net.luau` | `ServerScriptService.Arena.Net` — remotes, проверка, лимит | ModuleScript |
| `src/client/common/Ui.luau`, `Lang.luau`, `Signal.luau` | `StarterPlayer.StarterPlayerScripts.Common.*` | ModuleScript |
| `src/client/arena/ArenaBootstrap.client.luau` | `StarterPlayer.StarterPlayerScripts.Arena.ArenaBootstrap` | **LocalScript** |
| `src/client/arena/*.luau` (остальные) | `StarterPlayer.StarterPlayerScripts.Arena.*` | ModuleScript |

Клиентские модули (все ModuleScript в `StarterPlayerScripts.Arena`): `WorldView` (лес, скалы, вода,
шахты), `BuildingView` (здания, стройка, полоски здоровья), `WorkerView` (рабочие), `SquadView`
(отряды и таран), `BuildMode` (призрак здания), `Controller` (все команды), `InputController`
(клики, тапы, клавиши), `Hud`, `MapPanel`, `CargoView`, `BeaconView`, `RouteView`, `Fx`,
`TutorialRunner`, `MenuScreen`, `ResultsScreen`.

**Без Rojo** создайте то же дерево вручную: папки `Shared` и `Shared/Sim` в ReplicatedStorage,
`Arena` в ServerScriptService, `Common` и `Arena` в StarterPlayerScripts. Каждый `*.server.luau` —
Script, `*.client.luau` — LocalScript, остальные `*.luau` — ModuleScript с тем же именем без расширения.
В StarterPlayer задайте `CharacterUseJumpPower = true`, `CharacterJumpPower = 0`; в Workspace
отключите `StreamingEnabled`.

Модули в `Shared` подключают друг друга строковыми путями (`require("./Types")`), поэтому одна и та же
логика работает и в Roblox, и в headless-тестах. Серверный и клиентский код обращается к ним через
`ReplicatedStorage.Shared`.

## Как устроен матч

- **Сервер — единственный источник истины.** `MatchSim` делает шаг 0,1 с: стройка, очереди и
  исследования → рабочие → движение отрядов → выбор атак по общему снимку → одновременный урон
  (здания и ратуша тоже) → груз → маяки → выплаты → население. Падение ратуши выбивает сторону;
  матч кончается в 12:00 или когда осталась одна сторона. Места: сначала живые по влиянию,
  затем выбывшие — кто дольше продержался.
- **Карта** не передаётся по сети: клиент строит тот же мир из seed (`WorldGen`), а срубленные
  деревья приходят событиями и списком в снимке при входе/возврате.
- **Сеть:** отряды, рабочие и здания упакованы в `buffer` (`NetCodec`, 15–19 байт на объект),
  ~10 пакетов в секунду. Клиент интерполирует позиции.
- **Люди и боты вызывают одни функции** `issueOrder`, `build`, `train`, `cancelTrain`,
  `research`, `setGoldWorkers`. Сервер проверяет фазу, принадлежность, место стройки, ресурсы,
  население, лимит запросов; повтор с тем же `requestId` не списывает ресурсы второй раз.
- **Обрыв связи:** место сразу ведёт бот; тот же игрок 75 секунд видит «Вернуться в матч».
  «Покинуть матч» (кнопка ≡) отдаёт место боту до конца.
- Обучение идёт локально на клиенте тем же `MatchSim` (стройка и найм ускорены ×3).

## Тесты правил

Логика матча не зависит от Roblox, её проверяют headless-тесты на Luau CLI
([релизы luau-lang/luau](https://github.com/luau-lang/luau/releases)):

```bash
luau tests/run.luau
```

Они проверяют генерацию карты (детерминизм, симметрия, проходимость между лагерями и к центру),
старт, добычу и делёж рабочих, найм рабочих и население, правила стройки (занято, зона, маяк,
склад у врага, требования), совпадение клиентской и серверной проверки места, очередь и отмену,
исследования, снос зданий, выбывание при падении ратуши, приказы в точку, места в итогах,
упаковку сети, полные матчи ботов (результат, детерминизм, все типы войск и зданий) и локализацию.

## Что дальше

Туман войны, ремонт зданий, ворота в частоколе, фракции; затем этап 3 по GDD
(Lobby/Arena, MemoryStore-очередь, телепорты), профиль, награды, арт и звук.
