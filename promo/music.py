"""Soundtrack for promo.html. Same grid: 100 BPM, beat = 0.6 s, bars start at 0.6 + 2.4k.
Writes promo/out/music.wav. Needs numpy."""
import numpy as np, wave, os
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out'); os.makedirs(OUT, exist_ok=True)
SR = 44100; DUR = 59.4; N = int(SR * DUR); rng = np.random.default_rng(7)
BEAT = .6; BAR = 2.4; bar = lambda k: .6 + k * BAR
# bar 9 is an extra bar of groove A, so later bars step the progression back one to keep the lead on Am
ci = lambda k: k % 4 if k <= 9 else (k - 1) % 4
out = np.zeros((N, 2))
mtof = lambda m: 440 * 2 ** ((m - 69) / 12)

def add(sig, t0, pan=0., gain=1.):
    i = int(t0 * SR)
    if i >= N or i < 0: return
    sig = sig[:N - i] * gain
    out[i:i + len(sig), 0] += sig * (1 - pan) * .5; out[i:i + len(sig), 1] += sig * (1 + pan) * .5
def T(sec): return np.arange(int(sec * SR)) / SR
def keys(m, dur, vel=.5):
    t = T(dur + 1.5); f = mtof(m) * (1 + rng.normal(0, .0015))
    s = np.sin(2*np.pi*f*t) + .35*np.sin(2*np.pi*2*f*t)*np.exp(-t*3) + .1*np.sin(2*np.pi*3*f*t)*np.exp(-t*6)
    return s * np.minimum(1, t/.02) * np.exp(-t/1.6) * np.clip((dur + .4 - t)/.4, 0, 1) * vel * (1 + .12*np.sin(2*np.pi*4.5*t))
def kalimba(m, vel=.4, cents=0., wobble=0.):
    t = T(1.6); f = mtof(m) * 2 ** (cents/1200) * (1 + wobble*np.sin(2*np.pi*7*t))
    ph = 2*np.pi*np.cumsum(f)/SR
    s = np.sin(ph)*np.exp(-t*3.2) + .3*np.sin(5.4*ph)*np.exp(-t*18) + .15*np.sin(2*ph)*np.exp(-t*8)
    return s * np.minimum(1, t/.003) * vel
def bassn(m, dur, vel=.6):
    t = T(dur + .3); f = mtof(m)
    return (np.sin(2*np.pi*f*t) + .2*np.sin(4*np.pi*f*t)) * np.minimum(1, t/.01) * np.exp(-t*.9) * np.clip((dur - t)/.08 + 1, 0, 1) * vel
def kick():
    t = T(.35); f = 48 + 90*np.exp(-t*35); return np.sin(2*np.pi*np.cumsum(f)/SR) * np.exp(-t*9) * .9
def lp(x, a):
    y = np.zeros_like(x); acc = 0.
    for i in range(len(x)): acc += a*(x[i] - acc); y[i] = acc
    return y
def hp_noise(sec, a=.25): x = rng.normal(0, 1, int(sec*SR)); return x - lp(x, a)
def shaker(): t = T(.12); return hp_noise(.12) * np.exp(-t*45) * np.minimum(1, t/.01) * .13
def rim(): t = T(.08); return (hp_noise(.08, .5)*.5 + np.sin(2*np.pi*1700*t)) * np.exp(-t*60) * .18
def click(): t = T(.03); return hp_noise(.03, .6) * np.exp(-t*300) * .5
def tick(): t = T(.015); return hp_noise(.015, .7) * np.exp(-t*500) * .25
def riser(sec):
    t = T(sec); x = hp_noise(sec, .15); return x * (t/sec)**2.5 * .22
def slide(f0, f1, sec, vel=.25):
    t = T(sec); f = f0 * (f1/f0) ** (t/sec); return np.sin(2*np.pi*np.cumsum(f)/SR) * np.sin(np.pi*t/sec) * vel

prog = [(45, [57, 60, 64, 69]), (41, [57, 60, 65, 69]), (48, [55, 60, 64, 67]), (43, [55, 59, 62, 67])]
lead = [[0,1,76],[1,.5,74],[1.5,.5,72],[2,1.5,69],[3.5,.5,72],[4,1,77],[5,1,76],[6,.5,74],[6.5,.5,72],[7,1,69],
        [8,1.5,72],[9.5,.5,74],[10,1,76],[11,1,79],[12,1,78],[13,1,74],[14,2,71]]
SH, KK, RIM = shaker(), kick(), rim()

def pad(k, vel):
    root, ch = prog[ci(k)]
    for i, m in enumerate(ch): add(keys(m, BAR*.95, vel), bar(k) + i*.012, pan=(i - 1.5)*.25)
