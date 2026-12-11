# Пакет промптов для картинок GENERALS CONQUEST

Промпты для генерации в ChatGPT. Мелкие иконки идут **листами**: несколько штук на одной картинке.
Я сам режу лист на отдельные иконки, подгоняю размер, загружаю в Roblox и подключаю в код.

Текстуры материалов не нужны: на карте используются встроенные материалы Roblox.

**Образ игры.** GENERALS CONQUEST — это война полководцев. В центре каждой большой картинки
стоит **генерал**: уверенный командир в доспехах и плаще, с картой и мечом. За ним идут его армия
и знамя. Четыре генерала — четыре стороны: синий, янтарный, зелёный, фиолетовый. Настроение:
эпично и по-военному, но ярко и дружелюбно, без мрака и крови.

## Как пользоваться

1. Открой новый чат ChatGPT. Первым сообщением вставь **Общий стиль** (блок ниже).
2. Дальше вставляй промпты по одному, в том же чате. Так стиль у всех листов будет одинаковый.
3. Если фон вышел не прозрачным, попроси: `Same image, but on a fully transparent background`.
   Если прозрачный фон не получается, подойдёт ровный ярко-розовый фон `#FF00FF`: я его вырежу сам.
4. Проверь картинку:
   - иконки не касаются друг друга;
   - нет букв и цифр;
   - иконок столько, сколько просили.

   Если что-то не так, попроси исправить или сгенерируй заново.
5. Скачай PNG и назови файл по таблице ниже, например `sheet_units.png`.
6. Пришли файлы сюда в чат, можно все сразу. Дальше работаю я:
   - режу листы на иконки, обрезаю края, делаю 256×256;
   - загружаю иконки в Roblox и жду проверку модерации;
   - заменяю эмодзи в интерфейсе на картинки (эмодзи остаются запасным вариантом);
   - публикую игру, но только после твоего «да».

## Порядок

Сначала самое заметное, потом остальное.

| № | Файл | Что это | Размер в ChatGPT | Иконок |
|---|------|---------|------------------|--------|
| 1 | `game_icon.png` | Иконка игры | квадрат 1024×1024 | 1 |
| 2 | `thumb_1.png`, `thumb_2.png`, `thumb_3.png` | Обложки страницы игры | широкая 1536×1024 | 1 |
| 3 | `sheet_generals.png` | Портреты 4 генералов | квадрат | 4 (2×2) |
| 3а | `sheet_emblems.png` | Гербы 4 сторон | квадрат | 4 (2×2) |
| 4 | `sheet_resources.png` | Ресурсы и ключи | широкая | 8 (4×2) |
| 5 | `sheet_units.png` | Войска | широкая | 6 (3×2) |
| 6 | `sheet_buildings.png` | Постройки | широкая | 8 (4×2) |
| 7 | `sheet_orders.png` | Приказы и сигналы | широкая | 8 (4×2) |
| 8 | `sheet_research.png` | Улучшения | широкая | 10 (5×2) |
| 9 | `sheet_ranks.png` | Звания героя | широкая | 5 (5×1) |
| 10 | `bg_menu.png` | Фон меню | широкая 1536×1024 | — |
| 11 | `bg_loading.png` | Экран загрузки | широкая 1536×1024 | — |
| 12 | `sheet_winter.png` | Зимнее событие (по желанию) | широкая | 6 (3×2) |
| 13 | `ui_panels.png` | Интерфейс: окна, карточки, заголовки | квадрат | 6 (3×2) |
| 14 | `ui_buttons.png` | Интерфейс: кнопки и вкладки | широкая | 10 (5×2) |
| 15 | `ui_bars.png` | Интерфейс: полоски, переключатели, значки | широкая | 10 (5×2) |
| 16 | `sheet_shop.png` | Магазин: пакеты искр, пропуск, наборы, подарок | квадрат | 9 (3×3) |
| 17 | `sheet_flag_1.png` | Гербы на знамя, часть 1 | широкая | 12 (4×3) |
| 18 | `sheet_flag_2.png` | Гербы на знамя, часть 2 (с зимними) | широкая | 11 (4×3) |
| 19 | `sheet_modes.png` | Режимы игры | широкая | 6 (3×2) |
| 20 | `sheet_levels.png` | Уровни рейтинга 1–10 | широкая | 10 (5×2) |
| 21 | `sheet_capture.png` | Эффекты захвата (значки в магазине) | квадрат | 9 (3×3) |
| 22 | `sheet_achievements.png` | Достижения | широкая | 12 (4×3) |
| 23 | `sheet_flag_3.png` | Гербы месяца (12 штук) | широкая | 12 (4×3) |

