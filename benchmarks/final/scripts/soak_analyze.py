#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""soak_analyze.py <soak run dir> : per-10-s table (soak10s.tsv) + summary (soak_summary.txt).
Phases: soak.html schedule (300 s cycles). Activity max gap = largest client inter-frame interval (RecvEndFramePdu,
ms resolution) inside [phase start + 2 s, phase end] of the continuously changing phases (scroll, anim, ctext10,
gtkwin), including the interval from window start to the first frame; idle phases are excluded, ctext1 (1 Hz) is
reported separately. aux-carrying frames (inferred) = H.264 metablocks - AVC frames (a frame with both views has 2)."""
import bisect, datetime, json, os, re, sys

O = sys.argv[1]
def rd(n):
    try: return open(os.path.join(O, n), errors='ignore').read()
    except OSError: return ''
START = int(rd('start_ms')) / 1000; CYC = int(dict(l.split('=', 1) for l in rd('env').splitlines() if '=' in l).get('CYCLES', 6))
TOTAL = CYC * 300 + 60
PH = [(0, 40, 'scroll'), (40, 70, 'idle30'), (70, 110, 'anim'), (110, 130, 'idle20'), (130, 170, 'ctext10'), (170, 210, 'ctext1'),
      (210, 240, 'gtkwin'), (240, 300, 'idle60')]
def phase(t):
    e = t - START
    if e < 0: return 'pre'
    if e >= CYC * 300: return 'final' if e < TOTAL else 'post'
    s = e % 300
    return next(p[2] for p in PH if p[0] <= s < p[1])
S = [json.loads(l) for l in rd('samples.ndjson').splitlines() if l.strip()]
HZ = 100
day = datetime.datetime.fromtimestamp(START).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
def tod(m): return day + int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000
fr = []; mb = []; pay = []
for l in rd('client.log').splitlines():
    m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l)
    if not m: continue
    if 'RecvEndFramePdu' in l: fr.append(tod(m))
    elif '[rdpgfx_read_h264_metablock]: H264' in l: mb.append(tod(m))
    elif 'RecvWireToSurface1Pdu' in l:
        x = re.search(r'bitmapDataLength: (\d+)', l); pay.append((tod(m), int(x[1]) if x else 0))
g = rd('grd.log').splitlines()
def gt(l):
    m = re.search(r'(\d\d):(\d\d):(\d\d)\.(\d\d\d)', l)
    return tod(m) if m else None
EV = {'fail': r'Hardware AVC helper \(pid \S+\) (failed|is incompatible)|Failed to spawn', 'retire': r'Retiring hardware AVC helper',
      'recycled': r'Hardware AVC helper recycled', 'start': r'Starting hardware AVC helper', 'warn': r'WARNING|CRITICAL',
      'x264sess': r'Created x264 encode session'}
evt = {k: sorted(t for t in (gt(l) for l in g if re.search(v, l)) if t) for k, v in EV.items()}
def cnt(lst, a, b): return bisect.bisect_right(lst, b) - bisect.bisect_right(lst, a)
def maxgap(a, b):
    i = bisect.bisect_left(fr, a); j = bisect.bisect_right(fr, b)
    pts = [a] + fr[i:j]
    return max((y - x for x, y in zip(pts, pts[1:])), default=b - a) if pts else b - a
rows = []; hdr = ['t_s', 'phase', 'cpu_daemon', 'cpu_helper', 'cpu_bwrap', 'cpu_shell', 'cpu_chrome', 'cpu_client', 'rss_daemon', 'rss_helper',
                  'fds_daemon', 'fds_helper', 'thr_daemon', 'thr_helper', 'n_helpers', 'nsock', 'frames', 'auxcarry_inferred', 'maxgap_ms', 'mbit_sock',
                  'mbit_payload', 'cum_fail', 'cum_retire', 'cum_helper_start', 'cum_warn', 'load1']
def agg(s, role, key):
    v = [p[key] for k, p in s['procs'].items() if k.startswith(role + ':')]
    return sum(v) if v else ''
for a, b in zip(S, S[1:]):
    dt = b['t'] - a['t']; t0, t1 = a['t'], b['t']
    c = lambda r: round((b['ticks'][r] - a['ticks'][r]) / HZ / dt, 3)
    nf = cnt(fr, t0, t1); nm = cnt(mb, t0, t1)
    rows.append([round(t1 - START), phase(t1 - 0.01), c('daemon'), c('helper'), c('bwrap'), c('shell'), c('chrome'), c('client'),
                 agg(b, 'daemon', 'rss'), agg(b, 'helper', 'rss'), agg(b, 'daemon', 'fds'), agg(b, 'helper', 'fds'), agg(b, 'daemon', 'thr'),
                 agg(b, 'helper', 'thr'), len([k for k in b['procs'] if k.startswith('helper:')]), b['nsock'], nf, max(0, nm - nf),
                 round(maxgap(t0, t1) * 1000), round((b['sock_sent'] - a['sock_sent']) * 8 / dt / 1e6, 3),
                 round(sum(p for t, p in pay if t0 < t <= t1) * 8 / dt / 1e6, 3),
                 cnt(evt['fail'], 0, t1), cnt(evt['retire'], 0, t1), cnt(evt['start'], 0, t1), cnt(evt['warn'], 0, t1), b['load'][0]])
with open(os.path.join(O, 'soak10s.tsv'), 'w') as f:
    f.write('\t'.join(hdr) + '\n')
    for r in rows: f.write('\t'.join(str(x) for x in r) + '\n')
out = []
P = lambda *x: out.append(' '.join(str(y) for y in x))
P('soak start', datetime.datetime.fromtimestamp(START).isoformat(), 'cycles', CYC, 'total s', TOTAL, '10-s rows', len(rows))
# activity gaps per phase instance
act = {}
for c in range(CYC):
    for a0, a1, n in PH:
        if n in ('scroll', 'anim', 'ctext10', 'gtkwin', 'ctext1'):
            st = START + c * 300 + a0 + 2; en = START + c * 300 + a1
            act.setdefault(n, []).append((c, round(maxgap(st, en) * 1000), cnt(fr, st, en) / (en - st)))
for n, v in act.items():
    P('phase %-8s max gap per cycle (ms): %s   fps per cycle: %s' % (n, [x[1] for x in v], [round(x[2], 1) for x in v]))
allact = [x[1] for n, v in act.items() if n != 'ctext1' for x in v]
P('MAX ACTIVITY GAP (scroll/anim/ctext10/gtkwin, idle excluded): %d ms' % max(allact))
# idle -> activity transitions: delay from phase start to first frame
tr = []
for c in range(CYC):
    for a0, n in ((70, 'anim'), (130, 'ctext10'), (0, 'scroll'), (210, 'gtkwin')):
        if c == 0 and a0 == 0: continue
        st = START + c * 300 + a0; i = bisect.bisect_left(fr, st)
        tr.append(round((fr[i] - st) * 1000) if i < len(fr) else None)
P('idle->activity: first client frame after phase switch (ms, incl. page load):', tr)
# slopes (after first 60 s of the soak) for rss/fds
import statistics
def slope(col):
    pts = [(r[0], r[hdr.index(col)]) for r in rows if r[0] >= 60 and r[0] <= TOTAL and r[hdr.index(col)] != '']
    if len(pts) < 3: return None
    xs, ys = zip(*pts); mx, my = statistics.mean(xs), statistics.mean(ys)
    sl = sum((x - mx) * (y - my) for x, y in pts) / sum((x - mx) ** 2 for x in xs)
    return round(sl * 60, 3), ys[0], ys[-1], min(ys), max(ys)
for col in ('rss_daemon', 'rss_helper', 'fds_daemon', 'fds_helper', 'thr_daemon', 'thr_helper'):
    P('%-11s slope per min, first, last, min, max: %s' % (col, slope(col)))
inwin = [r for r in rows if 0 <= r[0] <= TOTAL]
P('nsock always 1 during soak:', all(r[hdr.index('nsock')] == 1 for r in inwin), ' n_helpers values:', sorted({r[hdr.index('n_helpers')] for r in inwin}))
P('mean CPU over soak: daemon %.3f helper %.3f bwrap %.3f shell %.3f chrome %.3f client %.3f' % tuple(
    sum(r[hdr.index(k)] for r in inwin) / len(inwin) for k in ('cpu_daemon', 'cpu_helper', 'cpu_bwrap', 'cpu_shell', 'cpu_chrome', 'cpu_client')))
P('mean Mbit/s socket over soak: %.3f' % (sum(r[hdr.index('mbit_sock')] for r in inwin) / len(inwin)))
P('client frames total:', len(fr), ' in soak window:', cnt(fr, START, START + TOTAL))
for k, v in evt.items(): P('grd log events %s: %d' % (k, len(v)))
gl = rd('grd.log')
for l in gl.splitlines():
    if re.search(r'AVC encode session closed|AVC (hardware|x264)|Hardware AVC helper started|Retiring|recycled|failed|timed out', l): P('  grd:', l.strip()[:330])
for name in ('hardware', 'x264'):
    m = re.search(r'AVC %s: (\d+) (?:frames|pictures) \((\d+) aux\).*?: (\d+) after main.*?, (\d+) after aux' % name, gl)
    if m:
        n, a, am, aa = map(int, m.groups()); P('  %s key main views = %d (pictures %d, aux %d)' % (name, n - a - am - aa, n, a))
P('events:', rd('events').strip().replace('\n', ' | '))
P(rd('client_alive').strip(), '| shutdown:', rd('shutdown').strip())
P('leftover:', rd('leftover').strip().replace('\n', ' | '))
P('-- PSNR (shot times s after start: %s)' % rd('shot_times').strip())
for l in rd('psnr.txt').splitlines():
    if l.startswith('--') or 'whole screen' in l or 'coloured text' in l or '1-px' in l or 'alignment' in l: P('  ' + l.strip())
open(os.path.join(O, 'soak_summary.txt'), 'w').write('\n'.join(out) + '\n')
print('\n'.join(out))
