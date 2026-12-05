# Четыре знамени / Four Banners — этап 1 (игровой срез)

Roblox 3D, ПК и телефон. Полный дизайн — в [`docs/GDD.md`](docs/GDD.md). Здесь реализован **этап 1**:
серверный матч на четыре места (люди + боты), арена «Долина маяков» из простых деталей, камера сверху,
управление мышью/клавиатурой и касаниями, три типа отрядов, найм, автоматический бой, приказы
«На точку», «За мной», «На базу», захват маяков, таймер 6:30, итоги и кнопка «Играть снова».
Центр открывается в 1:30. Груз, обучение и карта-обзор появятся на этапе 2.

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

Матч 6:30 пройдёт примерно за 40 секунд. Верните `1`, чтобы играть в обычном темпе.

## Управление

| Действие | ПК | Телефон |
|---|---|---|
| Движение командира | WASD | Стик слева |
| Выбрать отряд / всех | `1`–`3` / `4`, или карточки внизу | Карточки внизу, «Все» |
| Отправить на маяк | ЛКМ по кольцу маяка или по его табличке | Тап по кольцу или табличке |
| За мной | `F` или кнопка | Кнопка «За мной» |
| На базу | `R`, кнопка или клик по своему лагерю | Кнопка «На базу» или табличка лагеря |
| Нанять | `B` или кнопка «Нанять» | Кнопка «Нанять» |
| Масштаб камеры | Колесо мыши | Pinch |

Клик или тап по пустой земле, по интерфейсу, по стику и pinch приказов не отправляют.

## Где лежит каждый скрипт

`default.project.json` монтирует папки так (таблица из GDD, раздел 10):

| Файл в репозитории | Объект в Studio | Тип |
|---|---|---|
| `src/shared/Types.luau` | `ReplicatedStorage.Shared.Types` | ModuleScript |
| `src/shared/RulesConfig.luau` | `ReplicatedStorage.Shared.RulesConfig` — весь баланс и тайминги | ModuleScript |
| `src/shared/MapConfig.luau` | `ReplicatedStorage.Shared.MapConfig` — узлы и рёбра арены | ModuleScript |
| `src/shared/Protocol.luau` | `ReplicatedStorage.Shared.Protocol` — имена RemoteEvent | ModuleScript |
| `src/shared/Locale.luau` | `ReplicatedStorage.Shared.Locale` — строки EN/RU по ключам | ModuleScript |
| `src/shared/Sim/MatchSim.luau` | `ReplicatedStorage.Shared.Sim.MatchSim` — правила матча | ModuleScript |
| `src/shared/Sim/BotBrain.luau` | `ReplicatedStorage.Shared.Sim.BotBrain` — ИИ ботов | ModuleScript |
| `src/shared/Sim/Graph.luau` | `ReplicatedStorage.Shared.Sim.Graph` — пути по дорогам | ModuleScript |
| `src/shared/Sim/Ranking.luau` | `ReplicatedStorage.Shared.Sim.Ranking` — места и ничьи | ModuleScript |
| `src/shared/Sim/Rng.luau` | `ReplicatedStorage.Shared.Sim.Rng` — детерминированный ГСЧ | ModuleScript |
| `src/server/arena/ArenaBootstrap.server.luau` | `ServerScriptService.Arena.ArenaBootstrap` | **Script** |
| `src/server/arena/ArenaBuilder.luau` | `ServerScriptService.Arena.ArenaBuilder` — строит арену и лобби | ModuleScript |
| `src/server/arena/MatchService.luau` | `ServerScriptService.Arena.MatchService` — очередь, матч, итоги | ModuleScript |
| `src/server/arena/Net.luau` | `ServerScriptService.Arena.Net` — remotes, проверка, лимит | ModuleScript |
| `src/client/common/Ui.luau`, `Lang.luau`, `Signal.luau` | `StarterPlayer.StarterPlayerScripts.Common.*` | ModuleScript |
| `src/client/arena/ArenaBootstrap.client.luau` | `StarterPlayer.StarterPlayerScripts.Arena.ArenaBootstrap` | **LocalScript** |
| `src/client/arena/*.luau` (остальные) | `StarterPlayer.StarterPlayerScripts.Arena.*` | ModuleScript |

**Без Rojo** создайте то же дерево вручную: папки `Shared` и `Shared/Sim` в ReplicatedStorage,
`Arena` в ServerScriptService, `Common` и `Arena` в StarterPlayerScripts. Каждый `*.server.luau` —
Script, `*.client.luau` — LocalScript, остальные `*.luau` — ModuleScript с тем же именем без расширения.
В StarterPlayer задайте `CharacterUseJumpPower = true`, `CharacterJumpPower = 0`; в Workspace
отключите `StreamingEnabled`.

Модули в `Shared` подключают друг друга строковыми путями (`require("./Types")`), поэтому одна и та же
логика работает и в Roblox, и в headless-тестах. Серверный и клиентский код обращается к ним через
`ReplicatedStorage.Shared`.

## Как устроен матч

- **Сервер — единственный источник истины.** `MatchSim` делает шаг 0,1 с в порядке из GDD:
  найм и восстановление → движение → выбор атак по общему снимку → одновременный урон →
  маяки → припасы и влияние (каждые 10 с, 0:10–6:30) → конец на 3900-м тике.
- **Люди и боты вызывают одни функции** `MatchSim.issueOrder` / `MatchSim.recruit`.
  Сервер проверяет принадлежность отрядов, цель, фазу, тип данных и лимит запросов (6/с с запасом).
  Повтор найма с тем же `requestId` не списывает припасы второй раз.
- **Клиент** рисует строи (5 фигурок, у всадников 3) из пула, интерполирует позиции из пакетов
  ~10 раз в секунду и считает приказ принятым только после ответа сервера.
- **Обрыв связи:** место сразу ведёт бот; тот же игрок 75 секунд видит «Вернуться в матч».
  «Покинуть матч» (кнопка ≡) отдаёт место боту до конца.

## Тесты правил

Логика матча не зависит от Roblox, её проверяют headless-тесты на Luau CLI
([релизы luau-lang/luau](https://github.com/luau-lang/luau/releases)):

```bash
luau tests/run.luau
```

Они проверяют симметрию карты, найм и лимиты, приказы и чужие отряды, движение и разворот на
ребре, «За мной», захват и оспаривание, центр (замок до 1:30, 6 с, +2), бой (бонус ×1,5,
взаимное уничтожение, безопасный круг), разовое восстановление, ничьи 1-1-3-4, полный матч
ботов до 6:30, детерминизм по seed и полноту локализации.

## Что дальше по GDD

Этап 2: груз, обучение, карта с режимами «Приказ/Осмотр», анимации строя. Этап 3: Lobby/Arena,
MemoryStore-очередь, телепорты. Этапы 4–5: профиль, награды, магазин.
