#!/usr/bin/env python3
"""Original music and sound effects of GENERALS CONQUEST (stage 8a), made from scratch with numpy.

Nothing is sampled: every instrument is synthesized here (plucked strings by Karplus-Strong,
brass and strings by additive saw waves, drums from pitched sines and noise, bells from
inharmonic partials), so the audio belongs to the game.

    python3 scripts/audio/synth.py OUT_DIR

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
    track[i:j] += sound[: j - i] * gain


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
]


def sfx_sheet():
    parts = []
    regions = []
    at = 0.0
    gap = 0.35
    for name, maker in SHEET:
        x = maker()
        x = normalize(reverb(x, 0.8, 0.12), 0.85)
        regions.append((name, round(at, 3), round(at + len(x) / SR, 3)))
        parts.append(x)
        parts.append(np.zeros(int(gap * SR)))
        at += len(x) / SR + gap
    return np.concatenate(parts), regions


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(out, exist_ok=True)
    for name, maker in (("music_menu", music_menu), ("music_battle", music_battle), ("music_tension", music_tension)):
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
