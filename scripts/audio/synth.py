#!/usr/bin/env python3
"""Original music and sound effects of GENERALS CONQUEST (stage 8a), made from scratch with numpy.

Nothing is sampled: every instrument is synthesized here (plucked strings by Karplus-Strong,
brass and strings by additive saw waves, drums from pitched sines and noise, bells from
inharmonic partials), so the audio belongs to the game.

    python3 scripts/audio/synth.py OUT_DIR

    python3 scripts/audio/synth.py OUT_DIR --ambience   # stage 9b: the ambience sheet only

writes OUT_DIR/*.wav: music_menu, music_battle, music_tension (seamless loops, the battle and
tension loops have the same tempo and length so they play together), and sfx_sheet (all
effects one after another; the game plays a region of it, see Shared/AudioConfig).
"""

import os
import sys
import wave

import numpy as np

SR = 44100
rng = np.random.default_rng(4)


# --- basic tools -----------------------------------------------------------------------------

def midi(n):
    return 440.0 * 2 ** ((n - 69) / 12)


NOTE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def note(name):
    """'A3', 'Bb4', 'F#2' -> midi number."""
    letter, rest = name[0], name[1:]
    shift = 0
    if rest.startswith("b"):
        shift, rest = -1, rest[1:]
    elif rest.startswith("#"):
        shift, rest = 1, rest[1:]
    return 12 * (int(rest) + 1) + NOTE[letter] + shift


def t_of(n):
    return np.arange(n) / SR


def env(n, a=0.01, d=0.1, s=0.7, r=0.2):
    """ADSR over n samples (times in seconds; the release is inside n)."""
    out = np.ones(n) * s
    na, nd, nr = int(a * SR), int(d * SR), int(r * SR)
    na = min(na, n)
    out[:na] = np.linspace(0, 1, na, endpoint=False) if na else out[:na]
    end_d = min(n, na + nd)
    if end_d > na:
        out[na:end_d] = np.linspace(1, s, end_d - na, endpoint=False)
    if nr > 0 and n > nr:
        out[n - nr:] *= np.linspace(1, 0, nr)
    return out


def lowpass(x, cutoff):
    """One-pole lowpass through the FFT (zero phase is fine for these sounds)."""
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    spec *= 1 / np.sqrt(1 + (f / cutoff) ** 4)
    return np.fft.irfft(spec, len(x))


def highpass(x, cutoff):
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    spec *= 1 / np.sqrt(1 + (cutoff / np.maximum(f, 1)) ** 4)
    return np.fft.irfft(spec, len(x))


def saw(freq, n, harmonics=14, bright=1.0):
    t = t_of(n)
    out = np.zeros(n)
    for k in range(1, harmonics + 1):
        if freq * k > SR / 2.2:
            break
        out += np.sin(2 * np.pi * freq * k * t) / k ** (1.0 + (1 - bright))
    return out


def square(freq, n, harmonics=9):
    t = t_of(n)
    out = np.zeros(n)
    for k in range(1, harmonics * 2, 2):
        if freq * k > SR / 2.2:
            break
        out += np.sin(2 * np.pi * freq * k * t) / k
    return out


_plucks = {}


def pluck(freq, dur, damp=0.996, bright=0.6):
    """Karplus-Strong plucked string (a lute); one rendering per pitch is reused."""
    key = (round(freq, 2), dur, damp, bright)
    if key not in _plucks:
        _plucks[key] = _pluck(freq, dur, damp, bright)
    return _plucks[key]


def _pluck(freq, dur, damp, bright):
    n = int(dur * SR)
    period = max(2, int(SR / freq))
    buf = rng.uniform(-1, 1, period)
    buf = lowpass(np.concatenate([buf, buf]), 2000 + 6000 * bright)[:period]
    out = np.zeros(n)
    idx = 0
    prev = 0.0
    for i in range(n):
        v = buf[idx]
        out[i] = v
        nxt = damp * 0.5 * (v + prev)
        prev = v
        buf[idx] = nxt
        idx = (idx + 1) % period
    return out * env(n, 0.002, 0.05, 1.0, 0.05)


def noise(n):
    return rng.uniform(-1, 1, n)


def reverb(x, seconds=1.6, mix=0.25, tone=4500):
    """Convolution with a synthetic room: decaying filtered noise."""
    n = int(seconds * SR)
    ir = noise(n) * np.exp(-np.linspace(0, 7, n))
    ir = lowpass(ir, tone)
    ir[0] = 0
    ir /= np.sqrt(np.sum(ir ** 2)) + 1e-9
    size = len(x) + n
    nfft = 1 << (size - 1).bit_length()
    wet = np.fft.irfft(np.fft.rfft(x, nfft) * np.fft.rfft(ir, nfft), nfft)[:size]
    out = np.zeros(size)
    out[: len(x)] = x * (1 - mix)
    out += wet * mix * 0.6
    return out


def place(track, sound, at, gain=1.0):
    """Adds `sound` into `track` from second `at` (clipped at the end)."""
    i = int(at * SR)
    if i >= len(track):
        return
    j = min(len(track), i + len(sound))
    seg = sound[: j - i] * gain
    k = min(len(seg), int(0.004 * SR))  # a 4 ms fade: a cut-off tail never clicks
    if k > 1:
        seg[-k:] *= np.linspace(1, 0, k)
    track[i:j] += seg


def loop_fold(x, length):
    """Folds what rings past the loop's end into its start: a seamless loop."""
    n = int(length * SR)
    out = x[:n].copy()
    tail = x[n:]
    while len(tail) > 0:
        k = min(n, len(tail))
        out[:k] += tail[:k]
        tail = tail[k:]
    return out


def normalize(x, peak=0.89):
    m = np.max(np.abs(x)) + 1e-9
    return x * (peak / m)


def soft_clip(x):
    return np.tanh(x * 1.2) / np.tanh(1.2)