def arp(k, vel=.25):
    ch = prog[ci(k)][1]
    for j, pi in enumerate([0, 2, 3, 2, 1, 3, 2, 3]):
        add(kalimba(ch[pi] + 12, vel*(.75 if j % 2 else 1)), bar(k) + j*BEAT/2 + rng.normal(0, .005), pan=.35*(-1)**j)
def groove(k, full=True):
    root = prog[ci(k)][0]; t0 = bar(k)
    add(bassn(root, BEAT*1.5), t0); add(bassn(root, BEAT*.9, .5), t0 + BEAT*2); add(bassn(root + 12, BEAT*.4, .35), t0 + BEAT*3.5)
    for q in range(4):
        if full and q % 2 == 0: add(KK, t0 + q*BEAT, gain=.6)
        if full and q % 2 == 1: add(RIM, t0 + q*BEAT, pan=-.1)
        add(SH, t0 + q*BEAT + BEAT/2 + .012, pan=.3); add(SH, t0 + q*BEAT + BEAT*.75 + .02, pan=-.3, gain=.5)

# S1 0-5.4: the melody plinks in as it's drawn; the F# is sour
add(keys(57, 5.0, .05), 0); add(keys(64, 5.0, .04), 0)
for k, (s, l, m) in enumerate(lead):
    if k == 14: add(kalimba(78, .42, cents=-38, wobble=.004), .3 + k*.3)
    else: add(kalimba(m, .34), .3 + k*.3)
# S2 5.4-7.8: hold, the sour note once more
add(keys(57, 2.2, .06), 5.4); add(kalimba(78, .25, cents=-38, wobble=.004), 6.6)
# S3 7.8-10.2: menu clicks and a riser into the drop
for c in [7.8 + .85, 7.8 + 2.35]: add(click(), c)
add(riser(1.8), 8.4)
# groove A: bars 4-9 (10.2 -> 24.6)
for k in range(4, 10): pad(k, .17); arp(k); groove(k)
add(slide(mtof(78), mtof(79), .45, .18), 12.1); add(kalimba(79, .42), 12.6)          # drag the F# home
for c in [15 + 1.45, 15 + 2.6]: add(click(), c)                                      # scale quantize popups
for q in range(4): add(tick(), 19.8 + q*2*BEAT)                                       # mode cuts
# breakdown, bar 10 (24.6 -> 27.0): pad only
pad(10, .15)
# learning, bars 10-11 (24.6 -> 29.4): a taste of each track as its region is opened
pad(11, .1); pad(12, .1)
for k in (11, 12):
    for q in range(4): add(SH, bar(k) + q*BEAT + BEAT/2, gain=.8)
for c in [27.6, 28.8, 30.0, 31.8]: add(click(), c - .02)
for s, l, m in [[0,1.5,45],[2,1,45],[3,.5,57]]: add(bassn(m, l*BEAT), 27.6 + s*BEAT*.5, gain=.9)
for m in [57, 60, 65]: add(keys(m, 1.0, .18), 28.8)
for j, m in enumerate([72, 76, 79, 76]): add(kalimba(m, .25), 30.0 + j*BEAT/2)
# groove B with the whole song: bars 13-20 (31.8 -> 51.0); the lead plays once over bars 13-16
for k in range(13, 21): pad(k, .17); arp(k, .18); groove(k)
for s, l, m in lead: add(kalimba(79 if m == 78 else m, .4), bar(13) + s*BEAT, pan=.1)
for q in range(3): add(tick(), 35.4 + q*BEAT*2)                                       # style cuts
# S12 typing + toggle
for i in range(18): add(tick(), 48.7 + i/40, gain=.6)
add(click(), 50.7)
pad(21, .14); groove(21, full=False)
# end card 53.4: final chord rings out
for i, m in enumerate([45, 57, 60, 64, 69]): add(keys(m, 4.5, .2 if m > 50 else .0), 53.4 + i*.02)
add(bassn(45, 3.0, .5), 53.4); add(kalimba(81, .35), 53.4); add(kalimba(76, .25), 54.0); add(kalimba(69, .22), 54.6)

# warmth, vinyl, glue
for c in range(2): out[:, c] = lp(out[:, c], .32)
hiss = rng.normal(0, 1, N)*.0035; out[:, 0] += hiss; out[:, 1] += np.roll(hiss, 300)
for p in rng.integers(0, N, int(DUR*8)):
    L = rng.integers(20, 120); seg = rng.uniform(.01, .05)*rng.choice([-1, 1])*np.exp(-np.arange(L)/8); e = min(N, p + L)
    out[p:e, rng.integers(0, 2)] += seg[:e - p]
out = np.tanh(out*1.4)
t = np.arange(N)/SR; out *= (np.clip((DUR - t)/2.5, 0, 1)*np.clip(t/.05, 0, 1))[:, None]
out /= np.max(np.abs(out))*1.12
w = wave.open(os.path.join(OUT, 'music.wav'), 'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
w.writeframes((out*32767).astype('<i2').tobytes()); w.close(); print('ok')
