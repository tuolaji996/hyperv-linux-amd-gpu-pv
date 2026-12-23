#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""sample.py <out dir> <seconds> <shell pid> <daemon pid> <chrome pgid> <app pid> <client pgid> [interval]
Samples every <interval> s (default 1) for <seconds>: cputime (utime+stime ticks) per role, RSS / fds / threads of
daemon, bwrap and helper (grd-vaenc-next), server TCP socket counters of the test port (ss -ti: bytes_sent =
server->client bytes on the wire payload, TCP level). Writes <out>/samples.ndjson and <out>/window.json.
Roles: shell, daemon, bwrap, helper, other_desc (other daemon descendants), chrome (process group), app,
client (process group). Run with seconds=0 to sample until the daemon exits (soak)."""
import json, os, re, subprocess, sys, time

O = sys.argv[1]; DUR = float(sys.argv[2]); SP, GP, HP, AP, CP = map(int, sys.argv[3:8])
IV = float(sys.argv[8]) if len(sys.argv) > 8 else 1.0
LIVE = int(os.environ.get('LIVE_PID', '0') or 0)
PORT = int(os.environ.get('GPUPV_TEST_PORT', '3391'))
HZ = os.sysconf('SC_CLK_TCK')

def stat(pid):
    try:
        s = open('/proc/%d/stat' % pid).read()
        f = s[s.rindex(')') + 2:].split()
        return s[s.index('(') + 1:s.rindex(')')], int(f[1]), int(f[2]), int(f[11]) + int(f[12]), int(f[17])
    except Exception:
        return None   # comm, ppid, pgrp, ticks, nthreads

def status_rss(pid):
    try:
        for l in open('/proc/%d/status' % pid):
            if l.startswith('VmRSS'): return int(l.split()[1]) // 1024
    except Exception: pass
    return -1

def nfds(pid):
    try: return len(os.listdir('/proc/%d/fd' % pid))
    except Exception: return -1

def sockbytes():
    try:
        out = subprocess.run(['ss', '-Htin', 'state', 'established', f'( sport = :{PORT} )'], capture_output=True, text=True, timeout=5).stdout
    except Exception: return -1, -1, 0
    s = [int(x) for x in re.findall(r'bytes_sent:(\d+)', out)]; r = [int(x) for x in re.findall(r'bytes_received:(\d+)', out)]
    n = len(re.findall(r'bytes_sent', out))
    return sum(s), sum(r), n

def sample():
    pp = {}
    for d in os.listdir('/proc'):
        if d.isdigit():
            st = stat(int(d))
            if st: pp[int(d)] = st
    desc = []; fr = [GP]
    while fr:
        p = fr.pop()
        for c, s in pp.items():
            if s[1] == p and c not in desc: desc.append(c); fr.append(c)
    t = {'shell': 0, 'daemon': 0, 'bwrap': 0, 'helper': 0, 'other_desc': 0, 'chrome': 0, 'app': 0, 'client': 0}
    procs = {}
    for pid, (comm, ppid, pgrp, ticks, nth) in pp.items():
        role = None
        if pid == SP: role = 'shell'
        elif pid == GP: role = 'daemon'
        elif pid in desc: role = 'helper' if comm == 'grd-vaenc-next' else 'bwrap' if comm == 'bwrap' else 'other_desc'
        elif pgrp == HP: role = 'chrome'
        elif pid == AP: role = 'app'
        elif pgrp == CP: role = 'client'
        if role:
            t[role] += ticks
            if role in ('daemon', 'helper', 'bwrap', 'shell'):
                procs['%s:%d' % (role, pid)] = {'ticks': ticks, 'rss': status_rss(pid), 'fds': nfds(pid), 'thr': nth}
    sb, rb, ns = sockbytes()
    live = None
    if LIVE: 
        st = stat(LIVE); live = st[3] if st else None
    try: psi = int(open('/proc/pressure/cpu').readline().split('total=')[1])
    except Exception: psi = None
    return {'live_ticks': live, 'psi_some_total_us': psi, 't': time.time(), 'ticks': t, 'procs': procs, 'sock_sent': sb, 'sock_recv': rb, 'nsock': ns,
            'load': open('/proc/loadavg').read().split()[:3]}

f = open(os.path.join(O, 'samples.ndjson'), 'a', buffering=1)
s0 = sample(); f.write(json.dumps(s0) + '\n'); T0 = s0['t']
while True:
    nxt = T0 + IV * (int((time.time() - T0) / IV) + 1)
    if DUR > 0 and nxt > T0 + DUR + 1e-3: nxt = T0 + DUR
    time.sleep(max(0, nxt - time.time()))
    s = sample(); f.write(json.dumps(s) + '\n')
    if DUR > 0 and s['t'] >= T0 + DUR - 0.01: break
    if DUR <= 0 and stat(GP) is None: break
json.dump({'T0': T0, 'T1': s['t'], 'hz': HZ}, open(os.path.join(O, 'window.json'), 'w'))
