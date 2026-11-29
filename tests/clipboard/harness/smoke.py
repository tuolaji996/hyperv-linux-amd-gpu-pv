#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rig import Rig, CF

variant = sys.argv[1] if len(sys.argv) > 1 else "stock"
out = f"{CF}/results/smoke-{variant}"
r = Rig(variant, out)
try:
    r.start_server()
    c = r.connect_client()
    a = r.agent
    print("stats", r.grd_stats())
    # s2c
    open(f"{out}/s.txt", "w").write("hello from linux")
    a.send(f"set text/plain;charset=utf-8={out}/s.txt")
    print(a.expect(r"SET", 5)[1].group(0))
    t, m = c.expect(r"SFORMATLIST.*", 10)
    print("client sees:", m and m.group(0))
    c.send(f"paste 13 {out}/s2c.bin")
    t, m = c.expect(r"PASTE.*", 10)
    print(m and m.group(0), open(f"{out}/s2c.bin", "rb").read() if os.path.exists(f"{out}/s2c.bin") else None)
    # c2s
    open(f"{out}/c.u16", "wb").write("hello from windows\r\n".encode("utf-16-le") + b"\0\0")
    c.send(f"offer 13={out}/c.u16")
    t, m = a.expect(r"CHANGED.*", 10)
    print("agent sees:", m and m.group(0))
    a.send(f"get text/plain;charset=utf-8 {out}/c2s.bin")
    t, m = a.expect(r"GOT.*", 10)
    print(m and m.group(0), open(f"{out}/c2s.bin", "rb").read() if os.path.exists(f"{out}/c2s.bin") else None)
    print("stats", r.grd_stats())
finally:
    r.shutdown()