Листы интерфейса (13–15) лучше делать сразу после гербов: они меняют вид всей игры сильнее всего.
Листы 16–22 заменяют оставшиеся эмодзи в магазине, меню и карьере.

**Не нужны промпты для:**
- превью карт: их я делаю сам, снимком карты сверху из самой игры, так они точно совпадают с картой;
- рамок аватара и цвета редкости: это цвет и обводка, их рисует код;
- текстур материалов: на карте встроенные материалы Roblox;
- кнопок «наведение / нажатие»: их тоже делает код.

---

## Общий стиль (вставить первым сообщением)

```
I am making original art for my own Roblox strategy game called "GENERALS CONQUEST":
a medieval-fantasy RTS about four rival GENERALS. Each general commands one side
(blue, amber, green, purple), builds a camp, raises an army and fights to conquer
a valley with farms, forests, towers and keeps.

The theme is "war of commanders": heroic, military, confident and epic, but bright
and friendly (not dark, not grim). Recurring motifs: commanders in plate armor with
capes and command batons, battle maps, war banners, marching armies, gold and steel.

The four generals (keep them consistent in every image):
- Blue general: calm strategist, silver-steel armor with deep blue cape, short beard,
  rhombus emblem;
- Amber general: bold veteran, bronze armor with amber-orange cape, sun emblem;
- Green general: young ranger-commander, leather and steel with green cape,
  hooded collar, triangle emblem;
- Purple general: cunning tactician, dark steel armor with purple cape, silver
  crescent moon emblem.

For every image in this chat use ONE consistent original style:
- clean stylized game-UI illustration, soft painted shading, bold readable shapes;
- thick dark outline (deep navy-brown, about 6% of the icon size);
- warm top-left light, gentle rim light, no harsh black shadows;
- saturated but not neon colors; metals are warm gold and cool steel;
- each icon must read clearly when shrunk to 48x48 pixels;
- front or slight three-quarter view, centered, nothing cropped at the edges.

Strict rules for every image:
- NO text, NO letters, NO numbers, NO watermarks, NO signatures, NO logos;
- do NOT copy or imitate any existing game, brand or character;
- no blood or gore; it is a game for all ages.

For icon sheets:
- transparent background (PNG with alpha);
- icons laid out in an even grid with WIDE empty gaps between them;
- every icon fully separate, never touching or overlapping another icon,
  no shared ground, no frames, no grid lines, no drop shadow on the background;
- all icons about the same visual size.

Reply "ready" and wait for my requests.
```

---

## 1. Иконка игры: `game_icon.png`

```
Game icon, square 1024x1024, full-bleed (no transparent background, no rounded
corners, no border). A heroic GENERAL, chest-up, three-quarter view, in shining
plate armor with a flowing cape, pointing a sword forward and shouting a command,
determined face, wind in the cape. Behind him four war banners (blue rhombus,
amber sun, green triangle, purple crescent) and a small marching army silhouette
on a hill under a dramatic sunset sky. The general fills most of the frame.
Strong silhouette, high contrast, readable at 64x64. No text.
```

## 2. Обложки страницы игры: `thumb_1.png`, `thumb_2.png`, `thumb_3.png`

Делаются по одной. Нужна широкая картинка (landscape). Я обрежу её до 16:9 и подниму до 1920×1080.
Главное держи в центральной полосе: верх и низ уйдут в обрезку.

```
Wide landscape game key art, 1536x1024, keep all important content inside the
central horizontal band (top and bottom 8% will be cropped).
Thumbnail 1: the four generals face off. In the foreground the four generals
(blue, amber, green, purple, as described) stand on four rocky ledges around a
valley, each in a commanding pose. Below them a lush island battlefield split
into four territories with small medieval towns, farms and watchtowers; armies
march toward a contested golden beacon in the middle. Bright daylight, epic
but friendly stylized look. No text.
```

