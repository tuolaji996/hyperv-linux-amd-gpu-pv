#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# f4table.sh <run glob>: per run: fault time rel. to motion end, victim request (tap), x264 key main views,
# time the last frame (upgrade) reached the client, worst-window chroma PSNR at each shot
. "$(dirname "$(readlink -f "$0")")/../lib/test-env.sh"   # GPUPV_WORK, test credentials, production guard
cd $GPUPV_WORK/results/next/fault/runs
for r in $@; do
  v=$(grep -o 'unanswered [AM] request at [^,]*, [0-9.]* ms after last MAIN' $r/summary.txt | sed 's/ request at / @/; s/ after last MAIN//')
  f=$(grep -m1 '^fault:' $r/summary.txt | grep -o 'm[+-][0-9.]*' | head -1)
  k=$(grep -o 'x264: key main views = [0-9]*' $r/summary.txt | grep -o '[0-9]*$')
  ww=""; for i in 0 1 2; do [ -s $r/src-$i.png ] && ww="$ww s$i:$(python3 -W ignore $TESTS_DIR/fault/worstwin.py $r/src-$i.png $r/deca-$i.png $r/ww$i | grep -o 'Y=.*dB' | tr -d ' ' )"; done
  echo "| $r | $f | ${v:-none outstanding} | $k | $ww |"
done
