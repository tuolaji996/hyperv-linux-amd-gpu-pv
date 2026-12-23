#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# batch_fast.sh <specfile> : like next-tests/fault/batch.sh (each line "LABEL VAR=value ..." -> fpix_fast.sh LABEL),
# but: uses fpix_fast.sh (readiness polling), honours INST/PORT/FAST/OUTROOT from the caller's env, stops before a
# run if $GPUPV_WORK/BENCH_RUNNING exists (exclusive benchmark in progress) or STOP_BATCH exists, logs the wall
# clock of every run, and cleans up only its own instance's Wayland sockets (inside fpix_fast.sh).
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
B=$GPUPV_WORK; D=$B/fastinfra
while read -r L rest; do
  [ -z "$L" ] || [[ $L == \#* ]] && continue
  [ -e $D/STOP_BATCH ] && { echo "batch stopped (STOP_BATCH)"; break; }
  [ -e $B/BENCH_RUNNING ] && { echo "$(date +%T) BENCH_RUNNING present - stopping before $L"; break; }
  t0=$(date +%s.%N)
  eval "env $rest $D/fpix_fast.sh $L" > /dev/null 2>&1
  echo "$(date +%T) done $L  inst=${INST:-0} wall=$(python3 -c "import time; print('%.1f' % (time.time() - $t0))") s  live: $(systemctl --user is-active org.gnome.Shell@ubuntu.service gnome-remote-desktop-headless.service | tr '\n' ' ')"
done < "$1"
