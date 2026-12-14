"""Sons de démarrage originaux de Rétrova (synthèse pure, aucun échantillon tiers).
Usage : python3 -I scripts/make_startup_sounds.py  → assets/sounds/*.wav
Chaque son est calé sur l'animation : les pixels s'allument (0-0,9 s), le R se forme vers 1,25 s, étincelles ensuite."""
import numpy as np, wave, os
sr = 44100
HIT = 1.25
def mk(dur):
    n = int(sr * dur); return n, np.arange(n) / sr
def env(n, t0, a, d):
    e = np.zeros(n); i0 = int(t0 * sr); L = int((a + d * 6) * sr)
    idx = np.arange(min(L, n - i0)); tt = idx / sr
    e[i0:i0 + len(idx)] = np.minimum(tt / a, 1) * np.exp(-tt / d); return e
def save(name, out, t, dur):
    out = out * np.minimum(1, (dur - t) / 0.3)
    out = np.tanh(out * 1.3); out /= np.abs(out).max(); out *= 0.8
    pcm = (out.T * 32767).astype('<i2')
    w = wave.open(os.path.join("assets/sounds", name + ".wav"), "wb")
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(sr); w.writeframes(pcm.tobytes()); w.close()
def adder(out):
    def add(sig, pan=0.5, g=1.0): out[0] += sig * g * (1 - pan); out[1] += sig * g * pan
    return add
def echo(out, delay, gain):
    dl = int(delay * sr); e = np.zeros_like(out); e[:, dl:] = out[:, :-dl] * gain; return out + e
def square(f, t): return np.sign(np.sin(2 * np.pi * f * t))

def retrova():
    dur = 2.6; n, t = mk(dur); out = np.zeros((2, n)); add = adder(out); rng = np.random.default_rng(7)
    for k in range(14):
        t0 = 0.05 + k * 0.06 + rng.random() * 0.03; f = rng.choice([880, 1174, 1318, 1760, 2093, 2349])
        add(np.sin(2 * np.pi * f * t) * env(n, t0, 0.002, 0.03) * 0.10, pan=rng.random())
    m = (t > 0.3) & (t < HIT); x = (t - 0.3) / 0.95
    f = np.where(m, 110 * np.power(8, x), 0); ph = 2 * np.pi * np.cumsum(f) / sr
    sweep = np.where(m, (np.sin(ph) + 0.5 * np.sin(2 * ph)) * np.sin(np.pi * np.clip(x, 0, 1)) ** 1.5, 0)
    noise = np.convolve(np.where(m, rng.standard_normal(n), 0), np.ones(40) / 40, 'same') * x
    add(sweep * 0.12 + noise * 0.35)
    sub = np.sin(2 * np.pi * (55 + 25 * np.exp(-(t - HIT).clip(0) * 8)) * t) * env(n, HIT, 0.004, 0.55); add(sub * 0.55)
    for f, pn in [(220, .5), (329.63, .35), (440, .65), (659.25, .4), (880, .6)]:
        add((np.sin(2 * np.pi * f * t) + 0.3 * np.sin(4 * np.pi * f * t)) * env(n, HIT, 0.006, 0.75) * 0.13, pan=pn)
    for i, f in enumerate([1318.5, 1760, 2637]):
        add(np.sin(2 * np.pi * f * t) * env(n, 1.62 + i * 0.07, 0.002, 0.18) * 0.09, pan=0.3 + 0.2 * i)
    save("startup", echo(out, 0.19, 0.28), t, dur)

def arcade():
    """Puces 8 bits : arpège montant en carré, coup de « pièce », jingle final"""
    dur = 2.4; n, t = mk(dur); out = np.zeros((2, n)); add = adder(out)
    notes = [262, 330, 392, 523, 659, 784, 1047]
    for i, f in enumerate(notes):
        add(square(f, t) * env(n, 0.12 + i * 0.1, 0.003, 0.06) * 0.14, pan=0.35 + 0.05 * (i % 3))
    for f, g in [(131, .3), (262, .16), (392, .13), (523, .13), (784, .11)]:
        add(square(f, t) * env(n, HIT, 0.003, 0.5) * g, pan=0.5)
    add(np.sin(2 * np.pi * 65 * t) * env(n, HIT, 0.003, 0.45) * 0.5)
    for i, f in enumerate([1047, 1319, 1568, 2093]):
        add(square(f, t) * env(n, 1.6 + i * 0.07, 0.002, 0.07) * 0.09, pan=0.5)
    save("arcade", echo(out, 0.12, 0.2), t, dur)

def cinema():
    """Souffle grave qui enfle, impact large, queue longue (type générique de film)"""
    dur = 2.8; n, t = mk(dur); out = np.zeros((2, n)); add = adder(out); rng = np.random.default_rng(11)
    m = (t > 0.0) & (t < HIT); x = np.clip(t / HIT, 0, 1)
    pad = sum(np.sin(2 * np.pi * f * t + i) for i, f in enumerate([55, 82.4, 110, 164.8])) * x ** 2.2
    add(np.where(m, pad, 0) * 0.12)
    noise = np.convolve(rng.standard_normal(n), np.ones(80) / 80, 'same') * np.where(m, x ** 3, 0); add(noise * 0.5)
    add(np.sin(2 * np.pi * (40 + 40 * np.exp(-(t - HIT).clip(0) * 6)) * t) * env(n, HIT, 0.003, 0.9) * 0.7)
    for f, pn in [(110, .5), (164.8, .4), (220, .6), (329.6, .35), (493.9, .65), (659.3, .5)]:
        add((np.sin(2 * np.pi * f * t) + 0.4 * np.sin(4 * np.pi * f * t)) * env(n, HIT, 0.02, 1.0) * 0.1, pan=pn)
    add(np.convolve(rng.standard_normal(n), np.ones(6) / 6, 'same') * env(n, HIT, 0.002, 0.25) * 0.25)
    save("cinema", echo(echo(out, 0.23, 0.3), 0.41, 0.18), t, dur)

def cristal():
    """Cloches douces et scintillantes, sans impact : ambiance calme"""
    dur = 2.7; n, t = mk(dur); out = np.zeros((2, n)); add = adder(out)
    def bell(f, t0, g, pan):
        s = (np.sin(2 * np.pi * f * t) + 0.5 * np.sin(2 * np.pi * f * 2.76 * t) + 0.25 * np.sin(2 * np.pi * f * 5.4 * t))
        add(s * env(n, t0, 0.003, 0.5) * g, pan=pan)
    for i, f in enumerate([1046.5, 1318.5, 1568, 1976, 2093, 2637]):
        bell(f, 0.1 + i * 0.13, 0.05, 0.2 + 0.12 * i)
    for f, pn in [(523.25, .45), (659.25, .55), (783.99, .4), (1046.5, .6)]:
        bell(f, HIT, 0.09, pn)
    bell(130.8, HIT, 0.25, 0.5)
    for i, f in enumerate([2093, 2637, 3136]):
        bell(f, 1.7 + i * 0.1, 0.035, 0.7 - 0.2 * i)
    save("cristal", echo(echo(out, 0.17, 0.35), 0.33, 0.2), t, dur)

os.makedirs("assets/sounds", exist_ok=True)
retrova(); arcade(); cinema(); cristal()
