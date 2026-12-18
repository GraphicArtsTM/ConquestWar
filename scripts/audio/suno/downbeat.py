import sys, json, numpy as np, librosa
# downbeat phase by harmony: chord changes land on the first beat of a bar
name, beatsfile = sys.argv[1], sys.argv[2]
bt = np.array(json.load(open(beatsfile))["beats"]) if beatsfile != "grid" else None
y, sr = librosa.load(name, sr=22050, mono=True)
if bt is None:
    t0, per = float(sys.argv[3]), float(sys.argv[4])
    bt = np.arange(t0 if t0 >= 0 else t0 + per, len(y) / sr, per)
hop = 512
ch = librosa.feature.chroma_cqt(y=y, sr=sr, hop_length=hop)
fr = librosa.time_to_frames(bt, sr=sr, hop_length=hop)
# chroma averaged per beat, novelty = change from the beat before
seg = np.array([ch[:, a:b].mean(axis=1) if b > a else ch[:, a] for a, b in zip(fr[:-1], fr[1:])])
seg = seg / (np.linalg.norm(seg, axis=1, keepdims=True) + 1e-9)
nov = np.r_[0, 1 - (seg[1:] * seg[:-1]).sum(axis=1)]
acc = np.array([nov[p::4].mean() for p in range(4)])
print(name, "harmonic change by phase:", np.round(acc / acc.max(), 3), "-> phase", int(np.argmax(acc)))