def write_wav(path, x):
    x = np.clip(x, -1, 1)
    data = (x * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


# --- instruments -------------------------------------------------------------------------------

def pad(freqs, dur, level=0.18):
    n = int(dur * SR)
    out = np.zeros(n)
    t = t_of(n)
    for f in freqs:
        for detune in (-0.12, 0.12):
            ff = f * 2 ** (detune / 12)
            out += np.sin(2 * np.pi * ff * t) + 0.3 * np.sin(4 * np.pi * ff * t) + 0.1 * np.sin(6 * np.pi * ff * t)
    return out * env(n, dur * 0.3, 0.1, 1.0, dur * 0.35) * level / max(1, len(freqs))


def flute(freq, dur, level=0.3):
    n = int(dur * SR)
    t = t_of(n)
    vib = 1 + 0.004 * np.sin(2 * np.pi * 5.2 * t) * np.clip(t / 0.3, 0, 1)
    phase = 2 * np.pi * freq * np.cumsum(vib) / SR
    tone = np.sin(phase) + 0.25 * np.sin(2 * phase) + 0.08 * np.sin(3 * phase)
    breath = lowpass(noise(n), 3000) * 0.04
    return (tone + breath) * env(n, 0.06, 0.1, 0.85, 0.12) * level


def brass(freq, dur, level=0.3, attack=0.05):
    n = int(dur * SR)
    t = t_of(n)
    # brightness opens with the attack, like a real horn
    open_ = np.clip(t / (attack * 3 + 0.01), 0, 1)
    tone = saw(freq, n, 12, 0.85) * (0.5 + 0.5 * open_)
    tone = lowpass(tone, 2400)
    return tone * env(n, attack, 0.15, 0.8, min(0.15, dur * 0.4)) * level


def strings(freq, dur, level=0.2, attack=0.004):
    n = int(dur * SR)
    tone = saw(freq, n, 16, 0.9) + 0.5 * saw(freq * 1.003, n, 16, 0.9)
    tone = lowpass(tone, 3200)
    return tone * env(n, attack, 0.06, 0.55, min(0.05, dur * 0.3)) * level


def taiko(level=0.9, pitch=70):
    n = int(0.9 * SR)
    t = t_of(n)
    f = pitch * (1 + 1.5 * np.exp(-t * 30))
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 6)
    hit = lowpass(noise(n), 900) * np.exp(-t * 40) * 0.6
    return (body + hit) * level


def frame_drum(level=0.4):
    n = int(0.5 * SR)
    t = t_of(n)
    f = 110 * (1 + 0.6 * np.exp(-t * 40))
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 10)
    skin = highpass(noise(n), 1200) * np.exp(-t * 35) * 0.25
    return (body + skin) * level


def snare(level=0.3):
    n = int(0.25 * SR)
    t = t_of(n)
    tone = np.sin(2 * np.pi * 190 * t) * np.exp(-t * 30)
    rattle = highpass(noise(n), 1800) * np.exp(-t * 18)
    return (0.4 * tone + rattle) * level


def shaker(level=0.12):
    n = int(0.09 * SR)
    t = t_of(n)
    return highpass(noise(n), 5000) * np.exp(-t * 55) * level


def bell(freq, dur=1.6, level=0.4):
    n = int(dur * SR)
    t = t_of(n)
    out = np.zeros(n)
    for ratio, amp, decay in ((1, 1, 1.6), (2.0, 0.5, 2.2), (2.76, 0.35, 3), (4.07, 0.25, 4.5), (5.4, 0.15, 6)):
        out += amp * np.sin(2 * np.pi * freq * ratio * t) * np.exp(-t * decay)
    return out * env(n, 0.002, 0.02, 1, 0.05) * level


# --- music ---------------------------------------------------------------------------------------

def chord_tones(root, kind):
    third = 3 if kind == "m" else 4
    return [root, root + third, root + 7]


def music_menu():
    """Calm and warm: D dorian, 90 BPM, 24 bars = 64 s. Lute arpeggios, a pad, a flute tune."""
    bpm = 90
    beat = 60 / bpm
    bars = 24
    length = bars * 4 * beat
    track = np.zeros(int((length + 3) * SR))
    prog = [("D3", "m"), ("C3", "M"), ("Bb2", "M"), ("C3", "M"),
            ("D3", "m"), ("A2", "m"), ("Bb2", "M"), ("C3", "M"),
            ("F3", "M"), ("C3", "M"), ("G2", "m"), ("A2", "M")]
    arp = [0, 1, 2, 1, 2, 4, 2, 1]  # indices into [r, 3rd, 5th, octave r, octave 3rd]
    for ci, (root_name, kind) in enumerate(prog):
        start = ci * 2 * 4 * beat
        root = note(root_name)
        tones = chord_tones(root, kind)
        place(track, pad([midi(x) for x in tones] + [midi(root - 12)], 8 * beat + 0.5), start, 1.0)
        full = tones + [root + 12, tones[1] + 12]
        for b in range(16):  # eighth notes over two bars
            n = full[arp[b % 8]] + 12
            place(track, pluck(midi(n), 1.4, 0.9965), start + b * beat / 2, 0.22 if b % 4 else 0.3)
        for b in (0, 2, 4, 6):
            place(track, frame_drum(0.25 if b % 4 else 0.35), start + b * beat)
    # the tune: bars 9..24, D dorian, notes in beats
    tune = [
        ("A4", 1.5), ("C5", 0.5), ("D5", 2), ("E5", 1), ("D5", 1), ("C5", 2), ("A4", 2),
        ("G4", 1.5), ("A4", 0.5), ("C5", 1), ("A4", 1), ("G4", 2), ("F4", 2),
        ("A4", 1.5), ("C5", 0.5), ("D5", 2), ("F5", 1), ("E5", 1), ("D5", 2), ("C5", 2),
        ("D5", 1), ("C5", 1), ("A4", 1), ("G4", 1), ("A4", 4),
        ("F5", 1.5), ("E5", 0.5), ("D5", 2), ("C5", 1), ("D5", 1), ("E5", 2), ("A4", 2),
        ("G4", 1.5), ("A4", 0.5), ("C5", 1), ("D5", 1), ("E5", 2), ("C5", 2),
        ("D5", 1.5), ("C5", 0.5), ("A4", 2), ("G4", 1), ("F4", 1), ("G4", 2), ("E4", 2),
        ("D4", 4), ("R", 4),
    ]
    t = 8 * 4 * beat
    for name, beats in tune:
        if name != "R":
            place(track, flute(midi(note(name)), beats * beat * 0.95, 0.22), t)
        t += beats * beat
    mixed = reverb(track, 2.2, 0.32)
    return normalize(soft_clip(normalize(loop_fold(mixed, length), 1.0)), 0.8)


