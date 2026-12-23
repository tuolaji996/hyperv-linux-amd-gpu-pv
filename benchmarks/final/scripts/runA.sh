#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# runA.sh : Part A, interleaved 1,2,3,4 per resolution, REPS repetitions. Each run in production context (svc-run.sh).
SD=$(cd "$(dirname "$(readlink -f "$0")")" && pwd)   # benchmarks/final/scripts
: "${GPUPV_WORK:?set GPUPV_WORK (see tests/README.md)}"; OUT=${BENCH_OUT:-$GPUPV_WORK/final-accept}
FA=$SD; REPS=${REPS:-3}; DUR=${DUR:-50}
STOCK=/usr/libexec/gnome-remote-desktop-daemon
cfg() { case $1 in
  1) echo "GRD_BIN=$STOCK HELPER=none GFX=/gfx" ;;
  2) echo "HELPER=none" ;;
  3) echo "GRD_ENV=GRD_AVC_HW_AVC420=1" ;;
  4) echo "" ;; esac; }
name() { case $1 in 1) echo rfx;; 2) echo x264;; 3) echo hw420;; 4) echo hw444;; esac; }
quiet() { for i in $(seq 30); do n=$(( $(pgrep -cx grd-vaenc-next) + $(pgrep -cx sdl-freerdp) )); ss -Hltn "sport = :3391" | grep -q . && n=$((n+1)); [ $n = 0 ] && return 0; sleep 1; done; echo "NOT QUIET"; return 1; }
for rep in $(seq ${REP0:-1} $REPS); do for res in ${RESLIST:-1920x1080 2560x1440}; do for c in ${CFGS:-1 2 3 4}; do
  [ -e $OUT/STOP ] && exit 0
  L=A_$(name $c)_${res#*x}_r$rep${SUFFIX}
  quiet || exit 1
  eval "$FA/svc-run.sh env RES=$res DUR=$DUR $(cfg $c) $EXTRA dbus-run-session -- $FA/bench.sh $L" > $OUT/runs/$L.out 2>&1
  python3 -c "import json;m=json.load(open('$OUT/runs/$L/metrics.json'));print('%s %s valid=%s srv=%.2f enc=%.2f fps=%s/%s mbit=%s'%('$(date +%T)','$L',m['valid'],m['cpu_server_total'],m['cpu_encoder'],m.get('fps_avg'),m.get('fps_low1'),m['mbit_socket']))" 2>&1
  sleep 3
done; done; done
echo "runA done $(date +%T)"
