#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Protocol driver for grd-vaenc-next (protocol v3 + FEATURE_REF_SCHEME), adapted from
helper444/helper_test444.py. Drives the helper like gnome-remote-desktop does.

usage: helper_test.py [options] <WxH surface size> <pairs file> <plan file>
  pairs file: all main+aux NV12 pairs of the sources (vaenc-seq --dump-pairs), plan: tools/mkplan.py
  output (plan.h format, one line per picture "<src> <frame> <view> <idr>")
options:
  --periods 1,60,60   source periods (pairs per source in the pairs file)
  --scheme N          reference scheme argument (default 2)
  --out F             write the Annex B stream (all pictures, in order) to F
  --csv F             per-picture: index,view,bytes,keyframe,latency_ms,n_open_fds
  --pace FPS          pace requests (per picture)
  --restart-every N   replace the helper every N pictures (fresh helper starts with an IDR; the
                      plan's next picture is sent with the force-IDR flag as grd does on a switch)
  --timeout S         per-picture response timeout (default 2 s) -> counted as a hang, helper killed,
                      a new helper is started and the run continues
  --helper PATH       helper executable (default ../helper-ns.sh)
  --args-override     raw argv list (comma separated) instead of the normal arguments (error tests)
Prints one summary line; latency percentiles over all answered pictures (helper start excluded).
"""
import argparse, mmap, os, select, socket, struct, subprocess, sys, time

D = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('size'); ap.add_argument('pairs'); ap.add_argument('plan')
ap.add_argument('--periods', default='1,60,60'); ap.add_argument('--scheme', default='2')
ap.add_argument('--out'); ap.add_argument('--csv'); ap.add_argument('--pace', type=float, default=0)
ap.add_argument('--restart-every', type=int, default=0); ap.add_argument('--timeout', type=float, default=2.0)
ap.add_argument('--helper', default=os.path.join(D, '..', 'helper-ns.sh'))
ap.add_argument('--args-override'); ap.add_argument('--max-pictures', type=int, default=0)
ap.add_argument('--pictures', default='2', help='pictures per frame (1 = AVC420)')
a = ap.parse_args()

w, h = map(int, a.size.split('x'))
psz = w * h * 3 // 2
MAGIC = 0x56414833
RESP = struct.Struct('<IiIIIIIIII8x')
periods = [int(x) for x in a.periods.split(',')]
offsets = [sum(periods[:i]) for i in range(len(periods))]
plan = [tuple(map(int, l.split())) for l in open(a.plan) if l.strip()]
if a.max_pictures: plan = plan[:a.max_pictures]

shm = os.memfd_create('nv12')
os.ftruncate(shm, psz * 2)
mm = mmap.mmap(shm, psz * 2)
pairs = open(a.pairs, 'rb')
env = dict(os.environ, GALLIUM_DRIVER='d3d12', LIBVA_DRIVER_NAME='d3d12', D3D12_VIDEO_ENC_ASYNC_DEPTH='1')

def recv_full(sock, n, timeout):
    buf = b''
    end = time.time() + timeout
    while len(buf) < n:
        left = end - time.time()
        if left <= 0 or not select.select([sock], [], [], left)[0]:
            return None
        c = sock.recv(n - len(buf))
        if not c: return b''
        buf += c
    return buf

def resp(sock, timeout):
    hd = recv_full(sock, RESP.size, timeout)
    if not hd: return hd
    r = RESP.unpack(hd)
    data = recv_full(sock, r[2], timeout) if r[2] else b''
    return r, data

class Helper:
    def __init__(self):
        sa, sb = socket.socketpair(socket.AF_UNIX, socket.SOCK_STREAM)
        def child_setup():
            s2 = os.dup(sb.fileno()); m2 = os.dup(shm)
            while s2 < 10: s2 = os.dup(s2)
            while m2 < 10: m2 = os.dup(m2)
            os.dup2(s2, 3); os.dup2(m2, 4)
            os.set_inheritable(3, True); os.set_inheritable(4, True)
        argv = a.args_override.split(',') if a.args_override else \
            [str(w), str(h), '60', '22', '/dev/dri/renderD128', a.pictures, a.scheme]
        t0 = time.time()
        self.p = subprocess.Popen([a.helper] + argv, env=env, preexec_fn=child_setup, close_fds=False,
                                  stderr=subprocess.PIPE)
        sb.close()
        self.sock = sa
        r = resp(sa, 20)
        self.init_ms = 1000 * (time.time() - t0)
        self.ready = r
        if not r or r[0][0] != MAGIC or r[0][1] != 0:
            err = ''
            try:
                self.p.kill(); err = self.p.stderr.read().decode(errors='ignore')[-300:]
            except Exception: pass
            raise RuntimeError(f'helper init failed: {r and r[0]} {err.strip()}')
    def close(self, kill=False):
        if kill: self.p.kill()
        else: self.sock.close()
        self.p.wait()
        try: self.sock.close()
        except Exception: pass

try:
    hp = Helper()
except RuntimeError as e:
    print(e); sys.exit(1)
hdr = hp.ready[0]
print(f'init_ms={hp.init_ms:.0f} version={hdr[4]} n_pictures={hdr[5]} features={hdr[6]:#x} '
      f'ref_scheme={hdr[9] if hdr[6] & 8 else "n/a"} n_open_fds={hdr[7]} fd_limit={hdr[8]}', flush=True)

out = open(a.out, 'wb') if a.out else None
csv = open(a.csv, 'w') if a.csv else None
if csv: csv.write('index,view,bytes,keyframe,latency_ms,n_open_fds\n')
lat = []; sizes = {0: [], 1: []}; keys = 0; hangs = []; errors = 0; fds = hdr[7]; max_fds = fds
restarts = 0; since_start = 0; force_next_idr = False
cur_pair = None
tstart = time.time()
for i, (src, frame, view, idr) in enumerate(plan):
    pidx = offsets[src] + frame % periods[src]
    if pidx != cur_pair:
        pairs.seek(pidx * 2 * psz); mm.seek(0); mm.write(pairs.read(2 * psz)); cur_pair = pidx
    if a.restart_every and since_start >= a.restart_every:
        hp.close(); hp = Helper(); restarts += 1; since_start = 0
    if a.pace:
        d = tstart + i / a.pace - time.time()
        if d > 0: time.sleep(d)
    flags = (1 if (idr or force_next_idr) else 0) | (2 if view == 1 else 0)
    force_next_idr = False
    t = time.perf_counter()
    hp.sock.sendall(struct.pack('<II', MAGIC, flags))
    r = resp(hp.sock, a.timeout)
    if r is None or r == b'' or r[0][1] != 0:
        if r is None: hangs.append(i)
        else: errors += 1; print('encode error at', i, r and r[0][1], file=sys.stderr)
        hp.close(kill=True); hp = Helper(); restarts += 1; since_start = 0
        force_next_idr = True
        continue
    ms = (time.perf_counter() - t) * 1000
    since_start += 1
    fds = r[0][7]; max_fds = max(max_fds, fds)
    lat.append(ms); sizes[view].append(len(r[1])); keys += r[0][3] & 1
    if out: out.write(r[1])
    if csv: csv.write(f'{i},{"MA"[view]},{len(r[1])},{r[0][3] & 1},{ms:.3f},{fds}\n')
dt = time.time() - tstart
hp.close()
s = sorted(lat); n = len(s)
q = lambda p: s[min(n - 1, int(n * p))]
msg = (f'{a.size} scheme={a.scheme} pictures={n} hangs={len(hangs)}{hangs[:10] if hangs else ""} errors={errors} '
       f'restarts={restarts} fps={n/dt:.1f} latency_ms: median={q(0.5):.2f} p95={q(0.95):.2f} p99={q(0.99):.2f} '
       f'max={s[-1]:.2f} keyframes={keys} max_open_fds={max_fds}')
for v in (0, 1):
    if sizes[v]:
        msg += f' {"MA"[v]}: n={len(sizes[v])} avg_bytes={sum(sizes[v])/len(sizes[v]):.0f}'
print(msg)