BATTLE_BPM = 120
BATTLE_BARS = 32


def battle_grid():
    beat = 60 / BATTLE_BPM
    return beat, BATTLE_BARS * 4 * beat


BATTLE_PROG = [("A2", "m"), ("F2", "M"), ("G2", "M"), ("E2", "M")] * 4  # two bars each


def music_battle():
    """Driving: A minor, 120 BPM, 32 bars = 64 s. Taiko, string ostinato, a horn theme."""
    beat, length = battle_grid()
    track = np.zeros(int((length + 3) * SR))
    six = beat / 4
    for ci, (root_name, kind) in enumerate(BATTLE_PROG):
        start = ci * 8 * beat
        root = note(root_name)
        tones = chord_tones(root, kind)
        place(track, pad([midi(x + 12) for x in tones], 8 * beat + 0.3, 0.12), start)
        # low strings: 16th ostinato r r 5 r | r r 3 r ...
        pattern = [0, 0, 7, 0, 0, 0, tones[1] - root, 0]
        for k in range(32):
            n = root + pattern[k % 8]
            place(track, strings(midi(n), six * 0.8, 0.16 if k % 4 else 0.22), start + k * six)
        # taiko: X . . X . . X . | X . X . X . . .
        hits = [0, 3, 6, 8, 10, 12]
        for bar in range(2):
            for h in hits:
                place(track, taiko(0.7 if h in (0, 8) else 0.45), start + bar * 4 * beat + h * beat / 2)
        place(track, snare(0.25), start + 3 * beat)
        place(track, snare(0.25), start + 7 * beat)
    theme = [
        ("A3", 2), ("C4", 1), ("E4", 1), ("A4", 3), ("G4", 1), ("F4", 2), ("E4", 2), ("D4", 2), ("C4", 2),
        ("D4", 2), ("E4", 1), ("F4", 1), ("G4", 3), ("F4", 1), ("E4", 2), ("D4", 2), ("E4", 4),
        ("A3", 2), ("C4", 1), ("E4", 1), ("A4", 3), ("B4", 1), ("C5", 2), ("B4", 2), ("A4", 2), ("G4", 2),
        ("F4", 2), ("G4", 1), ("A4", 1), ("B4", 2), ("G#4", 2), ("A4", 4), ("R", 4),
    ]
    for start_bar in (8, 24):
        t = start_bar * 4 * beat
        for name, beats in theme:
            if t >= (start_bar + 8) * 4 * beat:
                break
            if name != "R":
                place(track, brass(midi(note(name)), beats * beat * 0.92, 0.2), t)
                place(track, brass(midi(note(name) - 12), beats * beat * 0.92, 0.1), t)
            t += beats * beat
    mixed = reverb(track, 1.4, 0.2)
    return normalize(soft_clip(normalize(loop_fold(mixed, length), 1.0)), 0.8)


def music_tension():
    """The last minute's layer over the battle loop: 16th shakers, snare rolls, a rising pulse."""
    beat, length = battle_grid()
    track = np.zeros(int((length + 3) * SR))
    six = beat / 4
    total16 = BATTLE_BARS * 16
    for k in range(total16):
        place(track, shaker(0.14 if k % 4 == 0 else 0.08), k * six)
    for ci, (root_name, _kind) in enumerate(BATTLE_PROG):
        start = ci * 8 * beat
        root = note(root_name) + 24
        for k in range(32):
            place(track, strings(midi(root + (12 if k % 2 else 0)), six * 0.6, 0.07), start + k * six)
        # a snare roll into every second chord
        for k in range(8):
            place(track, snare(0.08 + 0.025 * k), start + 6 * beat + k * six)
        for h in (0, 2, 4, 6):
            place(track, taiko(0.35, 95), start + h * beat + beat / 2)
    mixed = reverb(track, 1.0, 0.15)
    return normalize(soft_clip(normalize(loop_fold(mixed, length), 1.0)), 0.7)


# --- the effects sheet ----------------------------------------------------------------------------

def fx_horn():
    out = np.zeros(int(1.6 * SR))
    place(out, brass(midi(note("D4")), 0.45, 0.6, 0.03), 0)
    place(out, brass(midi(note("A4")), 0.9, 0.6, 0.03), 0.42)
    place(out, brass(midi(note("A3")), 0.9, 0.3, 0.03), 0.42)
    return out


def fx_alarm():
    out = np.zeros(int(1.6 * SR))
    for k in range(3):
        place(out, bell(midi(note("E5")), 1.0, 0.5), k * 0.28)
    return out


def fx_built():
    out = np.zeros(int(0.9 * SR))
    for k, f in enumerate((180, 200, 170)):
        n = int(0.18 * SR)
        t = t_of(n)
        knock = np.sin(2 * np.pi * f * t) * np.exp(-t * 35) + lowpass(noise(n), 2500) * np.exp(-t * 60) * 0.8
        place(out, knock * 0.7, k * 0.2)
    place(out, bell(midi(note("G5")), 0.5, 0.2), 0.62)
    return out


def fx_coins():
    out = np.zeros(int(0.8 * SR))
    for k, name in enumerate(("E6", "G6", "C7")):
        place(out, bell(midi(note(name)), 0.5, 0.3), k * 0.07)
    return out


def fx_razed():
    n = int(1.4 * SR)
    t = t_of(n)
    rumble = lowpass(noise(n), 300) * np.exp(-t * 3) * 2.5
    debris = np.zeros(n)
    for _ in range(14):
        at = rng.uniform(0.05, 0.9)
        m = int(0.05 * SR)
        click = highpass(noise(m), 1500) * np.exp(-t_of(m) * 70) * rng.uniform(0.2, 0.5)
        place(debris, click, at)
    out = rumble + debris
    place(out, taiko(0.6, 50), 0)
    return out


def fx_gong():
    n = int(2.6 * SR)
    t = t_of(n)
    out = np.zeros(n)
    for ratio, amp, decay in ((1, 1, 0.9), (1.48, 0.6, 1.2), (2.14, 0.4, 1.5), (2.9, 0.3, 2.0), (3.6, 0.2, 2.6)):
        out += amp * np.sin(2 * np.pi * 98 * ratio * t) * np.exp(-t * decay)
    swell = np.clip(t / 0.04, 0, 1)
    return out * swell * 0.5