```
Thumbnail 2: a general leads the charge. The amber general on a strong warhorse
raises a sword at the front of amber riders charging toward a wooden palisade
held by blue shield-bearers with wide tower shields; the blue general commands
from a stone tower with archers. Dust, flags, sparks, dynamic diagonal
composition, same stylized look, no blood. No text.
```

```
Thumbnail 3: the general builds his camp. The green general stands on a hill
pointing at a battle map held by an aide, while below workers chop wood and
carry gold ore to a storehouse, a barracks and a forge with a glowing chimney,
cargo carts roll on a dirt road and new soldiers line up. Golden hour,
warm and inviting mood. No text.
```

## 3. Генералы: `sheet_generals.png`

Лицо игры. Портреты пойдут на страницу игры, в выбор стороны, в итоги матча и как основа
для следующих картинок. Если ChatGPT нарисует генералов не так, как в «Общем стиле»,
сначала поправь этот лист: остальные картинки опираются на него.

```
Icon sheet, 2 by 2 grid, 4 general portraits (head and shoulders, three-quarter
view, facing slightly right) on transparent background, exactly as described in
the style message:
1) Blue general, silver-steel armor, deep blue cape, rhombus emblem on the chest;
2) Amber general, bronze armor, amber-orange cape, sun emblem on the chest;
3) Green general, leather and steel, green cape with hood collar, triangle emblem;
4) Purple general, dark steel armor, purple cape, crescent moon emblem.
Same framing and size for all four, confident expressions, no helmets so faces
are readable.
```

## 3а. Гербы сторон: `sheet_emblems.png`

Нужны для таблицы игроков, карты и итогов матча.

```
Icon sheet, 2 by 2 grid, 4 heraldic emblems on transparent background,
each a round shield badge with a gold rim:
1) deep blue shield with a white-silver faceted rhombus;
2) amber-orange shield with a golden radiant sun;
3) green shield with a pale-gold upward triangle;
4) purple shield with a silver crescent moon.
Same shield shape and size for all four, only color and symbol differ.
```

## 4. Ресурсы и ключи: `sheet_resources.png`

```
Icon sheet, 4 by 2 grid, 8 game resource icons on transparent background:
Row 1:
1) gold: a small pile of shiny gold ore nuggets and two coins;
2) wood: three stacked cut logs with visible rings;
3) embers (premium currency): a glowing orange-red ember flame trapped inside a
   faceted translucent crystal, sparks around it;
4) population: a small cozy cottage with a red roof and a lit window.
Row 2:
5) field key: a simple bronze key with a leaf-shaped bow;
6) royal key: an ornate gold key with a crown-shaped bow and a red gem;
7) winter key: an icy blue crystal key with a snowflake-shaped bow;
8) shards: three small sharp violet crystal shards glowing softly.
```

## 5. Войска: `sheet_units.png`

Портреты по пояс: так их легко читать на кнопках найма. Цвет одежды нейтральный, без цвета стороны: цвет стороны я добавлю рамкой в коде.

```
Icon sheet, 3 by 2 grid, 6 unit portraits (head and torso, three-quarter view)
on transparent background. Clothing in neutral grey-brown and steel so the team
color can be added later as a frame:
Row 1:
1) Guard: sturdy soldier in a kettle helmet holding a very WIDE rectangular
   tower shield in front;
2) Ranger: hooded archer drawing a longbow, quiver on the back;
3) Rider: helmeted cavalryman with a lance, the head of a strong horse beside him.
Row 2:
4) Ram: a wooden siege ram on wheels with an iron head and a small roof;
5) Worker: cheerful peasant with a cap holding a pickaxe over the shoulder;
6) General (the player's hero): commander in polished plate armor with a cape,
   a raised sword and a command baton on the belt.
```

## 6. Постройки: `sheet_buildings.png`

```
Icon sheet, 4 by 2 grid, 8 medieval building icons, small isometric
three-quarter view, each on its own tiny patch of grass, transparent background:
Row 1:
1) Town hall: stone keep with a wooden upper floor and a tall flag pole (flag blank white);
2) House: small cottage with a thatched roof and a chimney;
3) Storehouse: wide wooden barn with open doors, crates and sacks;
4) Barracks: long timber hall with crossed spears over the door.
Row 2:
5) Stable: wooden stable with a hay pile and a horseshoe sign without letters;
6) Forge: stone smithy with a glowing furnace, anvil out front, smoke;
7) Tower: tall round stone watchtower with a wooden roof;
8) Palisade: a short section of sharpened log wall with a gate.
```

