#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""procmon.py <daemon pid> <out dir>: samples the process tree below the test daemon every 0.2 s.
$O/procs.log : "<epoch> <pid> <ppid> <state> <comm> <nfds>" for every descendant (only when something
               changed, plus every 2 s), and "<epoch> GRD fds=<n> shm=<memfds named grd-avc-main-picture>"
$O/leftover  : after the daemon exited (+3 s): every helper-like pid ever seen that still exists, and
               any zombie seen during the run."""
import os, sys, time

gp = int(sys.argv[1]); O = sys.argv[2]
out = open(os.path.join(O, 'procs.log'), 'a', buffering=1)

def stat(pid):
    try:
        s = open('/proc/%d/stat' % pid).read()
        comm = s[s.index('(') + 1:s.rindex(')')]
        f = s[s.rindex(')') + 2:].split()
        return comm, f[0], int(f[1]), int(f[19])
    except Exception:
        return None

def nfds(pid):
    try: return len(os.listdir('/proc/%d/fd' % pid))
    except Exception: return -1

def shm(pid):
    n = 0
    try:
        for fd in os.listdir('/proc/%d/fd' % pid):
            try:
                if 'grd-avc-main-picture' in os.readlink('/proc/%d/fd/%s' % (pid, fd)): n += 1
            except OSError: pass
    except Exception: return -1
    return n

seen = {}; zombies = {}; last = None; last_full = 0
while True:
    st = stat(gp)
    if st is None or st[1] == 'Z': break
    pp = {}
    for d in os.listdir('/proc'):
        if d.isdigit():
            s = stat(int(d))
            if s: pp[int(d)] = s
    desc = []; frontier = [gp]
    while frontier:
        p = frontier.pop()
        for c, s in pp.items():
            if s[2] == p and c not in desc:
                desc.append(c); frontier.append(c)
    now = time.time()
    rows = []
    for c in sorted(desc):
        comm, state, ppid, start = pp[c]
        if c not in seen: seen[c] = (comm, start)
        else: seen[c] = (comm if comm not in ('sh', 'unshare', 'helper-ns.sh') else seen[c][0], start)
        if state == 'Z': zombies[(c, seen[c][0])] = (zombies.get((c, seen[c][0]), (now, now))[0], now)
        rows.append('%d %d %s %s %d' % (c, ppid, state, comm, nfds(c)))
    key = ' | '.join(r.rsplit(' ', 1)[0] for r in rows)
    if key != last or now - last_full > 2:
        out.write('%.3f GRD fds=%d shm=%d\n' % (now, nfds(gp), shm(gp)))
        for r in rows: out.write('%.3f %s\n' % (now, r))
        last = key; last_full = now
    time.sleep(0.2)
t_exit = time.time()
out.write('%.3f GRD exited\n' % t_exit)
time.sleep(3)
with open(os.path.join(O, 'leftover'), 'w') as f:
    for pid, (comm, start) in sorted(seen.items()):
        s = stat(pid)
        if s and s[3] == start:
            f.write('STILL ALIVE pid=%d comm=%s state=%s ppid=%d\n' % (pid, s[0], s[1], s[2]))
    for z, (t0, t1) in sorted(zombies.items()):
        f.write('ZOMBIE seen during run: pid=%d comm=%s for %.1f s (%.3f .. %.3f)\n' % (z[0], z[1], t1 - t0, t0, t1))
    f.write('descendants seen: %s\n' % ' '.join('%d:%s' % (p, c) for p, (c, s) in sorted(seen.items())))