def fx_tick():
    n = int(0.15 * SR)
    t = t_of(n)
    return (np.sin(2 * np.pi * 880 * t) * np.exp(-t * 60) + 0.3 * np.sin(2 * np.pi * 1320 * t) * np.exp(-t * 80)) * 0.6


def fx_deliver():
    out = np.zeros(int(1.0 * SR))
    place(out, bell(midi(note("C6")), 0.7, 0.35), 0)
    place(out, bell(midi(note("G6")), 0.8, 0.35), 0.13)
    return out


def fx_victory():
    out = np.zeros(int(4.4 * SR))
    seq = [("G4", 0, 0.25), ("C5", 0.25, 0.25), ("E5", 0.5, 0.25), ("G5", 0.75, 1.6)]
    for name, at, dur in seq:
        place(out, brass(midi(note(name)), dur, 0.45, 0.03), at)
        place(out, brass(midi(note(name) - 12), dur, 0.2, 0.03), at)
    place(out, pad([midi(note(x)) for x in ("C4", "E4", "G4", "C5")], 3.2, 0.5), 0.75)
    for at in (0, 0.25, 0.5, 0.75):
        place(out, taiko(0.5 if at < 0.75 else 0.8), at)
    return out


def fx_defeat():
    out = np.zeros(int(4.4 * SR))
    for k, name in enumerate(("A3", "G3", "F3", "E3")):
        place(out, strings(midi(note(name)), 0.8, 0.35, 0.05), k * 0.55)
    place(out, pad([midi(note(x)) for x in ("A2", "C3", "E3")], 2.6, 0.5), 1.6)
    place(out, taiko(0.7, 55), 0)
    place(out, taiko(0.7, 50), 2.2)
    return out


# --- stage 8z: the battlefield, orders, workers and events -------------------------------------

def sweep_noise(n, f0, f1, q=0.25):
    """Noise through a band that slides from f0 to f1 (a whoosh), by short FFT frames."""
    out = np.zeros(n)
    hop = 512
    src = noise(n + hop * 2)
    win = np.hanning(hop * 2)
    for k in range(0, n, hop):
        frame = src[k:k + hop * 2] * win
        c = f0 + (f1 - f0) * (k / max(1, n))
        spec = np.fft.rfft(frame)
        f = np.fft.rfftfreq(len(frame), 1 / SR)
        spec *= np.exp(-((f - c) / (c * q + 1)) ** 2)
        seg = np.fft.irfft(spec, len(frame))
        m = min(len(seg), n - k)
        out[k:k + m] += seg[:m]
    return out / (np.max(np.abs(out)) + 1e-9)


def metal(freq, dur, level=0.5, decay=9.0):
    """A struck blade: inharmonic partials that ring and die fast."""
    n = int(dur * SR)
    t = t_of(n)
    out = np.zeros(n)
    for ratio, amp, d in ((1, 1, 1), (1.47, 0.7, 1.3), (2.09, 0.5, 1.6), (2.83, 0.35, 2.1), (3.7, 0.25, 2.6)):
        out += amp * np.sin(2 * np.pi * freq * ratio * t + ratio) * np.exp(-t * decay * d)
    return out * level


def thud(pitch=90, dur=0.35, level=0.8, bright=600):
    n = int(dur * SR)
    t = t_of(n)
    f = pitch * (1 + 0.8 * np.exp(-t * 45))
    body = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 14)
    hit = lowpass(noise(n), bright) * np.exp(-t * 50) * 0.7
    return (body + hit) * level


def fx_clash(freq):
    def make():
        n = int(0.42 * SR)
        out = np.zeros(n)
        t = t_of(int(0.03 * SR))
        place(out, highpass(noise(len(t)), 2500) * np.exp(-t * 160) * 0.9, 0)
        place(out, metal(freq, 0.4, 0.55, 8), 0.002)
        place(out, metal(freq * 1.31, 0.3, 0.25, 12), 0.012)
        return out
    return make


def fx_arrow():
    n = int(0.5 * SR)
    out = np.zeros(n)
    m = int(0.12 * SR)
    t = t_of(m)
    twang = np.sin(2 * np.pi * 160 * t) * np.exp(-t * 28) + 0.4 * np.sin(2 * np.pi * 320 * t) * np.exp(-t * 40)
    place(out, twang * 0.7, 0)
    place(out, sweep_noise(int(0.4 * SR), 1800, 700, 0.35) * np.hanning(int(0.4 * SR)) * 0.45, 0.03)
    return out


def fx_arrow_hit():
    n = int(0.22 * SR)
    out = thud(170, 0.22, 0.6, 1400)
    t = t_of(n)
    out += highpass(noise(n), 3000) * np.exp(-t * 120) * 0.35
    return out


def fx_shot():
    n = int(0.5 * SR)
    t = t_of(n)
    crack = lowpass(noise(n), 5000) * np.exp(-t * 45)
    boom = np.sin(2 * np.pi * 70 * t) * np.exp(-t * 12) * 0.8
    return (crack + boom) * 0.8


def fx_charge():
    out = np.zeros(int(1.1 * SR))
    at = 0.0
    for k in range(9):
        place(out, thud(85 + (k % 2) * 12, 0.2, 0.55 + 0.04 * k, 500), at)
        at += 0.12 - k * 0.006
    n = len(out)
    out += lowpass(noise(n), 400) * np.linspace(0.05, 0.25, n) * np.exp(-np.maximum(0, t_of(n) - 0.9) * 10)
    place(out, thud(60, 0.5, 1.0, 900), 0.95)
    return out


def fx_heavy():
    out = np.zeros(int(0.8 * SR))
    w = int(0.25 * SR)
    place(out, sweep_noise(w, 400, 2600, 0.4) * np.hanning(w) * 0.5, 0)
    place(out, taiko(0.9, 55), 0.2)
    place(out, metal(900, 0.45, 0.35, 7), 0.2)
    return out


