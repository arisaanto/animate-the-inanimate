#!/usr/bin/env python3
"""Figures for the project page, from the archived device exports (device-measured, n = 1 listener: Aris).

    python3 iPhone/Tools/make_figures.py [Portfolio] [out folder]

Style: the page's own typeface, Open Sans (Aris, 8 Dec 2026), on the layout of Aris's ED research paper (~/Desktop/ABM/ABM/scripts/build/
build_part2_figures_tables.py): Helvetica at 8 pt, hairline axes without top or right spines, white paper, faint
grid, markers with a thin dark edge, one frameless legend row centred below. Colours follow the room render, so the
page has one accent: the Fields blue #3E63DD marks sound and attention, everything else is neutral grey (8 Dec 2026:
Aris disliked the blue-and-orange pairing). Series are labelled directly on the plot, not in a legend. No titles in the images: on the page each
figure's caption carries its title (8 Dec 2026). Each figure is written as SVG and as a 360 dpi PNG.
  turning.svg    How far the head turned towards a voice after it began, against random moments (all takes).
  nods.svg       Where each voice sat when Aris faced the real figurine and nodded or shook the head.
  path.svg       The final take (run 33) in plan: the walk, coloured by who was speaking, each figurine's 1.5 m field,
                 where each greeting fired, and where the figurines were moved.
  interest.svg   The final take, 100-114 s: turning from Alexander to the Guitarist (interest, distance, direction).
  response.svg   The final take: time from the end of each question to the first word, split into choosing or
                 writing the answer and ElevenLabs preparing the voice.
On the page since 8 Dec 2026: only turning. The walk, the fields and interest are shown live in the 3D replay, and
nods and response times are given as numbers in the text. Cut earlier the same day: latency (per-take waiting time; the response figure covers the take on the page) and both (the
replay player shows "both of you" with its sound).
"""
import glob, json, math, os, random, sys
import matplotlib
matplotlib.use('agg')
import matplotlib.pyplot as plt

SRC = sys.argv[1] if len(sys.argv) > 1 else 'Portfolio'
OUT = sys.argv[2] if len(sys.argv) > 2 else 'figures'
os.makedirs(OUT, exist_ok=True)
ACCENT = '#3E63DD'
COL = {'alexander': '#4874A8', 'guitarist': '#E0913A'}   # used only by the figures no longer on the page
TINT = {'alexander': '#D3DFEE', 'guitarist': '#F6DFC3'}
YOU = '#2A2A2E'   # my own curve in ink, so the figurines' colours stay the only accents
NAME = {'alexander': 'Alexander', 'guitarist': 'Guitarist'}
INK, MUTED, LINE, PAPER = '#18181B', '#71717A', '#D4D4D8', '#FFFFFF'
TEXT, GRID, BASE, QUIET = INK, '#F0F0F2', '#A1A1AA', '#D4D4D8'

def _helvetica_bold():
    """matplotlib reads only the first face of macOS's Helvetica.ttc, so bold titles came out regular. Write the
    collection's bold face to a temporary .ttf and register it (the paper's figures have bold Helvetica titles)."""
    try:
        import tempfile
        from fontTools.ttLib import TTCollection
        from matplotlib import font_manager
        path = os.path.join(tempfile.gettempdir(), 'animate-helvetica-bold.ttf')
        if not os.path.exists(path):
            for f in TTCollection('/System/Library/Fonts/Helvetica.ttc').fonts:
                if f['name'].getDebugName(4) == 'Helvetica Bold': f.save(path); break
        font_manager.fontManager.addfont(path)
    except Exception as e:
        print('Helvetica Bold not registered (%s); titles fall back to the regular weight' % e)

_helvetica_bold()
from matplotlib import font_manager as _fm
for _f in glob.glob(os.path.expanduser('~/Library/Fonts/OpenSans-*.ttf')):   # the page's typeface
    _fm.fontManager.addfont(_f)
