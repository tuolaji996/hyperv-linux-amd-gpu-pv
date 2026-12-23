#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""recycle_gaps.py <run dir>: for every 'Hardware AVC helper recycled' line: time, frames, fds, switch delay, and the
largest client frame-to-frame gap within +-1 s of it; plus overall client gap percentiles."""
import datetime, re, sys
O = sys.argv[1]
g = open(O + '/grd.log', errors='ignore').read(); c = open(O + '/client.log', errors='ignore').read()
t0 = float(open(O + '/t_page').read())
day = datetime.datetime.fromtimestamp(t0).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
ts = []
for l in c.splitlines():
    if 'RecvEndFramePdu' in l:
        m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l); ts.append(day + int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000)
gaps = [(a, b - a) for a, b in zip(ts, ts[1:])]
rs = []
for m in re.finditer(r'(\d\d):(\d\d):(\d\d)\.(\d\d\d): \[RDP\] Hardware AVC helper recycled \(pid (\d+) -> (\d+)\) after (\d+) frames, (\d+) open fds, switch ([\d.]+) ms', g):
    t = day + int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000
    near = [d for a, d in gaps if abs(a - t) <= 1.0]
    rs.append((t - t0, int(m[7]), int(m[8]), float(m[9]), max(near) * 1000 if near else -1))
print('recycles: %d' % len(rs))
for r in rs: print('  t%+.1f s: after %d frames, %d fds, switch %.0f ms after spawn, max client gap +-1 s: %.0f ms' % r)
inwin = sorted(d for a, d in gaps if t0 <= a)
if inwin:
    print('client gaps after t0: n=%d median %.0f ms p99 %.0f ms max %.0f ms; >100 ms: %s' % (len(inwin), inwin[len(inwin)//2]*1000, inwin[int(len(inwin)*.99)]*1000, inwin[-1]*1000,
          ', '.join('%.0f@t%+.1f' % (d * 1000, a - t0) for a, d in gaps if a >= t0 and d > 0.1)))
print('failures: %s' % (re.findall(r'failed during .*', g) or 'none'))