def fx_death():
    n = int(0.5 * SR)
    out = np.zeros(n)
    place(out, thud(75, 0.4, 0.8, 500), 0.04)
    m = int(0.25 * SR)
    t = t_of(m)
    place(out, lowpass(highpass(noise(m), 800), 3000) * np.exp(-t * 18) * 0.25, 0)  # cloth
    for k in range(3):
        place(out, metal(2600 + k * 420, 0.12, 0.08, 30), 0.06 + k * 0.03)  # a buckle
    return out


def fx_hit_wood():
    n = int(0.4 * SR)
    t = t_of(n)
    knock = np.sin(2 * np.pi * 210 * t) * np.exp(-t * 26) + 0.5 * np.sin(2 * np.pi * 470 * t) * np.exp(-t * 40)
    crunch = lowpass(noise(n), 2200) * np.exp(-t * 30) * 0.7
    return (knock + crunch) * 0.8


def fx_hammer():
    out = np.zeros(int(0.55 * SR))
    for k, f in enumerate((1250, 1180)):
        place(out, metal(f, 0.2, 0.3, 22), k * 0.26)
        place(out, thud(240, 0.12, 0.35, 2000), k * 0.26)
    return out


def fx_chop():
    n = int(0.3 * SR)
    t = t_of(n)
    bite = highpass(noise(n), 2000) * np.exp(-t * 90) * 0.6
    body = np.sin(2 * np.pi * 300 * t) * np.exp(-t * 30) + 0.5 * np.sin(2 * np.pi * 620 * t) * np.exp(-t * 45)
    return bite + body * 0.7


def fx_pick():
    n = int(0.3 * SR)
    t = t_of(n)
    out = metal(1900, 0.3, 0.45, 18)
    out += lowpass(noise(n), 2500) * np.exp(-t * 60) * 0.4  # rock crumbs
    return out


def fx_select():
    out = np.zeros(int(0.32 * SR))
    for k in range(4):
        place(out, metal(2400 + 300 * (k % 2), 0.1, 0.18, 35), k * 0.045)
    m = int(0.2 * SR)
    place(out, lowpass(highpass(noise(m), 600), 2500) * np.exp(-t_of(m) * 20) * 0.25, 0)
    return out


def fx_move():
    out = np.zeros(int(0.35 * SR))
    place(out, frame_drum(0.8), 0)
    place(out, shaker(0.4), 0.06)
    return out


def fx_attack():
    out = np.zeros(int(0.75 * SR))
    place(out, taiko(0.7, 72), 0)
    place(out, taiko(0.8, 66), 0.13)
    place(out, brass(midi(note("D4")), 0.35, 0.4, 0.02), 0.12)
    place(out, brass(midi(note("A4")), 0.35, 0.25, 0.02), 0.12)
    return out


def fx_place():
    out = thud(80, 0.45, 0.9, 700)
    n = len(out)
    out += lowpass(noise(n), 1200) * np.exp(-t_of(n) * 14) * 0.35  # gravel settling
    return out


def fx_train():
    out = np.zeros(int(0.9 * SR))
    place(out, brass(midi(note("G4")), 0.18, 0.45, 0.02), 0)
    place(out, brass(midi(note("C5")), 0.5, 0.5, 0.02), 0.18)
    place(out, frame_drum(0.5), 0.18)
    return out


def fx_research():
    out = np.zeros(int(1.2 * SR))
    for k, name in enumerate(("C6", "E6", "G6", "C7")):
        place(out, bell(midi(note(name)), 0.8, 0.3), k * 0.09)
    place(out, pad([midi(note(x)) for x in ("C5", "G5")], 1.0, 0.25), 0.1)
    return out


def fx_upgrade():
    out = np.zeros(int(1.3 * SR))
    for k, name in enumerate(("C4", "E4", "G4", "C5")):
        place(out, brass(midi(note(name)), 0.35 if k < 3 else 0.7, 0.35, 0.02), k * 0.1)
    for k, name in enumerate(("G6", "C7")):
        place(out, bell(midi(note(name)), 0.7, 0.2), 0.35 + k * 0.08)
    return out


def fx_rank_up():
    out = np.zeros(int(1.0 * SR))
    names = ("E6", "G#6", "B6", "E7", "B6", "E7")
    for k, name in enumerate(names):
        place(out, bell(midi(note(name)), 0.6, 0.18), k * 0.055)
    w = int(0.5 * SR)
    place(out, sweep_noise(w, 3000, 9000, 0.3) * np.hanning(w) * 0.12, 0)
    return out


def fx_camp_cleared():
    out = np.zeros(int(1.4 * SR))
    place(out, brass(midi(note("A4")), 0.25, 0.4, 0.02), 0)
    place(out, brass(midi(note("E5")), 0.6, 0.45, 0.02), 0.22)
    for k, name in enumerate(("E6", "A6", "C#7", "E7")):
        place(out, bell(midi(note(name)), 0.5, 0.22), 0.45 + k * 0.06)
    return out


def fx_payout():
    out = np.zeros(int(1.0 * SR))
    for k in range(10):
        f = midi(note("E6")) * 2 ** (rng.integers(0, 8) / 12)
        place(out, bell(f, 0.35, rng.uniform(0.12, 0.22)), 0.04 + k * 0.05 + rng.uniform(0, 0.02))
    return out


def fx_cargo():
    n = int(1.6 * SR)
    out = np.zeros(n)
    place(out, pad([midi(note(x)) for x in ("D4", "A4", "E5")], 1.5, 0.5), 0)
    for k, name in enumerate(("A5", "D6", "E6", "A6")):
        place(out, bell(midi(note(name)), 0.9, 0.25), 0.25 + k * 0.16)
    return out


def fx_warning():
    out = np.zeros(int(0.9 * SR))
    for k in range(2):
        place(out, bell(midi(note("A4")), 0.6, 0.45), k * 0.22)
    return out


def fx_center_open():
    out = np.zeros(int(2.8 * SR))
    place(out, fx_gong() * 0.9, 0)
    for name in ("D4", "A4", "D5"):
        place(out, brass(midi(note(name)), 1.6, 0.3, 0.08), 0.3)
    place(out, taiko(0.8, 60), 0.3)
    return out