plt.rcParams.update({'font.family': 'Open Sans', 'font.sans-serif': ['Open Sans', 'Helvetica', 'Arial', 'DejaVu Sans'],
                     'font.size': 8.0, 'axes.labelsize': 8.0, 'axes.titlesize': 9.0, 'axes.titleweight': 'bold',
                     'xtick.labelsize': 7.2, 'ytick.labelsize': 7.2, 'legend.fontsize': 7.2,
                     'axes.linewidth': 0.65, 'xtick.major.width': 0.65, 'ytick.major.width': 0.65,
                     'xtick.major.size': 3.0, 'ytick.major.size': 3.0, 'text.color': INK, 'axes.labelcolor': INK,
                     'xtick.color': INK, 'ytick.color': INK, 'axes.edgecolor': INK, 'svg.fonttype': 'none',
                     'axes.spines.top': False, 'axes.spines.right': False, 'figure.facecolor': PAPER,
                     'axes.facecolor': PAPER, 'savefig.facecolor': PAPER, 'axes.titlelocation': 'center',
                     'legend.frameon': False, 'lines.solid_capstyle': 'round'})
EDGE = dict(edgecolors=INK, linewidths=0.5)

def legend_below(fig, ax=None, ncol=4, handles=None, y=None, under=None):
    """One frameless legend row, a fixed small gap under the lowest drawn element of `under` (default: the lowest
    axes), so the gap is the same in every figure whatever the aspect of the plot."""
    h, l = (ax or fig.axes[0]).get_legend_handles_labels() if handles is None else (handles, [x.get_label() for x in handles])
    fig.canvas.draw(); r = fig.canvas.get_renderer()
    base = under or min(fig.axes, key=lambda a: a.get_position().y0)
    bb = base.get_tightbbox(r).transformed(fig.transFigure.inverted())
    fig.legend(h, l, loc='upper center', bbox_to_anchor=(0.5, bb.y0 - 0.12 / fig.get_size_inches()[1]), ncol=ncol,
               frameon=False, handlelength=1.8, columnspacing=1.6)

def runs():
    out = []
    for f in sorted(glob.glob(os.path.join(SRC, 'pocket-conversation-testC-run*.json')),
                    key=lambda p: int(p.split('-run')[1].split('-')[0])):
        d = json.load(open(f)); d['_run'] = int(f.split('-run')[1].split('-')[0]); out.append(d)
    return out

def save(fig, name):
    fig.savefig(os.path.join(OUT, name), bbox_inches='tight')
    fig.savefig(os.path.join(OUT, name.replace('.svg', '.png')), dpi=360, bbox_inches='tight')
    plt.close(fig); print('->', name)

def azimuth_series(d, who):
    """(t, voice azimuth off the nose in degrees) for one figurine, from the poses."""
    s = []
    for p in d.get('poses', []):
        for o in p.get('objects', []):
            if o['id'] == who and o.get('azimuthDegrees') is not None:
                s.append((p['t'], o['azimuthDegrees']))
    return s

def at(series, t):
    lo, hi = 0, len(series) - 1
    if not series or t < series[0][0] or t > series[-1][0]: return None
    while hi - lo > 1:
        m = (lo + hi) // 2
        if series[m][0] <= t: lo = m
        else: hi = m
    (t0, a0), (t1, a1) = series[lo], series[hi]
    if t1 - t0 > 1.0: return None
    return a0 if t1 == t0 else a0 + (a1 - a0) * (t - t0) / (t1 - t0)

