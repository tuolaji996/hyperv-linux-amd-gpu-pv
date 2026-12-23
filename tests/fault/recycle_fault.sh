#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# recycle_fault.sh <daemon pid> <out dir> : F7b/c. Waits for the first recycle point (a second helper child of the
# test daemon appears = pending helper spawned for recycling), then SIGSTOPs WHICH=old (the helper still encoding)
# or WHICH=new (the pending one, DELAY s after it appeared; default 0 = before it is ready).
GP=$1; O=$2; W=${WHICH:-old}; D=${DELAY:-0}
while kill -0 $GP 2>/dev/null; do
  hs=$(for c in $(pgrep -P $GP); do echo "$(awk '{print $22}' /proc/$c/stat) $c"; done | sort -n | cut -d" " -f2 | tr "\n" " ")
  n=$(echo $hs | wc -w)
  if [ $n -ge 2 ] && grep -q 'recycl\|started' $O/grd.log; then
    sleep $D
    if [ $W = old ]; then h=$(echo $hs | cut -d' ' -f1); else h=$(echo $hs | cut -d' ' -f2); fi
    kill -STOP $h; echo "$(date +%s.%N) STOP $W $h (children: $hs)" >> $O/faults; break
  fi
  sleep 0.005
done
