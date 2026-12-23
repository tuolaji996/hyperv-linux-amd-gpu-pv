#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""shot.py <out prefix> <times,comma separated seconds from now> : screenshots of the current (private) session's
monitor through Mutter ScreenCast, without cursor. Writes <prefix>-<i>.png, one per requested time.
A fresh stream is opened per shot (Mutter sends the current frame when a stream starts)."""
import subprocess, sys, time, gi
gi.require_version('Gio', '2.0')
from gi.repository import Gio, GLib

prefix = sys.argv[1]
times = [float(x) for x in sys.argv[2].split(',')]
t_base = time.time()
bus = Gio.bus_get_sync(Gio.BusType.SESSION)

def call(path, iface, method, args, rtype=None):
    return bus.call_sync('org.gnome.Mutter.ScreenCast', path, iface, method, args,
                         GLib.VariantType(rtype) if rtype else None, 0, 10000, None)

def shot(out):
    sess = call('/org/gnome/Mutter/ScreenCast', 'org.gnome.Mutter.ScreenCast', 'CreateSession',
                GLib.Variant('(a{sv})', ({},)), '(o)').unpack()[0]
    stream = call(sess, 'org.gnome.Mutter.ScreenCast.Session', 'RecordMonitor',
                  GLib.Variant('(sa{sv})', ('', {'cursor-mode': GLib.Variant('u', 0)})), '(o)').unpack()[0]
    loop = GLib.MainLoop(); res = {}
    def on_added(c, s, p, i, sig, params):
        node = params.unpack()[0]
        pr = subprocess.run(['gst-launch-1.0', '-q', 'pipewiresrc', 'path=%d' % node, 'num-buffers=1', '!',
                             'videoconvert', '!', 'video/x-raw,format=RGB', '!', 'pngenc', 'compression-level=1', '!',
                             'filesink', 'location=' + out], timeout=8, capture_output=True)
        res['rc'] = pr.returncode
        loop.quit()
    sub = bus.signal_subscribe('org.gnome.Mutter.ScreenCast', 'org.gnome.Mutter.ScreenCast.Stream',
                               'PipeWireStreamAdded', stream, None, 0,
                               lambda *a: GLib.idle_add(lambda: on_added(*a) and False))
    call(sess, 'org.gnome.Mutter.ScreenCast.Session', 'Start', None)
    GLib.timeout_add_seconds(10, loop.quit)
    loop.run()
    bus.signal_unsubscribe(sub)
    try: call(sess, 'org.gnome.Mutter.ScreenCast.Session', 'Stop', None)
    except Exception: pass
    return res.get('rc')

for i, t in enumerate(times):
    d = t_base + t - time.time()
    if d > 0: time.sleep(d)
    try:
        rc = shot('%s-%d.png' % (prefix, i))
    except Exception as e:
        rc = 'err %s' % e
    print('shot %d at +%.1fs rc=%s' % (i, time.time() - t_base, rc), flush=True)
