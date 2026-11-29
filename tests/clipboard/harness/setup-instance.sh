#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# One-time setup of the isolated test instance (port 3392). Touches only $CLIP_TEST_ROOT.
#  - settings: GSettings keyfile backend in $CLIP_TEST_ROOT/config (NOT the user's dconf)
#  - credentials: $CLIP_TEST_ROOT/grd-test-data/gnome-remote-desktop/credentials.ini (GKeyFile fallback, TPM unavailable)
#  - generated test password in $CLIP_TEST_ROOT/grd-test-data/test-password (0600, never printed)
set -euo pipefail
CF=${CLIP_TEST_ROOT:?set CLIP_TEST_ROOT (clipboard rig work directory)}
source "$(dirname "$(readlink -f "$0")")/env.sh"
# Guard: never write the user's real grd credentials or dconf settings
[ "$GSETTINGS_BACKEND" = keyfile ] || { echo "refusing: GSETTINGS_BACKEND is not keyfile" >&2; exit 97; }
[ "$(readlink -f "$XDG_DATA_HOME")" != "$(readlink -f "$HOME/.local/share")" ] || { echo "refusing: XDG_DATA_HOME is the real data dir" >&2; exit 97; }
mkdir -p "$XDG_DATA_HOME" "$XDG_CONFIG_HOME" "$CF/run"
chmod 700 "$XDG_DATA_HOME" "$CF/run"
if [ ! -s "$XDG_DATA_HOME/test-password" ]; then
  umask 077
  head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$XDG_DATA_HOME/test-password"
fi
if [ ! -s "$XDG_DATA_HOME/tls.crt" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=clipfix-test" \
    -keyout "$XDG_DATA_HOME/tls.key" -out "$XDG_DATA_HOME/tls.crt" 2>/dev/null
  chmod 600 "$XDG_DATA_HOME/tls.key"
fi
G=$CF/prefix-stock/bin/grdctl
$G --headless rdp set-tls-cert "$XDG_DATA_HOME/tls.crt"
$G --headless rdp set-tls-key "$XDG_DATA_HOME/tls.key"
$G --headless rdp set-credentials cliptest "$(cat "$XDG_DATA_HOME/test-password")"
$G --headless rdp enable
gsettings set org.gnome.desktop.remote-desktop.rdp.headless port 3392
gsettings set org.gnome.desktop.remote-desktop.rdp.headless negotiate-port false
$G --headless status 2>&1 | grep -v -i -E 'password' || true
echo "keyfile: $XDG_CONFIG_HOME/glib-2.0/settings/keyfile"
