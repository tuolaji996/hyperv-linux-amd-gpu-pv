#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# batch.sh <specfile>: each line "LABEL VAR=value VAR=value ..." -> fpix.sh LABEL with that env (lines starting with # skipped)
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $TESTS_DIR/fault
while read -r L rest; do
  [ -z "$L" ] || [[ $L == \#* ]] && continue
  [ -e STOP_BATCH ] && { echo "batch stopped"; break; }
  eval "env $rest ./fpix.sh $L" > /dev/null 2>&1
  rm -f /run/user/$UID/gnome-shell-disable-extensions /run/user/$UID/wayland-gputest* /run/user/$UID/wayland-pix*
  echo "$(date +%T) done $L  live: $(systemctl --user is-active org.gnome.Shell@ubuntu.service gnome-remote-desktop-headless.service | tr '\n' ' ') testprocs: $(pgrep -c -x grd-vaenc-next)/$(pgrep -fc 'rdp-port 339[1]')"
done < "$1"