## 7. Приказы и сигналы: `sheet_orders.png`

Простые плоские значки для кнопок. Здесь можно проще, чем на остальных листах.

```
Icon sheet, 4 by 2 grid, 8 simple bold command button icons, flatter and simpler
than the other sheets, light cream color with the same dark outline, transparent
background:
Row 1:
1) move: a boot footprint with a forward arrow;
2) attack: two crossed swords;
3) stop: an open raised palm;
4) rally point: a small flag on a pole planted in the ground.
Row 2:
5) repair: a hammer over a wooden plank;
6) ally signal attack: a sword pointing up with three short motion lines;
7) ally signal defend: a round shield with a small star;
8) ally signal help: a horn blowing with sound waves.
```

## 8. Улучшения: `sheet_research.png`

```
Icon sheet, 5 by 2 grid, 10 upgrade icons, each an object on a small round
dark-blue medallion with a gold rim, transparent background:
Row 1:
1) sharper axes: woodcutter axe with a sparkle on the blade;
2) better picks: mining pickaxe with a sparkle;
3) weapons I: one iron short sword;
4) weapons II: two crossed steel swords, more ornate;
5) armor I: simple iron helmet.
Row 2:
6) armor II: steel breastplate with gold trim;
7) masonry: stone bricks with a trowel;
8) hero blade: a glowing heroic longsword;
9) hero armor: an ornate heroic shoulder plate with a gem;
10) hero vitality: a red heart inside a golden laurel wreath.
```

## 9. Звания генерала: `sheet_ranks.png`

Это звания героя в игре, от Рекрута до Полководца. Ранги идут по возрастанию: каждый следующий богаче предыдущего.

```
Icon sheet, 5 by 1 row, 5 military rank badges growing in richness from left to
right, transparent background:
1) recruit: plain wooden round badge with a single chevron;
2) soldier: bronze badge with two chevrons;
3) veteran: silver badge with three chevrons and a small star;
4) master: gold badge with crossed swords and two stars;
5) warlord (supreme general): large gold-and-ruby badge with a crown, crossed
   command batons, wings and laurel.
```

## 10. Фон меню: `bg_menu.png`

```
Wide background illustration 1536x1024 for a game main menu. On the LEFT third
a general seen from behind and slightly to the side, cape flowing, standing on
a cliff with four war banners (blue rhombus, amber sun, green triangle, purple
crescent), looking over a wide valley at dawn with rolling hills, a river,
distant castles and tiny camp fires of four armies. The CENTER and RIGHT side
must be calm and low-detail (soft sky and hills) because menu buttons go there.
Slightly desaturated so white UI text stays readable. No text.
```

## 11. Экран загрузки: `bg_loading.png`

```
Wide background illustration 1536x1024 for a loading screen. A generals' war
table seen from above: a painted map of an island with four colored territories,
wooden army tokens in blue, amber, green and purple, a general's armored gloved
hand moving a token, a command baton, a brass compass, a candle and a rolled
scroll without writing. Warm candlelight, dark vignette at the edges, the lower
quarter darker and plain (a progress bar goes there). No text, no letters on the map.
```

## 12. Зимнее событие, по желанию: `sheet_winter.png`

```
Icon sheet, 3 by 2 grid, 6 winter event icons in the same style, transparent background:
1) snowflake medal with a blue ribbon;
2) wooden event chest covered in snow with icy blue trim;
3) snow-covered watchtower;
4) a mug of hot drink with steam;
5) frosty pine branch with red berries;
6) winter banner on a pole with a snowflake emblem.
```

---

## Интерфейс: окна, кнопки, полоски (листы 13–15)

**Как это работает в Roblox.** Окна и кнопки бывают разного размера, поэтому каждая рамка
растягивается кусочками (9-slice):
- углы не меняются;
- края тянутся по одной оси;
- середина тянется в обе стороны.

Поэтому важно:
- все украшения стоят **только в углах и по краям**;
- середина **ровная, однотонная**, без узоров, бликов и градиента;
- края одинаковые по всей длине, без узора в середине стороны;
- **никакого текста на кнопках**: надписи на двух языках ставит код. Иконки на кнопки тоже ставит код.

