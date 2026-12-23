#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# queue.sh <pid to wait for> <spec files...>; "frdp:<label>:<env...>" entries run frdp.sh instead
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $TESTS_DIR/fault
while kill -0 $1 2>/dev/null; do sleep 5; done; shift
for s in "$@"; do
  [ -e STOP_BATCH ] && break
  if [[ $s == frdp:* ]]; then IFS=: read _ L envs <<< "$s"
    eval "env $envs dbus-run-session -- ./frdp.sh $L" > $GPUPV_WORK/results/next/fault/runs/$L.out 2>&1
    rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-gputest* /run/user/$UID/wayland-pix*
    echo "$(date +%T) done frdp $L live: $(systemctl --user is-active org.gnome.Shell@ubuntu.service gnome-remote-desktop-headless.service | tr '\n' ' ')"
  else ./batch.sh $s; fi
done
