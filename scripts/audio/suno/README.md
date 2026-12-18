# Музыка из Suno → петли игры (этап 9d)

Треки сделал владелец игры в Suno: «Kingdom's Dawn» (меню), «Steel and Ash» (матч),
«Final Minute» (последняя минута). Здесь — как из них сделаны петли, что играют в игре.
Нужны `numpy`, `scipy`, `librosa`, `soundfile`, `ffmpeg` и `rubberband` (rubberband-cli).

```
ffmpeg -i <трек>.mp3 -ar 48000 WORK/menu.wav        # и battle.wav, final.wav
python3 track_beats.py WORK/final.wav 122 WORK/final.beats.json
python3 track_beats.py WORK/menu.wav 93 WORK/menu.beats.json
python3 downbeat.py WORK/final.wav WORK/final.beats.json   # сильная доля по смене аккордов
python3 master.py WORK                                     # -> WORK/<name>_loop.wav
python3 seamcheck.py WORK                                  # стыки и совпадение долей
ffmpeg -i WORK/battle_loop.wav -c:a libvorbis -q:a 6 battle_loop.ogg
```

- **Матч и последняя минута на одной сетке**: 120 BPM, такт 2 с, петли по 48 тактов = 96 с.
  «Steel and Ash» стоит на 120,03 BPM — он чуть растянут; «Final Minute» ускоряется
  121,6 → 123,8 BPM — каждая его доля поставлена на сетку (rubberband с картой времени),
  отклонение после этого ±3 мс. В игре обе петли играют с начала матча, в последнюю минуту
  переход идёт с ближайшей тактовой черты за два такта (`Music.luau`).
- **Матч не мешает играть**: громкость −20 LUFS (последняя минута −19), середина и верх
  (1–8 кГц, где звуки боя и сигналы) приглушены на 3–5 дБ, удары сглажены компрессором.
  В игре музыка ещё отступает до 30% в бою рядом с камерой (`AudioConfig.fightDuck`).
- **Меню**: 52 такта (134,2 с) с 5-го: громкость по краям стыка совпадает; −16 LUFS.
- Петля выбирается по сходству тактов у стыка и по началу 4-тактовой фразы; стык сведён
  плавным переходом 0,25–0,3 с, поэтому не щёлкает.