Ровную середину и симметрию я дотягиваю сам: зеркалю половинки и выравниваю цвет. Мелкие огрехи ChatGPT
не страшны. Состояния кнопок (наведение, нажатие, выключена) делаю кодом через подсветку,
затемнение и сжатие, поэтому рисовать их отдельно не надо.

Палитра совпадает с нынешней игрой: тёмно-сланцевые окна `#1C1E24` и золотая отделка `#F0C450`.

### 13. Окна: `ui_panels.png`

```
UI kit sheet for my game GENERALS CONQUEST, 3 by 2 grid, 6 separate interface
frames on transparent background, same style as before but flatter and cleaner,
designed to be 9-slice stretched:
STRICT: all decoration only in the corners and along the edges; the CENTER of
every frame is one perfectly flat solid color with no texture, no gradient,
no highlights; edges are uniform along their length; perfectly symmetrical
left-right and top-bottom; no text, no icons inside.
1) large window: dark slate (#1C1E24) panel, thin gold (#F0C450) inner border,
   small ornate gold corner caps with a rivet, soft dark outer edge;
2) small card: lighter slate (#2C2F38) rounded rectangle with a thin steel border
   and tiny gold corner dots;
3) tooltip: compact dark rounded rectangle with a thin gold border, no tail;
4) title ribbon: a horizontal dark-red-and-gold war banner ribbon with folded
   ends, flat solid red middle (a title text goes there);
5) header plate: a horizontal steel plate with gold rivets at both ends and a
   flat solid steel middle;
6) divider: a thin horizontal gold line with a small rhombus ornament at each end
   (no ornament in the middle).
```

### 14. Кнопки и вкладки: `ui_buttons.png`

```
UI kit sheet for my game GENERALS CONQUEST, 5 by 2 grid, 10 separate button
shapes on transparent background, flat clean game UI, designed to be 9-slice
stretched, NO text and NO icons on any button, perfectly symmetrical, flat solid
color in the middle of each button, bevel and border only at the edges:
Row 1:
1) main wide button: warm gold (#F0C450) with a darker gold bevel and dark outline;
2) secondary wide button: steel grey-blue with a light top edge;
3) confirm wide button: green (#6EC878) with a darker bevel;
4) danger wide button: red (#E65A50) with a darker bevel;
5) disabled wide button: flat dark grey (#5A5A60), no shine.
Row 2:
6) round icon button: dark slate circle with a gold ring;
7) square icon button: dark slate rounded square with a steel border;
8) tab active: a dark slate tab with a rounded top and a gold top edge;
9) tab inactive: the same tab shape, darker and with no gold;
10) close button: small red round button with a white cross (the only
    symbol allowed).
```

### 15. Полоски, переключатели, значки: `ui_bars.png`

```
UI kit sheet for my game GENERALS CONQUEST, 5 by 2 grid, 10 separate interface
pieces on transparent background, flat clean game UI, no text, no numbers,
perfectly symmetrical, flat solid color in all stretchable middles:
Row 1:
1) progress bar frame: long dark slate capsule with a thin gold border, empty
   flat dark middle;
2) progress bar fill: long plain capsule, flat white (I tint it by code);
3) resource pill: short dark capsule with a steel border (a resource icon and a
   number go inside);
4) slider track: thin dark groove with rounded ends;
5) slider knob: round gold knob with a small shine.
Row 2:
6) toggle off: dark rounded switch with a steel knob on the left;
7) toggle on: green rounded switch with a gold knob on the right;
8) checkbox: dark rounded square with a steel border, empty;
9) check mark: a bold gold tick alone;
10) notification badge: small round red badge with a white rim, empty center.
```

---

## Магазин, гербы, режимы, рейтинг, достижения (листы 16–22)

### 16. Магазин: `sheet_shop.png`

Пакеты искр идут по возрастанию: каждый следующий больше и богаче.

```
Icon sheet, 3 by 3 grid, 9 shop item icons on transparent background:
Row 1, embers packs growing in size (an ember is a glowing orange-red flame inside
a faceted crystal, as before):
1) a handful: 3 ember crystals in an open palm-sized leather pouch;
2) campfire: a small pile of ember crystals with a little flame;
3) bonfire: a bigger heap of ember crystals with a strong flame.
Row 2:
4) signal: a wooden crate overflowing with ember crystals;
5) beacon: an iron-bound chest bursting with ember crystals and light rays;
6) eternal: a huge golden brazier full of ember crystals with a radiant glow.
Row 3:
7) premium war pass: a rolled parchment with a gold wax seal and a red ribbon,
   crossed with a general's command baton (no writing on it);
8) starter pack: an open travel chest with a small sword, a shield, a banner and
   a few ember crystals;
9) gift for a friend: a wrapped present box with a gold ribbon and a small
   ember crystal on top.
```

