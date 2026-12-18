"""Masters the three Suno tracks into the game's loops (stage 9d).

usage: python3 master.py WORK [json overrides]
WORK holds menu.wav, battle.wav, final.wav (48 kHz, from the Suno MP3s) and the beat lists
track_beats.py wrote (menu.beats.json, final.beats.json); writes WORK/<name>_loop.wav.
The battle track sits on a steady 120.03 BPM grid (fitted: first beat 0.4676 s); the final
minute speeds up 121.6 -> 123.8 BPM, so its tracked beats are warped onto 120 BPM.
"""
import json, os, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
W = sys.argv[1]; extra = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
EQ = ("highpass=f=32,equalizer=f=1100:t=q:w=1.0:g=-1.5,equalizer=f=2700:t=q:w=0.9:g=-4.5,"
      "equalizer=f=4800:t=q:w=1.0:g=-2.5,highshelf=f=8500:g=-3,"
      "acompressor=threshold=-20dB:ratio=2.5:attack=15:release=220:knee=6")
grid = [0.4676 + k * 0.49989 for k in range(int((126.5 - 0.4676) / 0.49989))]
fin = json.load(open(W + "/final.beats.json"))["beats"]
men = json.load(open(W + "/menu.beats.json"))["beats"]
jobs = {
    "battle": {"src": W + "/battle.wav", "grid": True, "beats": grid, "period": 0.5, "chain": EQ, "lufs": -20.0, "N": 48, "s": 9},
    "final": {"src": W + "/final.wav", "grid": True, "beats": fin, "period": 0.5, "chain": EQ, "lufs": -19.0, "N": 48, "s": 18},
    "menu": {"src": W + "/menu.wav", "beats": men, "phase": 0, "chain": "highshelf=f=9000:g=-1", "lufs": -16.0, "lengths": [52], "fade": 0.3, "N": 52, "s": 5},
}
for tag, cfg in jobs.items():
    if extra.get("only") and tag not in extra["only"]:
        continue
    cfg.update({"work": W, "tag": tag, "out": f"{W}/{tag}_loop.wav"})
    cfg.setdefault("lengths", [cfg["N"]])
    cfg.update(extra.get(tag, {}))
    subprocess.run(["python3", "-I", HERE + "/loopmake.py", json.dumps(cfg)], check=True)
