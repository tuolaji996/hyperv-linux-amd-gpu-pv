#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Test only: mock gnome-remote-desktop daemon for gpupv-test-grd.service.
#   mock-grd.py --role stock|custom [--headless] [--rdp-port N]
# Owns the D-Bus name GPUPV_MOCK_BUSNAME (default org.gpupv.TestGrd) on the session bus (so the test unit
# can be Type=dbus like the live one), listens on the RDP port and answers the X.224 Connection Request
# with an RDP_NEG_RSP (SSL) followed by a TLS handshake (test certificate GPUPV_MOCK_CERT/KEY).
# Behaviour (role custom only) from the file GPUPV_MOCK_BEHAVIOUR (re-read at every start; lines
# '<behaviour>', '<GPUPV_MODE>:<behaviour>' or '<GPUPV_MODE>/<scheme>:<behaviour>'):
#   healthy        normal
#   exit           exits 1 immediately (before the bus name)
#   crash3         healthy for 3 s, then exits 1
#   hang-nolisten  takes the bus name but never opens the port
#   nobus          listens but never takes the bus name (start timeout)
# A connection whose first bytes are b"GPUPV-SESSION" simulates a client session: with GRD_AVC_HW_HELPER
# set, the helper is spawned (and logged like the real daemon) unless GPUPV_MOCK_HELPER_FAIL names an
# existing file, in which case the real daemon's failure/fallback messages are logged instead.
import os, sys, socket, ssl, struct, subprocess, threading, time
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

args = sys.argv[1:]
if "--version" in args or "--help" in args:
    print("GNOME Remote Desktop 50.2 (gpupv mock)"); sys.exit(0)
role = args[args.index("--role") + 1] if "--role" in args else "stock"
port = int(args[args.index("--rdp-port") + 1]) if "--rdp-port" in args else 3393
busname = os.environ.get("GPUPV_MOCK_BUSNAME", "org.gpupv.TestGrd")
behaviour = "healthy"
if role == "custom":
    try:
        # lines "<behaviour>" or "<GPUPV_MODE>:<behaviour>"; a mode-specific line wins
        for line in open(os.environ["GPUPV_MOCK_BEHAVIOUR"]).read().split():
            m, _, b = line.rpartition(":")
            configured_mode = os.environ.get("GPUPV_MODE")
            scheme = os.environ.get("GRD_AVC_HW_REF_SCHEME", "2")
            if m in (configured_mode, f"{configured_mode}/{scheme}"):
                behaviour = b; break
            if not m:
                behaviour = b
    except (KeyError, OSError):
        pass
def log(msg):
    print(msg, file=sys.stderr, flush=True)
mode = os.environ.get("GPUPV_MODE", "-")
log("mock-grd: role=%s behaviour=%s pid=%d GPUPV_MODE=%s GRD_AVC_HW_HELPER=%s REF_SCHEME=%s AVC420=%s GALLIUM_DRIVER=%s" % (
    role, behaviour, os.getpid(), mode, os.environ.get("GRD_AVC_HW_HELPER"), os.environ.get("GRD_AVC_HW_REF_SCHEME"),
    os.environ.get("GRD_AVC_HW_AVC420"), os.environ.get("GALLIUM_DRIVER")))
if behaviour == "exit":
    log("mock-grd: simulated immediate failure"); sys.exit(1)

helpers = []
def session(conn):
    hw = os.environ.get("GRD_AVC_HW_HELPER")
    if hw and os.access(hw, os.X_OK):
        fail = os.environ.get("GPUPV_MOCK_HELPER_FAIL")
        if fail and os.path.exists(fail):
            log("[RDP] Hardware AVC helper (pid 4242) failed during initialization after 0 pictures (helper exited with status 1), failure 5/5. Hardware encoding disabled for this session")
        else:
            p = subprocess.Popen([hw, "1920", "1088", "60", "22", "/dev/dri/renderD128", "2", os.environ.get("GRD_AVC_HW_REF_SCHEME", "2")])
            helpers.append(p)
            log("[RDP] Hardware AVC helper started (pid %d, 1920x1088, 2 pictures per frame, reference scheme 2: aux long-term), switch 50.0 ms after spawn" % p.pid)
    try:
        while conn.recv(4096):
            pass
    except OSError:
        pass
    for p in helpers:
        p.terminate(); p.wait()
    if hw:
        log("[RDP] AVC encode session closed (AVC444v2, reference scheme 2): 100 hardware pictures (50 aux, 900 kB), 0 x264 pictures, 2 helper starts, 1 recycles, 0 init failures, 0 timeouts, 0 other failures, max 40 open fds in a helper, hardware latency median 4.00 ms, p99 9.00 ms")
    helpers.clear()

def handle(conn):
    try:
        conn.settimeout(10)
        first = conn.recv(13, socket.MSG_PEEK)
        if first.startswith(b"GPUPV-SESSION"):
            conn.recv(13); conn.settimeout(None); session(conn); return
        hdr = conn.recv(4)
        if len(hdr) < 4 or hdr[0] != 3:
            return
        conn.recv(struct.unpack(">H", hdr[2:4])[0] - 4)
        neg = struct.pack("<BBHI", 0x02, 0x00, 8, 0x00000001)  # RDP_NEG_RSP: PROTOCOL_SSL
        x224 = bytes([6 + len(neg), 0xD0, 0, 0, 0, 0, 0]) + neg
        conn.sendall(struct.pack(">BBH", 3, 0, 4 + len(x224)) + x224)
        ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        ctx.load_cert_chain(os.environ["GPUPV_MOCK_CERT"], os.environ["GPUPV_MOCK_KEY"])
        t = ctx.wrap_socket(conn, server_side=True)
        t.recv(1)
        t.close()
    except Exception as e:
        log("mock-grd: connection: %s" % e)
    finally:
        try: conn.close()
        except OSError: pass

def listen():
    loopback = os.environ.get("GPUPV_MOCK_LOOPBACK") == "1"
    s = socket.socket(socket.AF_INET if loopback else socket.AF_INET6, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    if not loopback:
        s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
    s.bind(("127.0.0.1" if loopback else "::", port)); s.listen(5)
    log(f"RDP server started on port {s.getsockname()[1]}")
    while True:
        c, _ = s.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()

def start_listening():
    if behaviour != "hang-nolisten":
        threading.Thread(target=listen, daemon=True).start()
    if behaviour == "crash3":
        def crash():
            time.sleep(3); log("mock-grd: simulated crash"); os._exit(1)
        threading.Thread(target=crash, daemon=True).start()

loop = GLib.MainLoop()
def on_name(conn, name):
    log("mock-grd: acquired bus name %s" % name)
def on_lost(conn, name):
    log("mock-grd: lost bus name %s" % name); os._exit(1)
if behaviour != "nobus":
    Gio.bus_own_name(Gio.BusType.SESSION, busname, Gio.BusNameOwnerFlags.NONE, None, on_name, on_lost)
start_listening()
GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, 15, lambda: (log("mock-grd: SIGTERM"), loop.quit(), False)[-1])
loop.run()
for p in helpers:
    p.terminate()
