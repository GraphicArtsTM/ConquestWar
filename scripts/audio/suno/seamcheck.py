import sys, numpy as np, soundfile as sf, librosa
def seam(path, bar_s):
    y, sr = sf.read(path, dtype="float32"); m = y.mean(axis=1)
    two = np.concatenate([m, m]); L = len(m)
    # sample step at the seam vs typical steps
    d = np.abs(np.diff(two))
    step = d[L - 1]; p99 = np.percentile(d, 99.9)
    # spectral flux at the seam vs at every bar boundary inside the loop
    hop = 512
    S = np.abs(librosa.stft(two, n_fft=2048, hop_length=hop))
    flux = np.r_[0, np.maximum(0, np.diff(np.log1p(S), axis=1)).sum(axis=0)]
    fr = lambda t: int(t * sr / hop)
    win = lambda c: flux[c - 3:c + 4].max()
    seam_f = win(fr(L / sr))
    bars = [win(fr(t)) for t in np.arange(bar_s, L / sr - 1, bar_s)]
    rms = lambda a, b: 20 * np.log10(np.sqrt((two[a:b] ** 2).mean()) + 1e-9)
    print(f"{path.split('/')[-1]}: seam step {step:.4f} (99.9% {p99:.4f}); seam flux {seam_f:.1f} vs bar boundaries median {np.median(bars):.1f} max {np.max(bars):.1f}; rms 1s before/after seam {rms(L-sr, L):.1f}/{rms(L, L+sr):.1f} dB")
seam(sys.argv[1] + "/battle_loop.wav", 2.0)
seam(sys.argv[1] + "/final_loop.wav", 2.0)
seam(sys.argv[1] + "/menu_loop.wav", 4 * 0.6444)
# battle vs final: onset envelopes lined up?
a, sr = librosa.load(sys.argv[1] + "/battle_loop.wav", sr=22050)
b, _ = librosa.load(sys.argv[1] + "/final_loop.wav", sr=22050)
hop = 64
ea = librosa.onset.onset_strength(y=a, sr=sr, hop_length=hop); eb = librosa.onset.onset_strength(y=b, sr=sr, hop_length=hop)
n = min(len(ea), len(eb)); ea, eb = ea[:n] - ea[:n].mean(), eb[:n] - eb[:n].mean()
beat = int(0.5 * sr / hop)
lags = range(-beat // 2, beat // 2)
c = [np.dot(ea[max(0, l):n + min(0, l)], eb[max(0, -l):n - max(0, l)]) for l in lags]
best = list(lags)[int(np.argmax(c))]
print(f"battle vs final: best alignment lag {best * hop / sr * 1000:+.1f} ms (0 = beats coincide)")
