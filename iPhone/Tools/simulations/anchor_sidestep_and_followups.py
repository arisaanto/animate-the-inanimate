# Illustrative only. Every error parameter is an ASSUMPTION, not a measurement.
import math, random
random.seed(2)
def wrap(a): return (a+180)%360-180
def bearing(p): return math.degrees(math.atan2(-p[1], -p[0]))  # direction from listener p to object at origin
N=20000
print("A. Sidestep 1.0 m while facing the object (bearing error after the step, degrees)")
print("   range source                         median   p90")
for label, rng in [("fixed prior 1.4 m", lambda d: 1.4),
                   ("pitch-based, 30% error (assumed)", lambda d: d*math.exp(random.gauss(0,0.30))),
                   ("camera registration, ±5 cm", lambda d: d+random.gauss(0,0.05))]:
    for dset in [(0.8,1.2),(2.0,2.5)]:
        e=[]
        for _ in range(N):
            d=random.uniform(*dset); g=random.gauss(0,8)  # head-vs-true bearing at address
            r=rng(d); b=math.radians(180+g)              # true listener at (-d,0)... object at origin
            est=(r*math.cos(b), r*math.sin(b)); tru=(-d,0.0)
            step=(0.0,1.0)                                # perpendicular sidestep
            s=1.0*(1+random.gauss(0,0.05))
            tru2=(tru[0],tru[1]+1.0); est2=(est[0],est[1]+s)
            e.append(abs(wrap(bearing(tru2)-bearing(est2))))
        e.sort(); print(f"   {label:34s} d={dset[0]}-{dset[1]} m  {e[N//2]:5.1f}  {e[int(.9*N)]:5.1f}")
print("\nB. Follow-up re-anchoring: 3 follow-ups; each is a deliberate facing with prob p, else a look-away of 30-90 deg")
for p in [0.8,0.5]:
    for policy in ["re-anchor every follow-up","re-anchor only deliberate facing (perfect gate)","never re-anchor"]:
        e=[]
        for _ in range(N):
            off=random.gauss(0,8)                     # bearing error after first anchor
            for _ in range(3):
                deliberate=random.random()<p
                look=random.gauss(0,8) if deliberate else random.choice([-1,1])*random.uniform(30,90)
                off+=random.gauss(0,2)                # drift between turns
                if policy.startswith("re-anchor every") or (deliberate and "only" in policy): off=look if not deliberate else random.gauss(0,8)
            e.append(abs(off))
        e.sort(); print(f"   p={p} {policy:48s} median {e[N//2]:5.1f}  p90 {e[int(.9*N)]:5.1f}")