def fx_mine_empty():
    out = np.zeros(int(0.9 * SR))
    for k, f in enumerate((700, 560, 430)):
        place(out, metal(f, 0.35, 0.35, 10), k * 0.18)
    n = len(out)
    out += lowpass(noise(n), 500) * np.exp(-t_of(n) * 5) * 0.2
    return out


def fx_lost():
    out = np.zeros(int(1.4 * SR))
    place(out, brass(midi(note("A3")), 0.45, 0.45, 0.05), 0)
    place(out, brass(midi(note("E3")), 0.8, 0.45, 0.05), 0.42)
    place(out, taiko(0.6, 50), 0.42)
    return out


def fx_hero_death():
    out = np.zeros(int(1.8 * SR))
    place(out, taiko(1.0, 45), 0)
    for name in ("A2", "C3", "E3"):
        place(out, strings(midi(note(name)), 1.4, 0.3, 0.08), 0.05)
    place(out, bell(midi(note("A4")), 1.4, 0.2), 0.05)
    return out


def fx_hero_rise():
    out = np.zeros(int(1.3 * SR))
    place(out, brass(midi(note("D4")), 0.3, 0.4, 0.03), 0)
    place(out, brass(midi(note("A4")), 0.8, 0.45, 0.03), 0.25)
    place(out, brass(midi(note("D5")), 0.8, 0.25, 0.03), 0.25)
    place(out, bell(midi(note("D6")), 0.9, 0.25), 0.25)
    return out


def fx_open():
    n = int(0.25 * SR)
    return sweep_noise(n, 600, 3500, 0.5) * np.hanning(n) * 0.5


def fx_close():
    n = int(0.2 * SR)
    return sweep_noise(n, 3000, 700, 0.5) * np.hanning(n) * 0.45


def fx_click():
    n = int(0.08 * SR)
    t = t_of(n)
    return (np.sin(2 * np.pi * 1100 * t) * np.exp(-t * 90) + 0.5 * np.sin(2 * np.pi * 2300 * t) * np.exp(-t * 140)
            + highpass(noise(n), 3000) * np.exp(-t * 300) * 0.3) * 0.6


def fx_error():
    out = np.zeros(int(0.4 * SR))
    for k in range(2):
        m = int(0.12 * SR)
        tone = lowpass(square(150, m, 7), 1200) * env(m, 0.005, 0.02, 0.8, 0.03)
        place(out, tone * 0.6, k * 0.16)
    return out


def fx_notify():
    out = np.zeros(int(0.5 * SR))
    place(out, pluck(midi(note("A5")), 0.4, 0.994, 0.7) * 0.6, 0)
    place(out, pluck(midi(note("E6")), 0.4, 0.994, 0.7) * 0.6, 0.09)
    return out


def fx_pop():
    n = int(0.14 * SR)
    t = t_of(n)
    f = 500 + 900 * (1 - np.exp(-t * 40))
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 30) * 0.6


def fx_signal():
    return bell(midi(note("E6")), 0.6, 0.5) + np.concatenate([np.zeros(int(0.1 * SR)), bell(midi(note("B6")), 0.5, 0.35)])


# --- stage 9b: the ambience sheet ------------------------------------------------------------------
# Seamless loops of the world (a meadow, a winter wind, running water, a battle far off) and a few
# more effects (a tree falls, a worker is ready, bandits return, capture steps, fireworks). All
# filtering of a loop runs over the whole loop through the FFT, which is circular: its end flows
# into its start, and every slow wave in it turns a whole number of times per loop.

LOOP = 20.0  # seconds of each loop


def band(n, lo, hi):
    return lowpass(highpass(noise(n), lo), hi)


def smooth_loop(n, rate):
    """A slow random wave 0..1 that loops (noise through a very low lowpass)."""
    x = lowpass(noise(n), rate)
    x -= x.min()
    return x / (x.max() + 1e-9)


def wave_loop(n, cycles, phase=0.0):
    t = np.arange(n) / n
    return 0.5 + 0.5 * np.sin(2 * np.pi * cycles * t + phase)


def chirp(f0, f1, dur, level=0.3, curve=0.7):
    n = int(dur * SR)
    t = t_of(n)
    f = f0 + (f1 - f0) * (t / dur) ** curve
    tone = np.sin(2 * np.pi * np.cumsum(f) / SR) + 0.12 * np.sin(4 * np.pi * np.cumsum(f) / SR)
    return tone * env(n, min(0.008, dur * 0.2), 0.02, 0.8, min(0.04, dur * 0.4)) * level


def bird_call(kind):
    if kind == 0:  # a falling whistle, twice
        out = np.zeros(int(0.7 * SR))
        place(out, chirp(3400, 2300, 0.22, 0.3), 0)
        place(out, chirp(3300, 2250, 0.24, 0.25), 0.32)
        return out
    if kind == 1:  # a trill
        out = np.zeros(int(0.7 * SR))
        for k in range(rng.integers(5, 9)):
            place(out, chirp(2700, 3700, 0.045, 0.22, 1.2), k * 0.062)
        return out
    out = np.zeros(int(0.5 * SR))  # tee-too
    place(out, chirp(4300, 4150, 0.11, 0.25), 0)
    place(out, chirp(3150, 3000, 0.17, 0.25), 0.16)
    return out


def amb_field():
    """A meadow by day: soft moving wind in the grass, birds here and there."""
    n = int(LOOP * SR)
    out = np.zeros(n)
    for lo, hi, rate, level in ((110, 420, 0.3, 0.6), (280, 950, 0.45, 0.3), (1000, 2600, 0.6, 0.05)):
        out += band(n, lo, hi) / 0.3 * (0.25 + 0.75 * smooth_loop(n, rate)) * level
    out = normalize(lowpass(out, 1600), 0.35)  # a soft wind, not a hiss
    birds = np.zeros(n + int(2 * SR))
    at = 0.6
    while at < LOOP:
        call = bird_call(int(rng.integers(0, 3)))
        place(birds, lowpass(call, 7000) * rng.uniform(0.5, 1.0), at)
        at += rng.uniform(1.6, 3.8)
    birds = loop_fold(reverb(birds, 0.9, 0.22, 6000), LOOP)
    return normalize(out + birds * 0.55, 0.8)


