"""Synthesizes the reveal soundtrack, timed to the same beats as RevealClock in the app.

Every sound is generated here. No samples are used. The app ships the results as .m4a files in App/Sounds.

    pip install numpy
    python tools/make_sound.py <outdir>
"""
import os
import sys
import wave

import numpy as np

SR = 44100
DUR = 8.6
N = int(SR * DUR)
T = np.arange(N) / SR

# Same beats as RevealClock
SCAN_START = 1.3
SCAN_END = 2.7
SKIN_END = 3.75
LIGHTS_ON = 3.8
REV_START = 4.05
LAUNCH = 6.0
TITLE = 6.75
STATS = 7.0


def rng(seed):
    return np.random.default_rng(seed)


def env(t, a, b):
    """Smooth 0..1 between a and b."""
    x = np.clip((t - a) / max(b - a, 1e-6), 0, 1)
    return x * x * (3 - 2 * x)


def lowpass(x, cutoff):
    """One-pole low-pass, twice. cutoff may be a number or an array (Hz)."""
    cutoff = np.broadcast_to(np.asarray(cutoff, dtype=float), x.shape)
    a = 1 - np.exp(-2 * np.pi * cutoff / SR)
    y = np.zeros_like(x)
    s1 = 0.0
    s2 = 0.0
    for i in range(len(x)):
        s1 += a[i] * (x[i] - s1)
        s2 += a[i] * (s1 - s2)
        y[i] = s2
    return y


def highpass(x, cutoff):
    return x - lowpass(x, cutoff)


def bandpass(x, center, q=2.0):
    """State-variable band-pass."""
    center = np.broadcast_to(np.asarray(center, dtype=float), x.shape)
    f = 2 * np.sin(np.pi * np.minimum(center, SR / 6) / SR)
    d = 1.0 / q
    low = band = 0.0
    y = np.zeros_like(x)
    for i in range(len(x)):
        low += f[i] * band
        high = x[i] - low - d * band
        band += f[i] * high
        y[i] = band
    return y


def rpm_curve(t, redline):
    """Copy of RevealEngine.rpm(at:)."""
    idle = 950.0
    r = np.zeros_like(t)
    on = t >= LIGHTS_ON
    r[on] = idle
    crank = (t >= LIGHTS_ON) & (t < REV_START)
    d = (t[crank] - LIGHTS_ON) / (REV_START - LIGHTS_ON)
    r[crank] = idle * 1.6 * np.sin(np.minimum(d, 1) * np.pi / 2)

    def pulse(t0, peak, rise, fall):
        m = (t >= t0) & (t < t0 + rise)
        r[m] = idle + (peak - idle) * (t[m] - t0) / rise
        m = (t >= t0 + rise) & (t < t0 + rise + fall)
        dd = (t[m] - t0 - rise) / fall
        r[m] = peak + (idle - peak) * (1 - (1 - dd) ** 2)

    pulse(4.15, redline * 0.55, 0.16, 0.40)
    pulse(4.78, redline * 0.72, 0.18, 0.34)
    m = (t >= 5.32) & (t < LAUNCH)
    d = (t[m] - 5.32) / 0.5
    v = idle + (redline - idle) * np.power(np.minimum(d, 1), 0.7)
    lim = d >= 1
    v[lim] = redline - 180 * (0.5 + 0.5 * np.sin((t[m][lim] - 5.82) * 60))
    r[m] = v
    m = t >= LAUNCH
    d = np.minimum((t[m] - LAUNCH) / 1.3, 1)
    r[m] = redline * (1 - d) + idle * d
    return r


