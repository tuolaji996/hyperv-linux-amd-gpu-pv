#!/bin/sh
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Runs a command in the systemd user manager's context (as the live gnome-remote-desktop service:
# no interactive-shell AppArmor label), with every variable that could reach the live desktop or the live
# session bus removed. usage: svc-run.sh <cmd> [args]
exec systemd-run --user --wait --pipe --quiet --collect -p WorkingDirectory=$HOME \
  /usr/bin/env -u WAYLAND_DISPLAY -u DISPLAY -u DBUS_SESSION_BUS_ADDRESS -u XAUTHORITY \
  -u XDG_SESSION_ID -u XDG_SESSION_TYPE -u XDG_SESSION_DESKTOP -u XDG_CURRENT_DESKTOP \
  -u GNOME_SETUP_DISPLAY -u GALLIUM_DRIVER -u LIBVA_DRIVER_NAME -u SESSION_MANAGER -u GDMSESSION \
  -u DESKTOP_SESSION -u GSK_RENDERER -u MANAGERPID -u INVOCATION_ID -u JOURNAL_STREAM \
  XDG_CURRENT_DESKTOP=ubuntu:GNOME XDG_SESSION_DESKTOP=ubuntu DESKTOP_SESSION=ubuntu GDMSESSION=ubuntu \
  "$@"