def amb_winter():
    """A winter wind: low and gusting, with a thin howl that comes and goes."""
    n = int(LOOP * SR)
    gust = 0.15 + 0.85 * smooth_loop(n, 0.25) ** 1.5
    out = band(n, 90, 380) / 0.3 * gust * 0.7
    out += band(n, 300, 1400) / 0.3 * (0.2 + 0.8 * smooth_loop(n, 0.35)) * gust * 0.3
    for c, rate, level in ((430, 0.2, 0.22), (580, 0.3, 0.16), (760, 0.25, 0.1)):
        howl = band(n, c * 0.93, c * 1.07) / 0.05
        out += howl * smooth_loop(n, rate) ** 2 * gust * level
    return normalize(out, 0.8)


def amb_water():
    """Running water: a babble, bubbles, and a slow lap of small waves."""
    n = int(LOOP * SR)
    babble = band(n, 380, 2600) / 0.3 * (0.2 + smooth_loop(n, 16) ** 2) * 0.35
    lap = band(n, 70, 320) / 0.3 * wave_loop(n, 4) ** 2 * 0.35
    bubbles = np.zeros(n + SR)
    for _ in range(int(LOOP * 14)):
        m = int(rng.uniform(0.03, 0.07) * SR)
        t = t_of(m)
        f0 = rng.uniform(650, 1700)
        f = f0 * (1 + 1.2 * t / (m / SR))
        b = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t * 60) * rng.uniform(0.04, 0.12)
        place(bubbles, b, rng.uniform(0, LOOP))
    bubbles = loop_fold(bubbles, LOOP)
    return normalize(lowpass(babble + lap, 2800) + bubbles, 0.8)


def shout():
    m = int(rng.uniform(0.25, 0.55) * SR)
    t = t_of(m)
    f0 = rng.uniform(150, 260)
    f = f0 * (1 + 0.25 * np.sin(np.pi * t / (m / SR)))
    voice = np.zeros(m)
    for k in range(1, 12):
        voice += np.sin(2 * np.pi * k * np.cumsum(f) / SR) / k
    vowel = band_of(voice, 550, 1300)
    return vowel * env(m, 0.04, 0.05, 0.8, 0.12) * 0.5


def band_of(x, lo, hi):
    return lowpass(highpass(x, lo), hi)


def amb_battle():
    """A battle a little way off: a rumble, a crowd, blades and shouts, softened by distance."""
    n = int(LOOP * SR)
    rumble = lowpass(noise(n), 160) / 0.1 * (0.4 + 0.6 * smooth_loop(n, 0.5)) * 0.3
    crowd = band(n, 250, 1400) / 0.3 * (0.3 + 0.7 * smooth_loop(n, 5)) * 0.3
    hits = np.zeros(n + 2 * SR)
    for _ in range(int(LOOP * 5)):
        place(hits, metal(rng.uniform(1300, 2500), 0.3, rng.uniform(0.08, 0.25), 9), rng.uniform(0, LOOP))
    for _ in range(int(LOOP * 1.2)):
        place(hits, shout() * rng.uniform(0.4, 1.0), rng.uniform(0, LOOP))
    for _ in range(int(LOOP * 0.8)):
        place(hits, thud(rng.uniform(60, 90), 0.3, rng.uniform(0.2, 0.5), 500), rng.uniform(0, LOOP))
    hits = loop_fold(reverb(lowpass(hits, 3500), 1.4, 0.45, 3000), LOOP)
    return normalize(lowpass(rumble + crowd, 3000) + hits * 0.8, 0.8)


def fx_tree_fall():
    out = np.zeros(int(1.9 * SR))
    m = int(0.75 * SR)
    t = t_of(m)
    f = 62 + 14 * smooth_loop(m, 20)
    creak = np.zeros(m)
    for k in range(1, 16):
        creak += np.sin(2 * np.pi * k * np.cumsum(f) / SR) / k
    creak = band_of(creak, 250, 1500) * np.linspace(0.2, 1, m) * 0.5
    place(out, creak, 0)
    w = int(0.5 * SR)
    place(out, sweep_noise(w, 4200, 1300, 0.45) * np.hanning(w) * 0.4, 0.45)
    place(out, thud(52, 0.7, 1.0, 700), 0.85)
    for k in range(6):
        c = int(0.02 * SR)
        place(out, highpass(noise(c), 1500) * np.exp(-t_of(c) * 200) * rng.uniform(0.2, 0.5), 0.86 + k * rng.uniform(0.03, 0.07))
    r = int(0.8 * SR)
    place(out, highpass(noise(r), 2500) * np.exp(-t_of(r) * 5) * 0.18, 0.9)
    return out


def fx_worker_ready():
    out = np.zeros(int(0.5 * SR))
    for k, f in enumerate((880, 1320)):
        m = int(0.12 * SR)
        t = t_of(m)
        knock = (np.sin(2 * np.pi * f * t) + 0.4 * np.sin(2 * np.pi * f * 2.6 * t)) * np.exp(-t * 45)
        place(out, knock * 0.5, k * 0.09)
    place(out, pluck(midi(note("D6")), 0.35, 0.993, 0.6) * 0.35, 0.18)
    return out


def fx_camp_back():
    out = np.zeros(int(1.8 * SR))
    for k, (name, dur) in enumerate((("D3", 0.45), ("D3", 0.9))):
        m = int(dur * SR)
        t = t_of(m)
        f = midi(note(name)) * (1 + 0.012 * np.sin(2 * np.pi * 5.5 * t))
        horn = np.zeros(m)
        for h in range(1, 14):
            horn += np.sin(2 * np.pi * h * np.cumsum(f) / SR) / h
        horn = lowpass(horn, 900) * env(m, 0.08, 0.1, 0.8, 0.15) * 0.5
        place(out, horn, k * 0.55)
    place(out, taiko(0.5, 55), 0.55)
    return out


def fx_capture_step(name):
    def make():
        out = np.zeros(int(0.8 * SR))
        place(out, bell(midi(note(name)), 0.7, 0.35), 0)
        place(out, bell(midi(note(name)) * 2, 0.5, 0.1), 0.02)
        return out
    return make


