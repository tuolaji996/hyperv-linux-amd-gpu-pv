#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# isolate-grd.sh <daemon> [args...]: run a gnome-remote-desktop daemon fully isolated for tests:
# private session bus (dbus-run-session), private XDG_CONFIG/DATA/RUNTIME dirs, GSettings keyfile
# backend (the user's dconf, RDP credentials and certificates are never read or written), self-signed
# test certificate. Use with --rdp-port 3393. GPUPV_ISO_DIR = state directory (created).
set -eu
T=${GPUPV_ISO_DIR:?set GPUPV_ISO_DIR}
mkdir -p "$T/config/glib-2.0/settings" "$T/data" "$T/run"; chmod 700 "$T/run"
if [ ! -s "$T/cert.pem" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=gpupv-test \
    -keyout "$T/key.pem" -out "$T/cert.pem" >/dev/null 2>&1
fi
cat > "$T/config/glib-2.0/settings/keyfile" <<KF
[org/gnome/desktop/remote-desktop/rdp/headless]
enable=true
port=uint16 3393
[org/gnome/desktop/remote-desktop/rdp]
tls-cert='$T/cert.pem'
tls-key='$T/key.pem'
KF
# random throw-away test credentials (upstream test override; never sent by any probe, never stored)
GNOME_REMOTE_DESKTOP_TEST_RDP_USERNAME=gpupvtest GNOME_REMOTE_DESKTOP_TEST_RDP_PASSWORD=$(openssl rand -hex 16)
export GNOME_REMOTE_DESKTOP_TEST_RDP_USERNAME GNOME_REMOTE_DESKTOP_TEST_RDP_PASSWORD
export XDG_CONFIG_HOME=$T/config XDG_DATA_HOME=$T/data XDG_RUNTIME_DIR=$T/run GSETTINGS_BACKEND=keyfile
unset DBUS_SESSION_BUS_ADDRESS WAYLAND_DISPLAY DISPLAY GALLIUM_DRIVER LIBVA_DRIVER_NAME GSK_RENDERER MESA_LOADER_DRIVER_OVERRIDE
# GPUPV_ISO_GALLIUM=llvmpipe (tests only): make EGL initialise so that grd constructs its Vulkan
# hwaccel and loads the SPIR-V shader from the compiled-in GRD_SHADER_DIR
[ -n "${GPUPV_ISO_GALLIUM:-}" ] && export GALLIUM_DRIVER=$GPUPV_ISO_GALLIUM
# a fake mutter on the private bus (the headless daemon opens its port only when mutter is present)
exec dbus-run-session -- /bin/bash -c 'python3 -I "$0" & exec "$@"' "$(dirname "$(readlink -f "$0")")/mock-mutter.py" "$@"
