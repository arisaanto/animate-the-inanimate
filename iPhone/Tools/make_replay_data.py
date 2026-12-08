#!/usr/bin/env python3
"""Data for the project page's replay player: one take, on the log's clock.

    python3 iPhone/Tools/make_replay_data.py <export.json> <heard recording> <dry recording> <out.json>

- poses (10 a second): for each figurine, its direction off your nose (degrees, + = your right) and its distance,
  both as the phone logged them (device-measured), plus who is speaking.
- lines: each played figurine line (start, end, speaker, text), with the 0.43 s output lag that make_captions.py
  measured; Aris's turns from the speech recogniser.
- ears: left and right level (dB, every 50 ms) of the heard recording, the stereo mix the AirPods played
  (device-measured). The recording starts `heardRecordingStartUptime - startUptime` after the log's zero.
- dry: the level of the dry recording (the same voices without spatial processing, mono), for the ordinary mode.
The sign of the direction is checked against the recording: when a voice sits well to one side, that ear must be
louder. The check is printed.
"""
import json, subprocess, sys
import numpy as np

AUDIO_LAG = 0.43
FFMPEG = '/opt/homebrew/bin/ffmpeg'

def levels(path, step=0.05, rate=16000):
    raw = subprocess.run([FFMPEG, '-v', 'quiet', '-i', path, '-ac', '2', '-ar', str(rate), '-f', 'f32le', '-'],
                         capture_output=True).stdout
    x = np.frombuffer(raw, dtype=np.float32).reshape(-1, 2)
    n = int(rate * step); k = len(x) // n
    rms = np.sqrt((x[:k * n].reshape(k, n, 2) ** 2).mean(axis=1) + 1e-12)
    return 20 * np.log10(rms)          # (k, 2): left, right

def main(src, heard, dry, out):
    d = json.load(open(src))
    off = d['heardRecordingStartUptime'] - d['startUptime']
    figs = ['alexander', 'guitarist']
    poses, last = [], -1
    for p in d['poses']:
        if p['t'] - last < 0.1: continue
        last = p['t']
        o = {x['id']: x for x in p['objects']}
        poses.append([round(p['t'], 2)] + [v for f in figs for v in (round(o[f]['azimuthDegrees'] or 0, 1),
                                                                     round(o[f]['distanceMetres'] or 0, 2))]
                     + [figs.index(p['speaking']) if isinstance(p['speaking'], str) and p['speaking'] in figs else -1])
    lines = []
    for l in d['lines']:
        if 'endedAt' not in l or l['kind'] == 'flourish': continue
        a = l['endedAt'] - l['seconds'] + AUDIO_LAG
        lines.append([round(a, 2), round(a + l['seconds'], 2), l['speaker'], '♪' if l['kind'] == 'song' else l['text']])
    for t in d['turns']:
        w = (t.get('heard') or '').strip()
        if w: lines.append([round(t['speechStart'], 2), round(t['speechEnd'], 2), 'aris', w[0].upper() + w[1:]])
    lines.sort()
    lv = levels(heard)
    dv = levels(dry)
    doff = d.get('dryRecordingStartUptime', d['heardRecordingStartUptime']) - d['startUptime']
    ears = [[round(float(a), 1), round(float(b), 1)] for a, b in lv]
    # Sign check: during each figurine line, the mean direction against which ear was louder.
    agree = n = 0
    for a, b, who, _ in lines:
        if who not in figs: continue
        ps = [p for p in poses if a <= p[0] <= b]
        if not ps: continue
        az = np.mean([p[1 + 2 * figs.index(who)] for p in ps])
        if abs(az) < 40: continue
        i0, i1 = int((a - off) / 0.05), int((b - off) / 0.05)
        seg = lv[max(i0, 0):max(i1, 1)]
        if len(seg) == 0: continue
        ild = float(np.mean(seg[:, 1] - seg[:, 0]))          # right minus left
        n += 1; agree += (ild > 0) == (az > 0)
    print('direction sign: %d of %d lines well to one side have the louder ear on the side of +azimuth = right' % (agree, n))
    json.dump(dict(take='run 33, build 86, 7 Dec 2026', duration=round(d['endUptime'] - d['startUptime'], 2),
                   earsStart=round(off, 3), earsStep=0.05, figurines=figs, poses=poses, lines=lines, ears=ears,
                   dryStart=round(doff, 3), dry=[round(float(x), 1) for x in dv[:, 0]]),
              open(out, 'w'), separators=(',', ':'))
    print(len(poses), 'poses,', len(lines), 'lines,', len(ears), 'ear levels ->', out)

if __name__ == '__main__':
    main(*sys.argv[1:5])