def engine(cyl, redline, burble, seed, brightness=1.0):
    """Firing pulses through exhaust resonances. Follows the same RPM curve as the visuals."""
    g = rng(seed)
    rpm = rpm_curve(T, redline)
    fire = rpm / 60.0 * cyl / 2.0  # firing frequency in Hz
    # Slightly unsteady, so it doesn't sound like a test tone.
    wobble = 1 + 0.004 * np.sin(2 * np.pi * 7.3 * T) + 0.002 * lowpass(g.normal(size=N), 30) * 40
    phase = 2 * np.pi * np.cumsum(fire * wobble) / SR

    # Each power stroke is a sharp pressure pulse: use a stack of harmonics with falling weights.
    wave_ = np.zeros(N)
    for k in range(1, 12):
        wave_ += np.sin(k * phase + k * k * 0.3) / (k ** 0.9)
    # Cross-plane burble: half-order and 1.5-order components.
    wave_ += burble * (1.1 * np.sin(0.5 * phase) + 0.55 * np.sin(1.5 * phase + 0.6) + 0.3 * np.sin(2.5 * phase))
    # Pulse-synced exhaust turbulence.
    noise = g.normal(size=N)
    gate = np.clip(0.6 + 0.6 * np.sin(phase), 0, 1) ** 2
    wave_ += 0.38 * noise * gate

    load = np.clip(rpm / redline, 0, 1)
    throttle = np.gradient(rpm) * SR  # rpm per second
    on_power = np.clip(throttle / 4000, -1, 1)
    # Harder on the gas, the more it saturates; lifting off thins it out.
    drive = 1.6 + 2.6 * np.clip(0.3 + on_power, 0, 1) + 1.4 * load
    x = np.tanh(wave_ * drive * 0.28)

    # Exhaust body plus two resonances that move a little with rpm.
    cut = (500 + 3200 * load ** 1.2) * brightness
    body = lowpass(x, cut)
    r1 = bandpass(x, 110 + 90 * load, q=2.2)
    r2 = bandpass(x, 330 + 420 * load, q=2.5)
    out = 0.7 * body + 0.8 * r1 + 0.45 * r2
    out = highpass(out, 35)

    level = np.where(rpm > 1, 0.42 + 0.58 * load ** 0.8, 0)
    # On overrun the note drops away quickly.
    level *= 1 - 0.45 * np.clip(-on_power, 0, 1)
    # Fade as the car leaves after launch.
    level *= 1 - 0.75 * env(T, LAUNCH + 0.15, LAUNCH + 1.35)
    level *= 1 - env(T, 7.7, 8.5)
    return out * level * env(T, LIGHTS_ON + 0.02, LIGHTS_ON + 0.2)


def crackle(seed, level=1.0):
    """Overrun pops after each blip and off the limiter."""
    g = rng(seed)
    out = np.zeros(N)
    windows = [(4.34, 4.5, 7), (4.98, 5.14, 9), (LAUNCH - 0.02, LAUNCH + 0.25, 8)]
    for a, b, n in windows:
        for t0 in g.uniform(a, b, n):
            i = int(t0 * SR)
            L = int(SR * g.uniform(0.008, 0.03))
            burst = g.normal(size=L) * np.exp(-np.arange(L) / (L * 0.25)) * g.uniform(0.5, 1.0)
            out[i:i + L] += burst[: max(0, N - i)]
    return lowpass(highpass(out, 300), 5000) * level


def bov(seed):
    """Blow-off valve and wastegate flutter when the throttle closes on boost."""
    g = rng(seed)
    out = np.zeros(N)
    for t0, dur, lvl in [(4.31, 0.32, 0.55), (4.96, 0.38, 0.8)]:
        i = int(t0 * SR)
        L = int(dur * SR)
        t = np.arange(L) / SR
        n = g.normal(size=L)
        shape = np.exp(-t / (dur * 0.35)) * np.minimum(t / 0.012, 1)
        flutter = 0.65 + 0.35 * np.sin(2 * np.pi * (44 - 60 * t) * t)
        out[i:i + L] += n * shape * flutter * lvl
    return bandpass(out, 2600, q=0.9) * 0.9


def turbo_whine(redline):
    rpm = rpm_curve(T, redline)
    boost = lowpass(np.clip(rpm / redline, 0, 1) ** 2, 3)
    f = 1800 + 6200 * boost
    ph = 2 * np.pi * np.cumsum(f) / SR
    return np.sin(ph) * boost * 0.03 * (1 - env(T, LAUNCH + 0.2, LAUNCH + 1.2))


