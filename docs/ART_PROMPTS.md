# Пакет промптов для картинок GENERALS CONQUEST

Промпты для генерации в ChatGPT. Мелкие иконки идут **листами**: несколько штук на одной картинке.
Я сам режу лист на отдельные иконки, подгоняю размер, загружаю в Roblox и подключаю в код.

Текстуры материалов не нужны: на карте используются встроенные материалы Roblox.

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
| 3 | `sheet_emblems.png` | Гербы 4 сторон | квадрат | 4 (2×2) |
| 4 | `sheet_resources.png` | Ресурсы и ключи | широкая | 8 (4×2) |
| 5 | `sheet_units.png` | Войска | широкая | 6 (3×2) |
| 6 | `sheet_buildings.png` | Постройки | широкая | 8 (4×2) |
| 7 | `sheet_orders.png` | Приказы и сигналы | широкая | 8 (4×2) |
| 8 | `sheet_research.png` | Улучшения | широкая | 10 (5×2) |
| 9 | `sheet_ranks.png` | Звания героя | широкая | 5 (5×1) |
| 10 | `bg_menu.png` | Фон меню | широкая 1536×1024 | — |
| 11 | `bg_loading.png` | Экран загрузки | широкая 1536×1024 | — |
| 12 | `sheet_winter.png` | Зимнее событие (по желанию) | широкая | 6 (3×2) |

---

## Общий стиль (вставить первым сообщением)

```
I am making original art for my own Roblox strategy game called "GENERALS CONQUEST":
a medieval-fantasy RTS where four generals lead four sides (blue, amber, green,
purple) and fight over a map with farms, forests, towers and keeps.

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
corners, no border). Four crossed battle banners on poles meeting in the center:
a blue banner with a white rhombus emblem, an amber banner with a sun emblem,
a green banner with a triangle emblem and a purple banner with a crescent moon
emblem. Behind them a small stone keep on a green hill and a warm sunset sky.
Strong silhouette, high contrast, readable at 64x64. No text.
```

## 2. Обложки страницы игры: `thumb_1.png`, `thumb_2.png`, `thumb_3.png`

Делаются по одной. Нужна широкая картинка (landscape). Я обрежу её до 16:9 и подниму до 1920×1080.
Главное держи в центральной полосе: верх и низ уйдут в обрезку.

```
Wide landscape game key art, 1536x1024, keep all important content inside the
central horizontal band (top and bottom 8% will be cropped).
Thumbnail 1: bird's-eye view of a lush island battlefield split into four
territories. Each territory has a small medieval town with a central keep,
farms, a forest and a watchtower, flying its banner: blue rhombus, amber sun,
green triangle, purple crescent. Small armies march toward a contested golden
beacon in the middle. Bright daylight, toy-like stylized look. No text.
```

```
Thumbnail 2: close action scene. Blue shield-bearers with wide tower shields
hold a wooden palisade while amber riders on sturdy horses charge, archers on a
stone tower shoot from behind. Dust, flags, sparks, dynamic diagonal composition,
same stylized look, no blood. No text.
```

```
Thumbnail 3: cozy economy scene at golden hour. Workers chop wood and carry gold
ore from a mine to a storehouse, a barracks and a forge with glowing chimney
in a green town, cargo carts on a dirt road, a hero in shining armor raising
a sword on a hill with a green triangle banner. Warm, inviting mood. No text.
```

## 3. Гербы сторон: `sheet_emblems.png`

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
6) Hero: noble champion in polished plate armor with a cape and a raised sword.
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

## 9. Звания героя: `sheet_ranks.png`

Ранги идут по возрастанию: каждый следующий богаче предыдущего.

```
Icon sheet, 5 by 1 row, 5 military rank badges growing in richness from left to
right, transparent background:
1) recruit: plain wooden round badge with a single chevron;
2) soldier: bronze badge with two chevrons;
3) veteran: silver badge with three chevrons and a small star;
4) master: gold badge with crossed swords and two stars;
5) warlord: large gold-and-ruby badge with a crown, wings and laurel.
```

## 10. Фон меню: `bg_menu.png`

```
Wide background illustration 1536x1024 for a game main menu. Calm wide valley
at dawn: rolling green hills, a river, a distant stone castle, four tall banners
(blue rhombus, amber sun, green triangle, purple crescent) on a hill in the
foreground left. The CENTER and RIGHT side must be calm and low-detail (soft sky
and hills) because menu buttons go there. Slightly desaturated so white UI text
stays readable. No characters close up, no text.
```

## 11. Экран загрузки: `bg_loading.png`

```
Wide background illustration 1536x1024 for a loading screen. A war table seen
from above: a painted map of an island with four colored territories, wooden
army tokens, a brass compass, a candle and a rolled scroll without writing.
Warm candlelight, dark vignette at the edges, the lower quarter darker and
plain (a progress bar goes there). No text, no letters on the map.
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

## Если что-то пошло не так

| Проблема | Что написать ChatGPT |
|----------|----------------------|
| Иконки слиплись или касаются | `Regenerate with much wider empty gaps; no icon may touch another.` |
| Появились буквы или цифры | `Remove all text, letters and numbers.` |
| Не то количество | `Exactly N icons in a A by B grid.` |
| Стиль уехал | Вставь **Общий стиль** ещё раз и повтори промпт. |
| Фон не прозрачный | `Fully transparent background, PNG with alpha.` Если не выходит, подойдёт ровный `#FF00FF`. |

Если ChatGPT не может что-то нарисовать по правилам, просто пропусти это: на месте пропущенной иконки останется эмодзи.
