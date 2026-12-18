import sys, json, numpy as np, librosa
# beats that follow a drifting tempo: dynamic programming at a loose tightness, then
# intervals cleaned against the local median; prints the drift and saves the list
name, bpm0, out = sys.argv[1], float(sys.argv[2]), sys.argv[3]
y, sr = librosa.load(name, sr=22050, mono=True)
hop = 128
oenv = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop, aggregate=np.median)
_, beats = librosa.beat.beat_track(onset_envelope=oenv, sr=sr, hop_length=hop, start_bpm=bpm0, tightness=120, trim=False)
bt = librosa.frames_to_time(beats, sr=sr, hop_length=hop)
d = np.diff(bt)
med = np.median(d)
print(name, "beats", len(bt), "median period", round(float(med), 4), "bpm", round(60 / med, 2))
bad = np.where(np.abs(d / med - 1) > 0.12)[0]
print("  irregular intervals:", len(bad), [(round(float(bt[i]), 2), round(float(d[i]), 3)) for i in bad[:12]])
# local bpm every ~16 beats
print("  local bpm:", " ".join(f"{bt[i]:.0f}s:{60/np.median(d[i:i+16]):.1f}" for i in range(0, len(d) - 16, 16)))
# downbeat phase from low-band energy
S = np.abs(librosa.stft(y, hop_length=hop)); f = librosa.fft_frequencies(sr=sr)
low = S[f < 150].sum(axis=0)
acc = np.zeros(4)
for k, t in enumerate(bt):
    fr = int(round(t * sr / hop)); acc[k % 4] += low[max(0, fr - 2):fr + 3].max()
print("  low by phase:", np.round(acc / acc.max(), 3))
json.dump({"beats": [float(x) for x in bt], "phase": int(np.argmax(acc))}, open(out, "w"))
