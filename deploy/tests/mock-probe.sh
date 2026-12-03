#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Runs inside a private session bus. Uses a kernel-assigned loopback port.
set -euo pipefail
here=$(realpath "$(dirname "$0")")
scratch=${1:?scratch directory required}
mkdir -p "$scratch"/{home,config,library,state}
export HOME=$scratch/home GPUPV_REQUIRE_TEST=1 GPUPV_UNIT=gpupv-test-ci.service
export GPUPV_ROLLBACK_UNIT=gpupv-test-ci-rollback.service
export GPUPV_DROPIN_DIR=$scratch/gpupv-test-ci.service.d GPUPV_CONF_DIR=$scratch/config
export GPUPV_LIB_DIR=$scratch/library GPUPV_STATE_DIR=$scratch/state GPUPV_BOOT_WINDOW=0
export GPUPV_MOCK_CERT=$scratch/cert.pem GPUPV_MOCK_KEY=$scratch/key.pem GPUPV_MOCK_LOOPBACK=1
openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=gpupv-test -days 1 \
  -keyout "$GPUPV_MOCK_KEY" -out "$GPUPV_MOCK_CERT" > "$scratch/openssl.log" 2>&1
"$here/mock-mutter.py" > "$scratch/mutter.log" 2>&1 &
mutter=$!
"$here/mock-grd.py" --role custom --headless --rdp-port 0 > "$scratch/grd.log" 2>&1 &
daemon=$!
cleanup() {
  kill "$daemon" "$mutter" 2>/dev/null || :
  wait "$daemon" "$mutter" 2>/dev/null || :
}
trap cleanup EXIT
ready=0
for ((i=0; i<100; i++)); do
  port=$(sed -n 's/^RDP server started on port //p' "$scratch/grd.log")
  if [[ -n $port ]] && gdbus call --session --dest org.gpupv.TestGrd \
      --object-path /org/gpupv/TestGrd --timeout 1 --method org.freedesktop.DBus.Peer.Ping >/dev/null 2>&1 &&
      gdbus call --session --dest org.gnome.Mutter.ScreenCast \
      --object-path /org/gnome/Mutter/ScreenCast --timeout 1 --method org.freedesktop.DBus.Properties.Get \
      org.gnome.Mutter.ScreenCast Version >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 0.1
done
if [[ $ready == 0 ]]; then cat "$scratch/grd.log" "$scratch/mutter.log" >&2; exit 1; fi
export GPUPV_PORT=$port
gdbus call --session --dest org.gnome.Mutter.RemoteDesktop \
  --object-path /org/gnome/Mutter/RemoteDesktop --method org.freedesktop.DBus.Properties.Get \
  org.gnome.Mutter.RemoteDesktop Version
MAINPID=$daemon "$here/../gpupv-ctl" port-check "$port" 1
probe=$("$here/../gpupv-ctl" probe)
printf '%s\n' "$probe"
[[ $probe == 'OK x224=CC protocol=SSL tls='* ]]
