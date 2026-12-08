#!/usr/bin/env python3
"""The moving parts of the website's 3D replay: my position and head direction in the room scan's frame, each
figurine's interest, and where the figurines stand (or are carried) over the take.

    python3 iPhone/Tools/make_room_data.py <export.json> <room-scan.json> <spots.json> <out.json>

spots.json comes from blender_room_export.py (the figurines' drawn spots, so the web room matches the render).
Every pose is kept (10 Hz). Positions and head direction are device-measured (camera tracking in a saved room scan);
the pick-up moments are inferred, since the app logs only where a figurine was put down.
Output rows: [t, x, z, heading, interestA, interestG, loggedA, loggedG], heading in radians in the scene's x-z plane,
as atan2(-fz, fx) of the facing direction (a glTF node facing +x turned about y by that angle faces the same way).

interest* is the Fields interest: while walking (0.3 m/s or more), the overlap of my field and the figurine's
(Engagement.potentialInterest, velocity over the last 1.5 s, scaled so 0.2 reaches 0.55); standing, the app's facing x
nearness x pace value. logged* is what the app logged. The app (build 48 on) logs 0 while walking with the head more
than 40 degrees off the figurine instead of the overlap; there interest* is computed from the logged positions with
the app's formula (check on run 33: where the head was within 40 degrees, the formula equals the log, median difference
0). The app's greeting rule is unchanged by this: interest* at 0.55 or more for 1 s with the head within 40 degrees while
walking is exactly logged* at 0.55 or more, so the page colours a number by logged* (counts towards a greeting).
"""
import json, math, sys
sys.path.insert(0, __file__.rsplit('/', 1)[0])
from make_scene import align


def potential_interest(dx, dz, vx, vz, n=48):
    """ObjectProfiles.swift Engagement.potentialInterest: IoU of my stretched field and the figurine's 1.5 m field."""
    sp = math.hypot(vx, vz); ratio = 0.5 * sp + 1; area = 1.2 * 1.2
    a, b = math.sqrt(area * ratio), math.sqrt(area / ratio); foc = math.sqrt(max(0, a * a - b * b))
    hx, hz = (vx / sp, vz / sp) if sp > 1e-6 else (1.0, 0.0)
    cx, cz, r = hx * foc, hz * foc, 1.5
    lx, ux = min(cx - a, dx - r), max(cx + a, dx + r); lz, uz = min(cz - a, dz - r), max(cz + a, dz + r)
    inter = union = 0
    for i in range(n):
        x = lx + (i + 0.5) * (ux - lx) / n
        for j in range(n):
            z = lz + (j + 0.5) * (uz - lz) / n
            u, w = (x - cx) * hx + (z - cz) * hz, -(x - cx) * hz + (z - cz) * hx
            inu, inf = (u / a) ** 2 + (w / b) ** 2 <= 1, (x - dx) ** 2 + (z - dz) ** 2 <= r * r
            inter += inu and inf; union += inu or inf
    return inter / union if union else 0


def main(export, scan, spots_path, out):
    d = json.load(open(export)); r = json.load(open(scan)); spots = json.load(open(spots_path))
    f, th = align(d, r)
    def spot(who, t):          # where the figurine stands at t (as drawn), or None while carried
        s = spots['start'][who]
        for m in spots.get('drops', []):
            if m['who'] == who and m['pick'] <= t < m['t']: return None
            if m['who'] == who and t >= m['t']: s = spots['landing'][who]
        return s
    rows, hist = [], []
    for p in d['poses']:
        x, z = f(p['listenerX'], p['listenerZ'])
        h = math.radians(p['headHeadingDegrees']) + th
        fx, fz = math.sin(h), -math.cos(h)
        t = p['t']; hist.append((t, x, z)); hist = [q for q in hist if t - q[0] <= 1.5]
        dt = t - hist[0][0]
        vx, vz = ((x - hist[0][1]) / dt, (z - hist[0][2]) / dt) if dt > 0.2 else (0.0, 0.0)
        logged = {o['id']: o.get('interest', 0) or 0 for o in p['objects']}
        shown = {}
        for who in ('alexander', 'guitarist'):
            s = spot(who, t)
            off = s and abs((math.degrees(math.atan2(-(s[1] - z), s[0] - x) - math.atan2(-fz, fx)) + 180) % 360 - 180)
            if s is not None and math.hypot(vx, vz) >= 0.3 and off > 40:    # where the app logged 0 for facing
                shown[who] = min(1.0, potential_interest(s[0] - x, s[1] - z, vx, vz) / 0.2 * 0.55)
            else:
                shown[who] = logged.get(who, 0)
        rows.append([round(t, 2), round(x, 3), round(z, 3), round(math.atan2(-fz, fx), 3),
                     round(shown['alexander'], 2), round(shown['guitarist'], 2),
                     round(logged.get('alexander', 0), 2), round(logged.get('guitarist', 0), 2)])
    json.dump(dict(floor=spots['floor'], start=spots['start'], landing=spots['landing'], drops=spots['drops'],
                   fieldRadius=1.5, userFieldRadius=1.2, fieldK=0.5, engage=0.55, release=0.25, poses=rows),
              open(out, 'w'), separators=(',', ':'))
    print(len(rows), 'poses ->', out)


if __name__ == '__main__':
    main(*sys.argv[1:5])
