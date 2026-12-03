#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
set -euo pipefail
kit=$(dirname "$(realpath "$0")")
work=$(mktemp -d /tmp/gpupv-mutter-clip.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
mkdir -m 700 "$work/config" "$work/data" "$work/cache" "$work/runtime"
unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY GALLIUM_DRIVER LIBVA_DRIVER_NAME
export XDG_CONFIG_HOME=$work/config XDG_DATA_HOME=$work/data
export XDG_CACHE_HOME=$work/cache XDG_RUNTIME_DIR=$work/runtime
export GSETTINGS_BACKEND=keyfile GIO_USE_VFS=local
cat > "$work/bus.conf" <<'DBUS'
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>session</type>
  <listen>unix:tmpdir=/tmp</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*"/>
    <allow receive_sender="*"/>
    <allow own="*"/>
  </policy>
</busconfig>
DBUS
timeout 75 dbus-run-session --config-file="$work/bus.conf" -- bash -euc '
  gnome-shell --headless --virtual-monitor 1280x720 --wayland-display wayland-cliplimits --no-x11 > "$1/gnome-shell.log" 2>&1 &
  shell=$!
  trap '"'"'kill "$shell" 2>/dev/null || true; wait "$shell" 2>/dev/null || true'"'"' EXIT
  gdbus wait --session --timeout 15 org.gnome.Mutter.RemoteDesktop
  python3 "$2" "$shell"
' bash "$work" "$kit/probe.py"
