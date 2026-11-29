import numpy as np, wave, os
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),'out'); os.makedirs(OUT,exist_ok=True)
SR=44100; DUR=62.0; N=int(SR*DUR); rng=np.random.default_rng(7)
out=np.zeros((N,2))
bpm=90; beat=60/bpm; bar=beat*4
mtof=lambda m:440*2**((m-69)/12)
def add(sig,t0,pan=0.0,gain=1.0):
    i=int(t0*SR); 
    if i>=N: return
    sig=sig[:N-i]*gain
    out[i:i+len(sig),0]+=sig*(1-pan)*.5*2**.5/ (2**.5) ; out[i:i+len(sig),1]+=sig*(1+pan)*.5
def env(n,a,d):
    t=np.arange(n)/SR; return np.minimum(1,t/a)*np.exp(-t/d)
def keys(m,dur,vel=.5):   # warm e-piano
    n=int((dur+1.5)*SR); t=np.arange(n)/SR; f=mtof(m)*(1+rng.normal(0,.0015))
    s=np.sin(2*np.pi*f*t)+.35*np.sin(2*np.pi*2*f*t)*np.exp(-t*3)+.12*np.sin(2*np.pi*3*f*t)*np.exp(-t*6)
    e=env(n,.02,1.4); rel=np.clip((dur+.4-t)/.4,0,1); return s*e*rel*vel*(1+.15*np.sin(2*np.pi*4.5*t))
def kalimba(m,vel=.4):
    n=int(1.6*SR); t=np.arange(n)/SR; f=mtof(m)
    s=np.sin(2*np.pi*f*t)*np.exp(-t*3.2)+.3*np.sin(2*np.pi*f*5.4*t)*np.exp(-t*18)+.15*np.sin(2*np.pi*f*2*t)*np.exp(-t*8)
    return s*np.minimum(1,t/.003)*vel
def bassn(m,dur,vel=.6):
    n=int((dur+.3)*SR); t=np.arange(n)/SR; f=mtof(m)
    s=np.sin(2*np.pi*f*t)+.2*np.sin(2*np.pi*2*f*t); rel=np.clip((dur-t)/.08+1,0,1)
    return s*np.minimum(1,t/.01)*np.exp(-t*.9)*rel*vel
def kick():
    n=int(.35*SR); t=np.arange(n)/SR; f=48+90*np.exp(-t*35)
    return np.sin(2*np.pi*np.cumsum(f)/SR)*np.exp(-t*9)*.9
def lp(x,a):
    y=np.zeros_like(x); acc=0.
    for i in range(len(x)): acc+=a*(x[i]-acc); y[i]=acc
    return y
def shaker():
    n=int(.12*SR); t=np.arange(n)/SR; x=rng.normal(0,1,n); x=x-lp(x,.25)
    return x*np.exp(-t*45)*np.minimum(1,t/.01)*.13
def boop(f0=880,f1=520,dur=.18,vel=.35):
    n=int(dur*SR); t=np.arange(n)/SR; f=f0*(f1/f0)**(t/dur)
    return np.sin(2*np.pi*np.cumsum(f)/SR)*np.exp(-t*14)*np.minimum(1,t/.004)*vel
prog=[(45,[57,60,64,69]),(41,[57,60,65,69]),(48,[55,60,64,67]),(43,[55,59,62,67])]
SH=shaker(); KK=kick()
nbars=int(DUR/bar)+1
for b in range(nbars):
    t0=b*bar; root,ch=prog[b%4]
    if t0>=60.5: break
    padv=.13 if t0<6 else .17
    for i,m in enumerate(ch): add(keys(m,bar*.95,padv),t0+i*.012,pan=(i-1.5)*.25)
    # arp (kalimba) pattern in eighths
    pat=[0,2,3,2,1,3,2,3]
    for k,pi in enumerate(pat):
        if t0<6 and k%2: continue
        m=ch[pi]+12; add(kalimba(m,.22 if k%2 else .3),t0+k*beat/2+rng.normal(0,.006),pan=.35*(-1)**k)
    if 6<=t0<56:
        add(bassn(root,beat*1.5),t0); add(bassn(root,beat*.9,.5),t0+beat*2); add(bassn(root+12,beat*.4,.35),t0+beat*3.5)
        for k in range(4):
            if k%2==0: add(KK,t0+k*beat,gain=.55)
            add(SH,t0+k*beat+beat/2+.012,pan=.3)
            add(SH,t0+k*beat+beat*.75+.02,pan=-.3,gain=.5)
# sfx
for tt in [6.45,8.65,8.95,42.45,43.35,44.25,58.35]: add(boop(660,990,.2,.3),tt)
for tt in [23.25,23.85,40.75,41.25]: add(boop(1200,700,.09,.25),tt)
for tt in [28.75,29.35,29.95]: add(boop(1320,1760,.16,.25),tt)
add(boop(600,1400,.35,.22),13.9)  # note dragged home
# warmth: gentle lowpass + tape saturation
for c in range(2): out[:,c]=lp(out[:,c],.32)
# vinyl crackle + hiss
hiss=rng.normal(0,1,N)*.004; out[:,0]+=hiss; out[:,1]+=np.roll(hiss,300)
pos=rng.integers(0,N,int(DUR*9))
for p in pos:
    L=rng.integers(20,120); amp=rng.uniform(.01,.06)*rng.choice([-1,1]); seg=amp*np.exp(-np.arange(L)/8)
    e=min(N,p+L); out[p:e,rng.integers(0,2)]+=seg[:e-p]
out=np.tanh(out*1.4)
t=np.arange(N)/SR; fade=np.clip((DUR-t)/2.0,0,1)*np.clip(t/.3,0,1); out*=fade[:,None]
out/=np.max(np.abs(out))*1.12
w=wave.open(os.path.join(OUT,'music.wav'),'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
w.writeframes((out*32767).astype('<i2').tobytes()); w.close(); print('ok')