def ev_motor(redline):
    """Inverter whine: clean rising tones instead of combustion."""
    rpm = rpm_curve(T, 16000)
    load = np.clip(rpm / 16000, 0, 1)
    out = np.zeros(N)
    for k, a in [(1, 1.0), (2, 0.55), (3.02, 0.3), (4.5, 0.16), (7, 0.08)]:
        f = 60 + 900 * load * k
        out += a * np.sin(2 * np.pi * np.cumsum(f) / SR)
    g = rng(44)
    hiss = bandpass(g.normal(size=N), 3200 + 2500 * load, q=1.2) * 0.2
    lvl = (0.12 + 0.8 * load ** 1.1) * env(T, LIGHTS_ON + 0.02, LIGHTS_ON + 0.3)
    lvl *= 1 - 0.8 * env(T, LAUNCH + 0.2, LAUNCH + 1.4)
    lvl *= 1 - env(T, 7.7, 8.5)
    return (out * 0.26 + hiss) * lvl


def tone_thump(t0, f0=48.0, f1=30.0, dur=0.8, level=1.0):
    out = np.zeros(N)
    i = int(t0 * SR)
    L = min(int(dur * SR), N - i)
    t = np.arange(L) / SR
    f = f1 + (f0 - f1) * np.exp(-t * 18)
    ph = 2 * np.pi * np.cumsum(f) / SR
    out[i:i + L] = np.sin(ph) * np.exp(-t * 6.5 / dur) * level
    return out


def click(t0, level=0.5, cutoff=3500, seed=1):
    g = rng(seed)
    out = np.zeros(N)
    i = int(t0 * SR)
    L = int(0.012 * SR)
    out[i:i + L] = g.normal(size=L) * np.exp(-np.arange(L) / (L * 0.2)) * level
    return lowpass(out, cutoff)


def whoosh(a, b, f0, f1, seed, level=1.0, q=1.1):
    g = rng(seed)
    n = g.normal(size=N)
    x = (T - a) / (b - a)
    x = np.clip(x, 0, 1)
    f = f0 + (f1 - f0) * x
    amp = np.sin(np.pi * x) ** 1.4
    amp[(T < a) | (T > b)] = 0
    return bandpass(n, f, q=q) * amp * level


def scan_layer():
    """A fine digital texture while the car is read, then the sweep across it."""
    g = rng(9)
    out = np.zeros(N)
    # Data ticks, getting denser.
    t = 0.05
    while t < SCAN_END:
        rate = 0.11 - 0.07 * min(t / SCAN_END, 1)
        out += click(t, level=0.10 + 0.08 * g.random(), cutoff=7000, seed=int(t * 1000) % 90 + 2)
        t += rate * g.uniform(0.7, 1.3)
    out = highpass(out, 1500)
    # A pure rising tone under the sweep.
    x = np.clip((T - SCAN_START) / (SCAN_END - SCAN_START), 0, 1)
    f = 180 + 560 * x ** 1.4
    tone = np.sin(2 * np.pi * np.cumsum(f) / SR) + 0.35 * np.sin(2 * np.pi * np.cumsum(f * 2.01) / SR)
    tone *= env(T, SCAN_START, SCAN_START + 0.3) * (1 - env(T, SCAN_END - 0.05, SCAN_END + 0.3)) * 0.06
    # Low air rising under the swarm.
    air = lowpass(g.normal(size=N), 300 + 900 * env(T, 0, SKIN_END)) * 0.22
    air *= env(T, 0, 1.0) * (1 - env(T, SKIN_END - 0.1, LIGHTS_ON))
    sweep = whoosh(SCAN_END - 0.1, SKIN_END + 0.1, 500, 3800, 12, level=0.16)
    return out + tone + air + sweep


def impact(t0, level=1.0, seed=3):
    """A big hit: sub, body and a metallic ring with a long tail."""
    g = rng(seed)
    out = tone_thump(t0, f0=70, f1=34, dur=1.1, level=0.95 * level)
    i = int(t0 * SR)
    L = min(int(1.4 * SR), N - i)
    t = np.arange(L) / SR
    n = g.normal(size=L)
    ring = np.zeros(L)
    for f, d in [(233, 4.5), (311, 5.5), (497, 7), (823, 9), (1367, 12)]:
        ring += np.sin(2 * np.pi * f * t + g.random() * 6) * np.exp(-t * d)
    body = lowpass(np.pad(n * np.exp(-t * 22), (0, N - L))[:N], 3000)[:L]
    y = np.zeros(N)
    y[i:i + L] = (ring * 0.1 + body * 0.5) * level
    return out + y


