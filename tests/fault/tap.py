#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""tap.py: test-only transparent proxy between gnome-remote-desktop and grd-vaenc-helper (protocol v3).

Used as GRD_AVC_HW_HELPER. grd passes its environment to the helper, so the TAP_* variables are set
through GRD_ENV of the harness. The proxy
  - starts the real helper (TAP_REAL, default helper-next/helper-ns.sh) as its child with its own socket
    as fd 3 and grd's shared memory as fd 4 (unchanged); the child gets PR_SET_PDEATHSIG=SIGKILL, so it
    dies when grd SIGKILLs the proxy (even when the child is stopped);
  - relays every request/response unchanged and logs it with a CLOCK_REALTIME timestamp to
    $TAP_LOG_DIR/tap.<pid>.log:  "<epoch> REQ <M|A>" / "<epoch> RSP <M|A> status=<s> size=<n> key=<0|1>";
  - optional fault, armed by the existence of the file $TAP_ARM (deleted when it fires, so only once):
      TAP_MODE=dual_aux : the next AUX request that arrives <= TAP_DUAL_GAP_MS (default 5) after the
                          response to a MAIN request (= second half of a dual frame) is forwarded and the
                          real helper is SIGSTOPped right after it  -> aux request times out in grd
      TAP_MODE=aux_only : same, for the next AUX request arriving > 30 ms after the last MAIN response
                          (= frame upgrade, auxiliary view only)
      TAP_MODE=main     : the next MAIN request
"""
import ctypes, os, select, signal, socket, struct, sys, time

REAL = os.environ.get('TAP_REAL') or os.path.join(os.environ['GPUPV_WORK'], 'helper-next/helper-ns.sh')
LOGDIR = os.environ.get('TAP_LOG_DIR', '/tmp')
ARM = os.environ.get('TAP_ARM', '')
MODE = os.environ.get('TAP_MODE', 'dual_aux')
DUAL_GAP = float(os.environ.get('TAP_DUAL_GAP_MS', '5')) / 1000

log = open(os.path.join(LOGDIR, 'tap.%d.log' % os.getpid()), 'a', buffering=1)
def L(s): log.write('%.6f %s\n' % (time.time(), s))

up = socket.socket(fileno=3)            # to grd
a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_STREAM)
pid = os.fork()
if pid == 0:
    libc = ctypes.CDLL(None, use_errno=True)
    libc.prctl(1, signal.SIGKILL)       # PR_SET_PDEATHSIG
    os.dup2(b.fileno(), 3)              # dup2 clears CLOEXEC; fd 4 (shm) is inherited unchanged
    os.set_inheritable(4, True)
    os.execv(REAL, [REAL] + sys.argv[1:])
b.close()
L('START child=%d args=%s mode=%s' % (pid, ' '.join(sys.argv[1:]), MODE))

def recv_exact(s, n):
    buf = b''
    while len(buf) < n:
        d = s.recv(n - len(buf))
        if not d: return None
        buf += d
    return buf

last_main_rsp = 0.0
outstanding = []
ready = False
try:
    while True:
        r, _, _ = select.select([up, a], [], [])
        if a in r:
            hdr = recv_exact(a, 48)
            if hdr is None: L('EOF from helper'); break
            magic, status, size, flags = struct.unpack('<IiII', hdr[:16])
            body = recv_exact(a, size) if size else b''
            if size and body is None: L('EOF from helper in body'); break
            if not ready:
                ready = True; L('READY status=%d' % status)
            else:
                v = outstanding.pop(0) if outstanding else '?'
                L('RSP %s status=%d size=%d key=%d' % (v, status, size, flags & 1))
                if v == 'M': last_main_rsp = time.time()
            up.sendall(hdr + body)
        if up in r:
            rq = recv_exact(up, 8)
            if rq is None: L('EOF from grd'); break
            magic, flags = struct.unpack('<II', rq)
            v = 'A' if flags & 2 else 'M'
            now = time.time()
            L('REQ %s' % v)
            fire = False
            if ARM and os.path.exists(ARM):
                if MODE == 'dual_aux' and v == 'A' and now - last_main_rsp <= DUAL_GAP: fire = True
                elif MODE == 'aux_only' and v == 'A' and now - last_main_rsp > 0.030: fire = True
                elif MODE == 'main' and v == 'M': fire = True
            outstanding.append(v)
            a.sendall(rq)
            if fire:
                # with helper-bwrap.sh the real helper is bwrap's child: stop the helper itself
                tgt = pid
                try:
                    if open('/proc/%d/comm' % pid).read().strip() == 'bwrap':
                        tgt = int(open('/proc/%d/task/%d/children' % (pid, pid)).read().split()[0])
                except Exception:
                    pass
                os.kill(tgt, signal.SIGSTOP)
                try: os.unlink(ARM)
                except OSError: pass
                L('FAULT SIGSTOP child=%d during %s request (%.1f ms after last MAIN response)' % (tgt, v, (now - last_main_rsp) * 1000))
except Exception as e:
    L('EXC %r' % e)
os._exit(0)
