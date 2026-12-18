import sys, numpy as np, librosa
name = sys.argv[1]
y, sr = librosa.load(name, sr=22050, mono=True)
hop = 128
oenv = librosa.onset.onset_strength(y=y, sr=sr, hop_length=hop)
fps = sr / hop
def best_bpm(seg, lo=100, hi=140):
    seg = seg - seg.mean()
    ac = np.correlate(seg, seg, "full")[len(seg)-1:]
    best = None
    for bpm in np.arange(lo, hi, 0.05):
        lag = 60 / bpm * fps
        # sum autocorrelation at 1..8 beats (interp)
        s = 0
        for m in (1, 2, 4, 8):
            L = lag * m
            i = int(L); fr = L - i
            if i + 1 < len(ac):
                s += ac[i] * (1 - fr) + ac[i + 1] * fr
        if best is None or s > best[0]:
            best = (s, bpm)
    return best[1]
W = int(30 * fps)
for start in range(0, len(oenv) - W, int(15 * fps)):
    print(f"  {start/fps:6.1f}s  bpm {best_bpm(oenv[start:start+W]):.2f}")