def simple_reverb(x, mix=0.14):
    """A few feedback delays. Just enough to put the sound in a room."""
    out = x.copy()
    for ms, gain in [(29, 0.42), (37, 0.38), (53, 0.33), (71, 0.28), (97, 0.22), (131, 0.16)]:
        d = int(SR * ms / 1000)
        y = np.zeros_like(x)
        y[d:] = x[:-d]
        for _ in range(3):
            z = np.zeros_like(y)
            z[d:] = y[:-d] * gain
            y = y + z
        out += y * gain * mix
    return out


def build(kind):
    print('building', kind)
    mix = scan_layer()

    # Lights on: relay click and a solid thump.
    mix += click(LIGHTS_ON, level=0.7, cutoff=5000, seed=5) + tone_thump(LIGHTS_ON, f0=64, f1=38, dur=0.7, level=0.75)

    if kind == 'ev':
        mix += ev_motor(16000) * 0.8
        # Contactor clunk on power up.
        mix += click(LIGHTS_ON + 0.2, level=0.5, cutoff=2500, seed=7) + tone_thump(LIGHTS_ON + 0.2, 52, 36, 0.3, 0.3)
    else:
        if kind == 'v8':
            eng = engine(8, 7000, burble=1.0, seed=21, brightness=0.85)
            pops = crackle(22, 0.7)
            extra = np.zeros(N)
        elif kind == 'turbo':
            eng = engine(6, 7000, burble=0.25, seed=31, brightness=1.0)
            pops = crackle(32, 0.55)
            extra = bov(33) * 0.5 + turbo_whine(7000)
        else:  # small naturally aspirated
            eng = engine(4, 8000, burble=0.15, seed=41, brightness=1.15)
            pops = crackle(42, 0.3)
            extra = np.zeros(N)
        # Starter catch just after the lights.
        g = rng(55)
        starter = np.zeros(N)
        a, b = int(LIGHTS_ON * SR), int(REV_START * SR)
        tt = np.arange(b - a) / SR
        starter[a:b] = np.sin(2 * np.pi * 34 * tt) * (0.6 + 0.4 * np.sign(np.sin(2 * np.pi * 11 * tt))) * 0.12
        mix += eng * 0.8 + pops * 0.5 + extra + starter

    # Launch: air tearing past and a low hit.
    mix += whoosh(LAUNCH - 0.08, LAUNCH + 1.2, 3500, 500, 14, level=0.42, q=0.8)
    mix += tone_thump(LAUNCH, f0=80, f1=32, dur=0.9, level=0.9)
    mix += click(LAUNCH, level=0.6, cutoff=2500, seed=8)

    # Title slam and the numbers landing.
    mix += impact(TITLE, level=0.8)
    for i, t0 in enumerate([STATS + 0.3, STATS + 0.6, STATS + 0.9]):
        mix += click(t0, level=0.32, cutoff=4500, seed=60 + i) + tone_thump(t0, 120, 90, 0.08, 0.12)

    mix = simple_reverb(mix)
    mix = highpass(mix, 28)
    # Glue and ceiling.
    peak = np.max(np.abs(mix))
    mix = mix / peak * 1.6
    mix = np.tanh(mix) / np.tanh(1.6)
    fade = 1 - env(T, DUR - 0.5, DUR)
    return mix * fade * 0.92


def save_wav(path, x):
    pcm = np.int16(np.clip(x, -1, 1) * 32767)
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


if __name__ == '__main__':
    outdir = sys.argv[1]
    os.makedirs(outdir, exist_ok=True)
    for kind, name in [('v8', 'reveal_v8'), ('turbo', 'reveal_turbo'), ('na', 'reveal_na'), ('ev', 'reveal_ev')]:
        x = build(kind)
        save_wav(os.path.join(outdir, name + '.wav'), x)
        # Rough level report per beat, so silent or blown-out sections show up.
        for a, b, label in [(0, 1.3, 'swarm'), (1.3, 3.75, 'scan'), (3.8, 4.1, 'lights'), (4.15, 5.3, 'blips'), (5.32, 6.0, 'pull'), (6.0, 6.7, 'launch'), (6.75, 7.5, 'title'), (7.8, 8.6, 'tail')]:
            seg = x[int(a * SR):int(b * SR)]
            rms = np.sqrt(np.mean(seg ** 2))
            print('  %-7s rms %.3f peak %.3f' % (label, rms, np.max(np.abs(seg))))
    print('done')
