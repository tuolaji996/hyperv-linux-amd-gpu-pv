#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""persec.py <run dir> : per-second table (persec.tsv) for a bench.sh run: helper pictures/s (fd growth = 1 eventfd per
picture, known behaviour), client frames/s (RecvEndFramePdu), CPU per role, live daemon CPU, CPU PSI some %.
Last line = run summary."""
import datetime, json, os, re, sys, statistics
O = sys.argv[1]
S = [json.loads(l) for l in open(os.path.join(O, 'samples.ndjson'))]
day = datetime.datetime.fromtimestamp(S[0]['t']).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
fr = []
for l in open(os.path.join(O, 'client.log'), errors='ignore'):
    if 'RecvEndFramePdu' in l:
        m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l)
        if m: fr.append(day + int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000)
def hfds(s): return sum(v['fds'] for k, v in s['procs'].items() if k.startswith('helper:'))
rows = []
for a, b in zip(S, S[1:]):
    dt = b['t'] - a['t']; c = lambda r: (b['ticks'][r] - a['ticks'][r]) / 100 / dt
    live = (b['live_ticks'] - a['live_ticks']) / 100 / dt if a.get('live_ticks') is not None and b.get('live_ticks') is not None else float('nan')
    psi = (b['psi_some_total_us'] - a['psi_some_total_us']) / 1e4 / dt if a.get('psi_some_total_us') else float('nan')
    rows.append(dict(t=round(b['t'] - S[0]['t']), pics=(hfds(b) - hfds(a)) / dt, fps=sum(a['t'] < x <= b['t'] for x in fr) / dt,
                     shell=c('shell'), chrome=c('chrome'), app=c('app'), daemon=c('daemon'), helper=c('helper'), client=c('client'), live=live, psi=psi))
k = list(rows[0])
with open(os.path.join(O, 'persec.tsv'), 'w') as f:
    f.write('\t'.join(k) + '\n')
    for r in rows: f.write('\t'.join('%.2f' % r[x] for x in k) + '\n')
mean = lambda x: statistics.mean(r[x] for r in rows)
corr = lambda x, y: statistics.correlation([r[x] for r in rows], [r[y] for r in rows]) if len(rows) > 2 else float('nan')
print('summary: helper_pics/s=%.1f client_fps=%.1f shell=%.2f chrome=%.2f app=%.2f daemon=%.2f helper=%.2f client=%.2f live_daemon=%.2f psi_some=%.1f%% | min fps(1s)=%.0f | corr(fps,psi)=%.2f corr(fps,live)=%.2f corr(fps,shell)=%.2f' % (
    mean('pics'), mean('fps'), mean('shell'), mean('chrome'), mean('app'), mean('daemon'), mean('helper'), mean('client'), mean('live'), mean('psi'),
    min(r['fps'] for r in rows), corr('fps', 'psi'), corr('fps', 'live'), corr('fps', 'shell')))
