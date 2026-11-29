#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Test only: owns org.gnome.Mutter.RemoteDesktop / org.gnome.Mutter.ScreenCast on a PRIVATE session bus so
# that a headless gnome-remote-desktop daemon considers mutter present and opens its RDP port, without
# any compositor. Sessions cannot work (no methods implemented); enough for start-up / negotiation probes.
import gi
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib
XML = """<node>
 <interface name="org.gnome.Mutter.RemoteDesktop"><property name="Version" type="i" access="read"/>
  <property name="SupportedDeviceTypes" type="u" access="read"/></interface>
 <interface name="org.gnome.Mutter.ScreenCast"><property name="Version" type="i" access="read"/></interface>
</node>"""
node = Gio.DBusNodeInfo.new_for_xml(XML)
def get_prop(conn, sender, path, iface, prop):
    return GLib.Variant("u", 7) if prop == "SupportedDeviceTypes" else GLib.Variant("i", 2)
done = []
def on_bus(conn, name):
    if done: return
    done.append(1)
    conn.register_object("/org/gnome/Mutter/RemoteDesktop", node.interfaces[0], None, get_prop, None)
    conn.register_object("/org/gnome/Mutter/ScreenCast", node.interfaces[1], None, get_prop, None)
for n in ("org.gnome.Mutter.RemoteDesktop", "org.gnome.Mutter.ScreenCast"):
    Gio.bus_own_name(Gio.BusType.SESSION, n, Gio.BusNameOwnerFlags.NONE, on_bus, None, None)
GLib.MainLoop().run()
