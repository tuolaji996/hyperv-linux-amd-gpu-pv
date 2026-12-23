#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# runA2.sh : 1080p AVC420 / AVC444v2 interleaved pairs (r1..r3), >=20 s idle before each run with idle load/PSI recorded,
# live daemon CPU recorded as covariate (LIVE_PID, read-only /proc sampling).
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
: "${GPUPV_WORK:?set GPUPV_WORK (see tests/README.md)}"; OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}
FA=$SD; LIVE=$(pgrep -x gnome-remote-de -u $UID | while read p; do grep -q gpupv/current /proc/$p/cmdline 2>/dev/null && echo $p; done | head -1)
quiet() { for i in $(seq 30); do n=$(( $(pgrep -cx grd-vaenc-next) + $(pgrep -cx sdl-freerdp) )); ss -Hltn "sport = :3391" | grep -q . && n=$((n+1)); [ $n = 0 ] && return 0; sleep 1; done; echo "NOT QUIET"; return 1; }
for rep in 1 2 3; do for c in hw420 hw444; do
  [ -e $OUT/STOP ] && exit 0
  L=A2_${c}_1080_r$rep; quiet || exit 1
  p0=$(awk -F'total=' '/^some/{print $2}' /proc/pressure/cpu); l0=$(date +%s.%N); lt0=$(awk '{print $14+$15}' /proc/$LIVE/stat)
  sleep 22
  p1=$(awk -F'total=' '/^some/{print $2}' /proc/pressure/cpu); l1=$(date +%s.%N); lt1=$(awk '{print $14+$15}' /proc/$LIVE/stat)
  idle="idle22s: loadavg=$(cut -d' ' -f1-3 /proc/loadavg) psi_some=$(python3 -c "print('%.1f%%'%(($p1-$p0)/1e4/($l1-$l0)))") live_daemon_cpu=$(python3 -c "print('%.2f'%(($lt1-$lt0)/100/($l1-$l0)))")"
  X=""; [ $c = hw420 ] && X="GRD_ENV=GRD_AVC_HW_AVC420=1"
  $FA/svc-run.sh env LIVE_PID=$LIVE RES=1920x1080 DUR=50 $X dbus-run-session -- $FA/bench.sh $L > $OUT/runs/$L.out 2>&1
  echo "$idle" > $OUT/runs/$L/idle_before
  python3 $FA/persec.py $OUT/runs/$L | tail -1 | sed "s/^/$(date +%T) $L /"
  echo "   $idle"
done; done
echo "runA2 done $(date +%T)"
