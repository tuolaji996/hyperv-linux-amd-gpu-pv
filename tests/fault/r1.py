#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""r1.py <label>...: R1 bitrate analysis. Server: session-close statistics (whole session, hardware + x264 summed).
Client: AVC PDUs (WireToSurface1 bitmapDataLength) received in the measurement window t_page+5 .. t_page+MOTION
(steady state: the page is static except the one animated element)."""
import datetime, os, re, sys
R = os.path.join(os.environ['GPUPV_WORK'], 'results/next/fault/runs') + '/'
print('| run | pictures main/aux (server, whole session) | kB main/aux | avg B per main / per aux | client window: s, PDUs, PDU/s, kB, Mbit/s, avg B/PDU | client PDU size median / max |')
print('|---|---|---|---|---|---|')
for L in sys.argv[1:]:
    O = R + L
    g = open(O + '/grd.log', errors='ignore').read()
    env = dict(l.split('=', 1) for l in open(O + '/env').read().splitlines() if '=' in l)
    motion = float(env.get('MOTION', 6))
    n = a = kb = akb = 0
    for m in re.finditer(r'AVC (hardware|x264): (\d+) (?:frames|pictures) \((\d+) aux\), (\d+) kB \((\d+) kB aux\)', g):
        n += int(m.group(2)); a += int(m.group(3)); kb += int(m.group(4)); akb += int(m.group(5))
    mains = n - a
    tp = float(open(O + '/t_page').read())
    day = datetime.datetime.fromtimestamp(tp).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
    w0, w1 = tp + 5, tp + motion
    sizes = []
    for l in open(O + '/client.log', errors='ignore'):
        if 'RecvWireToSurface1Pdu' in l:
            m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l)
            if not m: continue
            t = day + int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) + int(m[4]) / 1000
            if w0 <= t <= w1: sizes.append(int(l.split()[-1]))
    d = w1 - w0; tot = sum(sizes); ss = sorted(sizes)
    print('| %s | %d / %d | %d / %d | %d / %d | %.0f s, %d, %.1f, %d, %.2f, %d | %d / %d |' % (
        L, mains, a, kb - akb, akb, (kb - akb) * 1000 // max(mains, 1), akb * 1000 // max(a, 1),
        d, len(sizes), len(sizes) / d, tot // 1000, tot * 8 / d / 1e6, tot // max(len(sizes), 1),
        ss[len(ss) // 2] if ss else 0, ss[-1] if ss else 0))
