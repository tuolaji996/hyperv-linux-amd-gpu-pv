# SPDX-License-Identifier: GPL-2.0-or-later
"""Test rig: private headless GNOME Shell + test grd (port 3392) + GTK4 clipboard
agent + scripted CLIPRDR client. Must run inside its own `dbus-run-session`.

Isolation: XDG_RUNTIME_DIR=$CLIP_TEST_ROOT/run for shell, grd and agent (wayland
socket, grd's FUSE clipboard mount and gnome-shell's runtime files never land in
/run/user/1000); PipeWire is reached via PIPEWIRE_RUNTIME_DIR. grd settings use
the keyfile backend in $CLIP_TEST_ROOT/config, the shell uses the memory backend.
Only PIDs started here are ever signalled.
"""
import os, queue, re, signal, subprocess, threading, time

HOME = os.path.expanduser("~")
# CLIP_TEST_ROOT: work dir of the clipboard rig (prefix-<variant>/ builds, run/, config/, grd-test-data/, results/,
# tests/png2dib/ input images). The harness files themselves are next to this file.
CF = os.environ["CLIP_TEST_ROOT"]
HARNESS = os.path.dirname(os.path.abspath(__file__))
RUN = f"{CF}/run"
LOCK = os.path.join(os.environ.get("GPUPV_WORK", "/nonexistent"), "BENCH_RUNNING")
PIDFILE = f"{CF}/results/pids.txt"


def bench_locked():
    return os.path.exists(LOCK)


class Proc:
    """Line-oriented child with stdout reader thread."""

    def __init__(self, name, argv, env, log, stdin=False):
        self.name = name
        self.log = open(log, "a", buffering=1)
        self.q = queue.Queue()
        self.last_formats = {}
        self.p = subprocess.Popen(argv, env=env, stdin=subprocess.PIPE if stdin else subprocess.DEVNULL,
                                  stdout=subprocess.PIPE, stderr=self.log, text=True, bufsize=1,
                                  start_new_session=True)
        with open(PIDFILE, "a") as f:
            f.write(f"{time.strftime('%H:%M:%S')} {name} {self.p.pid}\n")
        self.t = threading.Thread(target=self._reader, daemon=True)
        self.t.start()

    def _reader(self):
        for line in self.p.stdout:
            line = line.rstrip("\n")
            self.log.write(f"[{time.monotonic():.3f}] OUT {line}\n")
            if line.startswith("SFORMATLIST"):
                fm = {}
                parts = line.split(" ", 2)
                if len(parts) == 3 and parts[2]:
                    for item in parts[2].split(";"):
                        fid, _, name = item.partition(":")
                        fm[int(fid, 16)] = name
                self.last_formats = fm
            self.q.put((time.monotonic(), line))
        self.q.put((time.monotonic(), None))

    def send(self, line):
        self.log.write(f"[{time.monotonic():.3f}] IN  {line}\n")
        self.p.stdin.write(line + "\n")
        self.p.stdin.flush()

    def drain(self):
        while True:
            try:
                self.q.get_nowait()
            except queue.Empty:
                return

    def expect(self, pattern, timeout):
        """Wait for a stdout line matching regex; returns (t, match) or (None, None)."""
        rx = re.compile(pattern)
        end = time.monotonic() + timeout
        while True:
            left = end - time.monotonic()
            if left <= 0:
                return None, None
            try:
                t, line = self.q.get(timeout=left)
            except queue.Empty:
                return None, None
            if line is None:
                return None, None
            m = rx.search(line)
            if m:
                return t, m

    def alive(self):
        return self.p.poll() is None

    def stop(self, sig=signal.SIGTERM, wait=5):
        if self.p.poll() is None:
            try:
                os.kill(self.p.pid, sig)
            except ProcessLookupError:
                pass
            try:
                self.p.wait(wait)
            except subprocess.TimeoutExpired:
                os.kill(self.p.pid, signal.SIGKILL)
                self.p.wait(5)


