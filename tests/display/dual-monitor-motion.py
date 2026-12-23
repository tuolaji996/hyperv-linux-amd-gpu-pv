#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
"""Drive independent updates on two displays of a private GNOME test session."""

import sys

import gi

gi.require_version("Gdk", "4.0")
gi.require_version("Gtk", "4.0")
from gi.repository import Gdk, GLib, Gtk


def activate(app):
    monitors = Gdk.Display.get_default().get_monitors()
    if monitors.get_n_items() != 2:
        print("Expected two outputs in the private test session", file=sys.stderr)
        app.quit()
        return

    labels = []
    for index in range(2):
        label = Gtk.Label()
        labels.append(label)
        window = Gtk.ApplicationWindow(application=app, child=label)
        window.fullscreen_on_monitor(monitors.get_item(index))
        window.present()

    frame = 0

    def animate():
        nonlocal frame
        frame += 1
        for index, label in enumerate(labels):
            colour = ("#17c7ee", "#f3a25b")[(frame + index) % 2]
            label.set_markup(
                f'<span foreground="{colour}" size="65536">'
                f'Monitor {index + 1} · {frame:05d}</span>'
            )
        return GLib.SOURCE_CONTINUE

    animate()
    GLib.timeout_add(65, animate)


application = Gtk.Application()
application.connect("activate", activate)
raise SystemExit(application.run())
