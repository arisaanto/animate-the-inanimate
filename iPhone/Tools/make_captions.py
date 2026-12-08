#!/usr/bin/env python3
"""Captions (WebVTT) for a take, from its export's line log and turns.

    python3 iPhone/Tools/make_captions.py <export.json> <out.vtt>

Times are on the take's recordings (pocket-heard / pocket-dry), which start `heardRecordingStartUptime -
startUptime` after the log's zero. A line's start is endedAt - seconds; lines queued but never played (no endedAt,
cut off) are left out. Aris's words are the speech recogniser's transcript (`heard`), so they may need a hand edit.
Checked on run 29: every played line starts 0.43 s after its logged start in the dry track (output latency), so
AUDIO_LAG is added to the figurines' lines.
"""
import json, sys

AUDIO_LAG = 0.43
NAMES = {'alexander': 'Alexander', 'guitarist': 'Guitarist'}

def ts(t):
    t = max(0.0, t); h = int(t // 3600); m = int(t % 3600 // 60); s = t % 60
    return '%02d:%02d:%06.3f' % (h, m, s)

def main(src, out):
    d = json.load(open(src))
    off = d['heardRecordingStartUptime'] - d['startUptime']
    cues = []
    for l in d['lines']:
        if 'endedAt' not in l or l['kind'] == 'flourish': continue
        start = l['endedAt'] - l['seconds'] - off + AUDIO_LAG
        text = '♪' if l['kind'] == 'song' else l['text']
        cues.append((start, start + l['seconds'], '%s: %s' % (NAMES.get(l['speaker'], l['speaker']), text)))
    for t in d['turns']:
        words = (t.get('heard') or '').strip()
        if not words: continue
        cues.append((t['speechStart'] - off, t['speechEnd'] - off, 'Aris: ' + words[0].upper() + words[1:]))
    cues.sort()
    with open(out, 'w') as f:
        f.write('WEBVTT\n\nNOTE From %s. Figurine lines from the line log; Aris\'s from the speech recogniser.\n\n' % src.split('/')[-1])
        for k, (a, b, text) in enumerate(cues, 1):
            f.write('%d\n%s --> %s\n%s\n\n' % (k, ts(a), ts(b), text))
    print('%d cues -> %s' % (len(cues), out))

if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
