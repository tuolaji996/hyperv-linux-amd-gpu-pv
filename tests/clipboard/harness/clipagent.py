#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-2.0-or-later
"""Wayland clipboard agent for the private test desktop (GTK4, real Wayland
data-device client, i.e. the same path a GNOME app uses).

Driven line by line on stdin, answers on stdout:
  set <mime>=<file> [<mime>=<file> ...]  -> SET ok n
  get <mime> <outfile>                    -> GOT ok <bytes> <ms> | GOT fail <err> <ms>
  formats                                 -> FORMATS mime;mime;...
  texture <pngfile>                       -> SET ok texture  (GdkTexture: GTK picks the mime set)
  quit
"""
import sys, time, gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gtk, Gdk, GLib, Gio

app = Gtk.Application(application_id="org.clipfix.Agent", flags=Gio.ApplicationFlags.NON_UNIQUE)
state = {}


def out(*a):
    print(*a, flush=True)


def clipboard():
    return Gdk.Display.get_default().get_clipboard()


def do_set(args):
    provs = []
    for a in args:
        mime, path = a.rsplit("=", 1)
        data = open(path, "rb").read()
        provs.append(Gdk.ContentProvider.new_for_bytes(mime, GLib.Bytes.new(data)))
    prov = Gdk.ContentProvider.new_union(provs)
    state["provider"] = prov  # keep alive
    ok = clipboard().set_content(prov)
    out("SET", "ok" if ok else "fail", len(provs))


def do_settext(path):
    text = open(path, "rb").read().decode()
    state["provider"] = None
    clipboard().set(text)  # GTK's own string provider -> GTK's real mime set
    out("SET ok text")


def do_getstall(mime, nbytes, stall_s):
    """Read nbytes, then stop reading for stall_s seconds (slow/blocked consumer), then drain."""
    t0 = time.monotonic()
    def on_open(cb, res):
        try:
            stream, m = cb.read_finish(res)
        except GLib.Error as e:
            out("STALL fail", repr(e.message).replace(" ", "_"))
            return
        b = stream.read_bytes(int(nbytes), None)
        out("STALL reading-paused", b.get_size(), f"{(time.monotonic()-t0)*1e3:.1f}")
        def resume():
            total = b.get_size()
            while True:
                c = stream.read_bytes(1 << 20, None)
                if c.get_size() == 0:
                    break
                total += c.get_size()
            out("STALL done", total, f"{(time.monotonic()-t0)*1e3:.1f}")
            return False
        GLib.timeout_add(int(float(stall_s) * 1000), resume)
    clipboard().read_async([mime], GLib.PRIORITY_DEFAULT, None, on_open)


def do_texture(path):
    tex = Gdk.Texture.new_from_filename(path)
    from gi.repository import GObject
    prov = Gdk.ContentProvider.new_for_value(GObject.Value(Gdk.Texture, tex))
    state["provider"] = prov
    clipboard().set_content(prov)
    out("SET ok texture")


def do_get(mime, outpath):
    t0 = time.monotonic()
    chunks = []

    def on_read(stream, res):
        try:
            b = stream.read_bytes_finish(res)
        except GLib.Error as e:
            out("GOT fail", repr(e.message).replace(" ", "_"), f"{(time.monotonic()-t0)*1e3:.1f}")
            return
        if b.get_size() == 0:
            data = b"".join(chunks)
            open(outpath, "wb").write(data)
            out("GOT ok", len(data), f"{(time.monotonic()-t0)*1e3:.1f}")
            stream.close()
            return
        chunks.append(b.get_data())
        stream.read_bytes_async(1 << 20, GLib.PRIORITY_DEFAULT, None, on_read)

    def on_open(cb, res):
        try:
            stream, m = cb.read_finish(res)
        except GLib.Error as e:
            out("GOT fail", repr(e.message).replace(" ", "_"), f"{(time.monotonic()-t0)*1e3:.1f}")
            return
        stream.read_bytes_async(1 << 20, GLib.PRIORITY_DEFAULT, None, on_read)

    clipboard().read_async([mime], GLib.PRIORITY_DEFAULT, None, on_open)


def on_stdin(ch, cond):
    line = sys.stdin.readline()
    if not line:
        app.quit()
        return False
    p = line.split()
    if not p:
        return True
    try:
        if p[0] == "set":
            do_set(p[1:])
        elif p[0] == "settext":
            do_settext(p[1])
        elif p[0] == "getstall":
            do_getstall(p[1], p[2], p[3])
        elif p[0] == "texture":
            do_texture(p[1])
        elif p[0] == "get":
            do_get(p[1], p[2])
        elif p[0] == "formats":
            f = clipboard().get_formats()
            out("FORMATS", ",".join(f.get_mime_types() or []), "local" if clipboard().is_local() else "remote")
        elif p[0] == "quit":
            app.quit()
            return False
    except Exception as e:
        out("ERROR", repr(e).replace("\n", " "))
    return True


def on_changed(cb):
    f = cb.get_formats()
    out("CHANGED", ",".join(f.get_mime_types() or []), "local" if cb.is_local() else "remote")


def activate(a):
    w = Gtk.ApplicationWindow(application=a, title="clipagent")
    w.set_default_size(320, 200)
    w.present()
    clipboard().connect("changed", on_changed)
    GLib.io_add_watch(sys.stdin.fileno(), GLib.IO_IN | GLib.IO_HUP, on_stdin)
    out("AGENT_READY")


app.connect("activate", activate)
app.run([])