def turning(all_runs):
    taus = [x / 10 for x in range(-10, 31)]
    lines, rand = [], []
    rng = random.Random(1)
    for d in all_runs:
        series = {w: azimuth_series(d, w) for w in COL}
        if not series['alexander']: continue
        for l in d.get('lines', []):
            if 'endedAt' not in l or l['kind'] in ('flourish', 'song') or l['speaker'] not in COL: continue
            t0 = l['endedAt'] - l['seconds']
            a0 = at(series[l['speaker']], t0)
            if a0 is None or abs(a0) < 30: continue          # already facing: nothing to turn towards
            curve = [at(series[l['speaker']], t0 + k) for k in taus]
            if any(c is None for c in curve): continue
            lines.append([abs(a0) - abs(c) for c in curve])
        # Random moments in the same take, with no line starting within 3 s (the 6 Dec comparison).
        starts = [l['endedAt'] - l['seconds'] for l in d.get('lines', []) if 'endedAt' in l]
        for who, s in series.items():
            if len(s) < 100: continue
            for _ in range(int((s[-1][0] - s[0][0]) / 2)):
                tr = rng.uniform(s[0][0] + 1, s[-1][0] - 3)
                if any(abs(tr - x) < 3 for x in starts): continue
                b0 = at(s, tr); cb = [at(s, tr + k) for k in taus]
                if b0 is None or abs(b0) < 30 or any(c is None for c in cb): continue
                rand.append([abs(b0) - abs(c) for c in cb])
    med = lambda rows: [sorted(r[i] for r in rows)[len(rows) // 2] for i in range(len(taus))]
    fig, ax = plt.subplots(figsize=(5.6, 2.5))
    ax.axhline(0, color=LINE, lw=0.8); ax.axvline(0, color=MUTED, lw=0.8, ls=(0, (1, 2)))
    ml, mr = med(lines), med(rand)
    ax.plot(taus, mr, color=BASE, lw=1.4, ls=(0, (3, 2)))
    ax.plot(taus, ml, color=ACCENT, lw=2.0, solid_capstyle='round')
    i2 = taus.index(2.0)
    ax.scatter([2.0], [ml[i2]], s=16, color=ACCENT, zorder=4, edgecolors=PAPER, linewidths=1.2)
    ax.annotate('%.0f° after 2 s' % ml[i2], (2.0, ml[i2]), xytext=(-8, 7), textcoords='offset points', ha='right', color=INK, fontweight='semibold')
    ax.text(3.06, ml[-1], 'A figurine starts\nspeaking (%d lines)' % len(lines), va='center', color=INK, fontsize=7.2)
    ax.text(3.06, mr[-1], 'Random moments', va='center', color=MUTED, fontsize=7.2)
    ax.set_xlim(-1.05, 3.05)
    ax.set_xlabel('Seconds from the start of a line'); ax.set_ylabel('Turned towards the voice (°)')
    ax.grid(axis='y', color=GRID, lw=0.6)
    save(fig, 'turning.svg')
    print('   turning: %d lines from %d takes, median %.1f° at 2 s (random %.1f°)' % (len(lines), len(all_runs), med(lines)[i2], med(rand)[i2]))

def nods(all_runs):
    marks = []
    for d in all_runs:
        for g in d.get('gestures', []):
            if g.get('lookedAt') not in COL: continue
            a = next(o['azimuthDegrees'] for o in g['objects'] if o['id'] == g['lookedAt'])
            marks.append((g['lookedAt'], a, d['_run'], g['kind']))
    if not marks: return
    fig, ax = plt.subplots(figsize=(5.2, 1.6))
    # Run 30 asked for a nod while looking at the real figurine (an accuracy check: filled, upper sub-row); in runs
    # 31-33 the nods and shakes answered the figurines' questions (hollow, lower sub-row). Both are made facing it.
    for k, who in enumerate(COL):
        for kind, mk in (('nod', 'o'), ('shake', 'D')):
            for check, dy in ((True, 0.17), (False, -0.17)):
                v = [a for w, a, r, kd in marks if w == who and kd == kind and (r == 30) == check]
                ax.scatter(v, [k + dy] * len(v), s=34 if mk == 'o' else 26, marker=mk, zorder=3,
                           facecolors=COL[who] if check else 'white', edgecolors=COL[who] if not check else INK,
                           linewidths=1.1 if not check else 0.5)
    ax.scatter([], [], s=34, marker='o', facecolors=MUTED, label='Nod, voice check (run 30)', **EDGE)
    ax.scatter([], [], s=34, marker='o', facecolors='white', edgecolors=MUTED, linewidths=1.1, label='Nod, answering')
    ax.scatter([], [], s=26, marker='D', facecolors='white', edgecolors=MUTED, linewidths=1.1, label='Head shake, answering')
    legend_below(fig, ax, ncol=3)
    ax.axvline(0, color=MUTED, lw=0.8, ls=(0, (1, 2)))
    ax.set_yticks([0, 1]); ax.set_yticklabels([NAME[w] for w in COL]); ax.set_ylim(-0.6, 1.6)
    ax.set_xlim(-45, 45); ax.set_xlabel('Voice direction off the nose while looking at the real figurine (°, n = %d)' % len(marks))
    ax.spines['left'].set_visible(False); ax.tick_params(axis='y', length=0); ax.grid(axis='x', color=GRID, lw=0.6)
    save(fig, 'nods.svg')
    print('   gestures: ' + ', '.join('%s %s %.0f° (run %d)' % (kd, w, a, r) for w, a, r, kd in marks))

# ---------- the final take ----------
FINAL = 'pocket-conversation-testC-run33-build86-2026-12-07.json'
SCAN = 'room-scan-build70-2026-12-05.json'

def final():
    d = json.load(open(os.path.join(SRC, FINAL))); d['_t'] = lambda e: e['uptime'] - d['startUptime']; return d

def path(d):
    import re, importlib.util
    spec = importlib.util.spec_from_file_location('make_scene', os.path.join(os.path.dirname(__file__), 'make_scene.py'))
    ms = importlib.util.module_from_spec(spec); spec.loader.exec_module(ms)
    r = json.load(open(os.path.join(SRC, SCAN))); f, th = ms.align(d, r)
    P = lambda x, z: (x, -z)                       # plan: x to the right, north up (as the renders' top view)
    fig, ax = plt.subplots(figsize=(6.4, 3.6))
    room = r['rooms'][0]
    for w in room['walls']:
        T, wd = w['transform'], w['dimensions'][0]
        c = (T[12], T[14]); a = (T[0], T[2]); n = math.hypot(*a); a = (a[0] / n, a[1] / n)
        e1 = P(c[0] - a[0] * wd / 2, c[1] - a[1] * wd / 2); e2 = P(c[0] + a[0] * wd / 2, c[1] + a[1] * wd / 2)
        ax.plot([e1[0], e2[0]], [e1[1], e2[1]], color=MUTED, lw=0.9, solid_capstyle='round', zorder=1)
    for o in room['objects']:                     # furniture as faint outlines, so the plan reads as a room
        T, dm = o['transform'], o['dimensions']
        c = (T[12], T[14]); a = (T[0], T[2]); n = math.hypot(*a); a = (a[0] / n, a[1] / n); b = (-a[1], a[0])
        cs = [(c[0] + sa * a[0] * dm[0] / 2 + sb * b[0] * dm[2] / 2, c[1] + sa * a[1] * dm[0] / 2 + sb * b[1] * dm[2] / 2)
              for sa, sb in ((-1, -1), (1, -1), (1, 1), (-1, 1), (-1, -1))]
        ax.plot([P(*q)[0] for q in cs], [P(*q)[1] for q in cs], color=LINE, lw=0.6, zorder=1)
    pts = [(p['t'],) + P(*f(p['listenerX'], p['listenerZ'])) + ((p['activeObject'] if p['speaking'] else None),) for p in d['poses']]
    for (t0, x0, y0, s0), (t1, x1, y1, s1) in zip(pts, pts[1:]):
        if t1 - t0 > 1: continue
        ax.plot([x0, x1], [y0, y1], color=COL.get(s0, QUIET), lw=1.5 if s0 else 0.9, alpha=0.95 if s0 else 0.9,
                solid_capstyle='round', zorder=2)
    start = {k: P(r['figurines'][k][0], r['figurines'][k][2]) for k in COL}
    for k, (x, y) in start.items():
        ax.add_patch(plt.Circle((x, y), 1.5, fill=True, facecolor=COL[k], alpha=0.07, zorder=0))
        ax.add_patch(plt.Circle((x, y), 1.5, fill=False, ls=(0, (2, 2)), color=COL[k], lw=0.8, zorder=1))
        ax.scatter([x], [y], s=38, color=COL[k], zorder=4, **EDGE)
    for e in d['events']:
        m = re.match(r'relocated (\w+) from .* to \(([-\d.]+), ([-\d.]+), ([-\d.]+)\)', e['name'])
        if m:
            x, y = P(*f(float(m.group(2)), float(m.group(4))))
            ax.scatter([x], [y], s=38, facecolors='white', edgecolors=COL[m.group(1)], linewidths=1.4, zorder=4)
        m = re.match(r'greeting from (\w+)', e['name'])
        if m and m.group(1) in COL:
            p = min(d['poses'], key=lambda q: abs(q['t'] - d['_t'](e)))
            x, y = P(*f(p['listenerX'], p['listenerZ']))
            ax.scatter([x], [y], s=22, marker='^', color=COL[m.group(1)], zorder=5, **EDGE)
    ax.set_aspect('equal', adjustable='box'); ax.axis('off'); ax.autoscale_view(tight=True); ax.margins(0.01)
    for k in COL: ax.plot([], [], color=COL[k], lw=1.5, label='%s speaking' % NAME[k])
    ax.plot([], [], color=QUIET, lw=0.9, label='Nobody speaking')
    ax.scatter([], [], s=38, color=MUTED, label='Starting spot, 1.5 m field', **EDGE)
    ax.scatter([], [], s=38, facecolors='white', edgecolors=MUTED, linewidths=1.4, label='Where the app put a moved figurine')
    ax.scatter([], [], s=22, marker='^', color=MUTED, label='Where you stood at a greeting', **EDGE)
    legend_below(fig, ax, ncol=3)
    x0_, x1_ = ax.get_xlim(); y0_, _ = ax.get_ylim()
    ax.plot([x1_ - 1.2, x1_ - 0.2], [y0_ + 0.2] * 2, color=INK, lw=0.9); ax.text(x1_ - 0.7, y0_ + 0.3, '1 m', ha='center', va='bottom', fontsize=7.2)
    save(fig, 'path.svg')

def interest(d, t0=100.0, t1=114.0):
    """One hand-over, zoomed: you turn away from Alexander and walk to the Guitarist. Interest (top) is what the app
    computes from how close you are (middle) and how directly your head points at the figurine (bottom); the
    Guitarist greets when his crosses 0.55. Over the whole take the trace drops to zero every time you look away,
    which reads as noise, so the page shows this one window (run 33, 100-114 s, device-measured)."""
    import re
    ps = [p for p in d['poses'] if t0 <= p['t'] <= t1]
    fig, axs = plt.subplots(3, 1, figsize=(5.6, 4.4), sharex=True, gridspec_kw=dict(height_ratios=[1.3, 1, 1], hspace=0.18))
    for k in COL:
        o = [next(o for o in p['objects'] if o['id'] == k) for p in ps]; ts = [p['t'] for p in ps]
        axs[0].plot(ts, [x.get('interest') or 0 for x in o], color=COL[k], lw=1.3, label=NAME[k])
        axs[1].plot(ts, [x['distanceMetres'] for x in o], color=COL[k], lw=1.3)
        axs[2].plot(ts, [abs(x['azimuthDegrees']) for x in o], color=COL[k], lw=1.3)
    axs[0].axhline(0.55, color=INK, lw=0.7, ls=(0, (1, 2)))
    axs[0].text(t1, 0.58, 'engages at 0.55', fontsize=7.2, color=MUTED, ha='right', va='bottom')
    axs[1].axhline(1.5, color=INK, lw=0.7, ls=(0, (1, 2)))
    axs[1].text(t1, 1.4, "figurine's field, 1.5 m", fontsize=7.2, color=MUTED, ha='right', va='top')
    for e in d['events']:
        m = re.match(r'greeting from (\w+)', e['name'])
        if m and m.group(1) in COL and t0 <= d['_t'](e) <= t1:
            for a in axs: a.axvline(d['_t'](e), color=COL[m.group(1)], lw=0.8, ls=(0, (3, 2)), zorder=0)
            axs[0].text(d['_t'](e) + 0.15, 1.02, '%s greets you' % NAME[m.group(1)], fontsize=7.2, color=INK, va='bottom')
    for t in d['turns']:
        if t0 <= t['speechStart'] <= t1:
            axs[0].axvspan(t['speechStart'], t['speechEnd'], color=GRID, lw=0, zorder=0)
    axs[0].set_ylim(0, 1.0); axs[0].set_ylabel('Interest')
    axs[1].set_ylim(0, 5.5); axs[1].set_ylabel('Distance (m)')
    axs[2].set_ylim(0, 180); axs[2].set_yticks([0, 90, 180]); axs[2].set_ylabel('Off your nose (°)')
    axs[2].set_xlim(t0, t1); axs[2].set_xlabel('Seconds into the final take')
    for a in axs: a.grid(axis='y', color=GRID, lw=0.6); a.set_axisbelow(True)
    fig.align_ylabels(axs)
    legend_below(fig, axs[0], ncol=2)
    save(fig, 'interest.svg')

def response(d):
    import re
    rows = []
    for t in d['turns']:
        if not t.get('replyStart') or not t.get('speechEnd'): continue
        first = min(d['lines'], key=lambda l: abs(l['queuedAt'] - t['replyStart']))
        if abs(first['queuedAt'] - t['replyStart']) > 0.1: continue
        m = re.search(r'ElevenLabs \(([\d.]+) s', first['engine'])
        voice = float(m.group(1)) if m else 0.0
        total = t['replyStart'] - t['speechEnd']
        q = {'nod': '(nod)', 'shake': '(head shake)'}.get(t.get('gesture'), t['heard']) if t.get('gesture') else t['heard']
        if t.get('both'): q += ' (first voice)'
        rows.append((q, first['speaker'], max(0, total - voice), voice, total, 'cached' in first['engine'] or t.get('scripted')))
    fig, ax = plt.subplots(figsize=(5.6, 0.22 * len(rows) + 0.7))
    for i, (q, who, model, voice, total, fixed) in enumerate(rows):
        y = len(rows) - 1 - i
        ax.barh(y, model, color=COL[who], height=0.6, edgecolor=INK, linewidth=0.4)
        ax.barh(y, voice, left=model, color=TINT[who], height=0.6, edgecolor=COL[who], linewidth=0.6)
        ax.text(-0.15, y, (q if len(q) < 52 else q[:50] + '…'), ha='right', va='center', fontsize=7.2, color=INK)
        ax.text(total + 0.1, y, '%.1f s' % total, va='center', fontsize=7.2, color=INK)
    ax.set_yticks([]); ax.spines['left'].set_visible(False); ax.set_xlim(0, max(r[4] for r in rows) + 1.2)
    ax.set_xlabel('Seconds from the end of your question to the first word')
    from matplotlib.patches import Patch
    hs = [Patch(facecolor=COL['alexander'], edgecolor=INK, linewidth=0.4, label='Alexander: choosing or writing'),
          Patch(facecolor=COL['guitarist'], edgecolor=INK, linewidth=0.4, label='Guitarist: choosing or writing'),
          Patch(facecolor='#EAE7E2', edgecolor=MUTED, linewidth=0.6, label='Lighter: ElevenLabs preparing the voice')]
    ax.grid(axis='x', color=GRID, lw=0.6); ax.set_axisbelow(True)
    legend_below(fig, ax, ncol=3, handles=hs)
    save(fig, 'response.svg')
    mv = sorted(r[4] for r in rows); print('   response: %d answers, median %.1f s, longest %.1f s' % (len(rows), mv[len(mv) // 2], mv[-1]))

if __name__ == '__main__':
    turning(runs())
