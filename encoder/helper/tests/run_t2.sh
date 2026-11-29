#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# T2 standalone validation of grd-vaenc-next through the process protocol (helper_test.py):
#  latency/bytes/PSNR at 1080p and 1440p (60 fps pacing, 2400 requests, main-only and alternating M/A),
#  stability: 100k-picture mixed plan per scheme, helper replaced every 25k pictures (as grd recycles),
#  hang = no response within 2 s; per-picture sizes compared with the vaenc-seq reference encode.
cd "$(dirname "$0")"
T=../tools; R=${RESULTS_DIR:-../results}/helper; S=${RESULTS_DIR:-../results}/stability
mkdir -p $R /dev/shm/next
lat () { # size scheme pattern(M|MA)
  sz=$1 sc=$2 pat=$3
  if [ $sz = 1440 ]; then P=../data/testpage_2560x1440.png; WH=2560x1440; PAIRS=../data/pairs_1440.bin
  else P=../data/testpage_1920x1080.png; WH=1920x1088; PAIRS=../data/pairs_1080.bin; fi
  SRCS="--src png:$P:static@1 --src png:$P:scroll:3@60 --src png:$P:box:8@60"
  name=lat_${sz}_s${sc}_$pat; plan=/dev/shm/next/$name.plan; fifo=/dev/shm/next/$name.fifo
  if [ $pat = MA ]; then python3 $T/mkplan.py fixed 1 1200 1 > $plan; else python3 $T/mkplan.py fixed 1 2400 0 > $plan; fi
  rm -f $fifo; mkfifo $fifo
  $T/ff.sh -xerror -threads 4 -loglevel error -err_detect +bitstream+buffer+explode -f h264 -i $fifo -fps_mode passthrough -f rawvideo -pix_fmt nv12 - 2> $R/$name.ffmpeg.txt \
    | $T/vaenc-check --plan $plan $SRCS --size ${WH%x*}x$([ $sz = 1440 ] && echo 1440 || echo 1080) > $R/$name.check.txt 2>&1 &
  timeout 600 python3 helper_test.py $WH $PAIRS $plan --scheme $sc --pace 60 --out $fifo --csv $R/$name.csv 2>&1 | grep -v '^libva\|Dropped' > $R/$name.txt
  wait
  echo "$name | $(tail -1 $R/$name.txt) | ffmpeg_errors=$(grep -vc '^$' $R/$name.ffmpeg.txt) | $(tail -1 $R/$name.check.txt)" >> $R/summary.txt
  rm -f $fifo $plan
}
for sz in 1080 1440; do for sc in 0 1 2; do for pat in M MA; do lat $sz $sc $pat; done; done; done
for sc in 2 1 0; do
  name=stab_s$sc
  timeout 3600 python3 helper_test.py 1920x1088 ../data/pairs_1080.bin $S/stab_100k_seed21.plan --scheme $sc --restart-every 25000 \
    --csv $S/$name.csv 2>&1 | grep -v '^libva\|Dropped' > $S/$name.txt
  echo "$name | $(tail -1 $S/$name.txt) | $(python3 cmp_sizes.py $S/$name.csv $S/ref_s${sc}_sync1.csv)" >> $S/stability_summary.txt
done