### 17–18. Гербы на знамя: `sheet_flag_1.png`, `sheet_flag_2.png`

Это косметика: игрок ставит герб на знамя своей ратуши. Герб лежит поверх цвета стороны,
поэтому все гербы делаются **в одном стиле**: светлый металл с тёмной обводкой, без фона и без щита.

```
Icon sheet, 4 by 3 grid, 12 heraldic charges for flags, transparent background.
Every charge is a single bold silhouette in polished pale gold-ivory metal with a
dark outline and light engraved detail, NO shield and NO background behind it,
so it can sit on a blue, amber, green or purple flag:
Row 1: 1) two crossed swords; 2) a round shield with a boss; 3) a five-point star;
4) a pine tree.
Row 2: 5) an anchor; 6) a crescent moon; 7) a radiant sun; 8) a howling wolf head.
Row 3: 9) a standing bear; 10) a spread eagle; 11) a fleur-de-lis; 12) a roaring
lion head.
```

```
Icon sheet, 4 by 3 grid, 11 heraldic charges for flags in exactly the same style as
the previous sheet (pale gold-ivory metal, dark outline, no shield, no background),
the last grid cell stays EMPTY:
Row 1: 1) a flame; 2) a crown; 3) a coiled dragon; 4) a trident.
Row 2: 5) a drawn bow with an arrow (vanguard); 6) a fox head with a fluffy
winter collar; 7) a snowy owl; 8) a snowman with a scarf.
Row 3: 9) a reindeer head with antlers; 10) a campfire bonfire; 11) a bright
winter star with long rays; 12) EMPTY.
```

### 19. Режимы игры: `sheet_modes.png`

```
Icon sheet, 3 by 2 grid, 6 game mode icons, each a round medallion with a gold rim,
transparent background:
1) every man for himself: four small banners (blue, amber, green, purple) pointing
   at each other in a circle;
2) two versus two: two pairs of crossed swords facing each other, one pair blue
   and amber, the other green and purple;
3) ranked: a gold laurel wreath around a crossed sword and baton;
4) ranked duel: two swords crossing point to point with a spark between them;
5) custom game: a war table map with a pin flag and a compass;
6) training: a straw training dummy with a target on its chest.
```

### 20. Уровни рейтинга 1–10: `sheet_levels.png`

Номер уровня ставит код, поэтому середина значка **пустая**.

```
Icon sheet, 5 by 2 grid, 10 rank level badges growing in richness from 1 to 10,
transparent background. Every badge is a shield-shaped plaque with an EMPTY flat
center (a number goes there later), no numbers or text:
1) rough wood; 2) dark iron; 3) iron with rivets; 4) bronze; 5) bronze with small
wings; 6) silver; 7) silver with wings; 8) gold; 9) gold with wings and a gem;
10) gold-and-ruby with wings, a crown on top and a glowing aura.
```

### 21. Эффекты захвата: `sheet_capture.png`

Это значки для магазина: сам эффект в игре делает код.

```
Icon sheet, 3 by 3 grid, 9 small magical burst icons, each a round burst of
particles with no background, transparent background:
1) plain: a simple white-gold four-point star burst;
2) gold: a shower of gold sparkles;
3) leaves: a whirl of green leaves;
4) embers: a ring of glowing orange embers;
5) petals: a swirl of pink blossom petals;
6) azure: a burst of blue crystal shards;
7) thunder: a crackling blue-white lightning burst;
8) royal: a gold crown rising from purple light;
9) phoenix: a fiery bird spreading flame wings.
```

### 22. Достижения: `sheet_achievements.png`

