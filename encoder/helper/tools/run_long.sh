#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Long mixed-pattern validation: encode a random plan with vaenc-seq, decode it with FFmpeg's h264
# decoder in strict mode, compare every decoded picture with its source (vaenc-check).
# usage: run_long.sh SCHEME N_PICTURES SEED SIZE(1080|1440) [extra vaenc-seq args]
cd "$(dirname "$0")"
sc=$1 n=$2 seed=$3 size=$4; shift 4
R=${RESULTS_DIR:-../results}/long; mkdir -p $R /dev/shm/next
if [ "$size" = 1440 ]; then P=../data/testpage_2560x1440.png; else P=../data/testpage_1920x1080.png; fi
SRCS="--src png:$P:static@1 --src png:$P:scroll:3@60 --src png:$P:box:8@60"
name=s${sc}_${size}_n${n}_seed${seed}${TAG:+_$TAG}
plan=/dev/shm/next/$name.plan; fifo=/dev/shm/next/$name.fifo
python3 mkplan.py mixed $n $seed > $plan
rm -f $fifo; mkfifo $fifo
./ff.sh -xerror -threads 4 -loglevel error -err_detect +bitstream+buffer+explode -f h264 -i $fifo -fps_mode passthrough -f rawvideo -pix_fmt nv12 - 2> $R/$name.ffmpeg.txt \
  | ./vaenc-check --plan $plan $SRCS --every 500 --csv $R/$name.psnr.csv > $R/$name.check.txt 2> $R/$name.check.err &
chk=$!
timeout $((n / 20 + 300)) ./ns.sh ./vaenc-seq --plan $plan --scheme $sc $SRCS --out $fifo --csv $R/$name.enc.csv "$@" > $R/$name.enc.txt 2> $R/$name.enc.err
erc=$?
wait $chk; crc=$?
{
  echo "$name enc_rc=$erc check_rc=$crc ffmpeg_errors=$(grep -vc '^$' $R/$name.ffmpeg.txt)"
  echo "  plan: pictures=$(wc -l < $plan) aux=$(awk '$3==1' $plan | wc -l) idr=$(awk '$4==1' $plan | wc -l) idr_on_aux=$(awk '$4==1 && $3==1' $plan | wc -l)"
  echo "  $(grep -v '^libva\|Dropped' $R/$name.enc.txt)"
  echo "  $(cat $R/$name.check.txt)"
  grep BAD $R/$name.check.err | head -5 | sed 's/^/  /'
} | tee -a $R/summary.txt
gzip -f $R/$name.enc.csv
rm -f $fifo $plan
