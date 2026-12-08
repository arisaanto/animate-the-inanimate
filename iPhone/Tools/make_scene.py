#!/usr/bin/env python3
"""The input for blender_room_scene.py: the room scan plus one take, lined up in the scan's frame.

    python3 iPhone/Tools/make_scene.py <export.json> <room-scan.json> <out scene.json> [every nth pose]

The take and the scan share no frame (each session starts its own), so the take is turned and shifted until its two
figurine starting spots (from the hand-over events) sit on the scan's. Runs 28-29 needed 175 degrees; a check prints
the angle and the spacing of the two figurines in both frames (they should agree within a few centimetres).
Moves come from the "relocated ..." events, already in the scan's frame. Recovered 7 Dec 2026 from the scratch
command that made run 29's scene, and kept here so the page's renders can be remade.
"""
import json, math, re, sys

def align(d, r):
    """(f, th): f maps a take's (x, z) into the scan's frame; th is the turn in radians."""
    hand = {}
    for e in d['events']:
        m = re.match(r'handover: listener .* (\w+) at \(([-\d.]+), ([-\d.]+), ([-\d.]+)\)', e['name'])
        if m: hand[m.group(1)] = (float(m.group(2)), float(m.group(4)))
    A = r['figurines']['alexander']; G = r['figurines']['guitarist']
    A = (A[0], A[2]); G = (G[0], G[2]); A2 = hand['alexander']; G2 = hand['guitarist']
    th = math.atan2(G[1] - A[1], G[0] - A[0]) - math.atan2(G2[1] - A2[1], G2[0] - A2[0])
    c, s = math.cos(th), math.sin(th)
    rot = lambda x, z: (c * x - s * z, s * x + c * z)
    ra = rot(*A2); t = (A[0] - ra[0], A[1] - ra[1])
    f = lambda x, z: (rot(x, z)[0] + t[0], rot(x, z)[1] + t[1])
    print('turned %.1f deg; figurines %.2f m apart in the scan, %.2f m in the take' %
          (math.degrees(th), math.dist(A, G), math.dist(A2, G2)))
    return f, th

def main(export, scan, out, every=3):
    r = json.load(open(scan)); d = json.load(open(export))
    f, th = align(d, r)
    room = r['rooms'][0]
    items = [dict(kind=k, cat=(list(o['category'].keys())[0] if k == 'object' else k), T=o['transform'], dims=o['dimensions'])
             for k, key in [('wall', 'walls'), ('door', 'doors'), ('object', 'objects')] for o in room[key]]
    fl = room['floors'][0]
    poses = []
    for p in d['poses'][::every]:
        x, z = f(p['listenerX'], p['listenerZ'])
        poses.append(dict(t=p['t'], x=x, z=z, head=p['headHeadingDegrees'], speaking=p['speaking'], active=p['activeObject']))
    moves = []
    for e in d['events']:
        if e['name'].startswith('relocated'):
            m = re.findall(r'\(([-\d.]+), ([-\d.]+), ([-\d.]+)\)', e['name'])
            x, z = f(float(m[1][0]), float(m[1][2]))
            moves.append(dict(t=e['uptime'] - d['startUptime'], who=e['name'].split()[1], x=x, z=z))
    json.dump(dict(items=items, floor=dict(T=fl['transform'], corners=fl['polygonCorners']), figurines=r['figurines'],
                   rot=th, poses=poses, moves=moves, lines=d['lines']), open(out, 'w'))
    print(len(poses), 'poses;', len(moves), 'moves ->', out)

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]) if len(sys.argv) > 4 else 3)
