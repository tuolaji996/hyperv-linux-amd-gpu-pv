#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Research sequences (helper-rawva/run_bytes.sh) through the production core, all schemes, strict FFmpeg
# decode + PSNR. Box: period 120 (as box8.avc444 in the research run). Plus forced IDRs on a main and an aux
# picture (alt_idr: IDR at pictures 101 (aux) and 200 (main)).
cd "$(dirname "$0")"
R=${RESULTS_DIR:-../results}/matrix; mkdir -p $R /dev/shm/next; : > $R/matrix.txt
P=../data/testpage_1920x1080.png
SRCS="--src png:$P:static@1 --src png:$P:scroll:3@240 --src png:$P:box:8@120"
run () { # name src frames every [idr-at]
  plan=/dev/shm/next/m_$1.plan
  python3 mkplan.py fixed $2 $3 $4 ${5:+--idr-at $5} > $plan
  for sc in 0 1 2 3; do
    f=/dev/shm/next/m_$1_$sc.h264
    e=$(timeout 600 ./ns.sh ./vaenc-seq --plan $plan --scheme $sc $SRCS --out $f --csv $R/$1_s$sc.csv 2>&1 | grep '^scheme=')
    c=$(./ff.sh -xerror -loglevel error -err_detect +bitstream+buffer+explode -i $f -fps_mode passthrough -f rawvideo -pix_fmt nv12 - 2>$R/$1_s$sc.ffmpeg.txt | ./vaenc-check --plan $plan $SRCS 2>&1 | tail -1)
    echo "$1 s$sc ffmpeg_errors=$(grep -vc '^$' $R/$1_s$sc.ffmpeg.txt) | $e | $c" >> $R/matrix.txt
    rm -f $f
  done
  rm -f $plan
}
run static_N1 0 120 1
run static_N5 0 120 5
for n in 1 2 5 30 60; do run scroll_N$n 1 240 $n; done
for n in 1 5 30; do run box_N$n 2 240 $n; done
run scroll_N1_idr 1 240 1 101,200
