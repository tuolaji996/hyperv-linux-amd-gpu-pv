#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""restore.py <label>...: when motion stopped (t_page + MOTION, default 6 s) and when the last frame
(for AVC444: the frame upgrade carrying the auxiliary view) reached the client."""
import os, re, sys, time, datetime
for L in sys.argv[1:]:
    O = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out', L)
    stop = float(open(O + '/t_page').read()) + 6
    day = datetime.datetime.fromtimestamp(stop).replace(hour=0, minute=0, second=0, microsecond=0).timestamp()
    fr = []
    for l in open(O + '/client.log', errors='ignore'):
        if 'RecvWireToSurface1Pdu' in l:
            m = re.match(r'\[(\d+):(\d+):(\d+):(\d+)\]', l); h, mi, s, ms = map(int, m.groups())
            fr.append((day + h * 3600 + mi * 60 + s + ms / 1000, int(l.split()[-1])))
    after = [(t - stop, n) for t, n in fr if t > stop - 0.2]
    print('%-22s frames after motion stop (s, bytes): %s' % (L, ' '.join('%+.3f/%d' % x for x in after[-4:])))
