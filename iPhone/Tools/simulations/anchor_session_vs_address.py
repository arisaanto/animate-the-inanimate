# Illustrative Monte Carlo: rendered bearing error to a stationary object.
# All error parameters are ASSUMPTIONS for comparison, not measurements.
import math, random
random.seed(1)
def wrap(a): return (a+180)%360-180
def run(mode, n=20000, walked_before=40.0):
    errs=[]
    for _ in range(n):
        d0=random.uniform(0.8,2.5); th=random.uniform(-180,180)
        user=(d0*math.cos(math.radians(th)), d0*math.sin(math.radians(th)))  # object at origin
        if mode=="session":   # anchored once at setup, PDR for walked_before metres first
            drift=random.gauss(0,0.04)*walked_before  # ~4% of distance, 1-sigma
            ang=random.uniform(0,2*math.pi)
            est=(user[0]+drift*math.cos(ang), user[1]+drift*math.sin(ang))
        else:                 # anchored at the address: bearing from head yaw, range from prior
            gaze=random.gauss(0,8)            # head-yaw vs true bearing at address (assumed)
            dprior=1.4 if mode=="address" else d0*math.exp(random.gauss(0,0.25))  # 'address+range': ~25% range error
            b=math.atan2(-user[1],-user[0])+math.radians(gaze)  # direction user->object
            est=(-dprior*math.cos(b), -dprior*math.sin(b))
        # encounter movement: up to ~2 m, PDR error 5% of path + 3 deg heading bias
        path=0; ux,uy=user; ex,ey=est; hb=math.radians(random.gauss(0,3))
        for _ in range(4):
            step=random.uniform(0,0.6); a=random.uniform(0,2*math.pi); path+=step
            ux+=step*math.cos(a); uy+=step*math.sin(a)
            s=step*(1+random.gauss(0,0.05))
            ex+=s*math.cos(a+hb); ey+=s*math.sin(a+hb)
        if math.hypot(ux,uy)<0.4: continue
        tb=math.degrees(math.atan2(-uy,-ux)); eb=math.degrees(math.atan2(-ey,-ex))
        errs.append(abs(wrap(tb-eb)))
    errs.sort(); q=lambda p: errs[int(p*len(errs))]
    return q(0.5),q(0.9),sum(e<=15 for e in errs)/len(errs)
for m in ["session","address","address+range"]:
    print(f"{m:15s} median {run(m)[0]:5.1f} deg  p90 {run(m)[1]:5.1f} deg  within 15 deg {run(m)[2]*100:4.0f}%")
for w in [10,40,100]:
    r=run("session",walked_before=w); print(f"session, {w:3d} m walked before encounter: median {r[0]:.1f}, p90 {r[1]:.1f}, <=15deg {r[2]*100:.0f}%")
