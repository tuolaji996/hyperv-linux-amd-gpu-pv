#!/bin/bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# alt_faults.sh <daemon pid> <out dir> : F10. Every PERIOD s (default 7) alternately SIGSTOP / SIGKILL the active
# (oldest) helper child of the test daemon, until UNTIL s after t_page (default MOTION-5).
GP=$1; O=$2; P=${PERIOD:-7}; U=${UNTIL:-115}; i=0
t0=$(cat $O/t_page)
while :; do
  sleep $P
  el=$(python3 -c "import time; print(int(time.time() - $t0))"); [ $el -ge $U ] && break
  h=$(for c in $(pgrep -P $GP -x grd-vaenc-next); do echo "$(awk '{print $22}' /proc/$c/stat) $c"; done | sort -n | head -1 | cut -d' ' -f2)
  if [ $((i % 2)) = 0 ]; then s=STOP; else s=KILL; fi
  if [ -n "$h" ]; then kill -$s $h; echo "$(date +%s.%N) $s $h"; else echo "$(date +%s.%N) $s NONE (no helper)"; fi >> $O/faults
  i=$((i + 1))
done