def fx_firework():
    out = np.zeros(int(2.2 * SR))
    m = int(0.8 * SR)
    t = t_of(m)
    f = 700 + 1900 * (t / 0.8) ** 1.4
    whistle = np.sin(2 * np.pi * np.cumsum(f) / SR) * env(m, 0.05, 0.1, 0.7, 0.1) * 0.18
    whistle += highpass(noise(m), 3000) * np.linspace(0.05, 0.12, m)
    place(out, whistle, 0)
    b = int(0.6 * SR)
    tb = t_of(b)
    burst = lowpass(noise(b), 2500) * np.exp(-tb * 18) + np.sin(2 * np.pi * 60 * tb) * np.exp(-tb * 9) * 0.8
    place(out, burst * 0.9, 0.8)
    for _ in range(40):
        c = int(0.012 * SR)
        place(out, highpass(noise(c), 2500) * np.exp(-t_of(c) * 300) * rng.uniform(0.1, 0.35), 0.9 + rng.uniform(0, 1.1) ** 1.5)
    return out


AMBIENCE_LOOPS = [("ambField", amb_field), ("ambWinter", amb_winter), ("ambWater", amb_water), ("ambBattle", amb_battle)]
AMBIENCE_FX = [
    ("treeFall", fx_tree_fall),
    ("workerReady", fx_worker_ready),
    ("campBack", fx_camp_back),
    ("captureStep1", fx_capture_step("E5")),
    ("captureStep2", fx_capture_step("G#5")),
    ("captureStep3", fx_capture_step("B5")),
    ("firework", fx_firework),
]


def ambience_sheet():
    """Every region starts on a whole hundredth of a second (441 samples), so the times written
    to AudioConfig are exact: a loop region that is off by a few samples clicks as it loops."""
    parts, regions, total = [], [], 0
    step = SR // 100

    def add(name, x):
        nonlocal total
        regions.append((name, round(total / SR, 2), round((total + len(x)) / SR, 2)))
        parts.append(x)
        total += len(x)
        pad = int(0.35 * SR)
        pad += (-(total + pad)) % step
        parts.append(np.zeros(pad))
        total += pad

    for name, maker in AMBIENCE_LOOPS:
        add(name, maker())  # exactly LOOP seconds, seamless: no fade at its ends
    for name, maker in AMBIENCE_FX:
        x = maker()
        k = min(len(x), int(0.006 * SR))
        x[len(x) - k:] *= np.linspace(1, 0, k)
        x = normalize(reverb(x, 0.8, 0.12), 0.85)
        k = min(len(x), int(0.02 * SR))
        x[len(x) - k:] *= np.linspace(1, 0, k)
        add(name, x)
    return np.concatenate(parts), regions


SHEET = [  # name, maker; each gets a slot (its region is written to the manifest)
    ("capture", fx_horn),
    ("alarm", fx_alarm),
    ("built", fx_built),
    ("coins", fx_coins),
    ("razed", fx_razed),
    ("lastMinute", fx_gong),
    ("tick", fx_tick),
    ("deliver", fx_deliver),
    ("victory", fx_victory),
    ("defeat", fx_defeat),
    # stage 8z
    ("clash1", fx_clash(1700)),
    ("clash2", fx_clash(2050)),
    ("clash3", fx_clash(1450)),
    ("arrow", fx_arrow),
    ("arrowHit", fx_arrow_hit),
    ("shot", fx_shot),
    ("charge", fx_charge),
    ("heavy", fx_heavy),
    ("death", fx_death),
    ("hitWood", fx_hit_wood),
    ("hammer", fx_hammer),
    ("chop", fx_chop),
    ("pick", fx_pick),
    ("select", fx_select),
    ("move", fx_move),
    ("attack", fx_attack),
    ("place", fx_place),
    ("train", fx_train),
    ("research", fx_research),
    ("upgrade", fx_upgrade),
    ("rankUp", fx_rank_up),
    ("campCleared", fx_camp_cleared),
    ("payout", fx_payout),
    ("cargo", fx_cargo),
    ("warning", fx_warning),
    ("centerOpen", fx_center_open),
    ("mineEmpty", fx_mine_empty),
    ("lost", fx_lost),
    ("heroDeath", fx_hero_death),
    ("heroRise", fx_hero_rise),
    ("open", fx_open),
    ("close", fx_close),
    ("click", fx_click),
    ("error", fx_error),
    ("notify", fx_notify),
    ("pop", fx_pop),
    ("signal", fx_signal),
]


def sfx_sheet():
    parts = []
    regions = []
    at = 0.0
    gap = 0.35
    for name, maker in SHEET:
        x = maker()
        k = min(len(x), int(0.006 * SR))  # its own end fades before the room's tail is added
        x[len(x) - k:] *= np.linspace(1, 0, k)
        short = len(x) < 0.6 * SR  # battle and interface blips: a dry, short tail
        x = normalize(reverb(x, 0.3 if short else 0.8, 0.06 if short else 0.12), 0.85)
        # fade the very end so a region never clicks when it stops
        k = min(len(x), int(0.02 * SR))
        x[len(x) - k:] *= np.linspace(1, 0, k)
        regions.append((name, round(at, 3), round(at + len(x) / SR, 3)))
        parts.append(x)
        parts.append(np.zeros(int(gap * SR)))
        at += len(x) / SR + gap
    return np.concatenate(parts), regions


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    out = args[0] if args else "."
    os.makedirs(out, exist_ok=True)
    if "--ambience" in sys.argv:  # stage 9b: the ambience sheet alone
        sheet, regions = ambience_sheet()
        write_wav(os.path.join(out, "ambience.wav"), sheet)
        print("ambience", round(len(sheet) / SR, 2), "s")
        for name, a, b in regions:
            print("  ", name, a, b)
        return
    music = [] if "--sheet-only" in sys.argv else [
        ("music_menu", music_menu), ("music_battle", music_battle), ("music_tension", music_tension)]
    for name, maker in music:
        x = maker()
        write_wav(os.path.join(out, name + ".wav"), x)
        print(name, round(len(x) / SR, 2), "s")
    sheet, regions = sfx_sheet()
    write_wav(os.path.join(out, "sfx_sheet.wav"), sheet)
    print("sfx_sheet", round(len(sheet) / SR, 2), "s")
    for name, a, b in regions:
        print("  ", name, a, b)


if __name__ == "__main__":
    main()
