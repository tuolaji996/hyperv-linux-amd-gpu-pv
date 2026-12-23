#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
: "${GPUPV_WORK:?set GPUPV_WORK (see tests/README.md)}"; OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}
FA=$SD; cd $FA
echo "B start $(date +%T)"; ./runB.sh
echo "C start $(date +%T) load $(cat /proc/loadavg)"
./svc-run.sh env CYCLES=6 dbus-run-session -- $FA/soak.sh C_soak > $OUT/runs/C_soak.out 2>&1
echo "C end $(date +%T)"; python3 soak_analyze.py $OUT/runs/C_soak > /dev/null 2>&1; grep -E "MAX ACTIVITY|nsock|grd log events fail|session closed" $OUT/runs/C_soak/soak_summary.txt
[ -e STOP ] && exit 0
echo "D start $(date +%T)"; REPS=3 RESLIST=1920x1080 CFGS=4 EXTRA="SERVER_G=GALLIUM_DRIVER=d3d12" SUFFIX=_d3d12 ./runA.sh
echo "E start $(date +%T)"; REP0=4 REPS=4 RESLIST=1920x1080 CFGS="1 2 3 4" ./runA.sh
echo "ALL done $(date +%T)"