```
Icon sheet, 4 by 3 grid, 12 achievement medals, each a round gold medal with a
short red ribbon on top and a picture in the middle, transparent background:
Row 1: 1) legend: a glowing laurel crown; 2) first beacon: a lit stone beacon tower;
3) arena winner: a gold cup; 4) courier: a loaded cargo cart.
Row 2: 5) wall breaker: a siege ram cracking a wall; 6) general hunter: a plumed
general's helmet with two crossed arrows behind it; 7) economist: a pile of
gold and logs with scales; 8) team player: two hands in gauntlets clasping.
Row 3: 9) brothers in arms: two shields side by side; 10) ice conqueror: a banner
planted on an icy peak; 11) duelist: two crossed rapiers; 12) season veteran: an
hourglass wrapped in a laurel.
```

### 23. Гербы месяца: `sheet_flag_3.png`

Добавлено после первой загрузки: эти гербы игрок получает за вход каждый месяц. Лист получен
и подключён (атласы icons1 и icons2).

```
Icon sheet, 4 by 3 grid, 12 heraldic charges for flags in exactly the same style as the
previous flag sheets (pale gold-ivory metal, dark outline, no shield, no background):
Row 1: 1) a snowflake; 2) a candle with a flame; 3) a young sprout with two leaves;
4) a rain cloud with drops.
Row 2: 5) a cherry blossom flower; 6) a sunflower; 7) a curling sea wave; 8) a bunch
of grapes.
Row 3: 9) a falling oak leaf; 10) a carved pumpkin lantern; 11) a maple leaf; 12) a
decorated fir tree with a star.
```

---

## Если что-то пошло не так

| Проблема | Что написать ChatGPT |
|----------|----------------------|
| Иконки слиплись или касаются | `Regenerate with much wider empty gaps; no icon may touch another.` |
| Появились буквы или цифры | `Remove all text, letters and numbers.` |
| Не то количество | `Exactly N icons in a A by B grid.` |
| Стиль уехал | Вставь **Общий стиль** ещё раз и повтори промпт. |
| Фон не прозрачный | `Fully transparent background, PNG with alpha.` Если не выходит, подойдёт ровный `#FF00FF`. |
| На рамке или кнопке узор в середине | `Make the middle one flat solid color; decoration only in corners and edges.` |
| На кнопках появился текст | `Remove all text from the buttons; plain empty buttons only.` |

Если ChatGPT не может что-то нарисовать по правилам, просто пропусти это: на месте пропущенной иконки останется эмодзи.

## Для разработчика: как картинки попадают в игру

```bash
python3 -I scripts/art/cut.py ПАПКА_С_PNG /tmp/art_cut
python3 -I scripts/art/pack.py /tmp/art_cut ПАПКА_С_PNG /tmp/art_out
# загрузить /tmp/art_out/atlas_*.png и bg_*.png как Decal через Open Cloud, id картинок
# (не декалей) записать в scripts/art/ids.json
python3 -I scripts/art/luau.py /tmp/art_out/manifest.json scripts/art/ids.json src/shared/ArtConfig.luau
```

Кит интерфейса (8f) режется из готовых экранов концепта, а не из листа:

```bash
python3 scripts/art/kit.py ПАПКА_С_ЭКРАНАМИ art/kit   # куски + art/kit/kit.json (поля 9-slice)
python3 scripts/art/kit.py --pack art/kit             # art/atlas/atlas_kit.png + manifest.json
```

Где брать каждый кусок — словарь `PIECES` в `kit.py` (экран, рамка, поля, зеркало).

Готовый набор ассетов (8g: 5 листов и `atlas_manifest.json` с прямоугольниками спрайтов)
собирается в атласы `assets1`/`assets2` и перекрывает те же ключи кита:

```bash
python3 -I scripts/art/assets.py ПАПКА_С_АССЕТАМИ   # art/atlas/atlas_assets*.png + manifest.json
```

Какой спрайт под каким ключом, масштаб и поля 9-slice — словарь `SPEC` в `assets.py`;
`ALIASES` — ключи, которые показывают ту же картинку.

Новый лист добавляется строкой в `SHEETS` в `cut.py`; если листа нет, его куски остаются эмодзи.

Значки эмблем и эффектов захвата этапа 8i рисует `python3 -I scripts/art/extra.py` в
свободных клетках `atlas_icons2.png` (силуэт эмодзи Noto, золотое тиснение, свечение) и
дописывает их в `manifest.json`; потом атлас загружается заново, а `ids.json` и
`ArtConfig.luau` обновляются через `luau.py`. Логотип лежит в `art/logo/logo.png`.
