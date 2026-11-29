#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Final-build standalone validation (feature freeze, V1 = scheme 2; AVC420 fallback), run serially.
cd "$(dirname "$0")"
T=../tools; R=${RESULTS_DIR:-../results}/final; mkdir -p $R /dev/shm/next
log () { echo "$(date +%T) $*" >> $R/summary.txt; }
log "start helper=$(git -C .. rev-parse --short HEAD) sha256=$(sha256sum ../grd-vaenc-next | cut -c1-16)"
log "model: $(cd model && ./run_model.sh 200000 7 | tr '\n' ';')"
(cd $T && TAG=final ./run_long.sh 2 70000 11 1080 >/dev/null 2>&1); log "long1080: $(grep -A3 's2_1080_n70000_seed11_final' ${RESULTS_DIR:-../results}/long/summary.txt | tr '\n' ' ' | cut -c1-600)"
(cd $T && TAG=final ./run_long.sh 2 20000 12 1440 >/dev/null 2>&1); log "long1440: $(grep -A3 's2_1440_n20000_seed12_final' ${RESULTS_DIR:-../results}/long/summary.txt | tr '\n' ' ' | cut -c1-600)"
lat () { # size pattern pictures scheme
  if [ $1 = 1440 ]; then WH=2560x1440; PAIRS=../data/pairs_1440.bin; else WH=1920x1088; PAIRS=../data/pairs_1080.bin; fi
  plan=/dev/shm/next/lat.plan
  if [ $2 = MA ]; then python3 $T/mkplan.py fixed 1 1200 1 > $plan; else python3 $T/mkplan.py fixed 1 2400 0 > $plan; fi
  r=$(timeout 600 python3 helper_test.py $WH $PAIRS $plan --scheme $4 --pictures $3 --pace 60 2>&1 | grep -v '^libva\|Dropped' | tail -1)
  log "latency $1 $2 pictures=$3 scheme=$4: $r"; rm -f $plan
}
lat 1080 MA 2 2; lat 1080 M 2 2; lat 1440 MA 2 2; lat 1440 M 2 2; lat 1080 M 1 0
python3 $T/mkplan.py mixed 100000 21 > /dev/shm/next/stab.plan
r=$(timeout 3600 python3 helper_test.py 1920x1088 ../data/pairs_1080.bin /dev/shm/next/stab.plan --scheme 2 --restart-every 25000 2>&1 | grep -v '^libva\|Dropped' | tail -1); log "stability scheme2 100k: $r"
python3 $T/mkplan.py fixed 1 30000 0 > /dev/shm/next/stab420.plan
r=$(timeout 1800 python3 helper_test.py 1920x1088 ../data/pairs_1080.bin /dev/shm/next/stab420.plan --scheme 0 --pictures 1 --restart-every 25000 2>&1 | grep -v '^libva\|Dropped' | tail -1); log "stability AVC420 30k: $r"
rm -f /dev/shm/next/stab.plan /dev/shm/next/stab420.plan
log done
