import sys, json, subprocess, os, numpy as np, librosa, soundfile as sf
SR = 48000

def load(path):
    y, sr = librosa.load(path, sr=SR, mono=False)
    return y.T.copy()  # (n, 2)

def warp_to_grid(src, beats, period, work, tag):
    """beats (source seconds, first = a downbeat) -> exactly k*period; returns the warped audio"""
    a = int(round(beats[0] * SR))
    clip = src[a:int(round(beats[-1] * SR)) + SR // 2]
    inp, out, mp = f"{work}/{tag}_in.wav", f"{work}/{tag}_grid.wav", f"{work}/{tag}_map.txt"
    sf.write(inp, clip, SR, subtype="FLOAT")
    with open(mp, "w") as f:
        for k, t in enumerate(beats):
            f.write(f"{int(round(t * SR)) - a} {int(round(k * period * SR))}\n")
    dur = (len(beats) - 1) * period + 0.5
    subprocess.run(["rubberband", "-q", "-3", "-M", mp, "-D", f"{dur:.6f}", inp, out], check=True)
    y, _ = sf.read(out, dtype="float32")
    return y

def ffilter(y, chain, work, tag):
    if not chain:
        return y
    a, b = f"{work}/{tag}_pre.wav", f"{work}/{tag}_eq.wav"
    sf.write(a, y, SR, subtype="FLOAT")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", a, "-af", chain, "-c:a", "pcm_f32le", b], check=True)
    z, _ = sf.read(b, dtype="float32")
    return z[: len(y)]

def bar_features(y, bars):
    m = librosa.to_mono(y.T)
    m22 = librosa.resample(m, orig_sr=SR, target_sr=22050)
    mel = librosa.power_to_db(librosa.feature.melspectrogram(y=m22, sr=22050, n_mels=48, hop_length=512))
    ch = librosa.feature.chroma_cqt(y=m22, sr=22050, hop_length=512)
    rms = librosa.feature.rms(y=m22, hop_length=512)[0]
    fr = librosa.time_to_frames(np.array(bars) / SR, sr=22050, hop_length=512)
    F = []
    for a, b in zip(fr[:-1], fr[1:]):
        v = np.r_[mel[:, a:b].mean(axis=1) / 20, ch[:, a:b].mean(axis=1) * 3, [20 * np.log10(rms[a:b].mean() + 1e-9) / 6]]
        F.append(v)
    return np.array(F)

def cos(a, b):
    a = a - a.mean(); b = b - b.mean()
    return float((a * b).sum() / (np.linalg.norm(a) * np.linalg.norm(b) + 1e-9))

def choose(F, N, first=1):
    """start bar s for an N-bar loop: the bars around the seam look alike; phrases of 4 bars"""
    nov = np.r_[0, [1 - cos(F[i - 1], F[i]) for i in range(1, len(F))]]
    phase = int(np.argmax([nov[p::4].mean() for p in range(4)]))
    best = []
    for s in range(first, len(F) - N - 1):
        sc = cos(F[s], F[s + N]) + cos(F[s - 1], F[s + N - 1]) + 0.5 * cos(F[s + 1], F[s + N + 1])
        if (s - phase) % 4 == 0:
            sc += 0.15
        best.append((sc, s))
    best.sort(reverse=True)
    return phase, best

def make_loop(y, bars, s, N, fade):
    S, E = bars[s], bars[s + N]
    out = y[S:E].copy()
    F = int(fade * SR)
    t = np.linspace(0, np.pi / 2, F)[:, None]
    out[:F] = y[S:S + F] * np.sin(t) + y[E:E + F] * np.cos(t)
    return out

def lufs(y, work, tag):
    p = f"{work}/{tag}_m.wav"
    sf.write(p, np.concatenate([y, y]), SR, subtype="FLOAT")
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", p, "-af", "ebur128=peak=true", "-f", "null", "-"], capture_output=True, text=True).stderr
    tail = r[r.rfind("Summary"):]
    I = float(tail.split("I:")[1].split("LUFS")[0])
    return I

def main():
    cfg = json.loads(sys.argv[1])
    work = cfg["work"]; tag = cfg["tag"]
    y = load(cfg["src"])
    if cfg.get("grid"):
        period = cfg["period"]
        beats = cfg["beats"]
        y = warp_to_grid(y, beats, period, work, tag)
        bar = int(round(4 * period * SR))
        bars = list(range(0, len(y) - bar, bar))
    else:
        bt = cfg["beats"]
        bars = [int(round(t * SR)) for t in bt[cfg.get("phase", 0)::4]]
    y = ffilter(y, cfg.get("chain"), work, tag)
    F = bar_features(y, bars)
    results = {}
    for N in cfg["lengths"]:
        phase, best = choose(F, N, cfg.get("first", 1))
        results[N] = best[:4]
        print(f"{tag} N={N} phrase phase {phase} top:", [(round(a, 3), b) for a, b in best[:4]])
    if "N" not in cfg:
        return
    N = cfg["N"]; s = cfg.get("s") or results[N][0][1]
    loop = make_loop(y, bars, s, N, cfg.get("fade", 0.25))
    I = lufs(loop, work, tag)
    loop *= 10 ** ((cfg["lufs"] - I) / 20)
    peak = float(np.abs(loop).max())
    # a memoryless soft knee above -1.5 dBFS keeps the seam untouched
    knee = 0.84
    over = np.abs(loop) > knee
    loop[over] = np.sign(loop[over]) * (knee + (1 - knee) * np.tanh((np.abs(loop[over]) - knee) / (1 - knee)))
    out = cfg["out"]
    sf.write(out, loop.astype(np.float32), SR, subtype="PCM_16")
    print(f"{tag}: loop bars {s}..{s+N} = {len(loop)/SR:.3f} s, src {I:.1f} LUFS -> {cfg['lufs']}, peak before knee {20*np.log10(peak+1e-9):.1f} dBFS, knee samples {int(over.sum())}")

main()
