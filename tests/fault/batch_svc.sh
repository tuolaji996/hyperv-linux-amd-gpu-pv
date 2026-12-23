#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Like batch.sh, but every run executes in the systemd user manager's context (svc-run.sh: unconfined,
# live-session variables removed), CPU-rendered server shell, helper-bwrap.sh. Records the daemon's
# environment (display/bus variables) and the AppArmor labels of daemon and helpers.
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $TESTS_DIR/fault
while read -r L rest; do
  [ -z "$L" ] || [[ $L == \#* ]] && continue
  [ -e STOP_BATCH ] && { echo "batch stopped"; break; }
  O=$GPUPV_WORK/results/next/fault/runs/$L
  rm -rf $O
  ( for i in $(seq 1 120); do [ -s $O/grd.pid ] && break; sleep 0.5; done; sleep 2; G=$(cat $O/grd.pid 2>/dev/null)
    { echo "grd $G label $(cat /proc/$G/attr/current 2>/dev/null)"; tr '\0' '\n' < /proc/$G/environ 2>/dev/null | grep -E '^(WAYLAND_DISPLAY|DISPLAY|DBUS_SESSION_BUS_ADDRESS|GALLIUM_DRIVER|GRD_AVC|XDG_SESSION_TYPE)='
      sleep 3; for c in $(pgrep -P $G); do echo "child $c $(cat /proc/$c/comm) $(cat /proc/$c/attr/current)"; for g in $(pgrep -P $c); do echo "  grandchild $g $(cat /proc/$g/comm) $(cat /proc/$g/attr/current)"; done; done; } > ${TMPDIR:-/tmp}/ctx.$L ) &
  W=$!
  eval "$TESTS_DIR/svc/svc-run.sh env SERVER_G='-u GALLIUM_DRIVER' HELPER=$GPUPV_WORK/helper-next/helper-bwrap.sh $rest $TESTS_DIR/fault/fpix.sh $L" > /dev/null 2>&1
  wait $W; mv ${TMPDIR:-/tmp}/ctx.$L $O/context.txt 2>/dev/null
  rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-gputest* /run/user/$UID/wayland-pix*
  echo "$(date +%T) done $L  live: $(systemctl --user is-active org.gnome.Shell@ubuntu.service gnome-remote-desktop-headless.service | tr '\n' ' ') testprocs: $(pgrep -c -x grd-vaenc-next)/$(pgrep -c -x bwrap)"
done < "$1"
