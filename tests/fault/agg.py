#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""agg.py <label glob>...: one markdown row per run from results/next/fault/runs/<label>/summary.txt + raw files.
Columns: run | fault(s) | grd failures | recovery to hw (first 'helper started/recycled' after the first fault) |
max client gap during motion | client alive | x264 key main views | text Cb/Cr | pattern Cb/Cr | whole Y/Cb/Cr | leftovers"""
import glob, os, re, sys
R = os.path.join(os.environ['GPUPV_WORK'], 'results/next/fault/runs')
labels = []
for g in sys.argv[1:]:
    labels += sorted(os.path.basename(p) for p in glob.glob(os.path.join(R, g)) if os.path.isdir(p))
print('| run | faults | grd helper failures | recovery to hw | max gap in motion | client alive | x264 key main | text Cb/Cr | pattern Cb/Cr | screen Y/Cb/Cr | worst 260x120 Cb/Cr | leftovers/zombies |')
print('|---|---|---|---|---|---|---|---|---|---|---|---|')
for L in labels:
    try: s = open(os.path.join(R, L, 'summary.txt'), errors='ignore').read()
    except OSError: continue
    faults = re.findall(r'^fault: (t[+-][\d.]+).*? (STOP|KILL|tap|SIGTERM|DISCONNECT|RESIZE|ARM)', s, re.M)
    fl = ' '.join('%s@%s' % (k, t) for t, k in faults[:4]) + (' (+%d)' % (len(faults) - 4) if len(faults) > 4 else '')
    fails = re.findall(r'failed during (\w+) after (\d+) (?:frames|pictures) \(([^)]+)\), failure (\d)/5', s)
    fs = '; '.join('%s/%s(%s)' % (st, why, n) for st, fr, why, n in fails) or '-'
    if 'No further helper' in s: fs += ' GAVE UP'
    rec = '-'
    m = re.search(r'^fault: \S+ (f[+-][\d.]+)', s, re.M)
    if faults:
        for l in s.splitlines():
            mm = re.search(r' f\+([\d.]+) .*Hardware AVC helper (started|recycled)', l)
            if mm: rec = '%.2f s' % float(mm.group(1)); break
    gap = re.search(r'max gap during motion: (\d+) ms', s)
    alive = re.findall(r'client alive at end: (\w+)', s)
    key = re.search(r'x264: key main views = (\d+)', s)
    def reg(name):
        m = re.search(re.escape(name) + r'\s+PSNR\s+Y=\s*([\d.]+)\s+Cb=\s*([\d.]+)\s+Cr=\s*([\d.]+)', s)
        return m.groups() if m else None
    t, p, w = reg('coloured text swatches'), reg('1-px chroma patterns'), reg('whole screen')
    try: ww = re.search(r'Cb=([\d.]+) Cr=([\d.]+)', open(os.path.join(R, L, 'ww.txt')).read()).groups(); ww = '%s/%s' % ww
    except Exception: ww = '-'
    left = len(re.findall('STILL ALIVE', s)); z = re.findall(r'ZOMBIE .*? for ([\d.]+) s', s)
    print('| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |' % (
        L, fl or '-', fs, rec, gap.group(1) + ' ms' if gap else '?', '/'.join(alive) or '?', key.group(1) if key else '-',
        '%s/%s' % t[1:] if t else '-', '%s/%s' % p[1:] if p else '-', '%s/%s/%s' % w if w else '-', ww,
        ('%d alive ' % left if left else '') + ('transient zombie (%d samples, max %s s)' % (len(z), max(z, key=float)) if z else '') or 'none'))
