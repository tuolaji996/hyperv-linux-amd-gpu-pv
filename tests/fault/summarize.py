#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""summarize.py <run dir> [motion s]: one-run summary of an fpix.sh / frdp.sh run.
Times: t_page = page loaded (motion start), 'f+' = relative to the first fault, 'm+' = relative to motion end."""
import datetime, glob, os, re, sys

O = sys.argv[1]
def rd(n, d=''):
    try: return open(os.path.join(O, n), errors='ignore').read()
    except OSError: return d
env = dict(l.split('=', 1) for l in rd('env').splitlines() if '=' in l)
motion = float(sys.argv[2]) if len(sys.argv) > 2 else float(env.get('MOTION', 6))
t_page = float(rd('t_page', '0') or 0)
day = datetime.datetime.fromtimestamp(t_page or os.path.getmtime(O)).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
def tod(h, m, s, ms): return day + int(h) * 3600 + int(m) * 60 + int(s) + int(ms) / 1000
faults = []
for l in rd('faults').splitlines():
    p = l.split()
    try: faults.append((float(p[0]), ' '.join(p[1:])))
    except (ValueError, IndexError): pass
taps = sorted(glob.glob(os.path.join(O, 'tap.*.log')))
for t in taps:
    for l in open(t):
        if ' FAULT ' in l: faults.append((float(l.split()[0]), 'tap ' + l.split(' ', 1)[1].strip()))
faults.sort()
t_f = faults[0][0] if faults else None
t_mend = t_page + motion
def rel(t):
    s = 't%+.3f' % (t - t_page)
    if t_f: s += ' f%+.3f' % (t - t_f)
    return s + ' m%+.3f' % (t - t_mend)

print('== %s   %s' % (os.path.basename(O), ' '.join('%s=%s' % kv for kv in env.items() if kv[0] not in ('GRD_BIN',))))
for t, d in faults: print('fault: %s %s' % (rel(t), d))
print('-- grd')
g = rd('grd.log')
for l in g.splitlines():
    m = re.search(r'(\d\d):(\d\d):(\d\d)\.(\d\d\d): \[RDP\] (.*)', l)
    if m and re.search(r'hardware AVC helper|Hardware AVC helper|AVC encode session closed|AVC (hardware|x264|all frames)|Failed to spawn|x264 encode session', m.group(5)):
        print('  %s  %s' % (rel(tod(*m.groups()[:4])), m.group(5)[:230]))
    elif re.search(r'CRITICAL|assert|Segmentation|did not exit', l):
        print('  !! ' + l[:200])
for name in ('hardware', 'x264'):
    m = re.search(r'AVC %s: (\d+) (?:frames|pictures) \((\d+) aux\).*?: (\d+) after main.*?, (\d+) after aux' % name, g)
    if m:
        n, a, am, aa = map(int, m.groups())
        print('  %s: key main views = %d (frames %d - aux %d - P main %d)' % (name, n - a - am - aa, n, a, am + aa))
print('-- tap')
for t in taps:
    ls = open(t).read().splitlines()
    reqs = [l for l in ls if ' REQ ' in l]; rsps = [l for l in ls if ' RSP ' in l]
    last = ls[-3:] if ls else []
    outst = len(reqs) - len(rsps)
    msg = '  %s: %d REQ (%d aux), %d RSP, outstanding at end: %d' % (os.path.basename(t), len(reqs), sum(' REQ A' in l for l in reqs), len(rsps), outst)
    if outst > 0:
        lr = reqs[-1]; tl = float(lr.split()[0])
        lm = [float(l.split()[0]) for l in rsps if ' RSP M ' in l]
        msg += '; unanswered %s request at %s, %.1f ms after last MAIN response' % (lr.split()[2], rel(tl), (tl - lm[-1]) * 1000 if lm else -1)
    print(msg)
    for l in ls:
        if 'FAULT' in l or 'EXC' in l or 'START' in l: print('    ' + l[:160])
print('-- client')
first_start = float(rd('t_client_start', '0') or 0)
for cl, tstart in (('client.log', first_start), ('client2.log', float(rd('t_client2_start', '0') or 0))):
    c = rd(cl)
    if not c: continue
    ts = []
    for l in c.splitlines():
        if 'RecvEndFramePdu' in l:
            m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l)
            if m: ts.append(tod(*m.groups()))
    codecs = {}
    for x in re.findall(r'codecId: (RDPGFX_CODECID_\w+)', c): codecs[x] = codecs.get(x, 0) + 1
    print('  %s: %d frames %s' % (cl, len(ts), ' '.join('%s=%d' % (k.replace('RDPGFX_CODECID_', ''), v) for k, v in codecs.items())))
    if not ts: continue
    if tstart: print('  first frame %.3f s after client start' % (ts[0] - tstart))
    gaps = [(a, b - a) for a, b in zip(ts, ts[1:]) if b - a > 0.1]
    # gaps while motion runs (t_page .. motion end) are the interesting ones
    print('  gaps >100 ms: ' + (', '.join('%.0fms@%s' % (d * 1000, rel(a)) for a, d in gaps if a < t_mend + 1) or 'none'))
    inm = [b - a for a, b in zip(ts, ts[1:]) if t_page <= a and b <= t_mend]
    if inm: print('  max gap during motion: %.0f ms; frames during motion: %d' % (max(inm) * 1000, len(inm) + 1))
    print('  last frames: ' + ' '.join(rel(t).split()[-1] for t in ts[-3:]))
    errs = [l for l in c.splitlines() if '[ERROR]' in l or 'disconnect' in l.lower()]
    if errs: print('  client errors: %d, e.g. %s' % (len(errs), errs[0][:180]))
print('  ' + rd('client_alive').strip().replace('\n', '; '))
print('-- pixels (last shot)')
p = rd('psnr.txt')
parts = re.split(r'-- (\S+) after motion stopped', p)
if len(parts) >= 3:
    for l in parts[-1].splitlines():
        if 'PSNR' in l or 'alignment' in l: print('  ' + l.strip())
else: print('  ' + p.strip()[:300])
print('-- processes')
print('  ' + rd('shutdown').strip().replace('\n', '; '))
lo = rd('leftover').strip()
print('  ' + lo.replace('\n', '\n  ') if lo else '  leftover file missing')
pl = rd('procs.log').splitlines()
shm = [int(x) for x in re.findall(r'shm=(\d+)', '\n'.join(pl))]
hf = {}
for l in pl:
    f = l.split()
    if len(f) == 6 and f[4] == 'grd-vaenc-next': hf[f[1]] = max(hf.get(f[1], 0), int(f[5]))
print('  max memfd shm in daemon: %s; helper pids: %d, max fds per helper: %s' % (max(shm) if shm else '?', len(hf), ' '.join('%s:%d' % kv for kv in hf.items())))