class Rig:
    def __init__(self, variant, outdir, debug=True):
        self.variant = variant
        self.out = outdir
        os.makedirs(outdir, exist_ok=True)
        os.makedirs(RUN, exist_ok=True)
        os.chmod(RUN, 0o700)
        self.procs = []
        base = dict(os.environ)
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "GALLIUM_DRIVER", "LIBVA_DRIVER_NAME", "GSK_RENDERER"):
            base.pop(k, None)
        base.update(XDG_RUNTIME_DIR=RUN,
                    PIPEWIRE_RUNTIME_DIR=base.get("PIPEWIRE_RUNTIME_DIR", f"/run/user/{os.getuid()}"),
                    GALLIUM_DRIVER="llvmpipe", LIBGL_ALWAYS_SOFTWARE="1")
        self.base = base
        self.debug = debug
        self.grd = self.shell = self.agent = self.client = None

    def start_server(self):
        if bench_locked():
            raise RuntimeError("benchmark lock present")
        if self.port_listeners():
            raise RuntimeError("the isolated clipboard test port 3392 is already in use")
        env = dict(self.base, GSETTINGS_BACKEND="memory")
        self.shell = Proc("gnome-shell", ["gnome-shell", "--headless", "--wayland-display", "wayland-clipsrv",
                                          "--no-x11"], env, f"{self.out}/shell.log")
        self.procs.append(self.shell)
        for _ in range(100):
            if os.path.exists(f"{RUN}/wayland-clipsrv"):
                break
            time.sleep(0.1)
        time.sleep(2)
        genv = dict(self.base, XDG_DATA_HOME=f"{CF}/grd-test-data", XDG_CONFIG_HOME=f"{CF}/config",
                    GSETTINGS_BACKEND="keyfile")
        genv.pop("GALLIUM_DRIVER", None)
        if self.debug:
            genv["G_MESSAGES_DEBUG"] = "all"
        self.grd = Proc("grd", [f"{CF}/prefix-{self.variant}/libexec/gnome-remote-desktop-daemon",
                                "--headless", "--rdp-port", "3392"], genv, f"{self.out}/grd.log")
        self.procs.append(self.grd)
        aenv = dict(self.base, WAYLAND_DISPLAY="wayland-clipsrv", GDK_BACKEND="wayland", GSK_RENDERER="cairo",
                    GSETTINGS_BACKEND="memory")
        self.agent = Proc("agent", ["python3", "-I", f"{HARNESS}/clipagent.py"], aenv,
                          f"{self.out}/agent.log", stdin=True)
        self.procs.append(self.agent)
        t, m = self.agent.expect(r"AGENT_READY", 20)
        if not t:
            raise RuntimeError("agent did not start")
        # wait for grd to listen
        for _ in range(100):
            if f"pid={self.grd.p.pid}," in self.port_listeners():
                return
            time.sleep(0.2)
        raise RuntimeError("grd not listening on 3392")

    @staticmethod
    def port_listeners():
        return subprocess.check_output(["ss", "-ltnHp", "sport = :3392"], text=True)

    def connect_client(self, caps="0x3E"):
        if f"pid={self.grd.p.pid}," not in self.port_listeners():
            raise RuntimeError("the listener is not the isolated test daemon")
        env = dict(self.base)
        self.client = Proc("cliprobe", [f"{HARNESS}/cliprobe", "127.0.0.1", "3392", "cliptest",
                                        f"{CF}/grd-test-data/test-password", caps], env, f"{self.out}/client.log", stdin=True)
        self.procs.append(self.client)
        t, m = self.client.expect(r"READY|CONNECT_FAILED", 40)
        if not t or "FAILED" in m.group(0):
            raise RuntimeError("client did not connect")
        time.sleep(1.0)
        return self.client

    def grd_stats(self):
        pid = self.grd.p.pid
        try:
            rss = int(re.search(r"VmRSS:\s+(\d+)", open(f"/proc/{pid}/status").read()).group(1))
            nfd = len(os.listdir(f"/proc/{pid}/fd"))
            nthr = len(os.listdir(f"/proc/{pid}/task"))
        except Exception:
            return None
        return dict(rss_kb=rss, fds=nfd, threads=nthr)

    def shutdown(self):
        for p in reversed(self.procs):
            try:
                if p.name in ("agent", "cliprobe") and p.alive():
                    try:
                        p.send("quit")
                    except Exception:
                        pass
                    time.sleep(0.3)
                p.stop()
            except Exception:
                pass
        for f in os.listdir(RUN):
            if f.startswith("wayland-clipsrv"):
                try:
                    os.unlink(f"{RUN}/{f}")
                except OSError:
                    pass
